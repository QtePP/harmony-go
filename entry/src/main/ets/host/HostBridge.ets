import { abilityAccessCtrl, common, Permissions, Want } from '@kit.AbilityKit'
import { socket } from '@kit.NetworkKit'
import { pasteboard, BusinessError } from '@kit.BasicServicesKit'
import { calendarManager } from '@kit.CalendarKit'
import { Notify } from '../common/Notify'
import { contact } from '@kit.ContactsKit'
import { util } from '@kit.ArkTS'
import { hilog } from '@kit.PerformanceAnalysisKit'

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
}

interface ContactPickResult {
  picked: number
  contacts: PickedContact[]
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
      const numbers = item.phoneNumbers
      const phone = numbers === undefined || numbers.length === 0 ? '' : numbers[0].phoneNumber
      if (name.length > 0 || phone.length > 0) {
        const picked: PickedContact = { name: name, phone: phone }
        contacts.push(picked)
      }
    }
    const result: ContactPickResult = { picked: contacts.length, contacts: contacts }
    return result
  }
}
