import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { BootPhase, NodeHost } from '../host/NodeHost'
import { AppConfig } from '../common/AppConfig'
import { ProxyProbe } from '../common/ProxyProbe'
import { LocalGateContext, LocalRouteDecision, matchLocalIntent, routeLocalIntent } from '../common/LocalGate'
import { LocalGateCache } from '../common/LocalGateCache'
import { recordChain } from '../common/ChainLog'
import { FindingRecord, recordFinding, mergeFindings } from '../common/FindingsLog'
import { PluginConfig } from '../common/PluginConfig'
import { PluginCatalog, PluginRow } from '../model/PluginCatalog'
import { ChatMessage, ContentHit, Role, SessionStore, SessionSummary, ToolTrace, newSessionId, titleOf } from '../model/ChatModel'
import { MemoryInjection, MemoryLedger } from '../model/MemoryInjection'
import { UsageStore } from '../model/Usage'
import { LocalModel, LocalModelStore, scanLocalModels } from '../common/LocalModel'
import { ProjectStore, ProjectSummary } from '../model/ProjectModel'
import { renderBlocks, RenderedBlock } from '../model/DshClient'
import { DirGrant } from '../host/DirGrant'
import { ShareInbox } from '../model/ShareInbox'
import { QuickAskInbox } from '../model/QuickAskInbox'
import { WidgetState } from '../common/WidgetState'
import { buildAdvicePrompt, cleanModelAdvice, MODEL_ADVICE_INTERVAL_MS } from '../common/CardAdvisor'
import { FileTouch, RollbackReport, SnapshotStore, writePathsOf } from '../model/Rollback'
import { TodoItem, isTodoTool, todosFromJson, todosFromRaw } from '../model/TodoModel'
import { GoalState, goalFromJson, goalFromRaw, isGoalTool } from '../model/GoalModel'
import { exportFileName, transcriptMarkdown } from '../model/Export'
import { Notify } from '../common/Notify'
import { listWorkspaceFiles, matchWorkspaceFiles } from '../common/WorkspaceFiles'
import { EventLike, LinkState, SessionEventPayload, SessionStatusPayload } from '../model/Protocol'
import {
  AcpConfigOption, AcpContentBlock, AcpModelChoice, AcpPermissionRequest, AcpSessionNewResult,
  AcpSetConfigResult, AcpUpdatePayload, findConfigOption, flattenChoices, textOfUpdateContent,
  toolTextOfUpdateContent
} from '../model/AcpProtocol'
import { ApprovalQueue, PendingApproval, ToolCallFacts, factsFromToolCall } from '../model/ApprovalQueue'
import { BootView } from '../view/BootView'
import { ChatView, FileRef } from '../view/ChatView'
import { FileViewer } from '../view/FileViewer'
import { FilesPanel } from '../view/FilesPanel'
import { SessionRail } from '../view/SessionRail'
import { PythonHost } from '../view/PythonHost'
import { SettingsSheet } from '../view/SettingsSheet'
import { ContextPanel } from '../view/ContextPanel'
import { TurnDetailPanel } from '../view/TurnDetailPanel'
import { TraceMark } from '../model/TurnDetail'
import {
  ContextEvent,
  ContextRecord,
  StepStat,
  eventsFor,
  parseLedgerAll,
  recordsFor,
  stepsFor
} from '../model/ContextLedger'

/** dsh pass-through admission budget: encoded bytes and decoded pixels per image. */
const MAX_ATTACHMENT_BYTES = 4 * 1024 * 1024
const MAX_PASS_THROUGH_PIXELS = 2048 * 2048
/** Display caps for tool arguments and results carried on one tool row. */
const MAX_TOOL_INPUT_CHARS = 1200
const MAX_TOOL_OUTPUT_CHARS = 4000
/**
 * How long a server approval may hold a turn open unanswered.
 *
 * `session/request_permission` has no timeout on the runtime side: an ignored
 * dialog leaves the turn running forever and the session then rejects further
 * prompts (`a prompt is already in flight`). Two minutes is long enough for a
 * real decision and short enough that the user is not stuck.
 */
const APPROVAL_TIMEOUT_MS = 120000

/**
 * How many `tool_call` facts to keep for approval correlation.
 *
 * The approval dialog shows the tool name and arguments of the call it is
 * asking about, and the only source for those is the preceding `tool_call`
 * update (the ACP bridge drops them from the request itself). A turn makes a
 * handful of calls, so this is generous headroom without being unbounded.
 */
const TOOL_CALL_INDEX_CAP = 128

/**
 * Argument fields worth surfacing on a collapsed tool row, in reading order.
 * `run_code` carries its program in `code`; the fs tools use `path`; search
 * uses `pattern` / `query`. Falling back to the whole JSON keeps exotic tools
 * legible without a per-tool renderer.
 */
const DIGEST_KEYS: string[] = [
  'command', 'code', 'query', 'pattern', 'path', 'file_path', 'filePath', 'url', 'prompt', 'language'
]

/** 1234 → 1.2k, 1234567 → 1.2M; small numbers stay exact. */
function compactTokens(value: number): string {
  if (value >= 1000000) {
    return `${(value / 1000000).toFixed(1)}M`
  }
  if (value >= 1000) {
    return `${(value / 1000).toFixed(1)}k`
  }
  return `${value}`
}

function clipText(text: string, max: number): string {
  return text.length > max ? `${text.substring(0, max)}…` : text
}

/**
 * One-line-ish digest of a tool call's arguments for the collapsed row.
 *
 * `cap` exists for the todo projection: the plan bar is rebuilt from this
 * persisted digest after a cold start, so a `todo_write` list must survive
 * whole — clipping it at the display cap would truncate the JSON and leave the
 * bar showing an older plan.
 */
function digestToolInput(raw: Record<string, Object> | undefined,
  cap: number = MAX_TOOL_INPUT_CHARS): string {
  if (raw === undefined) {
    return ''
  }
  for (const key of DIGEST_KEYS) {
    const value = raw[key]
    if (value === undefined) {
      continue
    }
    if (typeof value === 'string') {
      const text = value as string
      if (text.length > 0) {
        return clipText(text, cap)
      }
    }
  }
  try {
    return clipText(JSON.stringify(raw), cap)
  } catch (error) {
    return ''
  }
}

/**
 * One message the user typed while a run was live.
 *
 * ACP refuses a second `session/prompt` on a running session
 * (`a prompt is already in flight for this session`, dsh acp/session.ts), so
 * steering cannot be a second prompt. Queuing keeps the intent — the message
 * goes out the instant the turn settles — without pretending the engine can
 * take it mid-turn.
 */
interface QueuedTurn {
  text: string
  paths: string[]
}

/** One provider section of the model picker. */
interface ModelGroupView {
  id: string
  /** Provider display name from the server; empty for an ungrouped route. */
  name: string
  choices: AcpModelChoice[]
}

/**
 * App shell.
 *
 * Everything the user touches runs on the device: the ArkUI surface here, the
 * dsh runtime inside the same process, and a loopback TCP bridge between them.
 * Layout switches at 840vp — rail + chat on tablets/2in1, chat only on phones
 * (the rail then lives in a sheet). Chat-created files open in a full-screen
 * viewer cover; capabilities are toggled through a user patch file.
 */
@Entry
@Component
struct Index {
  /** Accent bound to AppStorage; every theme switch repaints without a restart. */
  @StorageLink('accent') accent: string = '#4D6BFE'

  @State phase: BootPhase = BootPhase.IDLE
  @State detail: string = ''
  @State messages: ChatMessage[] = []
  @State sessions: SessionSummary[] = []
  @State @Watch('onSessionChanged') currentId: string = ''
  @State running: boolean = false
  @State showSettings: boolean = false
  @State showContext: boolean = false
  @State contextRecords: ContextRecord[] = []
  @State contextEvents: ContextEvent[] = []
  @State contextSteps: StepStat[] = []
  /** Turn opened from the context panel; 0 = the receipt page is closed. */
  @State contextTurn: number = 0
  /** Flattened local tool traces, snapshotted when the receipt opens. */
  @State turnTraces: TraceMark[] = []
  @State showSessions: boolean = false
  @State showViewer: boolean = false
  @State viewerPath: string = ''
  @State viewerName: string = ''
  @State showFiles: boolean = false
  @State filesTick: number = 0
  @State diagnostics: string = ''
  /** "direct" or the system proxy git will tunnel through. */
  @State proxyLine: string = '检查中…'
  @State widthVp: number = 360
  @State title: string = '新会话'
  @State pluginRows: PluginRow[] = []
  @State projects: ProjectSummary[] = []
  @State currentProjectId: string = ProjectStore.DEFAULT_ID
  @State showModelPicker: boolean = false
  @State modelLabel: string = ''
  @State showModelSheet: boolean = false
  @State modelChoices: AcpModelChoice[] = []
  /** Reasoning-effort choices from the same configOptions; empty = none. */
  @State effortChoices: AcpModelChoice[] = []
  @State currentEffortValue: string = ''
  @State effortLabel: string = ''
  /** The `models:` line from the latest boot report, if one exists. */
  @State modelDiagnostic: string = ''
  @State showEffortSheet: boolean = false
  /** First-launch mode question: shown once, before the runtime boots. */
  @State firstRunVisible: boolean = false
  private firstRunResolve: (() => void) | null = null
  /**
   * The approval currently on screen, flattened from the queue.
   *
   * The queue is the source of truth; these strings exist because the dialog
   * needs observable state. `refreshApprovalView()` is the only writer.
   */
  @State approvalVisible: boolean = false
  @State approvalText: string = ''
  @State approvalDetail: string = ''
  @State approvalTarget: string = ''
  @State approvalReason: string = ''
  @State approvalQueueNote: string = ''
  /** Share prefill landing in the composer (absorbed once by ChatView). */
  @State shareText: string = ''
  @State attachPaths: string[] = []
  /** Token ledger across sessions; the settings sheet shows its summary. */
  private usage: UsageStore | null = null
  @State usageSummary: string = ''
  /** Transcript matches for the rail's search box. */
  @State contentHits: ContentHit[] = []
  /** Turns typed during a live run; drained one per settle. */
  @State queued: QueuedTurn[] = []
  /** The model's standing plan, projected from its latest `todo_write`. */
  @State todos: TodoItem[] = []
  /** Launcher shortcut id delivered through the want; consumed once. */
  @StorageLink('pendingShortcut') @Watch('onShortcutRequest') pendingShortcut: string = ''
  /** Standing objective, projected from the goal tools (read-only bar). */
  @State goalObjective: string = ''
  @State goalStatus: string = ''

  private host: NodeHost = NodeHost.get()
  private store: SessionStore = new SessionStore()
  private projectStore: ProjectStore = new ProjectStore()
  private context: common.UIAbilityContext | null = null
  /** Session whose turn was left running by a switch; flagged when it lands. */
  private pendingTurnSession: string = ''
  /** Session ids the runtime already owns in this process (prompted/resumed). */
  private openedSessions: Set<string> = new Set<string>()
  /** Tool trace entries of the live turn, keyed by toolCallId so updates land. */
  private toolRows: Map<string, ToolTrace> = new Map<string, ToolTrace>()
  /** Assistant row hosting the live turn's expandable tool trace. */
  private traceRow: ChatMessage | null = null
  /** In-flight session opens, deduped per id. */
  private openingSessions: Map<string, Promise<void>> = new Map<string, Promise<void>>()
  /**
   * Unanswered approvals, FIFO per session.
   *
   * One agent connection can carry several sessions; the old single slot let a
   * request from session B overwrite (and orphan) session A's, which then hung
   * until the watchdog. Sessions never evict each other here.
   */
  private approvals: ApprovalQueue = new ApprovalQueue()
  /**
   * Watchdog per pending request (id → timer handle).
   *
   * The runtime never times out its own `session/request_permission`, so the
   * client is the only party that can fail closed: an unanswered request is
   * auto-rejected after `APPROVAL_TIMEOUT_MS`, and the timer is cleared when
   * the request is answered, the connection drops, or the page goes away.
   * Request ids are JSON-RPC ids from one connection, assumed unique.
   */
  private approvalTimers: Map<number, number> = new Map<number, number>()
  /**
   * Last `tool_call` fact per call id.
   *
   * Correlation only: the ACP bridge sends the approval with a bare
   * `toolCallId` (no name, no arguments, no target tier), so the dialog reads
   * them from the update that announced the same call. Missing entry means the
   * dialog says "未知" rather than guessing.
   */
  private toolCallIndex: Map<string, ToolCallFacts> = new Map<string, ToolCallFacts>()
  /** Live assistant bubble being filled by streaming chunks. */
  private liveAssistant: ChatMessage | null = null
  /** Epoch ms when the current prompt went out; the memory chip's window starts here. */
  private turnStartedAt: number = 0
  /** Latest injection already attached, so one snapshot cannot chip two replies. */
  private lastMemoryAt: number = 0
  /** Current model config value (JSON array string on the wire). */
  private currentModelValue: string = ''
  /**
   * Choices grouped by provider for the picker.
   *
   * Derived on render rather than stored: the authoritative list is rebuilt
   * from every set_config_option response (`applyAcpConfig`), so a stored
   * grouping would go stale exactly when the shrink happens. Choices with no
   * group (a single ungrouped route) land in one unnamed section.
   */
  private modelGroups(): ModelGroupView[] {
    const out: ModelGroupView[] = []
    const index = new Map<string, number>()
    for (const choice of this.modelChoices) {
      const id = choice.group.length === 0 ? '' : choice.group
      const name = choice.groupName.length === 0 ? '' : choice.groupName
      const known = index.get(id)
      if (known === undefined) {
        index.set(id, out.length)
        out.push({ id: id.length === 0 ? 'ungrouped' : id, name: name, choices: [choice] })
      } else {
        out[known].choices.push(choice)
      }
    }
    return out
  }
  /** A reconnect chain is running; at most one may exist. */
  private reconnecting: boolean = false
  /** A turn was in flight when the bridge socket dropped. */
  private turnInFlight: boolean = false
  /**
   * Synchronous send latch. `running`/`turnInFlight` are set after awaits, so
   * two taps in the same tick both pass the check; this flag flips before any
   * await and closes that window.
   */
  private sendLatch: boolean = false
  /** 2026-12-04：冷启动时卡片点击的自动推理要等 host 就绪；先挂起，init 尾部再发。 */
  private hostReady: boolean = false
  private pendingCardAsk: string = ''
  // 2026-12-04 06:2x（陈景翀「每 N 分钟调一次模型来写建议」）：隐藏的「建议会话」。
  // 它和聊天会话完全隔离：更新只进 adviceBuffer，不进对话；跑完即关。
  private adviceSessionId: string = ''
  private adviceBuffer: string = ''
  private adviceBusy: boolean = false
  private adviceTimer: number = -1
  private adviceFirstTimer: number = -1
  /** A drop that arrived while the reconnect chain was already running. */
  private redispatchDisconnect: string = ''
  /** Pre-turn file snapshots, keyed by turn key (see Rollback.ets). */
  private snapshots: SnapshotStore = new SnapshotStore()
  /** Workspace file index for the composer's `@` picker, rebuilt on a TTL. */
  private workspaceFileIndex: string[] = []
  private workspaceFileIndexAt: number = 0
  private workspaceFileIndexRoot: string = ''
  /** Files each rollback-able turn touched, keyed by turn key. */
  private turnTouches: Map<string, FileTouch[]> = new Map<string, FileTouch[]>()
  /** The turn currently accepting touches; '' when no turn is running. */
  private activeTurnKey: string = ''
  /** Per-message turn key, so a long-press can name the turn it rolls back. */
  private messageTurn: Map<string, string> = new Map<string, string>()
  /**
   * Streaming chunks buffered between frames.
   *
   * The runtime emits thought/message chunks far faster than the screen
   * refreshes, and each one used to reassign `reasoning`/`text`, so ArkUI
   * re-laid-out the row dozens of times a second and the transcript visibly
   * lagged the model. Batching them into one apply per ~60ms keeps the UI at
   * frame rate while the text still arrives incrementally.
   */
  private updateQueue: AcpUpdatePayload[] = []
  private updateTimer: number = -1

  /**
   * The context panel is an in-tree overlay, not a modal: the page owns the
   * back gesture, and without this a back press would leave the app instead
   * of closing the panel.
   */
  onBackPress(): boolean {
    // Back unwinds one layer at a time: receipt → context panel → the app.
    if (this.contextTurn > 0) {
      this.contextTurn = 0
      return true
    }
    if (this.showContext) {
      this.showContext = false
      return true
    }
    return false
  }

  /**
   * Register the quick-ask listener after the page has a built tree: the
   * intent executor can push before this page exists (cold start), so the
   * inbox holds the sentence until here; delivering earlier would set
   * `shareText` before ChatView's @Prop @Watch is attached and the draft
   * would never receive it.
   */
  onPageShow(): void {
    if (this.hostReady) {
      this.scheduleAdvice()
    }
    QuickAskInbox.setListener((text: string, autoSend: boolean) => {
      if (!autoSend) {
        // 其它入口（insight intent / 快捷方式 / aa start）仍然只预填。
        this.shareText = text
        return
      }
      // 卡片点击 = 确认猜测 → 自动推理一轮（2026-12-04 05:34 陈景翀「没有自动推理生成重新刷新」）。
      // 冷启动时 host 还没就绪，先挂起，init 尾部再发。
      this.pendingCardAsk = text
      this.tryAutoSend()
    })
  }

  onPageHide(): void {
    QuickAskInbox.clearListener()
    // 后台不跑模型建议（省电/省 token），回前台重新排。
    this.clearAdviceTimers()
  }

  aboutToAppear(): void {
    ShareInbox.setListener((text: string, imagePath: string, imageName: string) => {
      this.landShare(text, imagePath, imageName)
    })
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.usage = new UsageStore(context)
    this.usageSummary = this.usage.summary()
    void this.init()
  }

  aboutToDisappear(): void {
    ShareInbox.clearListener()
    QuickAskInbox.clearListener()
    this.clearAdviceTimers()
    // A page that is going away must not leave a timer that resends a
    // decision into a torn-down UI. The pending requests die with the page,
    // just like they died with the socket before.
    this.clearApprovalTimers()
    this.approvals.clear()
  }

  /** Session switched: the dialog must show that session's own queue. */
  private onSessionChanged(): void {
    this.refreshApprovalView()
  }

  /** A share landed: text prefills the draft, an image rides along as attachment. */
  private landShare(text: string, imagePath: string, imageName: string): void {
    if (text.length > 0) {
      this.shareText = text
    }
    if (imagePath.length > 0) {
      void this.attachSharedImage(imagePath, imageName)
    }
  }

  /**
   * Stage a shared image through the same JPEG transcode the picker uses.
   * Shared files arrive in whatever format the sender produced (PNG, HEIC,
   * oversized camera JPEG); only a clean JFIF inside the attachment budget
   * survives admission, and everything else would fail at request time.
   */
  private async attachSharedImage(path: string, name: string): Promise<void> {
    const staged = await this.transcodeToJpeg(path)
    if (staged === null) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        `无法处理分享的图片${name.length > 0 ? `「${name}」` : ''}，请改用相册选择。`, '错误'))
      return
    }
    this.attachPaths = [staged]
  }

  private async init(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext
    this.context = context
    Notify.attach(context)
    await AppConfig.load(context)
    // The adopted local model has to be in place before load(), because load()
    // rewrites user.patch.yml and the runtime reads that file at boot.
    PluginConfig.localModel = await LocalModelStore.load(context)
    await PluginConfig.load(context)
    await LocalGateCache.load(context)
    this.pluginRows = PluginCatalog.rows(PluginConfig.disabled, PluginConfig.pythonEnabled)
    await this.projectStore.init(context)
    this.projects = await this.projectStore.list()
    this.snapshots.init(context.filesDir)
    // Re-activate persisted directory grants so bound project workspaces are
    // reachable at their real paths; failure is non-fatal (the affected
    // project surfaces a clear error when its session opens).
    try {
      await DirGrant.activate(await this.projectStore.boundUris())
    } catch (error) {
      // Grants may be missing after a reinstall; binding again fixes it.
    }
    this.currentProjectId = await this.projectStore.loadLastSelected()
    await this.store.init(context)
    this.sessions = await this.store.list(this.currentProjectId)
    await this.restoreLatest()
    // First paint of the desktop card: latest answer + idle.
    this.publishWidget('idle', this.cardSummary())

    this.host.client.onEvent = (payload: SessionEventPayload) => {
      this.handleEvent(payload)
    }
    this.host.client.onStatus = (payload: SessionStatusPayload) => {
      if (payload.sessionId === this.currentId && payload.status !== undefined) {
        this.running = payload.status === 'running'
        this.publishWidget(this.running ? 'running' : 'idle', this.running ? undefined : this.cardSummary())
      }
    }
    this.host.acp.onUpdate = (payload: AcpUpdatePayload) => {
      this.queueAcpUpdate(payload)
    }
    this.host.acp.onPermission = (request: AcpPermissionRequest) => {
      this.handleAcpPermission(request)
    }
    this.host.acp.onDisconnect = (reason: string) => {
      this.handleAcpDisconnect(reason)
    }
    await this.maybeAskFirstRun()
    await this.boot()
    // ACP session ids come from the server: a fresh app start with no
    // persisted conversation opens one immediately so the first prompt and
    // the model picker have a live session to target.
    await this.ensureAcpCurrentSession()
    this.onShortcutRequest()
    this.hostReady = true
    this.tryAutoSend()
    this.scheduleAdvice()
  }

  /**
   * 前台定时生成模型建议：打开后 12s 先来一条，之后每 N 分钟一条。
   *
   * 2026-12-04 06:30 修：`onPageShow` 每次回前台都会重排定时器，于是「12s 首条」
   * 会被反复触发（实测 06:28 / 06:29 一分钟内生成两条、两次模型调用）。
   * 现在：**最近一条模型建议还没过半个周期**就不排首条——只保留周期定时。
   */
  private scheduleAdvice(): void {
    this.clearAdviceTimers()
    if (this.context === null) {
      return
    }
    const snapshot = WidgetState.read(this.context)
    const now = Date.now()
    const fresh = snapshot.suggestKind === 'model' && snapshot.suggestAt > 0
      && now - snapshot.suggestAt >= 0 && now - snapshot.suggestAt < MODEL_ADVICE_INTERVAL_MS / 2
    if (!fresh) {
      this.adviceFirstTimer = setTimeout(() => {
        this.adviceFirstTimer = -1
        void this.runAdviceModel('first')
      }, 12000)
    }
    this.adviceTimer = setInterval(() => {
      void this.runAdviceModel('interval')
    }, MODEL_ADVICE_INTERVAL_MS)
  }

  private clearAdviceTimers(): void {
    if (this.adviceFirstTimer >= 0) {
      clearTimeout(this.adviceFirstTimer)
      this.adviceFirstTimer = -1
    }
    if (this.adviceTimer >= 0) {
      clearInterval(this.adviceTimer)
      this.adviceTimer = -1
    }
  }

  /**
   * 跑一次「写建议」的模型调用（隐藏会话，不污染聊天）。
   *
   * 约束：
   *   - 一次只跑一个（adviceBusy）；60 秒不返回就取消并关会话，不拖住下一个周期；
   *   - 只把 `agent_message_chunk` 收进 adviceBuffer，其它更新直接丢弃；
   *   - 结果清洗后写 `WidgetState.publishModelSuggest`，由它去重/推送。
   */
  private async runAdviceModel(why: string): Promise<void> {
    if (!this.hostReady || this.adviceBusy || this.context === null || !this.host.isAcp()) {
      return
    }
    this.adviceBusy = true
    this.adviceBuffer = ''
    try {
      const status = this.running ? 'running' : (this.approvals.count() > 0 ? 'approval' : 'idle')
      const input = WidgetState.adviceInput(this.context, status, WidgetState.readMemoryCount(this.context))
      const prompt = buildAdvicePrompt(input)
      const cwd = this.workspaceOf(this.currentProjectId)
      const created = await this.host.acp.sessionNew(cwd)
      const sid = created.sessionId === undefined ? '' : created.sessionId
      if (sid.length === 0) {
        return
      }
      this.adviceSessionId = sid
      await this.promptWithTimeout(sid, prompt)
      const text = cleanModelAdvice(this.adviceBuffer)
      // 每次**尝试**都记一行（即使内容和上次一样、不触发写入），否则「周期到底跑没跑」看不出来。
      recordChain(this.context, 'route', `advice-model-run:${why}:len=${text.length}`)
      if (text.length > 0) {
        WidgetState.publishModelSuggest(this.context, text)
        recordChain(this.context, 'route', `advice-model:${why}:${text.slice(0, 40)}`)
      }
    } catch (error) {
      recordChain(this.context, 'route', `advice-model-failed:${why}`)
    } finally {
      const sid = this.adviceSessionId
      this.adviceSessionId = ''
      this.adviceBuffer = ''
      this.adviceBusy = false
      if (sid.length > 0) {
        void this.host.acp.sessionClose(sid).catch((error: Error) => {
          hilog.warn(0x0000, 'testTag', 'advice session close failed: %{public}s', error.message)
        })
      }
    }
  }

  /** 60 秒硬超时：建议不许拖住后面的周期。 */
  private async promptWithTimeout(sid: string, prompt: string): Promise<void> {
    const timeout = new Promise<void>((resolve) => {
      setTimeout(() => resolve(), 60000)
    })
    const run = (async (): Promise<void> => {
      await this.host.acp.sessionPrompt(sid, prompt)
    })()
    await Promise.race([run, timeout])
  }

  /**
   * 2026-12-04：卡片点击后的「自动推理」发送点。
   * 只有在 host 就绪、没有在跑、且确实有挂起的猜测句时才发；发完即清，不重复。
   */
  private tryAutoSend(): void {
    if (!this.hostReady || this.pendingCardAsk.length === 0 || this.running) {
      return
    }
    const text = this.pendingCardAsk
    this.pendingCardAsk = ''
    this.shareText = ''
    setTimeout(() => {
      void this.send(text, [])
    }, 150)
  }

  /**
   * Ask once which mode to run in, before the runtime is dispatched.
   *
   * The SDK profile is the shipped default but it is the degraded one: no ohos
   * profile means `glob`/`grep` fall back to spawning ripgrep, which can never
   * run here, plus no streaming and no approval channel. Rather than flip the
   * default (which would orphan conversations: ACP session ids come from the
   * server and do not resolve against SDK ones), the first launch asks, and
   * the answer decides *this* boot — no restart needed.
   */
  private maybeAskFirstRun(): Promise<void> {
    if (AppConfig.profilePrompted) {
      return Promise.resolve()
    }
    this.firstRunVisible = true
    return new Promise<void>((resolve) => {
      this.firstRunResolve = resolve
    })
  }

  /** Persist the first-launch answer and let init() continue to boot(). */
  private chooseFirstRun(profile: string): void {
    const context = this.context
    this.firstRunVisible = false
    const resolve = this.firstRunResolve
    this.firstRunResolve = null
    if (context !== null) {
      void AppConfig.saveInitialProfile(context, profile)
    }
    if (resolve !== null) {
      resolve()
    }
  }

  /**
   * A launcher shortcut asked for a fresh conversation.
   *
   * AppStorage carries the request so it works both on a cold start (the want
   * lands before the page exists) and on `onNewWant` while the app is already
   * open; the id is cleared first so a rebuild cannot act on it twice.
   */
  private onShortcutRequest(): void {
    const id = this.pendingShortcut
    if (id.length === 0) {
      return
    }
    this.pendingShortcut = ''
    if (id === 'new_chat' && this.phase === BootPhase.READY) {
      void this.newSession()
    }
  }

  /** Cold start / project switch: open the most recent conversation of the current project. */
  private async restoreLatest(): Promise<void> {
    this.running = false
    if (this.sessions.length === 0) {
      this.currentId = newSessionId()
      this.messages = []
      this.title = '新会话'
      this.todos = []
      this.goalObjective = ''
      this.goalStatus = ''
      return
    }
    const latest = this.sessions[0]
    this.currentId = latest.id
    this.messages = await this.store.load(latest.id)
    this.title = latest.title
    this.refreshTodos()
    this.refreshGoal()
  }

  private async boot(): Promise<void> {
    if (this.context === null) {
      return
    }
    await this.host.boot(this.context, (phase: BootPhase, detail: string) => {
      this.phase = phase
      this.detail = detail
    })
  }

  private append(message: ChatMessage): void {
    const next = this.messages.slice()
    next.push(message)
    this.messages = next
  }

  private handleEvent(payload: SessionEventPayload): void {
    if (payload.sessionId !== this.currentId) {
      return
    }
    const event: EventLike | undefined = payload.event
    if (event === undefined) {
      return
    }
    const type = event.type === undefined ? '' : event.type

    if (type === 'assistant/message') {
      const blocks: RenderedBlock[] = renderBlocks(event)
      let text = ''
      let reasoning = ''
      const notes: string[] = []
      for (const block of blocks) {
        if (block.kind === 'text') {
          text += block.text
        } else if (block.kind === 'reasoning') {
          // Thinking is content, not a badge: keep it for the collapsible block.
          reasoning += block.text
        } else {
          notes.push(block.text)
        }
      }
      if (text.trim().length === 0 && reasoning.trim().length === 0) {
        return
      }
      const message = new ChatMessage(newSessionId(), Role.ASSISTANT, text, notes.join(' · '))
      message.reasoning = reasoning
      this.attachMemory(message)
      this.append(message)
      void this.persist()
      return
    }

    if (type === 'tool/call') {
      const name = event.data?.name === undefined ? '工具' : event.data?.name
      const args = event.data?.arguments === undefined ? '' : event.data?.arguments
      if (isTodoTool(name)) {
        const plan = todosFromJson(args)
        if (plan !== null) {
          this.todos = plan
        }
      }
      this.applyGoal(name, args)
      if (this.traceRow === null) {
        // The trace rides the assistant row this turn's thinking lives on;
        // a call before any message gets a fresh host row.
        let host: ChatMessage | null = null
        for (let index = this.messages.length - 1; index >= 0; index--) {
          if (this.messages[index].role === Role.ASSISTANT) {
            host = this.messages[index]
            break
          }
        }
        if (host === null) {
          host = new ChatMessage(newSessionId(), Role.ASSISTANT, '', '')
          this.append(host)
        }
        this.traceRow = host
      }
      const entry = new ToolTrace(name)
      entry.input = clipText(args, isTodoTool(name) ? MAX_TOOL_OUTPUT_CHARS : MAX_TOOL_INPUT_CHARS)
      entry.reasonOffset = this.traceRow.reasoning.length
      this.traceRow.trace = this.traceRow.trace.concat([entry])
      return
    }

    if (type === 'tool/result') {
      const kind = event.data?.reason?.kind
      const reason = kind === undefined ? '完成' : kind
      this.settleLatestTrace(reason)
      return
    }

    if (type === 'session/title') {
      // The runtime derives a fallback title from the first prompt; prefer it.
      const title = event.data?.title
      if (title !== undefined && title.length > 0) {
        this.title = title
      }
      return
    }

    if (type === 'turn/end') {
      this.running = false
      const reason = event.data?.reason
      if (reason !== undefined && reason.error !== undefined) {
        const err = reason.error
        const note = err.code !== undefined && err.code.length > 0 ? err.code : '错误'
        const text = err.message !== undefined && err.message.length > 0 ? err.message : '回合失败'
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM, text, note))
      }
      void this.persist()
      if (reason !== undefined && reason.error !== undefined) {
        void Notify.turnFailed(this.latestAnswerLine().length > 0
          ? this.latestAnswerLine() : '回合失败')
      } else {
        void Notify.turnFinished(this.latestAnswerLine())
      }
      // SDK profile: the prompt returned a receipt long ago, so the settle is
      // this event. A queued message waits exactly for it.
      this.flushQueue()
      return
    }
  }

  /** Settle the newest still-running trace entry (SDK profile carries no call id). */
  private settleLatestTrace(reason: string): void {
    if (this.traceRow === null) {
      return
    }
    const entries = this.traceRow.trace
    for (let index = entries.length - 1; index >= 0; index--) {
      const entry = entries[index]
      if (entry.status === 'completed' || entry.status === 'failed') {
        continue
      }
      entry.status = reason === 'error' ? 'failed' : 'completed'
      entry.doneAt = Date.now()
      entry.output = entry.output.length > 0 ? entry.output : reason
      return
    }
  }

  private async persist(): Promise<void> {
    if (this.messages.length === 0) {
      return
    }
    // Fire-and-forget callers mean a rejected save is otherwise invisible —
    // and a silent persistence failure looks exactly like "the reply vanished
    // after a restart". Log it so the failure is diagnosable from the device.
    try {
      await this.store.save(this.currentId, this.currentProjectId, this.title, this.messages)
      this.sessions = await this.store.list(this.currentProjectId)
    } catch (error) {
      hilog.error(0x0000, 'Persist', 'save failed for %{public}s: %{public}s',
        this.currentId, `${(error as Error).message}`)
    }
  }

  // ---------------------------------------------------------------- rollback

  /** Open a new rollback-able turn and bind its key to the user message. */
  private beginTurn(userMessageId: string): void {
    const key = `${this.currentId}.${Date.now()}`
    this.activeTurnKey = key
    this.turnTouches.set(key, [])
    this.messageTurn.set(userMessageId, key)
  }

  /**
   * Record the pre-turn state of every path a write call names. Called on
   * `tool_call`, before the tool body runs, which is the only moment the old
   * bytes are still on disk.
   */
  private captureTouches(name: string, raw: Record<string, Object> | undefined): void {
    if (this.activeTurnKey.length === 0 || !this.snapshots.ready()) {
      return
    }
    // Same cwd the session itself was opened with, so a relative tool path
    // resolves to the file the tool actually wrote.
    const cwd = this.workspaceOf(this.currentProjectId)
    for (const path of writePathsOf(name, raw, cwd)) {
      const list = this.turnTouches.get(this.activeTurnKey)
      if (list === undefined) {
        continue
      }
      // One snapshot per path per turn: a later write to the same file must
      // not overwrite the original bytes with the turn's own intermediate.
      let seen = false
      for (const touch of list) {
        if (touch.path === path) {
          seen = true
          break
        }
      }
      if (seen) {
        continue
      }
      const touch = this.snapshots.capture(this.activeTurnKey, path)
      if (touch !== null) {
        list.push(touch)
      }
    }
  }

  /** Close the running turn; snapshots stay so it can still be rolled back. */
  private endTurn(): void {
    this.activeTurnKey = ''
  }

  /**
   * Roll one turn back: truncate the transcript at the message that opened it,
   * restore every file the turn touched, then rebuild the server session from
   * the shortened history. ACP has no truncate verb, so "rewinding" the model
   * means closing the old session and opening a fresh one.
   */
  private async rollbackTurn(messageId: string): Promise<void> {
    const turnKey = this.messageTurn.get(messageId)
    const index = this.messageIndex(messageId)
    if (index < 0) {
      return
    }
    const touches = turnKey === undefined ? [] : this.turnTouches.get(turnKey)
    const report = new RollbackReport()
    if (touches !== undefined) {
      for (const touch of touches) {
        this.snapshots.revert(touch, report)
      }
    }
    // Drop the message that opened the turn and everything after it: the turn
    // and its answer are exactly the suffix the user asked to take back.
    this.messages = this.messages.slice(0, index)
    this.attachPaths = []
    this.traceRow = null
    this.toolRows.clear()
    this.liveAssistant = null
    this.endTurn()
    if (turnKey !== undefined) {
      this.snapshots.discard(turnKey)
      this.turnTouches.delete(turnKey)
      this.messageTurn.delete(messageId)
    }
    await this.persist()
    await this.rebuildServerSession()
    this.toastRollback(report, index)
  }

  private messageIndex(messageId: string): number {
    for (let i = 0; i < this.messages.length; i++) {
      if (this.messages[i].id === messageId) {
        return i
      }
    }
    return -1
  }

  private toastRollback(report: RollbackReport, remaining: number): void {
    const parts: string[] = []
    if (report.restored > 0) {
      parts.push(`还原 ${report.restored} 个文件`)
    }
    if (report.deleted > 0) {
      parts.push(`删除 ${report.deleted} 个新增文件`)
    }
    if (report.failed > 0) {
      parts.push(`${report.failed} 个未能回退`)
    }
    const filePart = parts.length > 0 ? `，${parts.join('、')}` : ''
    const message = remaining === 0
      ? `已回撤到会话开头${filePart}`
      : `已回撤到该消息之前${filePart}`
    this.getUIContext().getPromptAction().showToast({ message: message, duration: 2500 })
  }

  /**
   * Fork: copy the transcript up to (not including) the chosen message into a
   * new session and switch to it. The original session is left untouched, so
   * the user can explore an alternative without losing the first branch.
   */
  private async forkFrom(messageId: string): Promise<void> {
    const index = this.messageIndex(messageId)
    if (index <= 0) {
      return
    }
    const kept = this.messages.slice(0, index)
    const forkId = newSessionId()
    const forkTitle = `${this.title.length > 0 ? this.title : '会话'} · 分支`
    await this.store.save(forkId, this.currentProjectId, forkTitle, kept)
    this.currentId = forkId
    this.title = forkTitle
    this.messages = kept
    this.openedSessions.delete(forkId)
    this.traceRow = null
    this.toolRows.clear()
    this.liveAssistant = null
    this.sessions = await this.store.list(this.currentProjectId)
    await this.ensureAcpSession()
    this.getUIContext().getPromptAction().showToast({
      message: `已从该消息分支出新会话（保留 ${kept.length} 条）`,
      duration: 2500
    })
  }

  /**
   * Re-answer a question in a fresh conversation, leaving the original intact.
   *
   * dsh-go puts ↻ on the last reply and regenerates in a new conversation, so
   * the old answer stays available for comparison. The new conversation keeps
   * the transcript up to (not including) the question and re-sends it; on ACP
   * the server-side context starts over, which the toast says out loud rather
   * than letting the model silently lose the earlier turns.
   */
  private async regenerate(messageId: string): Promise<void> {
    if (this.running) {
      this.getUIContext().getPromptAction().showToast({
        message: '本轮仍在进行，结束后再重新回答',
        duration: 2400
      })
      return
    }
    const index = this.messageIndex(messageId)
    if (index < 0) {
      return
    }
    let userIndex = -1
    for (let i = index; i >= 0; i--) {
      if (this.messages[i].role === Role.USER) {
        userIndex = i
        break
      }
    }
    if (userIndex < 0) {
      return
    }
    const question = this.messages[userIndex]
    const text = question.text
    const images = question.images.slice()
    if (text.trim().length === 0 && images.length === 0) {
      return
    }
    await this.persist()
    const kept = this.messages.slice(0, userIndex)
    const freshTitle = `${this.title.length > 0 ? this.title : '会话'} · 重答`
    // ACP: mint the server session before saving the local copy, so the id in
    // the index is one the runtime already owns. Resuming a made-up id would
    // fail and leave a "服务端上下文不可用" note in a brand-new conversation.
    let freshId = newSessionId()
    if (this.host.isAcp() && this.phase === BootPhase.READY) {
      const created = await this.createAcpSession()
      if (created.length > 0) {
        freshId = created
      }
    }
    await this.store.save(freshId, this.currentProjectId, freshTitle, kept)
    this.currentId = freshId
    this.title = freshTitle
    this.messages = kept
    this.openedSessions.delete(freshId)
    this.traceRow = null
    this.toolRows.clear()
    this.liveAssistant = null
    this.queued = []
    this.refreshTodos()
    this.refreshGoal()
    this.sessions = await this.store.list(this.currentProjectId)
    this.getUIContext().getPromptAction().showToast({
      message: '已在新会话重新提问；原会话保留，服务端上下文从本轮重新开始',
      duration: 3000
    })
    await this.send(text, images)
  }

  /**
   * Replace the server-side session with one built from the shortened
   * transcript. `session/close` retires the old id; the next prompt lazily
   * opens a fresh session whose history is exactly what is on screen.
   */
  private async rebuildServerSession(): Promise<void> {
    const oldId = this.currentId
    this.openedSessions.delete(oldId)
    try {
      if (this.host.isAcp() && this.host.acp.getState() === LinkState.READY) {
        await this.host.acp.sessionClose(oldId)
      }
    } catch (error) {
      // A session that was never opened server-side has nothing to close.
    }
    this.currentId = newSessionId()
    this.openedSessions.delete(this.currentId)
    this.toolRows.clear()
    this.traceRow = null
    this.liveAssistant = null
  }

  /**
   * Make the runtime own this session before its first prompt in this
   * process. Any persisted log — even one holding only a working-directory
   * switch — resumes, replaying the saved cwd with it; ids without a log
   * start fresh, and non-default projects first point the session at the
   * project workspace so its files land there. In-flight opens dedupe on
   * one promise per id.
   */
  private ensureSessionOpen(id: string, projectId: string): Promise<void> {
    if (this.openedSessions.has(id)) {
      return Promise.resolve()
    }
    const pending = this.openingSessions.get(id)
    if (pending !== undefined) {
      return pending
    }
    const task = this.openSessionOnRuntime(id, projectId)
    this.openingSessions.set(id, task)
    return task
  }

  private async openSessionOnRuntime(id: string, projectId: string): Promise<void> {
    try {
      try {
        await this.host.client.resume(id)
        this.openedSessions.add(id)
        return
      } catch (error) {
        const message = (error as Error).message
        if (!message.includes('not found')) {
          this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
            `会话上下文未能从服务端恢复，将按新上下文继续：${message}`, '会话恢复'))
        }
      }
      if (projectId !== ProjectStore.DEFAULT_ID && this.context !== null) {
        if (this.boundOf(projectId) === null) {
          ProjectStore.ensureWorkspace(this.context, projectId)
        }
        const dir = this.workspaceOf(projectId)
        try {
          await this.host.client.setWorkingDirectory(id, dir)
          this.openedSessions.add(id)
        } catch (error) {
          this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
            `项目工作区设置失败，本次将在默认工作区运行：${(error as Error).message}`, '项目'))
        }
      }
    } finally {
      this.openingSessions.delete(id)
    }
  }

  /**
   * Attach the injection receipt to the reply that triggered it.
   *
   * The plugin writes `injections.jsonl` from `agent/pre-step`; ACP only tells
   * us the assistant message, so the turn window is the join key. A snapshot
   * can fire at most once per window, and `lastMemoryAt` stops a retry or a
   * duplicated settlement from painting the same chip twice.
   */
  private attachMemory(message: ChatMessage): void {
    if (this.context === null) {
      return
    }
    const to = message.at + 2000
    const from = this.turnStartedAt > 0 ? this.turnStartedAt : message.at - 120000
    const record: MemoryInjection | null =
      MemoryLedger.latestBetween(MemoryLedger.read(this.context), this.currentId, from, to)
    if (record === null || record.at <= this.lastMemoryAt) {
      return
    }
    this.lastMemoryAt = record.at
    message.memoryCount = record.count
    message.memoryRemoved = record.removed
    message.memoryFacts = record.facts
  }

  /**
   * Push one desktop-card snapshot. Best-effort: the card is a convenience and
   * must never fail a turn. Status: approval > running > idle.
   */
  /**
   * 2026-12-04 03:0x：**prompt 失败落盘**（`dsh-home/diag/prompt-errors.jsonl`）。
   *
   * 为什么：`session/prompt` 失败原来只变成一条聊天消息（UI 可见、日志不可见），
   * 导致「发消息失败」这件事**不能被机器验收**——只能人看截图。
   * 现在每次失败都 append 一行 JSON，`e2e-acceptance` 可以 pull 下来当证据。
   *
   * 边界：只写「谁 + 什么时候 + 什么错误」，**不写消息正文**（正文可能含用户隐私）。
   */
  private recordPromptError(where: string, message: string): void {
    if (this.context === null) {
      return
    }
    try {
      const dir = `${this.context.filesDir}/dsh-home/diag`
      try {
        fs.mkdirSync(dir, true)
      } catch {
        // 已存在
      }
      const path = `${dir}/prompt-errors.jsonl`
      const row = JSON.stringify({
        at: new Date().toISOString(),
        where,
        // 只留前 400 字符，够定位；不写 prompt 正文
        message: message.slice(0, 400),
      })
      const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND)
      try {
        fs.writeSync(f.fd, row + '\n')
      } finally {
        fs.closeSync(f)
      }
      hilog.error(0x0000, 'testTag', 'prompt 失败（%{public}s）：%{public}s', where, message.slice(0, 200))
    } catch (err) {
      hilog.warn(0x0000, 'testTag', 'prompt 失败落盘也失败了：%{public}s', JSON.stringify(err))
    }
  }

  private publishWidget(status: 'idle' | 'running' | 'approval', summary?: string): void {
    if (this.context === null) {
      return
    }
    WidgetState.publish(this.context, status, summary)
  }

  /** Newest assistant answer, full text (the card sanitizes/truncates it). */
  private latestAssistantText(): string {
    for (let index = this.messages.length - 1; index >= 0; index--) {
      const message = this.messages[index]
      if (message.role === Role.ASSISTANT && message.text.trim().length > 0) {
        return message.text
      }
    }
    return ''
  }

  /**
   * The one line the desktop card and notifications show.
   *
   * The card used to take the whole answer and let WidgetState clip 40 chars,
   * which landed on the model's preamble ("先说清楚一件事…") and read like the
   * app was broken. Pick an informative line instead: strip markdown, skip
   * short lines, separators, headings and openers, prefer a line that carries
   * a conclusion word, and fall back to the first usable line.
   */
  private cardSummary(): string {
    return this.latestAnswerLine()
  }

  /** Best line of the newest answer, used by the card and notification body. */
  private latestAnswerLine(): string {
    for (let index = this.messages.length - 1; index >= 0; index--) {
      const message = this.messages[index]
      if (message.role !== Role.ASSISTANT || message.text.trim().length === 0) {
        continue
      }
      // 2026-12-03 20:2x 修：**排除本地规则回复**（问候/时间/算术等）。
      // 本地规则回复的 note 是「本机规则」——它不是「最新答案」，只是门卫的回话。
      // 不排除的话，应用重启后 latestAnswerLine() 会命中历史问候，
      // 把卡片上的场景摘要覆盖成「你好，我在。要处理什么？」（实测日志可证）。
      if (message.note === '本机规则') {
        continue
      }
      return Index.summaryLine(message.text)
    }
    return ''
  }

  private static summaryLine(text: string): string {
    const lines = text.split('\n')
    let fallback = ''
    let preferred = ''
    for (let index = 0; index < lines.length; index++) {
      const raw = lines[index].trim()
      if (raw.length === 0) {
        continue
      }
      const line = Index.cleanSummaryLine(raw)
      if (line.length < 8) {
        continue
      }
      if (raw.startsWith('#') && line.length < 16) {
        continue
      }
      if (Index.isSummaryOpener(line)) {
        continue
      }
      if (preferred.length === 0 && Index.hasSummaryConclusion(line)) {
        preferred = line
      }
      if (fallback.length === 0) {
        fallback = line
      }
      if (preferred.length > 0) {
        break
      }
    }
    return preferred.length > 0 ? preferred : fallback
  }

  private static cleanSummaryLine(raw: string): string {
    let line = raw
    line = line.replace(/^#{1,6}\s*/, '')
    line = line.replace(/^[>\-*+]\s+/, '')
    line = line.replace(/^\d+[.、)]\s*/, '')
    line = line.replace(/`([^`]*)`/g, '$1')
    line = line.replace(/\*\*|__|~~/g, '')
    line = line.replace(/\|/g, ' ')
    line = line.replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
    line = line.replace(/\s+/g, ' ').trim()
    return line
  }

  private static isSummaryOpener(line: string): boolean {
    return /^(先说清楚|首先|让我|好的|我来|下面|以下是)/.test(line)
  }

  private static hasSummaryConclusion(line: string): boolean {
    return line.indexOf('结论') >= 0 || line.indexOf('已完成') >= 0 || line.indexOf('已修') >= 0 ||
      line.indexOf('PASS') >= 0 || line.indexOf('结果') >= 0
  }

  private async send(text: string, attachPaths: string[]): Promise<void> {
    // One turn at a time. ACP rejects a second prompt with "a prompt is already
    // in flight for this session", so a message typed mid-run is queued rather
    // than rejected: it goes out when the run settles (flushQueue). The latch
    // below is the belt to that braces, because `running` is set asynchronously
    // after the await in the dispatch path.
    if (this.sendLatch || this.turnInFlight || this.running) {
      this.enqueue(text, attachPaths)
      return
    }
    this.sendLatch = true
    try {
      await this.dispatchSend(text, attachPaths)
    } finally {
      // Released in finally, not on each return path: a missed release would
      // wedge the composer for the rest of the process (node::Start runs once,
      // so there is no restart to fall back on).
      this.sendLatch = false
      this.flushQueue()
    }
  }

  /** Park one message behind the live turn. */
  private enqueue(text: string, attachPaths: string[]): void {
    if (text.trim().length === 0 && attachPaths.length === 0) {
      return
    }
    const item: QueuedTurn = { text: text, paths: attachPaths.slice() }
    this.queued = this.queued.concat([item])
    this.getUIContext().getPromptAction().showToast({
      message: '本轮进行中，已排队；结束后自动发送',
      duration: 2000
    })
  }

  /** Drop one queued message by index (the strip's × button). */
  private dequeueAt(index: number): void {
    if (index < 0 || index >= this.queued.length) {
      return
    }
    const next = this.queued.slice()
    next.splice(index, 1)
    this.queued = next
  }

  /**
   * "立即发送": cut the running turn short, then let the settle path drain the
   * queue. Cancelling is the only way to get a new prompt admitted mid-turn —
   * ACP has no steering channel — so the button is honest about what it does.
   */
  private sendQueuedNow(): void {
    if (this.queued.length === 0) {
      return
    }
    if (this.running && this.host.isAcp()) {
      this.stopAcp()
      return
    }
    this.flushQueue()
  }

  /**
   * Send the head of the queue once the transcript is idle again.
   *
   * Deferred by a macrotask on purpose: this runs from the `finally` of a send,
   * where the latch is still held; re-entering `send` synchronously would bounce
   * the same message back into the queue. One tick later the latch is clear and
   * the guard admits it.
   */
  private flushQueue(): void {
    if (this.queued.length === 0 || this.running || this.turnInFlight || this.sendLatch) {
      return
    }
    if (this.phase !== BootPhase.READY) {
      return
    }
    const head = this.queued[0]
    this.queued = this.queued.slice(1)
    setTimeout(() => {
      void this.send(head.text, head.paths)
    }, 0)
  }

  /**
   * Rebuild the plan bar from the transcript.
   *
   * The list lives in the `todo_write` arguments, which are persisted with the
   * trace — so a reopened conversation shows the plan it ended on without a
   * round trip, and a session with no todo call clears the bar instead of
   * inheriting the previous conversation's plan.
   */
  private refreshTodos(): void {
    for (let index = this.messages.length - 1; index >= 0; index--) {
      const trace = this.messages[index].trace
      for (let entry = trace.length - 1; entry >= 0; entry--) {
        if (!isTodoTool(trace[entry].name)) {
          continue
        }
        const parsed = todosFromJson(trace[entry].input)
        if (parsed !== null) {
          this.todos = parsed
          return
        }
      }
    }
    this.todos = []
  }

  /** Current goal as the projection helper expects it. */
  private goalState(): GoalState | null {
    if (this.goalObjective.length === 0) {
      return null
    }
    const state: GoalState = { objective: this.goalObjective, status: this.goalStatus }
    return state
  }

  private setGoal(state: GoalState): void {
    this.goalObjective = state.objective
    this.goalStatus = state.status
  }

  /** SDK profile carries the arguments as a JSON string, not an object. */
  private applyGoal(name: string, args: string): void {
    if (!isGoalTool(name)) {
      return
    }
    const goal = goalFromJson(this.goalState(), name, args)
    if (goal !== null) {
      this.setGoal(goal)
    }
  }

  /**
   * Rebuild the goal bar from the transcript, newest tool call first.
   *
   * Same trick as the todo bar: the arguments live in the persisted trace, so a
   * reopened conversation shows the objective it ended on and a conversation
   * with no goal call clears the bar instead of inheriting the last one.
   */
  private refreshGoal(): void {
    this.goalObjective = ''
    this.goalStatus = ''
    for (let index = this.messages.length - 1; index >= 0; index--) {
      const trace = this.messages[index].trace
      for (let entry = trace.length - 1; entry >= 0; entry--) {
        if (!isGoalTool(trace[entry].name)) {
          continue
        }
        const goal = goalFromJson(this.goalState(), trace[entry].name, trace[entry].input)
        if (goal !== null) {
          this.setGoal(goal)
          // The newest goal-writing call wins; earlier ones are history.
          return
        }
      }
    }
  }

  /**
   * Write the open conversation into the project workspace as Markdown.
   *
   * ACP has no `session/export`, so the transcript the app already holds is the
   * only thing it can honestly export. Putting the file in the workspace makes
   * it reachable from the files panel and from the agent in later turns.
   */
  private async exportConversation(): Promise<void> {
    if (this.messages.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '当前会话还没有内容', duration: 2000 })
      return
    }
    const root = this.workspaceOf(this.currentProjectId)
    const dir = `${root}/exports`
    const name = exportFileName(this.title, new Date())
    const path = `${dir}/${name}`
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir)
      }
      const text = transcriptMarkdown(this.messages, this.title, new Date())
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
      try {
        fs.writeSync(file.fd, text)
      } finally {
        fs.closeSync(file)
      }
      this.getUIContext().getPromptAction().showToast({
        message: `已导出到 exports/${name}`,
        duration: 2600
      })
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({
        message: `导出失败：${(error as Error).message}`,
        duration: 2600
      })
    }
  }

  /**
   * Files in the open project's workspace, filtered for the `@` picker.
   *
   * The index is cached for a few seconds: typing `@` should not walk the tree
   * on every keystroke, but a file the agent just wrote should show up without
   * a restart, so the cache is short rather than permanent.
   */
  private searchWorkspaceFiles(query: string): string[] {
    const root = this.workspaceOf(this.currentProjectId)
    const now = Date.now()
    if (root !== this.workspaceFileIndexRoot || now - this.workspaceFileIndexAt > 4000) {
      this.workspaceFileIndex = listWorkspaceFiles(root)
      this.workspaceFileIndexRoot = root
      this.workspaceFileIndexAt = now
    }
    return matchWorkspaceFiles(this.workspaceFileIndex, query, 8)
  }

  /** Queued texts in the shape the composer strip renders. */
  private queuedTexts(): string[] {
    const out: string[] = []
    for (const item of this.queued) {
      out.push(item.text)
    }
    return out
  }

  /** The actual send, once the latch has confirmed this is the only one. */
  private async dispatchSend(text: string, attachPaths: string[]): Promise<void> {
    // Narrow-intent gate: a greeting or a self-introduction is answered by
    // local rules, before the session is opened and before any model request.
    // Attachments always go to the real agent; an image is not a greeting.
    if (attachPaths.length === 0) {
      // 2026-12-04 07:4x（B5）：改用 `routeLocalIntent`——它产出**可回放的决定**（confidence + reason）。
      // `matchLocalIntent` 保留给老调用方；新代码一律走带决定的这个。
      const decision: LocalRouteDecision = routeLocalIntent(text, new LocalGateContext(new Date(), AppConfig.model))
      const local = decision.handled ? decision : null
      if (local !== null) {
        if (this.messages.length === 0 && (this.title.length === 0 || this.title === '新会话')) {
          this.title = titleOf(text)
        }
        if (this.context !== null) {
          LocalGateCache.record(this.context, text, true, local.intent)
        }
        this.append(new ChatMessage(newSessionId(), Role.USER, text, ''))
        this.append(new ChatMessage(newSessionId(), Role.ASSISTANT, local.reply, '本机规则'))
        void this.persist()
        this.publishWidget('idle', local.reply)
        // **B5 的核心**：把决定的理由写进链路，而不是只写一个 intent 名。
        recordChain(this.context, 'route', `local:${local.intent} conf=${local.confidence.toFixed(2)} reason=${local.reason}`)
        // 2026-12-04 07:1x（B4）：**本地门卫的结论也要回流**。
        // 它走的是提前 return 的分支，**不经过 `settlePersist`**——
        // 如果只在 settlePersist 里写，本机规则回答的那一半永远没有结论账。
        this.recordTurnFinding()
        return
      }
    }
    // Credential gate: clearing the key must stop content from leaving even
    // when the runtime still holds the key it froze at boot (K1). This is the
    // client-side mitigation; nothing is appended as a user turn and no
    // session/prompt is sent.
    if (AppConfig.apiKey.trim().length === 0) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        '尚未配置 API Key，本条消息未发送。请到「设置」填入密钥后重试。', '提示'))
      recordChain(this.context, 'route', 'blocked:no-api-key')
      return
    }
    if (this.context !== null && attachPaths.length === 0) {
      LocalGateCache.record(this.context, text, false)
    }
    // 2026-12-04 07:4x（B5）：**未命中也要记理由**——
    // 只记「走了模型」等于没记，读者不知道是本机规则不认识、还是有附件、还是空文本。
    const missDecision: LocalRouteDecision = routeLocalIntent(text, new LocalGateContext(new Date(), AppConfig.model))
    recordChain(this.context, 'route',
      `model:${this.host.isAcp() ? 'acp' : 'sdk'} conf=${missDecision.confidence.toFixed(2)} reason=${missDecision.reason}`)
    this.publishWidget('running')
    if (this.host.isAcp()) {
      await this.sendAcp(text, attachPaths)
      return
    }
    if (attachPaths.length > 0) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM, 'SDK 通道暂不支持图片输入，本次仅发送文字。', '提示'))
    }
    if (text.length === 0) {
      return
    }
    // Auto-name only a conversation that has no name yet: a fork or a
    // regenerate sets its own title before sending, and overwriting it here
    // made both flows look like an untitled new chat.
    if (this.messages.length === 0 && (this.title.length === 0 || this.title === '新会话')) {
      this.title = titleOf(text)
    }
    this.append(new ChatMessage(newSessionId(), Role.USER, text, ''))
    void this.persist()
    await this.ensureSessionOpen(this.currentId, this.currentProjectId)
    this.running = true
    this.traceRow = null
    this.turnStartedAt = Date.now()
    recordChain(this.context, 'prompt-start', this.currentId)
    try {
      await this.host.client.prompt(this.currentId, text)
      this.openedSessions.add(this.currentId)
      recordChain(this.context, 'prompt-done', `${Date.now() - this.turnStartedAt}ms`)
    } catch (error) {
      this.running = false
      const msg1 = (error as Error).message
      recordChain(this.context, 'prompt-failed', msg1)
      this.recordPromptError('prompt', msg1)
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM, `发送失败：${msg1}`, '错误'))
    }
  }

  /**
   * ACP session ids are minted by the server, so an empty conversation needs
   * one allocated before the first prompt. Runs after boot and after project
   * switches; conversations restored from the store keep their server id and
   * resume lazily on first send instead.
   */
  private async ensureAcpCurrentSession(): Promise<void> {
    if (!this.host.isAcp() || this.phase !== BootPhase.READY) {
      return
    }
    if (this.openedSessions.has(this.currentId) || this.messages.length > 0) {
      return
    }
    const created = await this.createAcpSession()
    if (created.length > 0) {
      this.currentId = created
    }
  }

  /** Allocate a server-owned session rooted at the project workspace. */
  private async createAcpSession(): Promise<string> {
    if (this.context === null) {
      return ''
    }
    const cwd = this.workspaceOf(this.currentProjectId)
    if (this.currentProjectId !== ProjectStore.DEFAULT_ID &&
      this.boundOf(this.currentProjectId) === null && this.context !== null) {
      ProjectStore.ensureWorkspace(this.context, this.currentProjectId)
    }
    try {
      const result = await this.host.acp.sessionNew(cwd)
      const sessionId = result.sessionId === undefined ? '' : result.sessionId
      if (sessionId.length === 0) {
        throw new Error('session/new 未返回 sessionId')
      }
      this.openedSessions.add(sessionId)
      this.applyAcpConfig(result)
      return sessionId
    } catch (error) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM, `新建会话失败：${(error as Error).message}`, '错误'))
      return ''
    }
  }

  /**
   * Make the server own the current session before prompting it. Resumed
   * sessions replay their server-side context; `already active` (reconnect)
   * counts as loaded; an id the server never saw is replaced by a fresh
   * session so the conversation can continue, at the cost of its context.
   */
  private async ensureAcpSession(): Promise<void> {
    if (this.context === null || this.openedSessions.has(this.currentId)) {
      return
    }
    const cwd = this.workspaceOf(this.currentProjectId)
    try {
      const restored = await this.host.acp.sessionResume(this.currentId, cwd)
      this.openedSessions.add(this.currentId)
      this.applyAcpConfig(restored)
      return
    } catch (error) {
      const message = (error as Error).message
      if (message.includes('already active')) {
        this.openedSessions.add(this.currentId)
        return
      }
    }
    const created = await this.createAcpSession()
    if (created.length === 0) {
      return
    }
    this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
      '原会话上下文在服务端不可用，已新开会话继续（历史消息仍在下方）。', '会话'))
    this.currentId = created
  }

  /**
   * Record a message the transport refused before it reached the runtime.
   *
   * The composer clears itself before `send`, so an early return here used to
   * erase the text together with the rejected image and leave only a one-line
   * note (E4). Keeping the user turn plus an explicit "not sent" row preserves
   * what the user wrote and states the outcome instead of implying delivery.
   */
  private appendUnsent(text: string, attachPaths: string[], reason: string): void {
    if (this.messages.length === 0 && (this.title.length === 0 || this.title === '新会话')) {
      this.title = titleOf(text.length > 0 ? text : '图片请求')
    }
    const user = new ChatMessage(newSessionId(), Role.USER, text, '')
    for (const path of attachPaths) {
      user.images.push(path)
    }
    user.image = attachPaths.length > 0 ? attachPaths[0] : ''
    this.append(user)
    this.append(new ChatMessage(newSessionId(), Role.SYSTEM, `未发送：${reason}`, '未发送'))
    void this.persist()
  }

  /** One ACP turn: stream chunks into a live bubble, settle on stopReason. */
  private async sendAcp(text: string, attachPaths: string[]): Promise<void> {
    const blocks: AcpContentBlock[] = []
    if (attachPaths.length > 0) {
      if (!this.host.acp.getImagePrompts()) {
        this.appendUnsent(text, attachPaths,
          '当前连接未开放图片输入（需默认模型为 DeepSeek-V4.1-Flash，修改后重启应用生效）；移除图片后可重发。')
        return
      }
      for (const path of attachPaths) {
        const imageBlock = this.readImageBlock(path)
        if (imageBlock === null) {
          this.appendUnsent(text, attachPaths,
            '附件图片不可发送（仅支持 PNG/JPEG/WebP/GIF，且不超过 15MB）；移除图片后可重发。')
          return
        }
        blocks.push(imageBlock)
      }
    }
    if (text.length > 0) {
      const textBlock: AcpContentBlock = { type: 'text', text: text }
      blocks.push(textBlock)
    }
    if (blocks.length === 0) {
      return
    }
    if (this.messages.length === 0 && (this.title.length === 0 || this.title === '新会话')) {
      this.title = titleOf(text.length > 0 ? text : '图片请求')
    }
    // The label is derived from the image count at render time; storing a
    // literal here would freeze today's wording into persisted history.
    const user = new ChatMessage(newSessionId(), Role.USER, text, '')
    for (const path of attachPaths) {
      user.images.push(path)
    }
    user.image = attachPaths.length > 0 ? attachPaths[0] : ''
    this.append(user)
    this.attachPaths = []
    void this.persist()
    if (this.reconnecting) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        '连接正在恢复，该消息未发送，请稍后重发。', '连接'))
      return
    }
    await this.ensureAcpSession()
    this.running = true
    this.liveAssistant = null
    this.traceRow = null
    this.toolRows.clear()
    this.turnInFlight = true
    // Open the rollback window before the prompt goes out, so tool calls that
    // arrive during this turn have somewhere to record their snapshots.
    this.beginTurn(user.id)
    this.turnStartedAt = Date.now()
    // 2026-12-04 13:4x：**ACP 路径原来没有 `prompt-start` 记录**——
    // 我只在 SDK 路径（`sendSdk`）插了，而**真实对话走的是 ACP**（`host.isAcp()` 为 true 时 `dispatchSend` 直接转这里）。
    // 实测踩到：陈景翀 05:37 发了消息、模型也答了、`finding-recorded` 也写了，**但 `prompt-start` 仍是 0**，
    // 验收闸的 R8「链路完整性」因此一直 UNVERIFIED。**仪表装在没人走的那条路上。**
    recordChain(this.context, 'prompt-start', `acp:${this.currentId}`)
    try {
      const result = await this.host.acp.sessionPromptBlocks(this.currentId, blocks)
      recordChain(this.context, 'prompt-done', `acp:${Date.now() - this.turnStartedAt}ms`)
      this.turnInFlight = false
      this.running = false
      this.liveAssistant = null
      this.endTurn()
      const stop = result.stopReason === undefined ? '' : result.stopReason
      if (stop === 'cancelled') {
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM, '本轮已取消', '取消'))
      } else if (stop !== 'end_turn' && stop.length > 0) {
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM, `回合结束：${stop}`, '结束'))
      }
      this.settlePersist()
      this.publishWidget('idle', this.cardSummary())
      this.flagSwitchedTurn()
      if (stop !== 'cancelled') {
        // A cancelled turn was the user's own decision; only an answer they
        // were not watching deserves a tap on the shoulder.
        void Notify.turnFinished(this.latestAnswerLine())
      }
    } catch (error) {
      // 2026-12-04 13:4x：ACP 路径的失败也要进链路（和 SDK 路径对齐）
      recordChain(this.context, 'prompt-failed', `acp:${(error as Error).message.slice(0, 200)}`)
      this.turnInFlight = false
      this.running = false
      this.liveAssistant = null
      this.endTurn()
      // A transport drop is explained by the reconnect flow instead; image
      // rejections get targeted advice; everything else stays a send error.
      const message = (error as Error).message
      if (this.isTransportDrop(message)) {
        // A drop is normally narrated by the reconnect flow. When that flow is
        // not the one handling it (the failure happened before the prompt was
        // in flight), silence left the user with a question that looked sent
        // (E5); say so and persist it.
        if (!this.reconnecting) {
          this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
            `发送中断：${message}。本条消息是否送达未知，重连后请确认或重发。`, '连接'))
          this.settlePersist()
        }
        return
      }
      if (message.includes('does not declare image input')) {
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
          '当前会话模型不支持图片输入：点右上角「模型」切换到 DeepSeek-V4.1-Flash 后重试。', '提示'))
      } else if (message.includes('inline image prompts were not advertised')) {
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
          '当前连接未开放图片输入：需默认模型为 DeepSeek-V4.1-Flash 并重启应用。', '提示'))
      } else {
        this.recordPromptError('prompt-stream', message)
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM, `发送失败：${message}`, '错误'))
        void Notify.turnFailed(message)
      }
      // The error row is part of the transcript too; without this a failure
      // vanished on the next launch, leaving a question with no answer and no
      // explanation of why.
      this.settlePersist()
      this.publishWidget('idle', this.cardSummary())
    }
  }

  /**
   * Flag a conversation whose answer landed while the user was elsewhere.
   *
   * Only the open session receives stream updates, so the one honest case is a
   * switch mid-turn: the old turn keeps running server-side, its answer is
   * dropped by the session filter, and the rail should say so. (A turn that
   * finishes while the app is backgrounded is covered by the notification
   * instead — the user sees that answer the moment they return.)
   */
  private flagSwitchedTurn(): void {
    const pending = this.pendingTurnSession
    this.pendingTurnSession = ''
    if (pending.length === 0 || pending === this.currentId) {
      return
    }
    void this.store.markUnread(pending, true).then(() => {
      void this.refreshSessionIndex()
    })
  }

  /** Re-read the index so an unread flag written above reaches the rail. */
  private async refreshSessionIndex(): Promise<void> {
    this.sessions = await this.store.list(this.currentProjectId)
  }

  /** Whether an error message describes the bridge socket dropping. */
  private isTransportDrop(message: string): boolean {
    return message.includes('bridge closed') || message.includes('bridge error') ||
      message.includes('bridge not connected') || message.includes('send failed')
  }

  /**
   * Read one sandbox image into an inline ACP image block. The server only
   * accepts canonical base64 with the four raster MIME types; the 15MB cap
   * keeps the base64 frame well inside practical socket sizes.
   */
  private readImageBlock(path: string): AcpContentBlock | null {
    const mime = this.imageMimeOf(path)
    if (mime.length === 0) {
      return null
    }
    try {
      const stat = fs.statSync(path)
      if (stat.size <= 0 || stat.size > 15 * 1024 * 1024) {
        return null
      }
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY)
      const buffer = new ArrayBuffer(stat.size)
      fs.readSync(file.fd, buffer)
      fs.closeSync(file)
      const base64 = new util.Base64Helper().encodeToStringSync(new Uint8Array(buffer))
      const block: AcpContentBlock = { type: 'image', data: base64, mimeType: mime }
      return block
    } catch (error) {
      return null
    }
  }

  /** Wire MIME for the four accepted raster formats; '' means unsupported. */
  private imageMimeOf(path: string): string {
    const dot = path.lastIndexOf('.')
    const ext = dot >= 0 ? path.substring(dot + 1).toLowerCase() : ''
    if (ext === 'png') {
      return 'image/png'
    }
    if (ext === 'jpg' || ext === 'jpeg') {
      return 'image/jpeg'
    }
    if (ext === 'webp') {
      return 'image/webp'
    }
    if (ext === 'gif') {
      return 'image/gif'
    }
    return ''
  }

  /**
   * System photo picker (no permission needed): pick one image, transcode it
   * to JPEG so every source format (incl. HEIC/BMP) passes `readImageBlock`,
   * and stage it in the sandbox as the pending attachment.
   */
  private async pickImage(): Promise<void> {
    if (this.context === null) {
      return
    }
    try {
      const options = new photoAccessHelper.PhotoSelectOptions()
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE
      options.maxSelectNumber = 9
      const picker = new photoAccessHelper.PhotoViewPicker()
      const selected = await picker.select(options)
      hilog.info(0x0000, 'PickImage', 'select returned %{public}d uris', selected.photoUris.length)
      if (selected.photoUris.length === 0) {
        return
      }
      const staged: string[] = []
      for (const uri of selected.photoUris) {
        const path = await this.transcodeToJpeg(uri)
        if (path !== null) {
          staged.push(path)
        }
      }
      if (staged.length === 0) {
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
          '所选图片无法读取，请换一张重试。', '错误'))
        return
      }
      this.attachPaths = staged
    } catch (error) {
      const err = error as BusinessError
      hilog.warn(0x0000, 'PickImage', 'pick failed: %{public}d %{public}s',
        err.code === undefined ? 0 : err.code, err.message === undefined ? '' : err.message)
      if (err.message !== undefined && err.message.length > 0) {
        this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
          `图片选择失败：${err.message}`, '错误'))
      }
    }
  }

  /**
   * Decode any picker URI (via fd; media URIs are not accepted directly) and re-encode as JPEG.
   * The output is kept inside dsh's pass-through normalization budget — single-frame,
   * metadata-free 8-bit sRGB at ≤ 2048² pixels and ≤ 4MB bytes — so the server never needs
   * its (unavailable on-device) sharp re-encoding path.
   */
  private async transcodeToJpeg(uri: string): Promise<string | null> {
    if (this.context === null) {
      return null
    }
    const src = fs.openSync(uri, fs.OpenMode.READ_ONLY)
    try {
      const source = image.createImageSource(src.fd)
      try {
        const pixel = await source.createPixelMap()
        const downscale = await this.fitPixelBudget(pixel)
        const packer = image.createImagePacker()
        try {
          for (const quality of [85, 75, 65, 55, 45]) {
            const option: image.PackingOption = { format: 'image/jpeg', quality: quality }
            const data = await packer.packing(pixel, option)
            if (data.byteLength <= MAX_ATTACHMENT_BYTES || quality === 45) {
              const path = this.writePickedJpeg(data)
              hilog.info(0x0000, 'PickImage',
                'packed %{public}d bytes at q%{public}d (downscaled: %{public}s)',
                data.byteLength, quality, `${downscale}`)
              return path
            }
          }
          return null
        } finally {
          packer.release()
          pixel.release()
        }
      } finally {
        source.release()
      }
    } catch (error) {
      hilog.warn(0x0000, 'PickImage', 'transcode failed: %{public}s', `${error}`)
      return null
    } finally {
      fs.closeSync(src)
    }
  }

  /**
   * Scale a decoded pixel map down to dsh's pass-through pixel budget (2048²).
   * PixelMap.applyScale takes width/height ratios (not target sizes); passing
   * target dimensions is silently ignored, so ratio semantics must be kept.
   */
  private async fitPixelBudget(pixel: image.PixelMap): Promise<boolean> {
    let info = await pixel.getImageInfo()
    let pixels = info.size.width * info.size.height
    if (pixels <= MAX_PASS_THROUGH_PIXELS) {
      return false
    }
    const ratio = Math.sqrt(MAX_PASS_THROUGH_PIXELS / pixels) * 0.98
    await pixel.applyScale(ratio, ratio, image.AntiAliasingLevel.MEDIUM)
    info = await pixel.getImageInfo()
    pixels = info.size.width * info.size.height
    if (pixels > MAX_PASS_THROUGH_PIXELS) {
      const retry = Math.sqrt(MAX_PASS_THROUGH_PIXELS / pixels) * 0.98
      await pixel.applyScale(retry, retry, image.AntiAliasingLevel.MEDIUM)
    }
    return true
  }

  /** Write transcoded JPEG bytes into filesDir/picked with a random name. */
  private writePickedJpeg(data: ArrayBuffer): string | null {
    if (this.context === null) {
      return null
    }
    const dir = `${this.context.filesDir}/picked`
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir)
    }
    const destPath = `${dir}/${util.generateRandomUUID(true)}.jpg`
    const file = fs.openSync(destPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(file.fd, data)
    } finally {
      fs.closeSync(file)
    }
    return destPath
  }

  /** The assistant row streaming chunks land in; created on the first chunk. */
  private liveRow(): ChatMessage {
    if (this.liveAssistant === null) {
      const fresh = new ChatMessage(newSessionId(), Role.ASSISTANT, '', '')
      this.liveAssistant = fresh
      this.append(fresh)
    }
    return this.liveAssistant
  }

  /** Render one session/update notification into the transcript. */
  /** Buffer one chunk; a single timer drains the queue per frame. */
  private queueAcpUpdate(payload: AcpUpdatePayload): void {
    // 2026-12-04：隐藏建议会话的流不显示在对话里，只收文本。
    if (payload.sessionId !== undefined && this.adviceSessionId.length > 0 && payload.sessionId === this.adviceSessionId) {
      const update = payload.update
      if (update !== undefined) {
        const kind = update.sessionUpdate === undefined ?
          (update.type === undefined ? '' : update.type) : update.sessionUpdate
        if (kind === 'agent_message_chunk') {
          const text = textOfUpdateContent(update.content)
          if (text.length > 0) {
            this.adviceBuffer += text
          }
        }
      }
      return
    }
    this.updateQueue.push(payload)
    if (this.updateTimer >= 0) {
      return
    }
    this.updateTimer = setTimeout(() => {
      this.updateTimer = -1
      this.drainAcpUpdates()
    }, 60)
  }

  private drainAcpUpdates(): void {
    if (this.updateQueue.length === 0) {
      return
    }
    const batch = this.updateQueue
    this.updateQueue = []
    for (const payload of batch) {
      this.handleAcpUpdate(payload)
    }
    // Chunks that land after the turn settled still belong to the transcript;
    // without this they rendered and then disappeared on the next launch.
    if (!this.turnInFlight) {
      void this.persist()
    }
  }

  /**
   * Persist the transcript after a turn, once every queued update has landed.
   *
   * Persisting straight from the settle path wrote the transcript *before* the
   * reply row existed — the prompt response and the update stream are separate
   * frames, and the reply arrives in the latter. Draining first makes the save
   * see what the user sees; a batch that drains later persists itself.
   */
  private settlePersist(): void {
    const hadQueued = this.updateQueue.length > 0
    this.drainAcpUpdates()
    if (!hadQueued) {
      void this.persist()
    }
    // 2026-12-04 07:0x（B4）：**环 5 结论回流**。
    // `settlePersist` 是每轮结束的**唯一汇合点**（成功走这里、失败也走这里），
    // 所以放这里能保证「每一轮都留一份结论」，不管成败。
    this.recordTurnFinding()
  }

  /**
   * 2026-12-04 07:0x（B4）：把这一轮的结论落成 `memory/findings/f-*.json`。
   *
   * 结论取**最后一条助手消息**（不是用户消息、不是系统提示）。
   * 为什么不在 `prompt-done` 写：那时流式回复还没落地，`messages` 里没有最终答案。
   * 为什么不在流结束回调写：那条路径有多个分支，`settlePersist` 已经覆盖了全部。
   */
  private recordTurnFinding(): void {
    // 找最后一条 assistant 消息
    let conclusion = ''
    let ok = false
    for (let i = this.messages.length - 1; i >= 0; i--) {
      const m = this.messages[i]
      if (m.role === Role.ASSISTANT) {
        conclusion = m.text
        ok = true
        break
      }
      // 最后一条系统消息是错误行 → 这一轮失败，但「失败」也是结论
      if (m.role === Role.SYSTEM && m.note === '错误') {
        conclusion = m.text
        ok = false
        break
      }
    }
    const summary = conclusion.trim()
    if (summary.length === 0) {
      return
    }
    const record: FindingRecord = {
      at: new Date().toISOString(),
      childId: this.currentId,
      childName: this.title.length > 0 ? this.title : '未命名会话',
      parentId: 'device',
      parentName: 'HarmonyGo',
      // 脱敏 + 截断：**不写 prompt 正文**，只写结论摘要
      // 2026-12-04 14:2x 修：**结论摘要是要被注入下一轮的，必须干净**。
      // 实测问题（05:44 那两条）：
      //   ① 原文带 markdown 标记（`**名字**`、`> 今天把旧版接口…`），注入后模型可能当成格式指令；
      //   ② 原文含**对用户说的话**（「想让我记住什么，直接说一句就行」「你把那一句发我」）——
      //      这些是**上一轮助手的口吻**，混进下一轮的上下文里可能被误读成用户意图；
      //   ③ 120 字太长，两条就吃掉 300+ 字符，而 `_summary.md` 最多注入 40 行。
      // 处理：剥 markdown 标记 → 折叠空白 → **只保留第一句**（结论的主干通常在第一句）→ 截 80 字。
      summary: (() => {
        const flat = summary
          .replace(/\*\*/g, '')          // 粗体标记
          .replace(/^[>\-\s]+/gm, '')     // 引用/列表前缀
          .replace(/[\n\r]+/g, ' ')     // 换行折成空格
          .replace(/\s{2,}/g, ' ')       // 多余空白
          .trim()
        // 只取第一句：遇到「。」「！」「？」就断（保留标点）
        const m = flat.match(/^[^。！？!?\n]{1,80}[。！？!?]?/)
        const head = m !== null ? m[0].trim() : flat.slice(0, 80)
        return head.length > 0 ? head : flat.slice(0, 80)
      })(),
      refs: [this.currentId],
      ok: ok,
    }
    const path = recordFinding(this.context, record)
    if (path.length > 0) {
      recordChain(this.context, 'finding-recorded', `${ok ? 'ok' : 'fail'}:${record.summary.slice(0, 50)}`)
      // 每次追加后重算摘要（append-only，幂等判据是「两次内容相同」）
      void mergeFindings(this.context)
    }
  }

  private handleAcpUpdate(payload: AcpUpdatePayload): void {
    const update = payload.update
    if (update === undefined) {
      return
    }
    const kind = update.sessionUpdate === undefined ?
      (update.type === undefined ? '' : update.type) : update.sessionUpdate
    // The tool index is connection-wide, not per open session: an approval for
    // a background session still needs the name of its call. The transcript
    // projection below stays filtered to the session on screen.
    if (kind === 'tool_call') {
      this.noteToolCall(payload)
    }
    if (payload.sessionId !== this.currentId) {
      return
    }
    if (kind === 'agent_message_chunk') {
      const text = textOfUpdateContent(update.content)
      if (text.length === 0) {
        return
      }
      const row = this.liveRow()
      row.text += text
      // Attach here, not from settle/sendAcp: the final chunks can arrive in a
      // later drain than the prompt response, and at that point the last
      // existing assistant row may still belong to the previous turn.
      this.attachMemory(row)
      return
    }
    if (kind === 'agent_thought_chunk') {
      // Thinking arrives as its own stream before the answer; keep the text and
      // render it as a collapsible block instead of a transient "思考中…" note.
      // After a tool call froze the live row, thinking keeps flowing into the
      // trace host so the merged timeline stays chronological.
      const thought = textOfUpdateContent(update.content)
      if (thought.length === 0) {
        return
      }
      const row = this.traceRow !== null && this.liveAssistant === null ?
        this.traceRow : this.liveRow()
      row.reasoning += thought
      return
    }
    if (kind === 'tool_call') {
      const callId = update.toolCallId === undefined ? '' : update.toolCallId
      const name = update.title === undefined ?
        (update.toolKind === undefined ? '工具调用' : update.toolKind) : update.title
      // One trace per turn, hosted on the row that holds this turn's thinking:
      // each entry records the thinking length at attach so the renderer can
      // interleave calls with the thought stream in order.
      if (this.traceRow === null) {
        this.traceRow = this.liveRow()
      }
      const entry = new ToolTrace(name)
      entry.callId = callId
      entry.input = digestToolInput(update.rawInput,
        isTodoTool(name) ? MAX_TOOL_OUTPUT_CHARS : MAX_TOOL_INPUT_CHARS)
      entry.reasonOffset = this.traceRow.reasoning.length
      entry.status = update.status === undefined ? 'in_progress' : update.status
      if (isTodoTool(name)) {
        const plan = todosFromRaw(update.rawInput)
        if (plan !== null) {
          this.todos = plan
        }
      }
      const goal = goalFromRaw(this.goalState(), name, update.rawInput)
      if (goal !== null) {
        this.setGoal(goal)
      }
      if (entry.status === 'completed' || entry.status === 'failed') {
        entry.doneAt = Date.now()
      }
      // Snapshot before the write lands: the tool call is announced first, so
      // this is the last moment the pre-turn bytes still exist on disk.
      this.captureTouches(name, update.rawInput)
      if (callId.length > 0) {
        this.toolRows.set(callId, entry)
      }
      // Freeze the live row so the answer opens a fresh bubble below the trace.
      this.liveAssistant = null
      this.traceRow.trace = this.traceRow.trace.concat([entry])
      return
    }
    if (kind === 'tool_call_update') {
      const callId = update.toolCallId === undefined ? '' : update.toolCallId
      const entry = callId.length > 0 ? this.toolRows.get(callId) : undefined
      if (entry === undefined) {
        return
      }
      if (update.status !== undefined && update.status.length > 0) {
        if ((update.status === 'completed' || update.status === 'failed') &&
          entry.status !== 'completed' && entry.status !== 'failed') {
          entry.doneAt = Date.now()
        }
        entry.status = update.status
      }
      const output = toolTextOfUpdateContent(update.content)
      if (output.length > 0) {
        entry.output = clipText(output, MAX_TOOL_OUTPUT_CHARS)
      }
      return
    }
    if (kind === 'usage_update') {
      const used = update.used === undefined ? 0 : update.used
      const size = update.size === undefined ? 0 : update.size
      // A turn's own cost is the jump since the previous report: `used` is the
      // whole window, which only ever grows, so the delta is what this turn
      // added. Reported only when it is a plausible increase.
      const previous = this.previousContextUsed()
      const delta = previous > 0 && used > previous ? used - previous : 0
      if (delta > 0 && this.usage !== null) {
        this.usage.record(delta)
        this.usageSummary = this.usage.summary()
      }
      const label = delta > 0
        ? `上下文 ${used}/${size} · 本轮 +${compactTokens(delta)}`
        : `上下文 ${used}/${size}`
      if (this.liveAssistant !== null) {
        this.liveAssistant.note = label
      } else {
        // The live row was frozen by a tool call; the usage note belongs to
        // the newest assistant row of this turn regardless.
        for (let index = this.messages.length - 1; index >= 0; index--) {
          if (this.messages[index].role === Role.ASSISTANT) {
            this.messages[index].note = label
            break
          }
        }
      }
    }
  }

  /** Last reported context occupancy before this turn, or 0 when unknown. */
  private previousContextUsed(): number {
    const prefix = '上下文 '
    for (let index = this.messages.length - 1; index >= 0; index--) {
      const note = this.messages[index].note
      if (!note.startsWith(prefix)) {
        continue
      }
      const rest = note.substring(prefix.length)
      const slash = rest.indexOf('/')
      if (slash <= 0) {
        continue
      }
      const used = Number(rest.substring(0, slash))
      if (!Number.isNaN(used) && used > 0) {
        return used
      }
    }
    return 0
  }

  /**
   * Remember what a `tool_call` announced, for the approval dialog.
   *
   * The ACP bridge sends `session/request_permission` with a bare `toolCallId`,
   * so the name/arguments/target tier shown to the user come from this update
   * by correlation. Bounded: oldest entry is evicted first, and a call that is
   * still awaiting approval is recent enough to survive.
   */
  private noteToolCall(payload: AcpUpdatePayload): void {
    const update = payload.update
    if (update === undefined) {
      return
    }
    const callId = update.toolCallId === undefined ? '' : update.toolCallId
    if (callId.length === 0) {
      return
    }
    const name = update.title === undefined ?
      (update.toolKind === undefined ? '' : update.toolKind) : update.title
    const facts = factsFromToolCall(name, update.rawInput)
    if (this.toolCallIndex.size >= TOOL_CALL_INDEX_CAP && !this.toolCallIndex.has(callId)) {
      for (const oldest of this.toolCallIndex.keys()) {
        this.toolCallIndex.delete(oldest)
        break
      }
    }
    this.toolCallIndex.set(callId, facts)
  }

  /**
   * Surface a server approval request; unanswered requests fail closed.
   *
   * The request carries only `sessionId` + `toolCallId` (+ the two options).
   * Identity is recovered from the `tool_call` update that announced the same
   * call — an **event correlation, not a protocol field** — so the dialog can
   * name the tool, show the path/command it would touch, and show the
   * escalation target the call asked for. When no update matched, the dialog
   * says so instead of making a name up.
   */
  private handleAcpPermission(request: AcpPermissionRequest): void {
    // Updates are batched on a 60ms timer, so the `tool_call` that announced
    // this very call may still sit in the queue: drain first, or the
    // correlation would miss a call the user is about to approve.
    this.drainAcpUpdates()
    const payload = request.payload
    let sessionId = this.currentId
    let callId = ''
    if (payload !== null) {
      if (payload.sessionId !== undefined && payload.sessionId.length > 0) {
        sessionId = payload.sessionId
      }
      if (payload.toolCall !== undefined && payload.toolCall.toolCallId !== undefined) {
        callId = payload.toolCall.toolCallId
      }
    }
    const item = new PendingApproval()
    item.requestId = request.id
    item.sessionId = sessionId
    item.toolCallId = callId
    item.arrivedAt = Date.now()
    if (callId.length > 0) {
      const facts = this.toolCallIndex.get(callId)
      if (facts !== undefined) {
        item.toolName = facts.toolName
        item.detail = facts.detail
        item.targetMode = facts.targetMode
        item.justification = facts.justification
      }
    }
    this.approvals.enqueue(item)
    // The runtime has no timeout of its own; without this the turn hangs for
    // as long as the dialog is ignored and the session refuses new prompts.
    const timer = setTimeout(() => {
      this.approvalTimers.delete(request.id)
      this.expireApproval(request.id)
    }, APPROVAL_TIMEOUT_MS)
    this.approvalTimers.set(request.id, timer)
    this.refreshApprovalView()
    const label = item.toolName.length > 0 ? item.toolName : '工具请求'
    void Notify.needsYou(`工具请求审批：${label}`)
  }

  /**
   * Fail closed on an approval nobody answered.
   *
   * Rejects exactly the request the timer was armed for; if it was already
   * answered or dropped with the connection, this is a no-op. Other sessions'
   * pending requests are untouched.
   */
  private expireApproval(requestId: number): void {
    this.clearApprovalTimer(requestId)
    const dropped = this.approvals.takeByRequest(requestId)
    if (dropped === null) {
      return
    }
    this.host.acp.respondPermission(dropped.requestId, 'reject-once')
    const label = dropped.toolName.length > 0 ? `「${dropped.toolName}」` : ''
    this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
      `审批超时未处理，已自动拒绝${label}工具请求（可重新发起或继续对话）。`, '提示'))
    this.refreshApprovalView()
    void this.persist()
  }

  /** Answer the approval currently on screen; the rest stay queued. */
  private answerApproval(allow: boolean): void {
    const item = this.visibleApproval()
    if (item === null) {
      return
    }
    this.clearApprovalTimer(item.requestId)
    this.approvals.take(item.sessionId, item.requestId)
    this.host.acp.respondPermission(item.requestId, allow ? 'allow-once' : 'reject-once')
    this.refreshApprovalView()
  }

  /** The request the dialog should show: this session's, else the oldest. */
  private visibleApproval(): PendingApproval | null {
    const mine = this.approvals.headFor(this.currentId)
    return mine !== null ? mine : this.approvals.head()
  }

  /** Rebuild the dialog strings from the queue head. */
  private refreshApprovalView(): void {
    const item = this.visibleApproval()
    if (item === null) {
      this.approvalVisible = false
      this.approvalText = ''
      this.approvalDetail = ''
      this.approvalTarget = ''
      this.approvalReason = ''
      this.approvalQueueNote = ''
      this.publishWidget(this.running ? 'running' : 'idle')
      return
    }
    this.approvalVisible = true
    this.approvalText = item.toolName.length > 0 ? item.toolName : '未知工具（未收到同名 tool_call）'
    this.approvalDetail = item.detail
    this.approvalTarget = item.targetMode.length > 0 ? `升级目标档位：${item.targetMode}` : ''
    this.approvalReason = item.justification
    const waiting = this.approvals.count() - 1
    const parts: string[] = []
    if (item.sessionId !== this.currentId && item.sessionId.length > 0) {
      parts.push('来自另一个会话')
    }
    if (waiting > 0) {
      parts.push(`还有 ${waiting} 个待审批请求（${this.approvals.sessions()} 个会话）`)
    }
    this.approvalQueueNote = parts.join(' · ')
    this.publishWidget('approval')
  }

  private clearApprovalTimer(requestId: number): void {
    const timer = this.approvalTimers.get(requestId)
    if (timer === undefined) {
      return
    }
    clearTimeout(timer)
    this.approvalTimers.delete(requestId)
  }

  private clearApprovalTimers(): void {
    for (const timer of this.approvalTimers.values()) {
      clearTimeout(timer)
    }
    this.approvalTimers.clear()
  }

  private stopAcp(): void {
    if (!this.running) {
      return
    }
    this.host.acp.sessionCancel(this.currentId)
  }

  /**
   * The bridge socket dropped unexpectedly (a probe stole the single client
   * slot, or a transport failure). The bridge keeps the runtime alive, so
   * recovery needs no app restart: reconnect after a backoff that leaves
   * short probe experiments alone, then either reattach quietly (no turn
   * was lost) or run the reset semantics of SPIKE-ACP §11 for an orphaned
   * turn — close it (its response is lost with the socket and its end is
   * undetectable), resume the session, and tell the user to resend.
   */
  private handleAcpDisconnect(reason: string): void {
    if (this.phase !== BootPhase.READY) {
      return
    }
    if (this.reconnecting) {
      // The running chain notices the new drop and restarts itself.
      this.redispatchDisconnect = reason
      return
    }
    this.reconnecting = true
    const orphan = this.turnInFlight
    this.turnInFlight = false
    this.running = false
    this.liveAssistant = null
    // Every pending approval belongs to the dropped connection's requests; the
    // orphaned turn (if any) is closed below, so the dialogs are moot — and
    // their watchdog timers must not later answer a request the socket lost.
    this.clearApprovalTimers()
    this.approvals.clear()
    this.refreshApprovalView()
    this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
      `与 dsh 运行时的连接中断（${reason}），正在重新连接…`, '连接'))
    void this.persist()
    void this.reconnectAcp(orphan)
  }

  /** Backoff chain: 2 min first, doubling, capped at 5 min, 6 attempts. */
  private async reconnectAcp(orphan: boolean): Promise<void> {
    let delayMs = 120000
    for (let attempt = 0; attempt < 6; attempt++) {
      await this.delay(delayMs)
      if (this.phase !== BootPhase.READY) {
        this.finishReconnect()
        return
      }
      try {
        await this.host.acp.connect(AppConfig.BRIDGE_PORT)
        await this.host.acp.initialize()
        await this.reattachAcp(orphan)
        this.finishReconnect()
        return
      } catch (error) {
        delayMs = Math.min(delayMs * 2, 300000)
      }
    }
    this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
      '重新连接失败：请检查运行时状态后重启应用。', '连接'))
    void this.persist()
    this.finishReconnect()
  }

  /** End the chain; restart immediately if another drop queued meanwhile. */
  private finishReconnect(): void {
    this.reconnecting = false
    const reason = this.redispatchDisconnect
    if (reason.length > 0) {
      this.redispatchDisconnect = ''
      this.handleAcpDisconnect(reason)
    }
  }

  /**
   * After a successful reconnect: a session whose turn was orphaned is
   * closed and resumed (reset semantics); an idle session stays active
   * server-side and is simply prompted directly on the next send. A
   * transport failure here throws so the reconnect chain retries.
   */
  private async reattachAcp(orphan: boolean): Promise<void> {
    if (this.context === null || !orphan) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM, '已重新连接。', '连接'))
      void this.persist()
      return
    }
    try {
      await this.host.acp.sessionClose(this.currentId)
    } catch (error) {
      const message = (error as Error).message
      if (this.isTransportDrop(message) || message.includes('timed out')) {
        throw error as Error
      }
      // Already closed server-side (e.g. the probe that took the slot) —
      // the resume below still applies.
    }
    try {
      const cwd = this.workspaceOf(this.currentProjectId)
      const restored = await this.host.acp.sessionResume(this.currentId, cwd)
      this.openedSessions.add(this.currentId)
      this.applyAcpConfig(restored)
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        '已重新连接。断线时的那一轮已中断，需要的话请重发该消息。', '连接'))
    } catch (error) {
      const message = (error as Error).message
      if (this.isTransportDrop(message) || message.includes('timed out')) {
        throw error as Error
      }
      this.openedSessions.delete(this.currentId)
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        '已重新连接，但原会话在服务端已不可用；下次发送将自动新开会话继续。', '连接'))
    }
    void this.persist()
  }

  private delay(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(() => {
        resolve()
      }, ms)
    })
  }

  /**
   * Adopt the authoritative configOptions carried by session/new, resume and
   * set_config_option responses. The option list shrinks as selections are
   * made, so every response rebuilds the picker; a cached list goes stale.
   */
  private applyAcpConfig(result: AcpSessionNewResult): void {
    // Reasoning effort rides the same configOptions response (dsh-acp emits it
    // from resolveModelInfo with defaultEffort + efforts). It used to be
    // dropped here, so the only reasoning control the user had was whatever
    // the provider defaulted to.
    this.applyEffort(findConfigOption(result.configOptions, 'reasoning_effort'))
    const model = findConfigOption(result.configOptions, 'model')
    if (model === null) {
      this.showModelPicker = false
      return
    }
    this.modelChoices = flattenChoices(model.options)
    this.currentModelValue = model.currentValue === undefined ? '' : model.currentValue
    let label = ''
    for (const choice of this.modelChoices) {
      if (choice.value === this.currentModelValue) {
        label = choice.name
        break
      }
    }
    this.modelLabel = label.length === 0 ? '模型' : label
    this.showModelPicker = this.modelChoices.length > 1
  }

  /**
   * Adopt the reasoning-effort option, or clear it when the route has none.
   *
   * Absent means the selected model declares no reasoning at all (dsh-acp only
   * pushes the option when `resolveModelInfo` returns reasoning), so the
   * control must disappear rather than show a stale list from another model.
   */
  private applyEffort(option: AcpConfigOption | null): void {
    if (option === null) {
      this.effortChoices = []
      this.currentEffortValue = ''
      this.effortLabel = ''
      return
    }
    this.effortChoices = flattenChoices(option.options)
    this.currentEffortValue = option.currentValue === undefined ? '' : option.currentValue
    let label = ''
    for (const choice of this.effortChoices) {
      if (choice.value === this.currentEffortValue) {
        label = choice.name
        break
      }
    }
    this.effortLabel = label.length === 0 ? '思考深度' : label
  }

  /**
   * Human label for one effort choice.
   *
   * The protocol words (`off` / `low` / `high`) are not what a person reads;
   * dsh-go maps them in `effortLabel` for the same reason. The server usually
   * sends a `name`, so this only covers the cases where it did not.
   */
  private effortName(choice: AcpModelChoice): string {
    if (choice.name.length > 0 && choice.name !== choice.value) {
      return choice.name
    }
    if (choice.value === 'off') {
      return '关闭'
    }
    if (choice.value === 'minimal') {
      return '最低'
    }
    if (choice.value === 'low') {
      return '低'
    }
    if (choice.value === 'medium') {
      return '中'
    }
    if (choice.value === 'high') {
      return '高'
    }
    if (choice.value === 'xhigh') {
      return '很高'
    }
    if (choice.value === 'max') {
      return '最高'
    }
    return choice.name.length > 0 ? choice.name : choice.value
  }

  /** Switch reasoning effort; the response carries the authoritative list. */
  private async pickEffort(choice: AcpModelChoice): Promise<void> {
    this.showEffortSheet = false
    if (choice.value === this.currentEffortValue) {
      return
    }
    if (!this.openedSessions.has(this.currentId)) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        '会话尚未在服务端激活，请先发送一条消息。', '思考深度'))
      return
    }
    try {
      const response = await this.host.acp.setConfigOption(this.currentId, 'reasoning_effort', choice.value)
      this.applyAcpConfig(response as AcpSessionNewResult)
    } catch (error) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        `切换思考深度失败：${(error as Error).message}`, '思考深度'))
    }
  }

  private async pickModel(choice: AcpModelChoice): Promise<void> {
    this.showModelSheet = false
    if (choice.value === this.currentModelValue) {
      return
    }
    if (!this.openedSessions.has(this.currentId)) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM, '会话尚未在服务端激活，请先发送一条消息。', '模型'))
      return
    }
    try {
      const raw = await this.host.acp.setConfigOption(this.currentId, 'model', choice.value)
      const typed = raw as AcpSetConfigResult
      const wrapped: AcpSessionNewResult = { configOptions: typed.configOptions }
      this.applyAcpConfig(wrapped)
    } catch (error) {
      this.append(new ChatMessage(newSessionId(), Role.SYSTEM,
        `模型切换失败（该选项可能已不可用）：${(error as Error).message}`, '模型'))
    }
  }

  /** Profile and approval tier are boot-time env; persisted for next launch. */
  /** Persist the transcript text size; it applies to the open views at once. */
  private async saveFontLevelChoice(id: string): Promise<void> {
    if (this.context === null) {
      return
    }
    await AppConfig.saveFontLevel(this.context, id)
  }

  /** Persist the appearance; the switch itself happens at the next launch. */
  private async saveAppearanceChoice(mode: string): Promise<void> {
    if (this.context === null) {
      return
    }
    await AppConfig.saveAppearance(this.context, mode)
    this.getUIContext().getPromptAction().showToast({
      message: '外观已保存，重启应用后生效',
      duration: 2600
    })
  }

  /** Ask the system for the notification switch and say what happened. */
  private async enableNotifications(): Promise<void> {
    const message = await Notify.requestPermission()
    this.getUIContext().getPromptAction().showToast({ message: message, duration: 3000 })
  }

  /** Accent switches are live: persist the id, republish the colour. */
  private async saveAccentChoice(id: string): Promise<void> {
    if (this.context === null) {
      return
    }
    await AppConfig.saveAccent(this.context, id)
  }

  private async saveProfileChoice(profile: string, permissionMode: string): Promise<void> {
    if (this.context === null) {
      return
    }
    await AppConfig.saveRuntimeChoice(this.context, profile, permissionMode)
  }

  private async newSession(): Promise<void> {
    await this.persist()
    if (this.host.isAcp()) {
      const created = await this.createAcpSession()
      if (created.length === 0) {
        return // failure note already appended
      }
      this.currentId = created
      this.messages = []
      this.title = '新会话'
      this.running = false
      this.liveAssistant = null
      this.traceRow = null
      this.toolRows.clear()
      this.queued = []
      this.todos = []
      this.goalObjective = ''
      this.goalStatus = ''
      this.showSessions = false
      return
    }
    this.currentId = newSessionId()
    this.messages = []
    this.title = '新会话'
    this.running = false
    this.queued = []
    this.todos = []
    this.goalObjective = ''
    this.goalStatus = ''
    this.showSessions = false
  }

  private async openSession(id: string): Promise<void> {
    this.showSessions = false
    if (id === this.currentId) {
      return
    }
    // Leaving a live turn behind: remember which conversation owns it so its
    // answer can be flagged once it lands (the stream stops following it).
    if (this.turnInFlight) {
      this.pendingTurnSession = this.currentId
    }
    await this.persist()
    this.currentId = id
    this.messages = await this.store.load(id)
    let title = '新会话'
    for (const row of this.sessions) {
      if (row.id === id) {
        title = row.title
        break
      }
    }
    this.title = title
    this.running = false
    this.liveAssistant = null
    this.traceRow = null
    this.toolRows.clear()
    void this.store.markUnread(id, false).then(() => {
      void this.refreshSessionIndex()
    })
    // A queue belongs to the conversation it was typed in; carrying it into a
    // different session would send the words to the wrong context. Say so —
    // silently dropping typed text is the one thing a queue must not do.
    if (this.queued.length > 0) {
      this.getUIContext().getPromptAction().showToast({
        message: `已切换会话，${this.queued.length} 条排队消息未发送`,
        duration: 2400
      })
    }
    this.queued = []
    this.refreshTodos()
    this.refreshGoal()
  }

  /**
   * Delete one conversation end to end: close it server-side when this
   * process owns it, drop the cached index row and message blob, and remove
   * the durable server log under dsh-home. Workspace files survive — they
   * belong to the project, not the conversation.
   */
  private async deleteSession(id: string): Promise<void> {
    const isCurrent = id === this.currentId
    if (isCurrent && this.running) {
      this.getUIContext().getPromptAction().showToast({
        message: '本轮回复仍在进行，请先停止或等待完成',
        duration: 2500
      })
      return
    }
    if (this.host.isAcp() && this.openedSessions.has(id)) {
      try {
        await this.host.acp.sessionClose(id)
      } catch (error) {
        // Best effort: the local rows and the log dir go regardless.
      }
    }
    this.openedSessions.delete(id)
    await this.store.remove(id)
    this.deleteSessionLogs(id)
    this.sessions = await this.store.list(this.currentProjectId)
    if (!isCurrent) {
      return
    }
    this.running = false
    this.liveAssistant = null
    this.traceRow = null
    this.toolRows.clear()
    this.queued = []
    this.todos = []
    this.goalObjective = ''
    this.goalStatus = ''
    if (this.sessions.length === 0) {
      this.currentId = newSessionId()
      this.messages = []
      this.title = '新会话'
      await this.ensureAcpCurrentSession()
      return
    }
    const latest = this.sessions[0]
    this.currentId = latest.id
    this.messages = await this.store.load(latest.id)
    this.title = latest.title
    this.refreshTodos()
    this.refreshGoal()
  }

  /** Archive or restore a conversation; it only leaves the default list. */
  private async archiveSession(id: string, archived: boolean): Promise<void> {
    await this.store.setArchived(id, archived)
    await this.refreshSessionIndex()
    this.getUIContext().getPromptAction().showToast({
      message: archived ? '已归档，可在会话栏的「已归档」里找回' : '已取消归档',
      duration: 2000
    })
  }

  /**
   * Scan the cached transcripts for the rail's search box.
   *
   * Runs on every keystroke, so the guard matters: a slow scan for "h" must
   * not overwrite the results for "hello" that arrived later.
   */
  private async searchContent(query: string): Promise<void> {
    const term = query.trim()
    if (term.length === 0) {
      this.contentHits = []
      return
    }
    const hits = await this.store.searchContent(term, this.currentProjectId, 5)
    if (query.trim() !== term) {
      return
    }
    this.contentHits = hits
  }

  /** Archive or restore a batch; one index write per session, then one reload. */
  private async archiveMany(ids: string[], archived: boolean): Promise<void> {
    for (const id of ids) {
      await this.store.setArchived(id, archived)
    }
    await this.refreshSessionIndex()
    this.getUIContext().getPromptAction().showToast({
      message: archived ? `已归档 ${ids.length} 个会话` : `已取消归档 ${ids.length} 个会话`,
      duration: 2000
    })
  }

  /**
   * Delete a batch. Runs the same per-session cleanup as a single delete —
   * closing the server session, dropping the index row and the log dir — so a
   * bulk delete cannot leave half the state behind.
   */
  private async deleteMany(ids: string[]): Promise<void> {
    let removed = 0
    for (const id of ids) {
      if (id === this.currentId && this.running) {
        continue
      }
      await this.deleteSession(id)
      removed++
    }
    this.getUIContext().getPromptAction().showToast({
      message: `已删除 ${removed} 个会话`,
      duration: 2000
    })
  }

  /** Pin or unpin a conversation; the rail re-sorts immediately. */
  private async pinSession(id: string, pinned: boolean): Promise<void> {
    await this.store.setPinned(id, pinned)
    await this.refreshSessionIndex()
    this.getUIContext().getPromptAction().showToast({
      message: pinned ? '已置顶' : '已取消置顶',
      duration: 1600
    })
  }

  /**
   * Rename one conversation locally: index row, cached message blob and —
   * when it is the open one — the live header. The durable server log keeps
   * its id; dsh re-derives nothing from the local title.
   */
  private async renameSession(id: string, title: string): Promise<void> {
    const name = title.trim()
    if (name.length === 0) {
      return
    }
    await this.store.rename(id, name)
    this.sessions = await this.store.list(this.currentProjectId)
    if (id === this.currentId) {
      this.title = name
    }
  }

  /** Best-effort removal of the durable log dir dsh keeps per session id. */
  private deleteSessionLogs(id: string): void {
    if (this.context === null) {
      return
    }
    const root = `${this.context.filesDir}/dsh-home/sessions`
    try {
      if (!fs.accessSync(root)) {
        return
      }
      const slugs = fs.listFileSync(root)
      for (const slug of slugs) {
        try {
          const target = `${root}/${slug}/${id}`
          if (fs.accessSync(target)) {
            fs.rmdirSync(target)
          }
        } catch (error) {
          // Keep scanning; the log may sit under another slug.
        }
      }
    } catch (error) {
      // No readable sessions root — nothing durable to clean.
    }
  }

  /**
   * Resolve a chat file reference to a real sandbox path.
   *
   * The transcript only carries what the model typed, and that path is
   * relative to whichever cwd the *runtime* session had — which is not always
   * the project the user is looking at now (sessions outlive project
   * switches, and older turns predate the current project). So every
   * plausible root is probed and the first existing file wins; a miss still
   * returns the most likely path so the viewer can show it verbatim.
   */
  /**
   * Which project a resolved path belongs to, or '' when it is the open one.
   *
   * A reference that falls through to a sibling project still opens — that is
   * deliberate (a path pasted from an older conversation should work) — but
   * the chip names the owner so the conversation never looks like it produced
   * a file that actually lives elsewhere.
   */
  private foreignProjectOf(resolved: string): string {
    if (resolved.length === 0) {
      return ''
    }
    const current = this.workspaceOf(this.currentProjectId)
    if (current.length > 0 && (resolved === current || resolved.startsWith(`${current}/`))) {
      return ''
    }
    for (const project of this.projects) {
      const root = this.workspaceOf(project.id)
      if (root.length > 0 && (resolved === root || resolved.startsWith(`${root}/`))) {
        return project.name
      }
    }
    // Runtime state (session logs, snapshots) is not an artifact of any project.
    if (this.context !== null) {
      const runtime = `${this.context.filesDir}/dsh-home`
      if (resolved === runtime || resolved.startsWith(`${runtime}/`)) {
        return ''
      }
    }
    // A bound external directory, or the sandbox root itself.
    return '其他目录'
  }

  private resolveFile(ref: FileRef): string {
    const candidates = this.candidatePaths(ref.path)
    for (const path of candidates) {
      try {
        if (fs.accessSync(path)) {
          return path
        }
      } catch (error) {
        // Not under this root; keep probing.
      }
    }
    // Nothing resolved: return '' rather than the first candidate. Handing back
    // a path we know is absent made the viewer blame the file instead of the
    // lookup, which is the "文件不存在" that showed for files that do exist.
    return ''
  }

  /**
   * Absolute paths pass through; relative ones fan out over known roots.
   *
   * The current project's workspace comes first and is the only root treated
   * as authoritative. Other projects and the sandbox root stay as a last
   * resort so a reference pasted from an older conversation still opens, but
   * `resolveFile` reports which root won (see `resolveFileIn`), because a hit
   * outside the open project is not the same file the user meant.
   */
  private candidatePaths(raw: string): string[] {
    const out: string[] = []
    if (this.context === null) {
      return out
    }
    let path = raw.trim()
    if (path.startsWith('file://')) {
      path = path.substring('file://'.length)
    }
    while (path.startsWith('./')) {
      path = path.substring(2)
    }
    if (path.startsWith('/')) {
      out.push(path)
      return out
    }
    const home = path.startsWith('~/') ? path.substring(2) : ''
    const relative = home.length > 0 ? home : path
    const roots: string[] = []
    const current = this.workspaceOf(this.currentProjectId)
    if (current.length > 0) {
      roots.push(current)
    }
    roots.push(ProjectStore.workspaceDir(this.context, ProjectStore.DEFAULT_ID))
    for (const project of this.projects) {
      roots.push(this.workspaceOf(project.id))
    }
    roots.push(this.context.filesDir)
    const seen = new Set<string>()
    for (const root of roots) {
      if (root.length === 0 || seen.has(root)) {
        continue
      }
      seen.add(root)
      out.push(`${root}/${relative}`)
      // A reference from inside a clone is repo-relative (`docs/STATUS.md`)
      // while the file lives at `repos/<slug>/docs/STATUS.md`. The git tool
      // owns that one level of layout, so expanding it is deterministic — and
      // without it every reference into a cloned repo looked like a missing
      // file (「它不在当前项目的可访问目录内」for a file that was right there).
      for (const candidate of this.repoCandidates(root, relative)) {
        out.push(candidate)
      }
    }
    return out
  }

  /** `<root>/repos/<slug>/<relative>` for every cloned repo under this root. */
  private repoCandidates(root: string, relative: string): string[] {
    const out: string[] = []
    const repos = `${root}/repos`
    let names: string[] = []
    try {
      names = fs.listFileSync(repos)
    } catch (error) {
      // No repos/ under this root: nothing to expand.
      return out
    }
    for (const name of names) {
      const dir = `${repos}/${name}`
      try {
        if (!fs.statSync(dir).isDirectory()) {
          continue
        }
      } catch (error) {
        continue
      }
      out.push(`${dir}/${relative}`)
    }
    return out
  }

  /** Open a workspace file referenced from chat in the full-screen cover. */
  private openFile(ref: FileRef): void {
    const path = this.resolveFile(ref)
    if (path.length === 0) {
      // Say why nothing opened. A silent no-op reads as a broken button.
      this.getUIContext().getPromptAction().showToast({
        message: `找不到「${ref.name}」：它不在当前项目的可访问目录内。`,
        duration: 2600
      })
      return
    }
    this.viewerPath = path
    this.viewerName = ref.name
    this.showViewer = true
  }

  private currentProjectName(): string {
    for (const project of this.projects) {
      if (project.id === this.currentProjectId) {
        return project.name
      }
    }
    return ProjectStore.DEFAULT_NAME
  }

  /** Switch category: park the current conversation, then load the target's. */
  private async selectProject(id: string): Promise<void> {
    if (id === this.currentProjectId) {
      return
    }
    await this.persist()
    this.currentProjectId = id
    await this.projectStore.saveLastSelected(id)
    this.sessions = await this.store.list(id)
    await this.restoreLatest()
    await this.ensureAcpCurrentSession()
  }

  private async createProject(name: string): Promise<void> {
    if (this.context === null) {
      return
    }
    const project = await this.projectStore.create(this.context, name)
    this.projects = await this.projectStore.list()
    await this.selectProject(project.id)
  }

  private async renameProject(id: string, name: string): Promise<void> {
    await this.projectStore.rename(id, name)
    this.projects = await this.projectStore.list()
  }

  /**
   * Delete a project: its sessions move to the default category (their
   * runtime logs and workspace files stay untouched) and the strip falls
   * back to default when the removed one was active.
   */
  private async deleteProject(id: string): Promise<void> {
    if (id === ProjectStore.DEFAULT_ID) {
      return
    }
    if (id === this.currentProjectId) {
      await this.persist()
    }
    await this.store.reassignProject(id, ProjectStore.DEFAULT_ID)
    await this.projectStore.remove(id)
    this.projects = await this.projectStore.list()
    if (this.currentProjectId === id) {
      this.currentProjectId = ProjectStore.DEFAULT_ID
      await this.projectStore.saveLastSelected(ProjectStore.DEFAULT_ID)
      this.sessions = await this.store.list(ProjectStore.DEFAULT_ID)
      await this.restoreLatest()
    }
  }

  private async togglePlugin(id: string, enabled: boolean): Promise<void> {
    if (this.context === null) {
      return
    }
    await PluginConfig.setDisabled(this.context, id, !enabled)
    this.pluginRows = PluginCatalog.rows(PluginConfig.disabled, PluginConfig.pythonEnabled)
  }

  private async saveSettings(key: string, model: string, gitToken: string): Promise<void> {
    if (this.context === null) {
      return
    }
    await AppConfig.save(this.context, key, model, gitToken)
    // ACP/ohos runs the credentials-live plugin: the staged key hot-publishes
    // within ~2s. SDK keeps the boot-frozen env; only a restart picks it up.
    this.getUIContext().getPromptAction().showToast({
      message: this.host.isAcp() ? '已保存，新密钥即将生效' : '已保存，重启应用后生效',
      duration: 2000
    })
    this.showSettings = false
  }

  private refreshProxyLine(): void {
    ProxyProbe.local().then((url) => {
      this.proxyLine = url.length === 0 ? '直连（未配置系统代理）' : `经系统代理 ${url}`
    }).catch(() => {
      this.proxyLine = '直连（读取系统代理失败）'
    })
  }

  private refreshDiagnostics(): void {
    if (this.context === null) {
      return
    }
    this.refreshProxyLine()
    const lines: string[] = []
    lines.push(`phase: ${this.phase}`)
    lines.push(`detail: ${this.detail}`)
    lines.push(`server: ${this.host.isAcp() ? this.host.acp.getServerInfo() : this.host.client.getServerInfo()}`)
    lines.push(`profile: ${AppConfig.profile} (${AppConfig.permissionMode})`)
    // Whether git can reach GitHub is the question a demo actually asks, so
    // answer it here instead of leaving it to be discovered by a timeout.
    lines.push(`git network: ${this.proxyLine}`)
    lines.push(`crash: ${this.host.crashInfo()}`)
    // Card metrics belong here, not only in a script: the user should be able
    // to see whether the card brings opens without running `card-metrics.sh`.
    // Same ledger, same lines as the script (WidgetState.metricsLines).
    lines.push('--- card metrics ---')
    for (const line of WidgetState.metricsLines(this.context)) {
      lines.push(line)
    }
    const report = this.host.bridgeReport(this.context)
    // Keep the model probe line for the picker too: the list can only show
    // providers that answered, so the reason a provider is missing has to come
    // from here.
    for (const line of report.split('\n')) {
      if (line.indexOf('models:') >= 0) {
        this.modelDiagnostic = line.trim()
        break
      }
    }
    lines.push('--- boot report ---')
    lines.push(report)
    lines.push('--- local gate ---')
    lines.push(LocalGateCache.summary())
    lines.push('--- bridge ---')
    lines.push(this.host.bridgeStatus(this.context))
    lines.push('--- node log ---')
    for (const line of this.host.tail(120)) {
      lines.push(line)
    }
    this.diagnostics = lines.join('\n')
  }

  /**
   * Read the context ledger for the open session.
   *
   * The host plugin writes `<filesDir>/dsh-home/context-ledger.jsonl`; the
   * `.1` generation is included so a rotation mid-session does not blank the
   * panel. A missing file is the normal state before the first settled turn,
   * not an error — the panel's empty state explains it.
   */
  private loadContextLedger(): void {
    this.contextRecords = []
    this.contextEvents = []
    this.contextSteps = []
    const context = this.context
    if (context === null) {
      return
    }
    const current = `${context.filesDir}/dsh-home/context-ledger.jsonl`
    const previous = `${current}.1`
    const parts: string[] = []
    try {
      if (fs.accessSync(previous)) {
        parts.push(fs.readTextSync(previous))
      }
    } catch (error) {
      // A torn previous generation is skipped; the current one may still parse.
    }
    try {
      if (fs.accessSync(current)) {
        parts.push(fs.readTextSync(current))
      }
    } catch (error) {
      // See above: an absent ledger is the pre-first-turn state.
    }
    const data = parseLedgerAll(parts.join('\n'))
    this.contextRecords = recordsFor(data.records, this.currentId)
    this.contextEvents = eventsFor(data.events, this.currentId)
    this.contextSteps = stepsFor(data.steps, this.currentId)
  }

  /**
   * Open one turn's receipt.
   *
   * The ledger is re-read first (a turn that just settled may still be in the
   * append queue) and the local traces are flattened once, so the overlay does
   * not deep-copy the whole message list through a @Prop.
   */
  private openTurn(turn: number): void {
    if (turn <= 0) {
      return
    }
    this.loadContextLedger()
    this.turnTraces = this.flattenTraces()
    this.contextTurn = turn
  }

  /**
   * Flatten the local tool traces into the marks the receipt joins by time.
   *
   * A turn's calls all hang off one assistant row (the host row is reset at
   * every turn end), so a flat list sorted by start time is enough: the join
   * places each call on the step whose window contains it.
   */
  private flattenTraces(): TraceMark[] {
    const marks: TraceMark[] = []
    for (const message of this.messages) {
      if (message.trace.length === 0) {
        continue
      }
      for (const entry of message.trace) {
        marks.push({
          name: entry.name,
          input: entry.input,
          output: entry.output,
          status: entry.status,
          at: entry.at,
          doneAt: entry.doneAt
        })
      }
    }
    marks.sort((a: TraceMark, b: TraceMark) => a.at - b.at)
    return marks
  }

  /** Open the panel with a fresh read; the ring is the only entry point. */
  private openContext(): void {
    // The panel is a mode change: the draft keeps its text, but the keyboard
    // must go or the lower cards sit underneath it.
    try {
      this.getUIContext().getFocusController().clearFocus()
    } catch (error) {
      // Focus APIs differ across API levels; the panel is usable either way.
    }
    this.loadContextLedger()
    this.showContext = true
    // The ledger append is queued off the settlement event; a turn that just
    // ended can still be in flight when the ring is tapped. One delayed read
    // closes that window without a timer running for the life of the panel.
    setTimeout(() => {
      if (this.showContext) {
        this.loadContextLedger()
      }
    }, 400)
  }

  /** The project summary when projectId carries a bound user directory. */
  private boundOf(projectId: string): ProjectSummary | null {
    for (const project of this.projects) {
      if (project.id === projectId && project.boundPath !== undefined && project.boundPath.length > 0) {
        return project
      }
    }
    return null
  }

  /** Bound user dir wins; otherwise the project's sandbox workspace. */
  private workspaceOf(projectId: string): string {
    if (this.context === null) {
      return ''
    }
    const bound = this.boundOf(projectId)
    if (bound !== null) {
      return bound.boundPath === undefined ? '' : bound.boundPath
    }
    return ProjectStore.workspaceDir(this.context, projectId)
  }

  /** Long-press "绑定用户目录": pick a folder, persist + activate the grant. */
  private async bindProjectDir(id: string): Promise<void> {
    if (this.context === null) {
      return
    }
    try {
      const granted = await DirGrant.grant(this.context)
      await this.projectStore.bindDir(id, granted.uri, granted.path, granted.label)
      this.projects = await this.projectStore.list()
      this.getUIContext().getPromptAction().showToast({
        message: `已绑定「${granted.label}」，该项目新会话将在该目录工作`,
        duration: 2500
      })
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({
        message: (error as Error).message,
        duration: 2500
      })
    }
  }

  /** Long-press "解绑用户目录": revoke the grant, fall back to the sandbox dir. */
  private async unbindProjectDir(id: string): Promise<void> {
    const bound = this.boundOf(id)
    if (this.context === null || bound === null) {
      return
    }
    try {
      const revoked = await DirGrant.revoke(bound.boundUri === undefined ? '' : bound.boundUri)
      if (!revoked) {
        // Fail closed: keeping the binding is honest, because the directory is
        // still authorized by the system and the agent may still reach it.
        this.getUIContext().getPromptAction().showToast({
          message: '系统授权撤销失败，绑定未解除；请重试，或到系统设置里撤销该目录授权',
          duration: 3000
        })
        return
      }
      await this.projectStore.unbindDir(id)
      this.projects = await this.projectStore.list()
      this.getUIContext().getPromptAction().showToast({
        message: '已解绑，该项目新会话将回到应用沙箱工作区',
        duration: 2500
      })
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({
        message: (error as Error).message,
        duration: 2500
      })
    }
  }

  @Builder
  settingsSheet() {
    SettingsSheet({
      usageSummary: this.usageSummary,
      initialKey: AppConfig.apiKey,
      initialGitToken: AppConfig.gitToken,
      modelDiagnostic: this.modelDiagnostic,
      initialModel: AppConfig.model,
      initialProfile: AppConfig.profile,
      initialPermission: AppConfig.permissionMode,
      initialAccent: AppConfig.accentId,
      initialAppearance: AppConfig.appearance,
      initialFontLevel: AppConfig.fontLevelId,
      diagnostics: this.diagnostics,
      pluginRows: this.pluginRows,
      onSave: (key: string, model: string, gitToken: string) => {
        void this.saveSettings(key, model, gitToken)
      },
      onProfileChange: (profile: string, permissionMode: string) => {
        void this.saveProfileChoice(profile, permissionMode)
      },
      onAccentChange: (id: string) => {
        void this.saveAccentChoice(id)
      },
      onEnableNotifications: () => {
        void this.enableNotifications()
      },
      onAppearanceChange: (mode: string) => {
        void this.saveAppearanceChoice(mode)
      },
      onFontLevelChange: (id: string) => {
        void this.saveFontLevelChoice(id)
      },
      onRefreshDiagnostics: () => this.refreshDiagnostics(),
      onResetPayload: () => {
        const context = getContext(this) as common.UIAbilityContext
        AppConfig.requestPayloadReset(context)
        this.diagnostics = '已标记重建运行时载荷；请彻底退出并重新打开应用（下次启动会重新解包，约 1–2 分钟）。'
      },
      onTogglePlugin: (id: string, enabled: boolean) => {
        void this.togglePlugin(id, enabled)
      }
    })
  }

  @Builder
  sessionsSheet() {
    SessionRail({
      sessions: this.sessions,
      currentId: this.currentId,
      projects: this.projects,
      currentProjectId: this.currentProjectId,
      onSelect: (id: string) => {
        void this.openSession(id)
      },
      onNew: () => {
        void this.newSession()
      },
      onDeleteSession: (id: string) => {
        void this.deleteSession(id)
      },
      onRenameSession: (id: string, title: string) => {
        void this.renameSession(id, title)
      },
      onSelectProject: (id: string) => {
        void this.selectProject(id)
      },
      onNewProject: (name: string) => {
        void this.createProject(name)
      },
      onRenameProject: (id: string, name: string) => {
        void this.renameProject(id, name)
      },
      onDeleteProject: (id: string) => {
        void this.deleteProject(id)
      },
      onBindProjectDir: (id: string) => {
        void this.bindProjectDir(id)
      },
      onUnbindProjectDir: (id: string) => {
        void this.unbindProjectDir(id)
      },
      onPinSession: (id: string, pinned: boolean) => {
        void this.pinSession(id, pinned)
      },
      onArchiveSession: (id: string, archived: boolean) => {
        void this.archiveSession(id, archived)
      },
      onArchiveMany: (ids: string[], archived: boolean) => {
        void this.archiveMany(ids, archived)
      },
      onDeleteMany: (ids: string[]) => {
        void this.deleteMany(ids)
      },
      contentHits: this.contentHits,
      onSearchContent: (query: string) => {
        void this.searchContent(query)
      }
    })
  }

  @Builder
  filesSheet() {
    FilesPanel({
      projectName: this.currentProjectName(),
      workspacePath: this.workspaceOf(this.currentProjectId),
      refreshTick: this.filesTick,
      onOpenFile: (path: string, name: string) => {
        const ref: FileRef = { path: path, name: name }
        this.openFile(ref)
      }
    })
  }

  @Builder
  viewerCover() {
    FileViewer({
      filePath: this.viewerPath,
      fileName: this.viewerName,
      onClose: () => {
        this.showViewer = false
      }
    })
  }

  build() {
    Stack() {
      if (this.phase !== BootPhase.READY) {
        BootView({
          phase: this.phase,
          detail: this.detail,
          onRetry: () => {
            void this.boot()
          },
          onShowDiagnostics: () => {
            this.refreshDiagnostics()
            this.showSettings = true
          },
          onOpenSettings: () => {
            this.refreshDiagnostics()
            this.showSettings = true
          }
        })
      } else {
        // Wrapper node for the viewer cover: bindContentCover must not share
        // a node with bindSheet (same-node binding breaks the full modal).
        Stack() {
          if (this.widthVp >= 840) {
            Row() {
              SessionRail({
                sessions: this.sessions,
                currentId: this.currentId,
                projects: this.projects,
                currentProjectId: this.currentProjectId,
                onSelect: (id: string) => {
                  void this.openSession(id)
                },
                onNew: () => {
                  void this.newSession()
                },
                onDeleteSession: (id: string) => {
                  void this.deleteSession(id)
                },
                onSelectProject: (id: string) => {
                  void this.selectProject(id)
                },
                onNewProject: (name: string) => {
                  void this.createProject(name)
                },
                onRenameProject: (id: string, name: string) => {
                  void this.renameProject(id, name)
                },
                onDeleteProject: (id: string) => {
                  void this.deleteProject(id)
                },
                onBindProjectDir: (id: string) => {
                  void this.bindProjectDir(id)
                },
                onUnbindProjectDir: (id: string) => {
                  void this.unbindProjectDir(id)
                },
                onPinSession: (id: string, pinned: boolean) => {
                  void this.pinSession(id, pinned)
                },
                onArchiveSession: (id: string, archived: boolean) => {
                  void this.archiveSession(id, archived)
                },
                onArchiveMany: (ids: string[], archived: boolean) => {
                  void this.archiveMany(ids, archived)
                },
                onDeleteMany: (ids: string[]) => {
                  void this.deleteMany(ids)
                },
                contentHits: this.contentHits,
                onSearchContent: (query: string) => {
                  void this.searchContent(query)
                }
              })
                .width(260)

              Divider().vertical(true).color($r('app.color.divider'))

              ChatView({
                messages: $messages,
                running: this.running,
                title: this.title,
                projectName: this.currentProjectName(),
                showModelPicker: this.showModelPicker,
                modelLabel: this.modelLabel,
                showEffortPicker: this.effortChoices.length > 0,
                effortLabel: this.effortLabel,
                canStop: this.host.isAcp(),
                shareText: this.shareText,
                attachPaths: this.attachPaths,
                queued: this.queuedTexts(),
                todos: this.todos,
                goalObjective: this.goalObjective,
                goalStatus: this.goalStatus,
                onSend: (text: string, attachPaths: string[]) => {
                  void this.send(text, attachPaths)
                },
                onNewSession: () => {
                  void this.newSession()
                },
                onOpenSettings: () => {
                  this.refreshDiagnostics()
                  this.showSettings = true
                },
                onOpenContext: () => this.openContext(),
                onOpenFiles: () => {
                  this.filesTick += 1
                  this.showFiles = true
                },
                onPickModel: () => {
                  this.showModelSheet = true
                },
                onPickEffort: () => {
                  this.showEffortSheet = true
                },
                onStop: () => this.stopAcp(),
                onDequeue: (index: number) => this.dequeueAt(index),
                onSendNow: () => this.sendQueuedNow(),
                onClearQueue: () => {
                  this.queued = []
                },
                onExport: () => {
                  void this.exportConversation()
                },
                onSearchFiles: (query: string) => this.searchWorkspaceFiles(query),
                onRegenerate: (messageId: string) => {
                  void this.regenerate(messageId)
                },
                onOpenFile: (ref: FileRef) => this.openFile(ref),
                onResolveFile: (ref: FileRef) => this.resolveFile(ref),
                onForeignProject: (resolved: string) => this.foreignProjectOf(resolved),
                onShareTextConsumed: () => {
                  this.shareText = ''
                },
                onRemoveAttachment: () => {
                  this.attachPaths = []
                },
                onPickImage: () => {
                  void this.pickImage()
                },
                onRollback: (messageId: string) => {
                  void this.rollbackTurn(messageId)
                },
                onFork: (messageId: string) => {
                  void this.forkFrom(messageId)
                }
              })
                .layoutWeight(1)
                .bindSheet($$this.showFiles, this.filesSheet(), {
                  height: SheetSize.LARGE,
                  dragBar: true,
                  showClose: false,
                  onDisappear: () => {
                    this.showFiles = false
                  }
                })
            }
            .width('100%')
            .height('100%')
          } else {
            Column() {
              ChatView({
                messages: $messages,
                running: this.running,
                title: this.title,
                projectName: this.currentProjectName(),
                showModelPicker: this.showModelPicker,
                modelLabel: this.modelLabel,
                showEffortPicker: this.effortChoices.length > 0,
                effortLabel: this.effortLabel,
                canStop: this.host.isAcp(),
                showSessionsEntry: true,
                shareText: this.shareText,
                attachPaths: this.attachPaths,
                queued: this.queuedTexts(),
                todos: this.todos,
                goalObjective: this.goalObjective,
                goalStatus: this.goalStatus,
                onSend: (text: string, attachPaths: string[]) => {
                  void this.send(text, attachPaths)
                },
                onNewSession: () => {
                  void this.newSession()
                },
                onOpenSettings: () => {
                  this.refreshDiagnostics()
                  this.showSettings = true
                },
                onOpenContext: () => this.openContext(),
                onOpenSessions: () => {
                  this.showSessions = true
                },
                onOpenFiles: () => {
                  this.filesTick += 1
                  this.showFiles = true
                },
                onPickModel: () => {
                  this.showModelSheet = true
                },
                onPickEffort: () => {
                  this.showEffortSheet = true
                },
                onStop: () => this.stopAcp(),
                onDequeue: (index: number) => this.dequeueAt(index),
                onSendNow: () => this.sendQueuedNow(),
                // Both ChatView call sites (wide and phone) must carry the same
                // callbacks: a missing one silently falls back to the component's
                // no-op default, which is how `/导出对话` and the `@` picker were
                // dead on phones while working on tablets.
                onClearQueue: () => {
                  this.queued = []
                },
                onExport: () => {
                  void this.exportConversation()
                },
                onSearchFiles: (query: string) => this.searchWorkspaceFiles(query),
                onRegenerate: (messageId: string) => {
                  void this.regenerate(messageId)
                },
                onOpenFile: (ref: FileRef) => this.openFile(ref),
                onResolveFile: (ref: FileRef) => this.resolveFile(ref),
                onForeignProject: (resolved: string) => this.foreignProjectOf(resolved),
                onShareTextConsumed: () => {
                  this.shareText = ''
                },
                onRemoveAttachment: () => {
                  this.attachPaths = []
                },
                onPickImage: () => {
                  void this.pickImage()
                },
                onRollback: (messageId: string) => {
                  void this.rollbackTurn(messageId)
                },
                onFork: (messageId: string) => {
                  void this.forkFrom(messageId)
                }
              })
              .bindSheet($$this.showFiles, this.filesSheet(), {
                height: SheetSize.LARGE,
                dragBar: true,
                showClose: false,
                onDisappear: () => {
                  this.showFiles = false
                }
              })
            }
            .width('100%')
            .height('100%')
            .bindSheet($$this.showSessions, this.sessionsSheet(), {
              height: SheetSize.LARGE,
              dragBar: true,
              showClose: false,
              onDisappear: () => {
                this.showSessions = false
              }
            })
          }
          // In-tree overlay, not bindContentCover: this Stack already owns the
          // viewer cover and its parent owns the settings sheet, and a node can
          // carry only one of those modals (same-node binding breaks the modal).
          if (this.showContext) {
            ContextPanel({
              records: this.contextRecords,
              events: this.contextEvents,
              steps: this.contextSteps,
              sessionTitle: this.title,
              onClose: () => {
                this.showContext = false
              },
              onRefresh: () => this.loadContextLedger(),
              onOpenTurn: (turn: number) => this.openTurn(turn)
            })

            if (this.contextTurn > 0) {
              TurnDetailPanel({
                records: this.contextRecords,
                events: this.contextEvents,
                steps: this.contextSteps,
                traces: this.turnTraces,
                turn: this.contextTurn,
                sessionTitle: this.title,
                onClose: () => {
                  this.contextTurn = 0
                }
              })
            }
          }
        }
        .bindContentCover($$this.showViewer, this.viewerCover(), {
          modalTransition: ModalTransition.DEFAULT,
          onDisappear: () => {
            this.showViewer = false
          }
        })
      }

      if (this.approvalVisible) {
        Column() {
          Column({ space: 12 }) {
            Text('工具请求审批')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
            Text(this.approvalText)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
            if (this.approvalDetail.length > 0) {
              Text(this.approvalDetail)
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .maxLines(6)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            if (this.approvalTarget.length > 0) {
              Text(this.approvalTarget)
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            }
            if (this.approvalReason.length > 0) {
              Text(`理由：${this.approvalReason}`)
                .fontSize(11)
                .fontColor($r('app.color.text_tertiary'))
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            if (this.approvalQueueNote.length > 0) {
              Text(this.approvalQueueNote)
                .fontSize(11)
                .fontColor($r('app.color.text_tertiary'))
            }
            Text('允许后本次工具改动将执行；拒绝则工具按失败处理。')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
            Row({ space: 10 }) {
              Button('拒绝')
                .layoutWeight(1)
                .backgroundColor($r('app.color.surface_muted'))
                .fontColor($r('app.color.text_primary'))
                .onClick(() => this.answerApproval(false))
              Button('允许')
                .layoutWeight(1)
                .onClick(() => this.answerApproval(true))
            }
            .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .padding(20)
          .width('86%')
          .constraintSize({ maxWidth: 460 })
          .borderRadius(16)
          .backgroundColor($r('app.color.background'))
          .shadow({ radius: 24, color: 'rgba(0,0,0,0.18)', offsetY: 8 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('rgba(0,0,0,0.4)')
      }

      if (this.firstRunVisible) {
        Column() {
          Column({ space: 12 }) {
            Text('选择运行模式')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
            Text('ACP 有流式回答、工具审批、纯 JS 搜索与密钥热更新；SDK 是兼容模式，搜索工具在设备上不可用。')
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
            Text('随时可在「设置 › 协议」里切换；之后切换需重启应用生效。')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
            Button('用 ACP（推荐）')
              .width('100%')
              .onClick(() => this.chooseFirstRun(AppConfig.PROFILE_ACP))
            Button('用 SDK')
              .width('100%')
              .backgroundColor($r('app.color.surface_muted'))
              .fontColor($r('app.color.text_primary'))
              .onClick(() => this.chooseFirstRun(AppConfig.PROFILE_SDK))
          }
          .alignItems(HorizontalAlign.Start)
          .padding(20)
          .width('86%')
          .constraintSize({ maxWidth: 460 })
          .borderRadius(16)
          .backgroundColor($r('app.color.background'))
          .shadow({ radius: 24, color: 'rgba(0,0,0,0.18)', offsetY: 8 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('rgba(0,0,0,0.4)')
      }

      if (this.showModelSheet) {
        Column() {
          Column({ space: 12 }) {
            Text('模型')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
            Scroll() {
              Column({ space: 4 }) {
                // Grouped by provider, as dsh-acp sends them. A flat list hid the
                // fact that choices come from different routes (and with several
                // providers configured, two models can share a name).
                ForEach(this.modelGroups(), (group: ModelGroupView) => {
                  Text(group.name)
                    .fontSize(11)
                    .fontColor($r('app.color.text_tertiary'))
                    .width('100%')
                    .padding({ top: 6 })
                  ForEach(group.choices, (choice: AcpModelChoice) => {
                    Row({ space: 8 }) {
                      Column({ space: 2 }) {
                        Text(choice.name)
                          .fontSize(14)
                          .fontColor($r('app.color.text_primary'))
                        if (choice.description.length > 0) {
                          Text(choice.description)
                            .fontSize(11)
                            .fontColor($r('app.color.text_tertiary'))
                        }
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      if (choice.value === this.currentModelValue) {
                        Text('当前')
                          .fontSize(11)
                          .fontColor(this.accent)
                      }
                    }
                    .width('100%')
                    .padding({ top: 8, bottom: 8 })
                    .onClick(() => {
                      void this.pickModel(choice)
                    })
                  }, (choice: AcpModelChoice) => choice.value)
                }, (group: ModelGroupView) => group.id)
              }
              .width('100%')
            }
            .constraintSize({ maxHeight: 360 })
            .width('100%')
            Text('选项列表来自服务端实时返回；切换后部分选项可能不再可用。')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .padding(20)
          .width('86%')
          .constraintSize({ maxWidth: 460 })
          .borderRadius(16)
          .backgroundColor($r('app.color.background'))
          .shadow({ radius: 24, color: 'rgba(0,0,0,0.18)', offsetY: 8 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('rgba(0,0,0,0.4)')
        .onClick(() => {
          this.showModelSheet = false
        })
      }

      if (this.showEffortSheet) {
        Column() {
          Column({ space: 12 }) {
            Text('思考深度')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
            Scroll() {
              Column({ space: 4 }) {
                ForEach(this.effortChoices, (choice: AcpModelChoice) => {
                  Row({ space: 8 }) {
                    Column({ space: 2 }) {
                      Text(this.effortName(choice))
                        .fontSize(14)
                        .fontColor($r('app.color.text_primary'))
                      if (choice.description.length > 0) {
                        Text(choice.description)
                          .fontSize(11)
                          .fontColor($r('app.color.text_tertiary'))
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (choice.value === this.currentEffortValue) {
                      Text('当前')
                        .fontSize(11)
                        .fontColor(this.accent)
                    }
                  }
                  .width('100%')
                  .padding({ top: 8, bottom: 8 })
                  .onClick(() => {
                    void this.pickEffort(choice)
                  })
                }, (choice: AcpModelChoice) => choice.value)
              }
              .width('100%')
            }
            .constraintSize({ maxHeight: 360 })
            .width('100%')
            Text('思考深度由所选模型决定；切换模型后列表可能变化，甚至消失（有的模型不支持）。')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .padding(20)
          .width('86%')
          .constraintSize({ maxWidth: 460 })
          .borderRadius(16)
          .backgroundColor($r('app.color.background'))
          .shadow({ radius: 24, color: 'rgba(0,0,0,0.18)', offsetY: 8 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('rgba(0,0,0,0.4)')
        .onClick(() => {
          this.showEffortSheet = false
        })
      }
      // Hidden 1×1 WebView for the on-device Python runtime. The page stays
      // mounted after boot so the file bridge is always answerable; Pyodide
      // itself loads on the first python_run.
      if (this.phase === BootPhase.READY && PluginConfig.pythonEnabled) {
        PythonHost()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const width = Number(newValue.width)
      if (!Number.isNaN(width)) {
        this.widthVp = width
      }
    })
    .bindSheet($$this.showSettings, this.settingsSheet(), {
      // LARGE renders as roughly half the window on this tablet, which is not
      // enough for the settings list — the save row ended up past the bottom
      // edge and the sheet refused to scroll, so it could not be reached at
      // all. 92% leaves the drag bar and the sheet's own padding intact while
      // giving the content room.
      height: '92%',
      dragBar: true,
      onDisappear: () => {
        this.showSettings = false
      }
    })
  }
}
