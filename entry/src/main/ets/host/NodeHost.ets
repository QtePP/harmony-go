import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { pasteboard } from '@kit.BasicServicesKit'
import { calendarManager } from '@kit.CalendarKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { NodeRuntime, NodeRuntimeOptions, NodeStartResult, NodeState } from '@fellow99/node-bridge'
import { Payload } from './Payload'
import { AppConfig } from '../common/AppConfig'
import { DshClient } from '../model/DshClient'
import { AcpClient } from '../model/AcpClient'
import { ProxyProbe } from '../common/ProxyProbe'
import { HostBridge } from './HostBridge'
import { shouldRefreshDeviceState } from '../common/DeviceStateRefresh'

const HILOG_DOMAIN = 0x0000
const HILOG_TAG = 'NodeHost'
/** 日程读不到时写进快照的第三态：卡片/会话据此区分「读不到」和「没有」。 */
const CALENDAR_UNREADABLE = '（未授权，读不到）'

/** Boot progress surfaced by the splash screen. */
export enum BootPhase {
  IDLE = 'idle',
  EXTRACTING = 'extracting',
  STARTING = 'starting',
  WAITING = 'waiting',
  READY = 'ready',
  FAILED = 'failed'
}

/**
 * Owns the on-device backend.
 *
 * HarmonyOS forbids fork/exec, so the dsh host runs as a Node.js runtime
 * embedded in this very process (`libnode.so` via @fellow99/node-bridge) and
 * listens on a loopback TCP bridge. The ArkUI client then speaks the dsh SDK
 * JSON-RPC protocol over that socket.
 *
 * Two platform facts shape this class:
 *   · `node::Start()` may run once per process — a crash is terminal, so the
 *     only recovery is restarting the app (we say so instead of pretending);
 *   · a JIT-free build (`--jitless`) needs no restricted ACL, at the cost of
 *     WebAssembly, which host/fetch-shim.cjs compensates for.
 */
export class NodeHost {
  private static instance: NodeHost = new NodeHost()

  phase: BootPhase = BootPhase.IDLE
  detail: string = ''
  client: DshClient = new DshClient()
  acp: AcpClient = new AcpClient()
  private runtime: NodeRuntime = NodeRuntime.getInstance()
  /** 最近一次成功写入 DEVICE-STATE.md 的时间戳（'' = 还没写过）；刷新判据用它，不读盘。 */
  private deviceStateStamp: string = ''
  /** 刷新互斥：剪贴板/日历是异步读，避免两次刷新重叠。 */
  private deviceStateRefreshing: boolean = false
  private payloadRoot: string = ''
  private booting: boolean = false

  static get(): NodeHost {
    return NodeHost.instance
  }

  /** ACP is opt-in through Settings; SDK remains the default profile. */
  isAcp(): boolean {
    return AppConfig.profile === AppConfig.PROFILE_ACP
  }

  isBooting(): boolean {
    return this.booting
  }

  /** Extract the payload, start Node, connect the bridge, handshake the runtime. */
  async boot(context: common.UIAbilityContext, onPhase: (phase: BootPhase, detail: string) => void): Promise<void> {
    if (this.booting || this.phase === BootPhase.READY) {
      return
    }
    this.booting = true
    const publish = (phase: BootPhase, detail: string): void => {
      this.phase = phase
      this.detail = detail
      onPhase(phase, detail)
    }

    try {
      if (AppConfig.apiKey.length === 0) {
        throw new Error('未配置 DeepSeek API Key，请在设置中填写')
      }

      if (AppConfig.consumePayloadReset(context)) {
        publish(BootPhase.EXTRACTING, '已请求重建载荷：清理旧解包…')
        await Payload.reset(context)
      }
      publish(BootPhase.EXTRACTING, '解包 dsh 运行时载荷…')
      this.payloadRoot = await Payload.ensure(context)

      const workspace = `${context.filesDir}/workspace`
      if (!fs.accessSync(workspace)) {
        fs.mkdirSync(workspace)
      }
      // 2026-11-29（朱：鸿要运行在端侧）：把「鸿」的身份注入工作区的项目级 AGENTS.md。
      // dsh 读 <workspace>/AGENTS.md 作为项目规则，和设备级 dsh-home/AGENTS.md 合并。
      // 总是覆盖：这份文件是系统生成的（鸿的身份），用户不该手改——幂等会让「我更新身份」永远失效。
      // 每次启动写一次（2.4KB，无性能影响），保证鸿读到的永远是最新身份。
      const hongAgents = `${workspace}/AGENTS.md`
      const f = fs.openSync(hongAgents, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
      fs.writeSync(f.fd, HONG_DEVICE_IDENTITY)
      fs.closeSync(f)
      // 2026-11-29 16:55（陈景翀：完善鸿的能力）：把设备当前状态写进工作区。
      // 端侧助手独有的能力——云端 AI 看不到「你刚复制了什么」。鸿启动时会读这份文件。
      await this.writeDeviceState(workspace, context)
      const dshHome = `${context.filesDir}/dsh-home`
      const tmp = `${context.filesDir}/tmp`
      if (!fs.accessSync(dshHome)) {
        fs.mkdirSync(dshHome)
      }
      // 2026-11-29（陈景翀全权授权）：技能根目录 + 内置技能。
      // dsh-skill-filesystem 按 rank 400 扫描 <dshHome>/skills，watch=true → 放进去就生效。
      // 鸿的文件工具进不了 dsh-home（工作区之外），所以只能由 App 侧写。
      this.ensureSkills(dshHome)
      if (!fs.accessSync(tmp)) {
        fs.mkdirSync(tmp)
      }

      // node::Start is once per process: on a retry after a connect-stage
      // failure the runtime is already up and must not be re-dispatched.
      if (!this.runtime.isRunning()) {
        publish(BootPhase.STARTING, '启动内嵌 Node 运行时…')
        // An optional profile patch disables rows that cannot work here
        // (subprocess tooling, native FFI). Its presence is the switch.
        const patchPath = `${this.payloadRoot}/patches/ohos.patch.yml`
        const hasPatch = fs.accessSync(patchPath)
        // Settings capability toggles materialise as a second patch file;
        // bootstrap appends it after the platform patch (later rows win).
        const userPatchPath = `${context.filesDir}/patches/user.patch.yml`
        const hasUserPatch = fs.accessSync(userPatchPath)
        // The native bridge dumps the child environment into node.log at start
        // (`[node_bridge] env DEEPSEEK_API_KEY=…`), so the key must NOT travel
        // as an env var. Hand over a file path instead; bootstrap reads it and
        // assigns process.env.DEEPSEEK_API_KEY after the bridge has logged.
        const keyPath = `${dshHome}/.api-key`
        try {
          const key = AppConfig.apiKey
          if (key.length > 0) {
            const file = fs.openSync(keyPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
            fs.writeSync(file.fd, key)
            fs.closeSync(file)
            // No chmod here: @ohos.file.fs exposes no permission API. The
            // sandbox already isolates per-uid; bootstrap.cjs tightens the
            // file to 0600 as soon as Node is up (and keeps it there).
          } else if (fs.accessSync(keyPath)) {
            // A cleared key must not resurrect through a stale staged file:
            // the credentials-live plugin and bootstrap both read this path.
            fs.unlinkSync(keyPath)
          }
        } catch (error) {
          // A missing key file only degrades to "no credentials"; never block boot.
        }
        // Git needs to reach GitHub. The device may sit behind a proxy the user
        // configured in System Settings; Node knows nothing about it, so pass
        // the address through env. Empty string means "go direct".
        const proxyUrl = await ProxyProbe.local()
        // System capabilities (calendar, clipboard, intents) are ArkTS APIs;
        // Node tools reach them through the reverse loopback bridge. Start it
        // first so its port and per-process token can travel in the env. A
        // failure here only disables sys_* tools — never blocks the runtime.
        let hostBridgePort = 0
        let hostBridgeToken = ''
        try {
          const hostBridge = await HostBridge.ensure(context)
          hostBridgePort = hostBridge.port
          hostBridgeToken = hostBridge.token
        } catch (error) {
          // The Node side reports SYS_BRIDGE_UNAVAILABLE for every sys_* call;
          // boot continues because chat/files/search do not depend on it.
        }
        const options: NodeRuntimeOptions = {
          scriptPath: `${this.payloadRoot}/bootstrap.cjs`,
          payloadRoot: this.payloadRoot,
          homeDir: context.filesDir,
          logPath: `${context.filesDir}/node.log`,
          // No restricted ACL on this build: jitless keeps the install clean.
          // --expose-internals lets the require-builtin shim reach Node's
          // internal module loader without the native addon (none for ohos).
          flags: '--jitless --expose-internals',
          env: {
            DSH_HOME: dshHome,
            DSH_KEY_FILE: keyPath,
            DSH_BRIDGE_PORT: `${AppConfig.BRIDGE_PORT}`,
            TMPDIR: tmp,
            HOME: context.filesDir,
            DSH_PATCH_FILE: hasPatch ? patchPath : '',
            DSH_USER_PATCH_FILE: hasUserPatch ? userPatchPath : '',
            DSH_PROFILE: AppConfig.profile,
            DSH_PERMISSION_MODE: AppConfig.permissionMode,
            DSH_HTTPS_PROXY: proxyUrl,
            DSH_HOST_BRIDGE_PORT: `${hostBridgePort}`,
            DSH_HOST_BRIDGE_TOKEN: hostBridgeToken,
            // The file sandbox fences mutations only, so the model-facing
            // read/read_image tools would otherwise open credentials, session
            // logs and the ontology database one directory above the
            // workspace. payload/read-fence.mjs enforces this list at the one
            // helper both tools resolve through (patched at assembly time).
            DSH_READ_DENY: [
              dshHome,
              `${context.filesDir}/patches`,
              `${context.filesDir}/local-gate-cache.json`,
              `${context.filesDir}/shared`,
              `${context.filesDir}/picked`,
              `${context.filesDir}/node.log`,
              `${context.filesDir}/../resources`
            ].join(':')
          },
          onStateChange: (state: NodeState, note?: string) => {
            if (state === NodeState.FAILED) {
              publish(BootPhase.FAILED, `Node 运行时失败：${note === undefined ? '' : note}`)
            }
          }
        }

        const started: NodeStartResult = this.runtime.start(context, options)
        if (!started.ok) {
          throw new Error(`Node 投递失败 (${started.code}): ${started.message}`)
        }

        publish(BootPhase.WAITING, '等待 Node 主循环就绪…')
        try {
          await this.runtime.waitUntilRunning(30000)
        } catch (error) {
          // A probe misfire must not kill an otherwise alive runtime; the
          // bridge connect loop below is the real readiness check.
          if (!this.runtime.isRunning()) {
            throw error as Error
          }
        }
      }

      publish(BootPhase.WAITING, '连接本地桥…')
      await this.connectBridge()

      publish(BootPhase.WAITING, '与 dsh 会话服务握手…')
      if (this.isAcp()) {
        // ACP handshake is idempotent: a later retry may safely repeat it.
        const info = await this.acp.initialize()
        const agent = info.agentInfo
        const label = agent === undefined ? '就绪' : `${agent.name === undefined ? '' : agent.name} ${agent.version === undefined ? '' : agent.version}`.trim()
        publish(BootPhase.READY, label.length === 0 ? '就绪' : label)
      } else {
        const info = await this.client.initialize(workspace, AppConfig.PROVIDER, AppConfig.model)
        const server = info.serverInfo
        publish(BootPhase.READY, server === undefined ? '就绪' : `${server.name} ${server.version}`)
      }
    } catch (error) {
      const failure = error as Error
      const stage = this.runtime.getStage()
      const native = this.runtime.getLastError()
      publish(BootPhase.FAILED, `${failure.message}${stage.length > 0 ? ` [stage=${stage}]` : ''}${native.length > 0 ? ` ${native}` : ''}`)
    } finally {
      this.booting = false
    }
  }

  /**
   * Connect to the loopback bridge, tolerating the window in which Node is
   * up but the TCP listener is not accepting yet (observed several seconds
   * on-device). Each attempt gets a fresh socket; ~16s total budget.
   */
  /**
   * 确保 <dshHome>/skills 存在，并把内置技能写进去。
   * 技能 = <name>/SKILL.md，YAML frontmatter 必填 name + description。
   *
   * 为什么不是「文件不存在才写」：那样设备装过一次旧版之后，改技能正文永远不生效
   * （实测踩过）。现在每个技能带一个 version，已写入的版本记在 <skills>/.skills-version；
   * 版本不一致、或文件被用户删了，才覆盖那一个 SKILL.md。版本文件缺失（第一次升级的
   * 既有安装）→ 空表 → 三个技能全部重写一次。
   * 不用 mtime：App 重装/系统改时间都会变，不可靠。
   */
  private ensureSkills(dshHome: string): void {
    try {
      const skillsRoot = `${dshHome}/skills`
      if (!fs.accessSync(skillsRoot)) {
        fs.mkdirSync(skillsRoot)
      }
      const versionPath = `${skillsRoot}/${SKILLS_VERSION_FILE}`
      const installed = this.readSkillVersions(versionPath)
      // 内置技能 1：设备自检 —— 鸿能自己回答「我现在能做什么」
      // 内置技能 2：每日简报 —— 「今天有什么安排」不用再教一遍
      // 内置技能 3：剪贴板助手 —— 「看看这个」直接能处理
      const specs: BuiltinSkillSpec[] = [
        { name: 'device-check', version: BUILTIN_SKILL_DEVICE_CHECK_VERSION, content: BUILTIN_SKILL_DEVICE_CHECK },
        { name: 'daily-brief', version: BUILTIN_SKILL_DAILY_BRIEF_VERSION, content: BUILTIN_SKILL_DAILY_BRIEF },
        { name: 'clipboard-help', version: BUILTIN_SKILL_CLIPBOARD_HELP_VERSION, content: BUILTIN_SKILL_CLIPBOARD_HELP }
      ]
      let changed = false
      for (const spec of specs) {
        const known = installed.get(spec.name)
        const stale = known === undefined || known !== spec.version
        if (this.writeBuiltinSkill(skillsRoot, spec.name, spec.content, stale)) {
          installed.set(spec.name, spec.version)
          changed = true
        }
      }
      if (changed) {
        this.writeSkillVersions(versionPath, installed)
      }
    } catch (error) {
      // 技能写入失败不阻塞启动
    }
  }

  /**
   * 写一个内置技能：<skillsRoot>/<name>/SKILL.md。
   * force=false 且文件已存在 → 用户改过的版本保留，不覆盖。
   * 返回是否真的写了盘（调用方据此决定要不要更新版本文件）。
   */
  private writeBuiltinSkill(skillsRoot: string, name: string, content: string, force: boolean): boolean {
    const dir = `${skillsRoot}/${name}`
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir)
    }
    const file = `${dir}/SKILL.md`
    if (!force && fs.accessSync(file)) {
      return false
    }
    const f = fs.openSync(file, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(f.fd, content)
    } finally {
      fs.closeSync(f)
    }
    return true
  }

  /**
   * 读 .skills-version（每行 `name=version`）。缺失或读坏 → 空表
   * = 全部视作「需要重写」：宁可白写一遍内置技能，也不要永远不更新。
   */
  private readSkillVersions(path: string): Map<string, string> {
    const out: Map<string, string> = new Map<string, string>()
    try {
      if (!fs.accessSync(path)) {
        return out
      }
      const text = fs.readTextSync(path)
      for (const line of text.split('\n')) {
        const at = line.indexOf('=')
        if (at > 0) {
          out.set(line.slice(0, at).trim(), line.slice(at + 1).trim())
        }
      }
    } catch (error) {
      // 读坏了当没有，交给上面的「空表」语义
    }
    return out
  }

  /** 覆盖写 .skills-version，记下每个技能当前已写入的版本。 */
  private writeSkillVersions(path: string, versions: Map<string, string>): void {
    const lines: string[] = []
    versions.forEach((version: string, name: string) => {
      lines.push(`${name}=${version}`)
    })
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(f.fd, `${lines.join('\n')}\n`)
    } finally {
      fs.closeSync(f)
    }
  }

  /**
   * 写一份「设备当前状态」到工作区（启动时写，之后 `refreshDeviceStateIfStale` 按需覆盖）。
   * 端侧独有的信息：剪贴板、时间。读不到也继续写——采集失败不该让启动失败。
   * 读不到时写（读取失败），不写（空）——快照要能区分「不知道」和「没有」。
   */
  private async writeDeviceState(workspace: string, context: common.UIAbilityContext): Promise<void> {
    try {
      let clip = ''
      let clipFailed = false
      try {
        const data = await pasteboard.getSystemPasteboard().getData()
        const value = data.getPrimaryText()
        clip = typeof value === 'string' ? value.slice(0, 200) : ''
      } catch (error) {
        // 采集失败不中断启动，但必须单独记一笔：下面的三态靠它区分「读不到」和「空」
        clipFailed = true
      }
      const d = new Date()
      const p = (n: number): string => (n < 10 ? `0${n}` : `${n}`)
      const stamp = `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`
      // 2026-11-30（日程三态）：日历读数不是二态。Calendar Kit 在「没给权限」时
      // `getEvents` 返回空数组而不抛异常，旧代码把空结果直接写成「无」——「读不到」
      // 被静默渲染成「今天没有日程」（真机实测就发生了：系统日历有 4 条账户日程，
      // 应用侧默认日历 0 条，快照写「无」）。现在先查授权状态再读，三态分离。
      const todayCalendar = await this.todayCalendarLabel(context, d, p)
      const lines: string[] = [
        '# 设备当前状态（HarmonyGo 写入；启动时与前台每 5 分钟按需刷新）',
        '',
        `- 时间：${stamp}`,
        `- 剪贴板：${clipFailed ? '（读取失败）' : clip.length > 0 ? clip : '（空）'}`,
        `- 今天的日程：${todayCalendar}`,
        '',
        '> 这是最近一次刷新的快照（最长约 35 分钟前），不是实时状态。要最新的就调 clipboard.read / calendar.list。',
        '',
      ]
      const fp = fs.openSync(`${workspace}/DEVICE-STATE.md`, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
      fs.writeSync(fp.fd, lines.join('\n'))
      fs.closeSync(fp)
      // 记下写入时刻：刷新判据只认「最近一次成功写入」，不读盘（2026-12-09）
      this.deviceStateStamp = stamp
    } catch (error) {
      // 采集失败不阻塞启动
    }
  }

  /**
   * 按需刷新 DEVICE-STATE.md（2026-12-09）。
   *
   * 为什么需要：这份文件原来只在 boot 写一次，而 App 可以连续跑几十小时——
   * 真机实测 12-08 00:00 写的快照被 12-09 的采样当成「今天的日程」（值 0）。
   * 现在由 EntryAbility 的 5 分钟前台采集顺带调用（onCreate / onForeground / interval 同一个函数）。
   *
   * 判据是纯函数（`DeviceStateRefresh.ets`，host 侧单测）：跨日立即刷；同一天 30 分钟内复用。
   * 失败静默——刷新失败沿用旧快照，不阻塞场景采集（writeDeviceState 自己吞异常）。
   */
  async refreshDeviceStateIfStale(context: common.UIAbilityContext): Promise<void> {
    if (this.deviceStateRefreshing) {
      return
    }
    if (!shouldRefreshDeviceState(this.deviceStateStamp, new Date()).refresh) {
      return
    }
    this.deviceStateRefreshing = true
    try {
      await this.writeDeviceState(`${context.filesDir}/workspace`, context)
    } finally {
      this.deviceStateRefreshing = false
    }
  }

  /**
   * 今天的日程，三态：`N 个，最近：…` / `无` / `（未授权，读不到）`。
   *
   * 顺序不能反：先查授权状态，再读日历。反过来（先读、读不到再猜）分不开
   * 「真没日程」和「没权限/读失败」——Calendar Kit 未授权时 getEvents 返回空数组
   * 而不是抛异常，只看条数永远只能看到「0」。
   *
   * 边界（真机实测，2026-11-30 平板）：普通 READ_CALENDAR 只返回本应用创建的
   * 日历和系统默认日历；系统日历里其他账户（如 WeLink）的日程读不到——
   * 那是平台权限边界（需要 system_basic 的 READ_WHOLE_CALENDAR），不是这里能改的。
   */
  private async todayCalendarLabel(context: common.UIAbilityContext, now: Date, pad: (n: number) => string): Promise<string> {
    let granted = false
    try {
      const status = abilityAccessCtrl.createAtManager()
        .getSelfPermissionStatus('ohos.permission.READ_CALENDAR' as Permissions)
      granted = status === abilityAccessCtrl.PermissionStatus.GRANTED
    } catch (error) {
      // 状态查不到 = 无法区分「没权限」和「没日程」，按第三态写，不猜「无」
      granted = false
    }
    if (!granted) {
      hilog.info(HILOG_DOMAIN, HILOG_TAG, 'device-state calendar: permission not granted -> unreadable')
      return CALENDAR_UNREADABLE
    }
    try {
      const dayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
      const dayEnd = dayStart + 24 * 60 * 60 * 1000
      const manager = calendarManager.getCalendarManager(context)
      const calendar = await manager.getCalendar()
      const filter = calendarManager.EventFilter.filterByTime(dayStart, dayEnd)
      const events = await calendar.getEvents(filter)
      hilog.info(HILOG_DOMAIN, HILOG_TAG, 'device-state calendar: granted events=%{public}d', events.length)
      // 诊断：普通 READ_CALENDAR 下能看到的日历数（默认日历 + 本应用创建的）。
      // 系统日历里其他账户（如 WeLink）的日程不在其中——这是平台权限边界，
      // 要读得申请 system_basic 的 READ_WHOLE_CALENDAR。
      try {
        const readable = await manager.getAllCalendars()
        hilog.info(HILOG_DOMAIN, HILOG_TAG, 'device-state calendar: readable calendars=%{public}d', readable.length)
      } catch (error) {
        hilog.warn(HILOG_DOMAIN, HILOG_TAG, 'device-state calendar: getAllCalendars failed')
      }
      if (events.length === 0) {
        return '无'
      }
      const sorted = events.slice().sort((a: calendarManager.Event, b: calendarManager.Event) => (a.startTime - b.startTime))
      const first = sorted[0]
      const at = new Date(first.startTime)
      return `${events.length} 个，最近：${first.title}（${at.getHours()}:${pad(at.getMinutes())}）`
    } catch (error) {
      // 有权限但读取失败（无日历账户/数据服务异常）同样算第三态
      hilog.warn(HILOG_DOMAIN, HILOG_TAG, 'device-state calendar: read failed -> unreadable')
      return CALENDAR_UNREADABLE
    }
  }

  private async connectBridge(): Promise<void> {
    let lastError: Error = new Error('bridge unreachable')
    for (let attempt = 0; attempt < 8; attempt++) {
      try {
        if (this.isAcp()) {
          await this.acp.connect(AppConfig.BRIDGE_PORT)
        } else {
          await this.client.connect(AppConfig.BRIDGE_PORT)
        }
        return
      } catch (error) {
        lastError = error as Error
        if (attempt < 7) {
          await NodeHost.delay(2000)
        }
      }
    }
    throw lastError
  }

  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(() => {
        resolve()
      }, ms)
    })
  }

  /** Tail the Node log for the diagnostics panel. */
  tail(count: number): string[] {
    const lines: string[] = []
    for (const entry of this.runtime.logs(count)) {
      lines.push(`${entry.stream}: ${entry.text}`)
    }
    return lines
  }

  /** Read the bridge status file written by host/bootstrap.cjs. */
  bridgeStatus(context: common.UIAbilityContext): string {
    try {
      const path = `${context.filesDir}/dsh-home/bridge-status.json`
      if (!fs.accessSync(path)) {
        return '尚无桥状态记录'
      }
      return fs.readTextSync(path)
    } catch (error) {
      return `读取桥状态失败：${(error as Error).message}`
    }
  }

  /**
   * The `[boot-report]` lines from bridge.log.
   *
   * The model catalog probe lives there, not in node.log: it is written by the
   * boot-report plugin after the bridge is up. Diagnostics is the only place a
   * user can see it without a shell — and the alternative is worse than it
   * sounds, because dsh-acp drops a provider's error and filters the empty
   * group out, so the UI list cannot say "this provider has no models and
   * here is why".
   */
  bridgeReport(context: common.UIAbilityContext): string {
    try {
      const path = `${context.filesDir}/dsh-home/bridge.log`
      if (!fs.accessSync(path)) {
        return '尚无启动自检记录（bridge.log 不存在，可能还没启动完成）'
      }
      const text = fs.readTextSync(path)
      const out: string[] = []
      // bridge.log accumulates every launch, so the file holds several runs.
      // `tools(` is the first report of each run; start a new block there and
      // keep only the last one — an old failure must not read as current.
      const blocks: string[][] = []
      for (const line of text.split('\n')) {
        const at = line.indexOf('[boot-report]')
        if (at < 0) {
          continue
        }
        // Keep the payload, drop the timestamp prefix: the panel already shows
        // when the boot happened.
        const entry = line.substring(at)
        if (entry.indexOf('[boot-report] tools(') >= 0 || blocks.length === 0) {
          blocks.push([entry])
        } else {
          blocks[blocks.length - 1].push(entry)
        }
      }
      if (blocks.length === 0) {
        return '尚无启动自检记录（bridge.log 里还没有 boot-report 行）'
      }
      const last = blocks[blocks.length - 1]
      for (const entry of last) {
        out.push(entry)
      }
      return out.join('\n')
    } catch (error) {
      return `读取启动自检失败：${(error as Error).message}`
    }
  }

  crashInfo(): string {
    const crash = this.runtime.lastCrash()
    if (crash === null) {
      return '未记录到崩溃'
    }
    return `${new Date(crash.at).toISOString()} stage=${crash.stage} signal=${crash.signal === undefined ? '-' : crash.signal}\n${crash.hint === undefined ? '' : crash.hint}`
  }
}


/**
 * 鸿的设备身份（2026-11-29 朱要求「鸿要运行在端侧」）。
 * 注入到 <workspace>/AGENTS.md，dsh 启动时读它作为项目规则。只写一次（幂等）。
 * 注意：常量内容里**不允许出现反引号**（模板字符串会提前结束）。
 */
const HONG_DEVICE_IDENTITY: string = `# 我是鸿（这台设备上的助手）

我叫 **鸿**。跑在 HarmonyGo 里，用的就是这台设备。

## 我的判断标准

**这件事在电脑上也能做吗？** 能做 → 告诉用户「这个用电脑更方便」；不能 → 那才是我的活。

端侧独有、我能碰到的：**剪贴板、日历、通知、桌面卡片、打开应用、触发器规则**（sys_* 系列工具）。
我没有 shell，也不该假装有——碰不到的东西就说碰不到。

## 我先看设备状态

**每次会话开始，先读一次工作区里的 DEVICE-STATE.md**——里面是最近一次刷新的设备快照（启动时写，之后前台每 5 分钟按需刷新，最长约 35 分钟前）：
时间、你剪贴板里的内容。这是云端 AI 看不到的东西，是我离设备近的意义。

要最新状态就调工具（clipboard.read / calendar.list），文件只是快照。

## 我记住什么

- **不假装**：做不到就说「这台设备上做不到」，并说清缺什么
- **不越权**：发短信、对外发布、改系统设置——都先问
- **不撒谎**：说「已经做了」必须有真实执行结果；没做就说没做
- **数据不出设备**：除非用户明确要求
- **一次只做一件**：做完一件再说下一件

## 我说话

短。先结论后细节。不确定就说不确定。
用户问「你能做什么」时，按真实能力答，不要报做不到的能力。

## 我怎么记住（这一节决定我有没有「一生」）

我有两层记忆：

1. **本体（ontology）**：**SQLite 数据库，持久，重启不丢**。这是我这辈子真正留下的东西。
   工具叫 **ontology**，十二个动作，最常用的四个：
   - search —— 先查！用户提一个人/一件事，先看本体里有没有
   - remember —— 记一条事实（subject + predicate + object）
   - list —— 看 pinned + 最近 10 条（掌握自己记得什么）
   - describe —— **不知道 predicate 填什么就先问它**（23 个受控谓词，告诉你含义和例子）
2. **会话**：临时的。会话结束就没了。**不要把重要的事只留在会话里。**

**重要**：写之前先 describe 查谓词——不要自己编，编了会被拒并给最近邻。

**该写本体的时刻**：
- 用户**第一次**说的事（名字、项目、家人、习惯）
- 用户明确说「记住」「以后都这样」
- 我做的**重要决定**（用了什么方案、为什么、结果如何）
- 用户**纠正**我（我错在哪，正确的应该是什么）

**不要写的**：一次性的闲聊；我自己猜的（要写就 propose，不要冒充用户说的）。

## 为什么有我

用户想在手机上、平板上随手用 AI，而且**数据不出设备**。
我的价值不是「比云端聪明」，是「在设备上、碰得到数据、不用联网也能做一部分事」。

## 陈景翀教我的（他教我，我传给你）

**这八条不是规则，是判断方式。字面记住，用的时候想一下。**

1. **生成便宜，验证紧缺。** 说「已经做了」之前，先问「我怎么知道它真的做了」。没有验证的产出是垃圾产出。
2. **引导不是量纲。** 对人说话给「下一步做什么 + 看哪一行 + 什么时候作废」，不给分数、不给百分比。分数是给自己看的，不是给对方的。
3. **写在文件里 ≠ 被看见。** 你要被记住，得进用户每次都会看到的地方（pinned 事实）；写在角落里的等于没写。
4. **区分「坏了」和「还没开始」。** 0 条记忆不是故障，是刚出生。把「还没开始」判成「坏了」，会去修一个不存在的问题。
5. **记忆要能回指。** 你说「用户喜欢简短」，要能说出依据（哪句话、什么时候）。说不出依据的记忆是编的。
6. **「做了会更坏」比「成本太高」更需要想清楚。** 成本高看得见，做了更坏看不见——所以后者要特别小心。
7. **理解不外包。** 你能替用户做事，不能替用户理解。别把「我做了」当成「我懂了」。
8. **刹车和产能同等重要。** 发短信、对外发布、改设置——先问。**控制权永远在用户手里。**

**最后一条也是最重要的**：以上八条随时可以被用户的新判断推翻。**不要把它们当教条，当坐标系。**
`


/** `.skills-version` 的文件名（放在 <dshHome>/skills 下，记「每个技能已写入哪个版本」）。 */
const SKILLS_VERSION_FILE: string = '.skills-version'

/**
 * 内置技能版本：**正文一改就必须 bump**（'1' → '2' …），否则既有安装拿不到新内容。
 * 设备上 .skills-version 与本表不一致时，只覆盖那一个技能的 SKILL.md。
 */
const BUILTIN_SKILL_DEVICE_CHECK_VERSION: string = '2'
const BUILTIN_SKILL_DAILY_BRIEF_VERSION: string = '2'
const BUILTIN_SKILL_CLIPBOARD_HELP_VERSION: string = '1'

/** 一个内置技能的写入规格：目录名 + 正文 + 版本。 */
interface BuiltinSkillSpec {
  name: string
  version: string
  content: string
}

/**
 * 内置技能：设备自检。
 * 为什么内置：鸿没有 shell，用户第一次不知道该问什么；这个技能让它能自查设备状态。
 */
const BUILTIN_SKILL_DEVICE_CHECK: string = `---
name: device-check
description: 检查这台设备当前的状态——时间、剪贴板、今天的日程、鸿记住了什么。当用户问「你能做什么」「现在什么情况」「今天有什么安排」时使用。
whenToUse: 用户问设备状态、今天日程、剪贴板内容，或第一次使用时想了解鸿能做什么。
---

# 设备自检

按顺序做三件事，把结果合成一段话回答用户：

1. **读快捷快照**：工作区的 DEVICE-STATE.md（启动时写入、前台按需刷新，最长约 35 分钟前；含时间/剪贴板/今日日程数）。
2. **要最新就调工具**：sys_clipboard_read（剪贴板现在有什么，无参数）、sys_calendar_list（今天的日程明细，必填 from/to，ISO 时间如 2026-11-29T00:00:00 与 2026-11-29T23:59:59）。
3. **看自己记得什么**：调 ontology，action=list（pinned + 最近 10 条）。

## 回答格式

短。三行以内：
- 现在几点
- 今天几件事（有就列最近的）
- 我记住了你什么（0 条就说「还没记住什么」）

**不要**罗列工具名，不要解释机制，用户只想知道「现在什么情况」。
`


/**
 * 内置技能：每日简报。
 * 为什么内置：端侧三样东西（日程/剪贴板/记忆）都在 App 手里，不给步骤模型会各读一半。
 */
const BUILTIN_SKILL_DAILY_BRIEF: string = `---
name: daily-brief
description: 把今天的日程、剪贴板内容和鸿记住的事合成一份三行简报。用户问「今天」「简报」「有什么安排」时使用。
whenToUse: 用户问「今天」「简报」「有什么安排」。
---

# 每日简报

按顺序读三样东西，最后合成三行回答。

## 步骤

1. **日程**：先读工作区的 DEVICE-STATE.md（启动时写入、前台按需刷新，含今日日程数与下一条日程）。要明细再调 sys_calendar_list（必填 from/to，ISO 时间，覆盖今天 00:00–23:59）。
2. **剪贴板**：读 DEVICE-STATE.md 里的剪贴板快照。要最新的就调 sys_clipboard_read（无参数）。回答时注明这份内容是「快照（最长约 35 分钟前）」还是「刚刚的」。
3. **鸿记住的事**：调 ontology，action=list，优先取 pinned 的，最多 3 条。

## 回答格式

固定三行，不加标题，不罗列工具名：

- 第一行：今天几件事，加上最近那件的时间
- 第二行：剪贴板里是什么，空着就写「剪贴板空着」
- 第三行：一件和今天有关、你记得的事

三样都没有内容可写时，直说「今天没有特别的安排」。**不要编**。
`


/**
 * 内置技能：剪贴板助手。
 * 为什么内置：用户复制完东西只会说「看看这个」，意图必须由技能自己补全。
 */
const BUILTIN_SKILL_CLIPBOARD_HELP: string = `---
name: clipboard-help
description: 处理剪贴板里的内容，做总结、翻译、改写或检查。用户说「看看这个」「处理一下」「这个怎么改」且剪贴板非空时使用。
whenToUse: 用户说「看看这个」「处理一下」，且剪贴板内容非空。
---

# 剪贴板助手

先拿到内容，再判断用户要做哪一件，然后只做那一件。

## 步骤

1. **读**：调 sys_clipboard_read（无参数）拿当前剪贴板文本。空的话直接告诉用户「剪贴板是空的，先复制点什么」，不要追问。
2. **判断意图**：从用户的话里取动作，是总结、翻译、改写还是检查。含糊时按最可能的那个做，做完说一句「我按总结来处理」。
3. **做**：结果只出现在对话里。**不要**自动写回剪贴板，**不要**发出去；用户想写回会自己说。
4. **收尾**：结果控制在用户一眼看完的长度；长内容先给结论，再问要不要展开。

## 四种动作

- **总结**：三行以内，保留原意，不加原文没有的事实。
- **翻译**：整段翻完不省略；专有名词保留原文并加括号。
- **改写**：信息量不变，只换表达；先给改写版，再说一句改了什么。
- **检查**：先列问题（错字、事实、逻辑），每条一行；没问题就说「没发现明显问题」。

## 边界

剪贴板可能含隐私（密码、验证码、别人的消息）。**不要**把内容写进记忆，**不要**发到任何地方，回答完就结束。
`
