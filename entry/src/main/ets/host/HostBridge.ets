import { abilityAccessCtrl, common, Permissions, Want } from '@kit.AbilityKit'
import { socket } from '@kit.NetworkKit'
import { pasteboard, BusinessError } from '@kit.BasicServicesKit'
import { calendarManager } from '@kit.CalendarKit'
import { Environment, fileIo as fs, fileUri, picker } from '@kit.CoreFileKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { Notify } from '../common/Notify'
import { contact } from '@kit.ContactsKit'
import { util } from '@kit.ArkTS'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { ImportFiles, ImportedFile } from '../common/ImportFiles'

/**
 * HostBridge — the reverse channel: Node tools call ArkTS system APIs.
 *
 * The existing bridge (127.0.0.1:4517) is ArkTS → Node: the UI speaks JSON-RPC
 * to the embedded dsh runtime. System capabilities live on the *other* side of
 * that line — calendar, clipboard, intents are ArkTS APIs — so a tool that runs
 * inside Node has no way to reach them. This class is that missing direction:
 * a second loopback listener, JSON per line, owned by the app process.
 *
 * Contract:
 *   request   {"id":"…","token":"…","method":"calendar.add","params":{…}}
 *   response  {"id":"…","ok":true,"result":{…}}
 *             {"id":"…","ok":false,"error":{"code":"…","message":"…"}}
 *
 * Trust: listen on 127.0.0.1 only, and every request must carry the token this
 * process generated at boot (handed to Node through its environment). The port
 * is picked at runtime because 4518 may already be taken by another feature;
 * the chosen port and a structured error both travel back to Node via env, so
 * a tool can explain "bridge unavailable" instead of hanging.
 *
 * Failure policy: every handler returns a structured error. A system API that
 * throws (permission denied, no calendar account, target app missing) must not
 * take the app down — the model gets a code it can explain to the user.
 */

const DOMAIN = 0x0000
const TAG = 'HostBridge'
const HOST = '127.0.0.1'
const FIRST_PORT = 4518
const PORT_ATTEMPTS = 4
/** Reject absurd frames instead of buffering a runaway client. */
const MAX_LINE_BYTES = 1024 * 1024

/** 一次挑选（文件/照片）的条数上限。 */
const MAX_PICK_FILES = 20
/** 一次列目录返回的条数上限。 */
const MAX_LIST_ITEMS = 50
/** 导入文件的保留期：超过就在下一次导入时清掉（按批次目录）。 */
const IMPORTS_RETENTION_MS = 7 * 24 * 60 * 60 * 1000
/** 文本内联预览的上限；模型要全文再走 dsh 的 read。 */
const MAX_PREVIEW_BYTES = 64 * 1024
const MAX_PREVIEW_CHARS = 20000
/** 单文件复制的上限：更大的文件让用户走选择器/预览，不在 bridge 里搬。 */
const MAX_COPY_BYTES = 16 * 1024 * 1024
/** 公共目录两种 scope → 权限。 */
const DOWNLOAD_PERMISSION: Permissions = 'ohos.permission.READ_WRITE_DOWNLOAD_DIRECTORY'
const DOCUMENTS_PERMISSION: Permissions = 'ohos.permission.READ_WRITE_DOCUMENTS_DIRECTORY'

/** Apps `sys_open_app` is allowed to launch. Anything else is refused. */
const APP_WHITELIST: Map<string, string> = new Map([
  ['com.huawei.hmos.calendar', '日历'],
  ['com.ohos.mms', '短信'],
  ['com.ohos.contacts', '联系人'],
  ['com.huawei.hmos.notepad', '备忘录'],
  ['com.huawei.hmos.hinote', '备忘录（HiNote）'],
  ['com.huawei.hmos.settings', '设置'],
  ['com.tencent.wechat', '微信'],
  ['com.deepseek.chat', 'DeepSeek'],
  ['com.huawei.hmos.maps.app', '地图'],
  ['com.amap.hmapp', '高德地图']
])

/**
 * Main ability per allow-listed bundle. A bare `bundleName` Want is not enough
 * for every system app (Settings answers 16000019 "No matching ability"), so
 * the verified entry points travel with the allow list.
 */
const APP_ABILITIES: Map<string, string> = new Map([
  ['com.huawei.hmos.calendar', 'com.huawei.hmos.calendar.MainAbility'],
  ['com.ohos.mms', 'com.ohos.mms.MainAbility'],
  ['com.ohos.contacts', 'com.ohos.contacts.MainAbility'],
  ['com.huawei.hmos.settings', 'com.huawei.hmos.settings.MainAbility']
])

/** URI schemes `sys_open_app` may hand to the system resolver. */
const URI_SCHEMES: string[] = ['https://', 'http://', 'geo:', 'tel:', 'sms:', 'mailto:']

interface BridgeRequest {
  id?: string
  token?: string
  method?: string
  params?: Record<string, Object>
}

interface BridgeErrorBody {
  code: string
  message: string
}

interface BridgeResponse {
  id: string
  ok: boolean
  result?: Object
  error?: BridgeErrorBody
}

interface CalendarAddResult {
  id: number
  title: string
  startTime: number
  endTime: number
}

interface CalendarItem {
  id: number
  title: string
  startTime: number
  endTime: number
  isAllDay: boolean
  location: string
  notes: string
}

interface CalendarListResult {
  events: CalendarItem[]
  count: number
}

interface PickedContact {
  name: string
  phone: string
  phones: string[]
  emails: string[]
}

interface ContactPickResult {
  picked: number
  contacts: PickedContact[]
}

/** 选择器（文件/照片）读回来的一批：已复制进 imports 的文件。 */
interface PickResult {
  picked: number
  dir: string
  files: ImportedFile[]
}

/** 公共目录（Download/Documents）的一行元数据：只给名字/大小/时间，不给内容。 */
interface UserFileItem {
  name: string
  size: number
  mtimeMs: number
  isDir: boolean
}

interface UserFileListResult {
  scope: string
  count: number
  total: number
  files: UserFileItem[]
}

/** 公共目录里单文件的读取结果：文本有内联预览，二进制给导入路径。 */
interface UserFileReadResult {
  name: string
  size: number
  path: string
  ext: string
  kind: string
  text: string
  truncated: boolean
}

interface ClipboardWriteResult {
  chars: number
}

interface ClipboardReadResult {
  text: string
  chars: number
}

interface SmsComposeResult {
  uri: string
  bodyChars: number
  sent: boolean
  via: string
}

interface NotifyResult {
  notified: boolean
  chars: number
}

interface AppOpenResult {
  launched: string
  bundleName: string
  label: string
  uri: string
}

/** One failure with a stable code the Node side can branch on. */
class BridgeFailure extends Error {
  code: string

  constructor(code: string, message: string) {
    super(message)
    this.code = code
  }
}

function failure(code: string, message: string): BridgeFailure {
  return new BridgeFailure(code, message)
}

/** Read a required string param without trusting the frame. */
function requiredString(params: Record<string, Object> | undefined, key: string): string {
  const value = params === undefined ? undefined : params[key]
  if (typeof value !== 'string' || value.length === 0) {
    throw failure('E_BAD_PARAMS', `params.${key} is required and must be a non-empty string`)
  }
  return value
}

/** Read an optional string param. */
function optionalString(params: Record<string, Object> | undefined, key: string): string {
  const value = params === undefined ? undefined : params[key]
  return typeof value === 'string' ? value : ''
}

/** Read an optional number param. */
function optionalNumber(params: Record<string, Object> | undefined, key: string): number {
  const value = params === undefined ? undefined : params[key]
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value
  }
  return Number.NaN
}

/** Read a required epoch-millisecond param. */
function requiredMillis(params: Record<string, Object> | undefined, key: string): number {
  const value = optionalNumber(params, key)
  if (Number.isNaN(value) || value <= 0) {
    throw failure('E_BAD_PARAMS', `params.${key} is required and must be epoch milliseconds`)
  }
  return value
}

/**
 * One process-wide bridge. `ensure()` is idempotent: a retry after a Node
 * start failure must reuse the listener instead of binding a second port.
 */
export class HostBridge {
  private static instance: HostBridge | null = null

  readonly port: number
  readonly token: string
  private context: common.UIAbilityContext
  private server: socket.TCPSocketServer | null = null
  private calendarGranted: boolean = false
  /** 已授予的公共目录权限（按 scope），避免每次弹窗。 */
  private grantedUserDirs: Set<string> = new Set<string>()

  private constructor(context: common.UIAbilityContext, port: number, token: string) {
    this.context = context
    this.port = port
    this.token = token
  }

  /** Start (or return) the singleton bridge; resolves once listening. */
  static async ensure(context: common.UIAbilityContext): Promise<HostBridge> {
    if (HostBridge.instance !== null) {
      return HostBridge.instance
    }
    const token = util.generateRandomUUID(true)
    let lastError = 'unknown'
    for (let attempt = 0; attempt < PORT_ATTEMPTS; attempt += 1) {
      const port = FIRST_PORT + attempt
      const bridge = new HostBridge(context, port, token)
      try {
        await bridge.listen()
        HostBridge.instance = bridge
        hilog.info(DOMAIN, TAG, 'listening on %{public}s:%{public}d', HOST, port)
        return bridge
      } catch (error) {
        lastError = (error as BusinessError).message
        hilog.warn(DOMAIN, TAG, 'port %{public}d unavailable: %{public}s', port, lastError)
      }
    }
    throw failure('E_BRIDGE_LISTEN', `no free port in ${FIRST_PORT}..${FIRST_PORT + PORT_ATTEMPTS - 1}: ${lastError}`)
  }

  private async listen(): Promise<void> {
    const server = socket.constructTCPSocketServerInstance()
    await server.listen({ address: HOST, port: this.port, family: 1 })
    server.on('connect', (connection: socket.TCPSocketConnection) => {
      this.attach(connection)
    })
    this.server = server
  }

  /** Serve one connection; framing is newline-delimited JSON. */
  private attach(connection: socket.TCPSocketConnection): void {
    let buffer = ''
    connection.on('message', (info: socket.SocketMessageInfo) => {
      buffer += util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(info.message))
      if (buffer.length > MAX_LINE_BYTES) {
        buffer = ''
        void this.reply(connection, { id: '0', ok: false, error: { code: 'E_FRAME_TOO_LARGE', message: 'request frame exceeds 1 MiB' } })
        return
      }
      let newline = buffer.indexOf('\n')
      while (newline >= 0) {
        const line = buffer.substring(0, newline).trim()
        buffer = buffer.substring(newline + 1)
        if (line.length > 0) {
          void this.handle(connection, line)
        }
        newline = buffer.indexOf('\n')
      }
    })
    connection.on('close', () => {
      buffer = ''
    })
  }

  private async handle(connection: socket.TCPSocketConnection, line: string): Promise<void> {
    let request: BridgeRequest
    try {
      request = JSON.parse(line) as BridgeRequest
    } catch (error) {
      await this.reply(connection, { id: '0', ok: false, error: { code: 'E_BAD_JSON', message: 'request is not valid JSON' } })
      return
    }
    const id = request.id === undefined ? '0' : request.id
    if (request.token !== this.token) {
      await this.reply(connection, { id: id, ok: false, error: { code: 'E_TOKEN', message: 'bridge token mismatch' } })
      return
    }
    const method = request.method === undefined ? '' : request.method
    try {
      const result = await this.dispatch(method, request.params)
      await this.reply(connection, { id: id, ok: true, result: result })
    } catch (error) {
      const failed = error as BridgeFailure
      const code = failed.code === undefined ? 'E_INTERNAL' : failed.code
      const message = failed.message === undefined ? 'unknown failure' : failed.message
      hilog.warn(DOMAIN, TAG, '%{public}s failed: %{public}s %{public}s', method, code, message)
      await this.reply(connection, { id: id, ok: false, error: { code: code, message: message } })
    }
  }

  private async reply(connection: socket.TCPSocketConnection, response: BridgeResponse): Promise<void> {
    try {
      // TCPSendOptions.data is `string | ArrayBuffer` on this platform; a
      // Uint8Array is rejected with "Parameter error" (401) at runtime, which
      // surfaces to Node as an empty reply. Strings are UTF-8 by default.
      await connection.send({ data: `${JSON.stringify(response)}\n` })
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'reply failed: %{public}s', (error as BusinessError).message)
    } finally {
      try {
        await connection.close()
      } catch (error) {
        // The peer may have closed first; nothing to salvage.
      }
    }
  }

  private async dispatch(method: string, params: Record<string, Object> | undefined): Promise<Object> {
    if (method === 'calendar.add') {
      return await this.calendarAdd(params)
    }
    if (method === 'calendar.list') {
      return await this.calendarList(params)
    }
    if (method === 'clipboard.write') {
      return await this.clipboardWrite(params)
    }
    if (method === 'clipboard.read') {
      return await this.clipboardRead()
    }
    if (method === 'sms.compose') {
      return await this.smsCompose(params)
    }
    if (method === 'app.open') {
      return await this.appOpen(params)
    }
    if (method === 'notify') {
      return await this.notify(params)
    }
    if (method === 'contact.pick') {
      return await this.contactPick()
    }
    if (method === 'file.pick') {
      return await this.filePick(params)
    }
    if (method === 'photo.pick') {
      return await this.photoPick(params)
    }
    if (method === 'userfile.list') {
      return await this.userFileList(params)
    }
    if (method === 'userfile.read') {
      return await this.userFileRead(params)
    }
    throw failure('E_NO_METHOD', `unknown bridge method: ${method}`)
  }

  /** Ask for calendar permissions once; deny = structured error, no retry. */
  private async ensureCalendar(write: boolean): Promise<void> {
    if (this.calendarGranted) {
      return
    }
    const permissions: Permissions[] = write
      ? ['ohos.permission.READ_CALENDAR', 'ohos.permission.WRITE_CALENDAR']
      : ['ohos.permission.READ_CALENDAR']
    const manager = abilityAccessCtrl.createAtManager()
    const result = await manager.requestPermissionsFromUser(this.context, permissions)
    const denied = result.authResults.some((value: number) => value !== 0)
    if (denied) {
      throw failure('E_PERMISSION_DENIED', 'calendar permission was not granted; the user can enable it in Settings → Privacy')
    }
    this.calendarGranted = true
  }

  private async calendarAdd(params: Record<string, Object> | undefined): Promise<CalendarAddResult> {
    await this.ensureCalendar(true)
    const title = requiredString(params, 'title')
    const startTime = requiredMillis(params, 'startTime')
    const endTime = requiredMillis(params, 'endTime')
    if (endTime <= startTime) {
      throw failure('E_BAD_PARAMS', 'endTime must be after startTime')
    }
    const location = optionalString(params, 'location')
    const notes = optionalString(params, 'notes')
    const remindMinutes = optionalNumber(params, 'remindMinutes')

    const manager = calendarManager.getCalendarManager(this.context)
    const calendar = await manager.getCalendar()
    const event: calendarManager.Event = {
      title: title,
      type: calendarManager.EventType.NORMAL,
      startTime: startTime,
      endTime: endTime,
      isAllDay: false
    }
    if (location.length > 0) {
      const place: calendarManager.Location = { location: location }
      event.location = place
    }
    if (notes.length > 0) {
      event.description = notes
    }
    if (!Number.isNaN(remindMinutes) && remindMinutes >= 0) {
      event.reminderTime = [remindMinutes]
    }
    const id = await calendar.addEvent(event)
    const result: CalendarAddResult = { id: id, title: title, startTime: startTime, endTime: endTime }
    return result
  }

  private async calendarList(params: Record<string, Object> | undefined): Promise<CalendarListResult> {
    await this.ensureCalendar(false)
    const from = requiredMillis(params, 'from')
    const to = requiredMillis(params, 'to')
    const manager = calendarManager.getCalendarManager(this.context)
    const calendar = await manager.getCalendar()
    const filter = calendarManager.EventFilter.filterByTime(from, to)
    const events = await calendar.getEvents(filter, ['id', 'title', 'startTime', 'endTime', 'isAllDay', 'location', 'description'])
    const items: CalendarItem[] = []
    for (const event of events) {
      const location = event.location === undefined ? '' : (event.location.location === undefined ? '' : event.location.location)
      const item: CalendarItem = {
        id: event.id === undefined ? 0 : event.id,
        title: event.title === undefined ? '' : event.title,
        startTime: event.startTime,
        endTime: event.endTime,
        isAllDay: event.isAllDay === true,
        location: location,
        notes: event.description === undefined ? '' : event.description
      }
      items.push(item)
    }
    const result: CalendarListResult = { events: items, count: items.length }
    return result
  }

  private async clipboardWrite(params: Record<string, Object> | undefined): Promise<ClipboardWriteResult> {
    const text = requiredString(params, 'text')
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text)
    await pasteboard.getSystemPasteboard().setData(data)
    const result: ClipboardWriteResult = { chars: text.length }
    return result
  }

  private async clipboardRead(): Promise<ClipboardReadResult> {
    const data = await pasteboard.getSystemPasteboard().getData()
    // getPrimaryText() is typed `string` but returns undefined at runtime when
    // the clipboard holds no text record (observed on the tablet after a fresh
    // boot). Treat that as an empty clipboard instead of crashing the handler.
    const value = data.getPrimaryText()
    const text = typeof value === 'string' ? value : ''
    const result: ClipboardReadResult = { text: text, chars: text.length }
    return result
  }

  /**
   * Open the system SMS composer with the body pre-filled. Deliberately never
   * sends: the platform has no legal third-party send path, and the user must
   * keep the send button.
   */
  /**
   * Open the system SMS composer with the body pre-filled. Never sends.
   *
   * The design assumed `ohos.want.action.sendToData`, but this build's MMS app
   * only declares `ohos.want.action.sendData` (verified with `bm dump -n
   * com.ohos.mms`), so try the documented action first and fall back through
   * the shapes the installed app actually filters. `via` reports which form
   * opened the composer, so a missing pre-fill is visible instead of assumed.
   */
  private async smsCompose(params: Record<string, Object> | undefined): Promise<SmsComposeResult> {
    const body = optionalString(params, 'body')
    const to = optionalString(params, 'to')
    const uri = to.length > 0 ? `sms:${to}` : 'sms:'
    const parameters: Record<string, Object> = {
      'body': body,
      'sms_body': body,
      'ohos.extra.param.key.content': body,
      'ohos.extra.param.key.to': to
    }
    const attempts: Want[] = [
      { action: 'ohos.want.action.sendToData', uri: uri, parameters: parameters },
      { bundleName: 'com.ohos.mms', action: 'ohos.want.action.sendData', uri: uri, parameters: parameters },
      { bundleName: 'com.ohos.mms', abilityName: 'com.ohos.mms.MainAbility', parameters: parameters }
    ]
    let lastError = ''
    let used = ''
    for (const want of attempts) {
      try {
        await this.context.startAbility(want)
        used = want.action === undefined ? 'bundle' : want.action
        break
      } catch (error) {
        const failure = error as BusinessError
        lastError = `${failure.code === undefined ? '' : failure.code} ${failure.message === undefined ? '' : failure.message}`
      }
    }
    if (used.length === 0) {
      throw failure('E_SMS_UNAVAILABLE', `no installed SMS composer accepted the intent: ${lastError}`)
    }
    const result: SmsComposeResult = { uri: uri, bodyChars: body.length, sent: false, via: used }
    return result
  }

  /**
   * Post a local notification (used by the trigger engine). Notify is also the
   * in-app "turn finished" channel; attaching here is idempotent.
   */
  private async notify(params: Record<string, Object> | undefined): Promise<NotifyResult> {
    const text = requiredString(params, 'text')
    Notify.attach(this.context)
    await Notify.needsYou(text)
    const result: NotifyResult = { notified: true, chars: text.length }
    return result
  }

  private async appOpen(params: Record<string, Object> | undefined): Promise<AppOpenResult> {
    const bundleName = optionalString(params, 'bundleName')
    const uri = optionalString(params, 'uri')
    if (bundleName.length > 0) {
      if (!APP_WHITELIST.has(bundleName)) {
        throw failure('E_NOT_ALLOWED', `bundleName ${bundleName} is not in the allow list`)
      }
      const ability = APP_ABILITIES.get(bundleName)
      const want: Want = ability === undefined
        ? { bundleName: bundleName }
        : { bundleName: bundleName, abilityName: ability }
      try {
        await this.context.startAbility(want)
      } catch (error) {
        // Some system bundles expose no default entry; the home action is the
        // documented fallback and still requires the bundle to be in our list.
        const fallback: Want = { bundleName: bundleName, action: 'ohos.want.action.home' }
        await this.context.startAbility(fallback)
      }
      const label = APP_WHITELIST.get(bundleName)
      const opened: AppOpenResult = {
        launched: 'app',
        bundleName: bundleName,
        label: label === undefined ? '' : label,
        uri: ''
      }
      return opened
    }
    if (uri.length > 0) {
      let allowed = false
      for (const scheme of URI_SCHEMES) {
        if (uri.startsWith(scheme)) {
          allowed = true
          break
        }
      }
      if (!allowed) {
        throw failure('E_NOT_ALLOWED', `uri scheme is not in the allow list: ${uri}`)
      }
      const want: Want = { action: 'ohos.want.action.viewData', uri: uri }
      await this.context.startAbility(want)
      const opened: AppOpenResult = { launched: 'uri', bundleName: '', label: '', uri: uri }
      return opened
    }
    throw failure('E_BAD_PARAMS', 'pass bundleName or uri')
  }

  // ── 跨应用读取：系统选择器 + 公共目录（2026-12-11） ────────────────────────
  //
  // 读取面只走两条「用户在场」的路径，不做任何后台扫盘：
  //   1. 系统选择器（文件 / 图库）：用户点选的条目才有临时授权，立刻复制进
  //      `<filesDir>/imports/<批次>/`，再由 dsh 的 read / read_image 读。
  //   2. 公共目录（Download / Documents）：系统权限弹窗 + Node 侧审批卡，
  //      只列元数据 / 按名单读，单层目录、不递归。

  /** 导入根目录；dsh 的 read/read_image 能读这里（不在 DSH_READ_DENY 里）。 */
  private importsRoot(): string {
    return `${this.context.filesDir}/imports`
  }

  /**
   * 授权刚生效时，文件管理服务的策略更新可能慢半拍：实测首次 list 会
   * `Operation not permitted`，几百毫秒后同样的调用就成功。这里做有界重试，
   * 不让「第一次授权」变成一次假失败（用户会以为权限没给对）。
   */
  private async sleep(ms: number): Promise<void> {
    await new Promise<void>((resolve) => {
      setTimeout(() => resolve(), ms)
    })
  }

  /** 建一批导入目录，并顺手清掉超过保留期的旧批次（清理失败不影响本次）。 */
  private newImportBatch(kind: string): string {
    const root = this.importsRoot()
    if (!fs.accessSync(root)) {
      fs.mkdirSync(root)
    }
    this.pruneImports(root)
    const now = new Date()
    const pad = (value: number): string => value < 10 ? `0${value}` : `${value}`
    const stamp = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}` +
      `-${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`
    const dir = `${root}/${stamp}-${kind}-${util.generateRandomUUID(true).substring(0, 8)}`
    fs.mkdirSync(dir)
    return dir
  }

  /** 清掉超过保留期的导入批次；只删批次目录里的文件，不递归出 imports 根。 */
  private pruneImports(root: string): void {
    const cutoff = Date.now() - IMPORTS_RETENTION_MS
    let names: string[] = []
    try {
      names = fs.listFileSync(root)
    } catch (error) {
      return
    }
    for (const name of names) {
      const full = `${root}/${name}`
      try {
        const info = fs.statSync(full)
        if (!info.isDirectory() || info.mtime * 1000 >= cutoff) {
          continue
        }
        const inner = fs.listFileSync(full)
        for (const child of inner) {
          try {
            fs.unlinkSync(`${full}/${child}`)
          } catch (error) {
            // 单个删不掉就留到下一次；不让清理失败阻断导入。
          }
        }
        fs.rmdirSync(full)
      } catch (error) {
        // 目录被占用/已经没了：跳过。
      }
    }
  }

  /** 在目录里挑一个不冲突的文件名。 */
  private uniquePath(dir: string, name: string): string {
    let candidate = `${dir}/${name}`
    if (!fs.accessSync(candidate)) {
      return candidate
    }
    const dot = name.lastIndexOf('.')
    const base = dot > 0 ? name.substring(0, dot) : name
    const ext = dot > 0 ? name.substring(dot) : ''
    for (let index = 1; index < 100; index += 1) {
      candidate = `${dir}/${base}-${index}${ext}`
      if (!fs.accessSync(candidate)) {
        return candidate
      }
    }
    return `${dir}/${util.generateRandomUUID(true)}${ext}`
  }

  /** 复制选择器给的 URI（临时授权）进导入目录；单条失败由调用方决定是否跳过。 */
  private copyPickedUri(uri: string, batchDir: string, fallbackExt: string): ImportedFile {
    let displayName = ''
    try {
      displayName = new fileUri.FileUri(uri).name
    } catch (error) {
      displayName = ''
    }
    let name = ImportFiles.safeName(displayName)
    if (name.length === 0) {
      name = `import-${util.generateRandomUUID(true).substring(0, 8)}.${fallbackExt}`
    }
    name = ImportFiles.withFallbackExt(name, fallbackExt)
    const dest = this.uniquePath(batchDir, name)
    const source = fs.openSync(uri, fs.OpenMode.READ_ONLY)
    try {
      fs.copyFileSync(source.fd, dest)
    } finally {
      fs.closeSync(source)
    }
    const info = fs.statSync(dest)
    const finalName = dest.substring(dest.lastIndexOf('/') + 1)
    const imported: ImportedFile = {
      name: finalName,
      path: dest,
      size: info.size,
      ext: ImportFiles.extensionOf(finalName)
    }
    return imported
  }

  /** 复制公共目录里的一个已授权文件进导入目录。 */
  private copyPublicFile(source: string, batchDir: string, name: string): ImportedFile {
    let safe = ImportFiles.safeName(name)
    if (safe.length === 0) {
      safe = `import-${util.generateRandomUUID(true).substring(0, 8)}.bin`
    }
    const dest = this.uniquePath(batchDir, safe)
    fs.copyFileSync(source, dest)
    const info = fs.statSync(dest)
    const finalName = dest.substring(dest.lastIndexOf('/') + 1)
    const imported: ImportedFile = {
      name: finalName,
      path: dest,
      size: info.size,
      ext: ImportFiles.extensionOf(finalName)
    }
    return imported
  }

  /** 文件选择器：用户点选文件 → 复制进 imports；取消 = 0 条，不是错误。 */
  private async filePick(params: Record<string, Object> | undefined): Promise<PickResult> {
    const suffixes = optionalString(params, 'suffixes')
    const maxSelect = ImportFiles.clampLimit(optionalNumber(params, 'max'), 5, MAX_PICK_FILES)
    const options = new picker.DocumentSelectOptions()
    options.selectMode = picker.DocumentSelectMode.FILE
    options.maxSelectNumber = maxSelect
    const filter = ImportFiles.normalizeSuffixFilter(suffixes)
    if (filter.length > 0) {
      options.fileSuffixFilters = [filter]
    }
    const uris: string[] = await new picker.DocumentViewPicker(this.context).select(options)
    if (uris.length === 0) {
      const empty: PickResult = { picked: 0, dir: '', files: [] }
      return empty
    }
    const batchDir = this.newImportBatch('file')
    const files: ImportedFile[] = []
    let lastError = ''
    for (const uri of uris) {
      try {
        files.push(this.copyPickedUri(uri, batchDir, 'bin'))
      } catch (error) {
        const failed = error as BusinessError
        lastError = failed.message === undefined ? 'unknown' : failed.message
      }
    }
    if (files.length === 0) {
      throw failure('E_READ_FAILED', `所选文件都读不到（选择器的临时授权可能已失效）：${lastError}`)
    }
    const result: PickResult = { picked: files.length, dir: batchDir, files: files }
    return result
  }

  /** 图库选择器：用户点选图片 → 原样复制进 imports；读图交给 dsh 的 read_image。 */
  private async photoPick(params: Record<string, Object> | undefined): Promise<PickResult> {
    const maxSelect = ImportFiles.clampLimit(optionalNumber(params, 'max'), 1, MAX_PICK_FILES)
    const options = new photoAccessHelper.PhotoSelectOptions()
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE
    options.maxSelectNumber = maxSelect
    const selected = await new photoAccessHelper.PhotoViewPicker().select(options)
    if (selected.photoUris.length === 0) {
      const empty: PickResult = { picked: 0, dir: '', files: [] }
      return empty
    }
    const batchDir = this.newImportBatch('photo')
    const files: ImportedFile[] = []
    let lastError = ''
    for (const uri of selected.photoUris) {
      try {
        files.push(this.copyPickedUri(uri, batchDir, 'jpg'))
      } catch (error) {
        const failed = error as BusinessError
        lastError = failed.message === undefined ? 'unknown' : failed.message
      }
    }
    if (files.length === 0) {
      throw failure('E_READ_FAILED', `所选图片都读不到（临时授权可能已失效）：${lastError}`)
    }
    const result: PickResult = { picked: files.length, dir: batchDir, files: files }
    return result
  }

  private userFileScope(params: Record<string, Object> | undefined): string {
    return optionalString(params, 'scope') === 'documents' ? 'documents' : 'download'
  }

  /** 公共目录的真实路径；能力不支持（非 2in1/tab 26+）时给结构化错误。 */
  private userFileRoot(scope: string): string {
    let path = ''
    try {
      path = scope === 'documents' ? Environment.getUserDocumentDir() : Environment.getUserDownloadDir()
    } catch (error) {
      const failed = error as BusinessError
      throw failure('E_UNSUPPORTED', `本机不支持 ${scope} 公共目录：${failed.message === undefined ? '' : failed.message}`)
    }
    if (path.length === 0) {
      throw failure('E_UNSUPPORTED', `本机不支持 ${scope} 公共目录`)
    }
    return path
  }

  /** 公共目录权限：首次弹系统授权；拒绝 = 结构化错误，不重试。 */
  private async ensureUserFilePermission(scope: string): Promise<void> {
    const key = scope === 'documents' ? 'documents' : 'download'
    if (this.grantedUserDirs.has(key)) {
      return
    }
    const permission: Permissions = key === 'documents' ? DOCUMENTS_PERMISSION : DOWNLOAD_PERMISSION
    const manager = abilityAccessCtrl.createAtManager()
    const result = await manager.requestPermissionsFromUser(this.context, [permission])
    const denied = result.authResults.some((value: number) => value !== 0)
    if (denied) {
      throw failure('E_PERMISSION_DENIED', `${key} 目录权限未授予；可在 设置 → 隐私 里开启`)
    }
    this.grantedUserDirs.add(key)
  }

  /** 列公共目录的单层文件（元数据），按修改时间倒序，条数有上限。 */
  private async userFileList(params: Record<string, Object> | undefined): Promise<UserFileListResult> {
    const scope = this.userFileScope(params)
    await this.ensureUserFilePermission(scope)
    const root = this.userFileRoot(scope)
    const limit = ImportFiles.clampLimit(optionalNumber(params, 'limit'), 20, MAX_LIST_ITEMS)
    const suffix = optionalString(params, 'suffix').toLowerCase()
    let names: string[] = []
    let listError = ''
    for (let attempt = 0; attempt < 3; attempt += 1) {
      try {
        names = fs.listFileSync(root)
        listError = ''
        break
      } catch (error) {
        const failed = error as BusinessError
        listError = failed.message === undefined ? '' : failed.message
        await this.sleep(250)
      }
    }
    if (listError.length > 0) {
      throw failure('E_READ_FAILED', `列目录失败：${listError}`)
    }
    const items: UserFileItem[] = []
    for (const name of names) {
      const full = `${root}/${name}`
      try {
        const info = fs.statSync(full)
        const isDir = info.isDirectory()
        if (!isDir && suffix.length > 0 && !name.toLowerCase().endsWith(suffix)) {
          continue
        }
        const item: UserFileItem = {
          name: name,
          size: isDir ? 0 : info.size,
          mtimeMs: info.mtime * 1000,
          isDir: isDir
        }
        items.push(item)
      } catch (error) {
        // 单个条目 stat 失败（权限/竞态）：跳过，不让整次列表失败。
      }
    }
    items.sort((left: UserFileItem, right: UserFileItem): number => right.mtimeMs - left.mtimeMs)
    const limited = items.slice(0, limit)
    const result: UserFileListResult = {
      scope: scope,
      count: limited.length,
      total: items.length,
      files: limited
    }
    return result
  }

  /** 读公共目录里的一个文件：文本内联预览，二进制复制进 imports 给 read/read_image。 */
  private async userFileRead(params: Record<string, Object> | undefined): Promise<UserFileReadResult> {
    const scope = this.userFileScope(params)
    await this.ensureUserFilePermission(scope)
    const root = this.userFileRoot(scope)
    const name = requiredString(params, 'name')
    const source = ImportFiles.resolveEntryPath(root, name)
    if (source.length === 0) {
      throw failure('E_BAD_PARAMS', 'name 必须是单层文件名（不许带路径分隔符或 ..）')
    }
    let info: fs.Stat | null = null
    let statError = ''
    for (let attempt = 0; attempt < 3; attempt += 1) {
      try {
        info = fs.statSync(source)
        statError = ''
        break
      } catch (error) {
        const failed = error as BusinessError
        statError = failed.message === undefined ? '' : failed.message
        await this.sleep(250)
      }
    }
    if (info === null) {
      throw failure('E_NOT_FOUND', `${scope} 目录里没有这个文件：${name}（${statError}）`)
    }
    if (info.isDirectory()) {
      throw failure('E_IS_DIR', '这是目录；先用 userfile.list 看里面的文件再读')
    }
    if (info.size > MAX_COPY_BYTES) {
      throw failure('E_TOO_LARGE', `文件 ${ImportFiles.formatBytes(info.size)} 超过单次导入上限 ${ImportFiles.formatBytes(MAX_COPY_BYTES)}`)
    }
    const batchDir = this.newImportBatch('userfile')
    let imported : ImportedFile | null = null
    for (let attempt = 0; attempt < 3; attempt += 1) {
      try {
        imported = this.copyPublicFile(source, batchDir, name)
        break
      } catch (error) {
        await this.sleep(250)
      }
    }
    if (imported === null) {
      throw failure('E_READ_FAILED', `读取 ${name} 失败：复制进沙箱目录时被拒绝`)
    }
    const textLike = ImportFiles.isTextExt(imported.ext)
    let text = ''
    let truncated = false
    if (textLike) {
      try {
        text = fs.readTextSync(source, { length: Math.min(info.size, MAX_PREVIEW_BYTES) })
      } catch (error) {
        text = ''
      }
      truncated = info.size > MAX_PREVIEW_BYTES
    }
    const result: UserFileReadResult = {
      name: name,
      size: info.size,
      path: imported.path,
      ext: imported.ext,
      kind: textLike ? 'text' : 'binary',
      text: ImportFiles.previewOf(text, MAX_PREVIEW_CHARS),
      truncated: truncated
    }
    return result
  }

  /**
   * Open the system contact picker (`contact.selectContacts`). This is the
   * zero-permission path: the user chooses who to hand over, the address book is
   * never read in bulk, and only the picked name + first phone leave the picker.
   * An empty selection is a normal cancel, not an error.
   */
  private async contactPick(): Promise<ContactPickResult> {
    const selected = await contact.selectContacts()
    const contacts: PickedContact[] = []
    for (const item of selected) {
      const name = item.name === undefined ? '' : item.name.fullName
      const phones: string[] = []
      if (item.phoneNumbers !== undefined) {
        for (const number of item.phoneNumbers) {
          if (number.phoneNumber.length > 0) {
            phones.push(number.phoneNumber)
          }
        }
      }
      const emails: string[] = []
      if (item.emails !== undefined) {
        for (const mail of item.emails) {
          if (mail.email.length > 0) {
            emails.push(mail.email)
          }
        }
      }
      if (name.length > 0 || phones.length > 0 || emails.length > 0) {
        const picked: PickedContact = {
          name: name,
          phone: phones.length > 0 ? phones[0] : '',
          phones: phones,
          emails: emails
        }
        contacts.push(picked)
      }
    }
    const result: ContactPickResult = { picked: contacts.length, contacts: contacts }
    return result
  }
}
