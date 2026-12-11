/**
 * Deterministic first pass for common, repeatable scenarios.
 *
 * The point is not to classify arbitrary language — it is to answer the cases
 * where the right output is knowable without a model: greetings, identity,
 * time/date, a literal arithmetic expression, and a short capability summary.
 * Everything else falls through to the real agent.
 *
 * Exact/regex matching is deliberate. A fuzzy score would put the cloud model
 * back in the loop to explain why a task was swallowed, and the gate must stay
 * auditable. The arithmetic evaluator is a small recursive-descent parser, not
 * `eval`: no property access, no calls, no identifiers.
 */

export class LocalGateContext {
  now: Date = new Date()
  model: string = ''

  constructor(now: Date = new Date(), model: string = '') {
    this.now = now
    this.model = model
  }
}

export class LocalGateReply {
  intent: string = ''
  reply: string = ''

  constructor(intent: string, reply: string) {
    this.intent = intent
    this.reply = reply
  }
}

/**
 * 2026-12-04 07:4x（B5）：**路由决定的产物**。
 *
 * 起因：`docs/END-TO-END-CHAIN.md` 的 B5 —— `matchLocalIntent` 只返回 `{intent, reply}` 或 `null`，
 * **没有 confidence、没有 reason**。结果是：
 *   - 「这条为什么没走本地」永远查不出来（只有一个 `null`）；
 *   - 改一个白名单词，没有任何东西会红；
 *   - 判断不可回放、不可比较、不可调。
 *
 * 这是「判断的杠杆」在端侧断掉的那一环：**决定存在，但决定的理由不存在。**
 */
export class LocalRouteDecision {
  /** 是否被本机规则接住 */
  handled: boolean = false
  /** intent 名（identity / help / time / date / greeting / thanks / bye / math）；未命中为空 */
  intent: string = ''
  /** 0..1。**只反映「命中方式有多确定」，不是「回答有多对」** */
  confidence: number = 0
  /** 可回放的短理由：`exact:greeting` / `tone-stripped:greeting` / `regex:math` / `no-match` / `empty` */
  reason: string = ''
  /** 命中时的回复正文；未命中为空 */
  reply: string = ''
}

const GREETINGS: string[] = [
  '你好', '您好', '嗨', '哈喽', 'hi', 'hello', 'hey',
  '在吗', '在么', '早上好', '早安', '下午好', '晚上好', '晚安'
]

const THANKS: string[] = ['谢谢', '多谢', 'thanks', 'thank you', 'thx']

const BYES: string[] = ['再见', '拜拜', 'bye', 'goodbye', 'see you']

const IDENTITY: string[] = ['你是谁', '你叫什么', '你是什么', '介绍一下你自己', '自我介绍']

const HELP: string[] = ['你能做什么', '你会什么', '帮助', 'help', '怎么用', '使用说明', '能干什么']

const TIME: string[] = ['现在几点', '几点了', '现在时间', '什么时间', 'what time is it']

const DATE: string[] = [
  '今天几号', '今天日期', '今天是什么日期', '今天星期几', '星期几',
  'date', 'what is the date', 'what day is it'
]

const WEEKDAYS: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六']

/** Strip surrounding whitespace and trailing punctuation, then lower-case. */
export function normalizeLocalGateText(text: string): string {
  let value = text.trim().toLowerCase()
  value = value.replace(/^[\s，,、]+/, '')
  value = value.replace(/[\s!！。.？?，,、~～…]+$/, '')
  return value.trim()
}

/**
 * A single trailing tone particle ("你好啊", "谢谢呀", "在吗呢") is the same
 * intent as the bare phrase. Only one particle is tolerated: "你好啊啊" stays a
 * miss, because a second particle is the kind of drift this rule must not grow
 * into a fuzzy matcher. Anything with more words after the particle never
 * reaches this helper — the array check still requires the whole string.
 */
const TONE_SUFFIXES: string[] = ['啊', '呀', '呢', '吧', '哦', '哇', '嘛', '啦']

/** The text without one trailing tone particle, or '' when there is none. */
export function stripToneSuffix(value: string): string {
  if (value.length <= 1) {
    return ''
  }
  const last = value.charAt(value.length - 1)
  if (TONE_SUFFIXES.indexOf(last) < 0) {
    return ''
  }
  const base = value.substring(0, value.length - 1).trim()
  return base.length > 0 ? base : ''
}

/** Exact match against a whitelist, or against it minus one tone particle. */
function inList(list: string[], value: string, base: string): boolean {
  if (list.indexOf(value) >= 0) {
    return true
  }
  return base.length > 0 && list.indexOf(base) >= 0
}

function pad(value: number): string {
  return value < 10 ? `0${value}` : `${value}`
}

function formatTime(now: Date): string {
  return `${pad(now.getHours())}:${pad(now.getMinutes())}`
}

function formatDate(now: Date): string {
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`
}

function formatWeekday(now: Date): string {
  return WEEKDAYS[now.getDay()]
}

function timeReply(now: Date): string {
  return `现在是 ${formatTime(now)}（${formatDate(now)} ${formatWeekday(now)}）。`
}

function dateReply(now: Date): string {
  return `今天是 ${formatDate(now)}，${formatWeekday(now)}。`
}

/** A tiny recursive-descent evaluator for + - * / % and parentheses. */
class ArithmeticParser {
  private text: string = ''
  private index: number = 0

  parse(text: string): number | null {
    this.text = text
    this.index = 0
    const value = this.expression()
    if (value === null || this.index !== this.text.length) {
      return null
    }
    return Number.isFinite(value) ? value : null
  }

  private expression(): number | null {
    let value = this.term()
    if (value === null) {
      return null
    }
    while (this.index < this.text.length) {
      const op = this.text.charAt(this.index)
      if (op !== '+' && op !== '-') {
        break
      }
      this.index++
      const right = this.term()
      if (right === null) {
        return null
      }
      value = op === '+' ? value + right : value - right
    }
    return value
  }

  private term(): number | null {
    let value = this.factor()
    if (value === null) {
      return null
    }
    while (this.index < this.text.length) {
      const op = this.text.charAt(this.index)
      if (op !== '*' && op !== '/' && op !== '%') {
        break
      }
      this.index++
      const right = this.factor()
      if (right === null) {
        return null
      }
      if ((op === '/' || op === '%') && right === 0) {
        return null
      }
      if (op === '*') {
        value = value * right
      } else if (op === '/') {
        value = value / right
      } else {
        value = value % right
      }
    }
    return value
  }

  private factor(): number | null {
    if (this.index >= this.text.length) {
      return null
    }
    const ch = this.text.charAt(this.index)
    if (ch === '+') {
      this.index++
      return this.factor()
    }
    if (ch === '-') {
      this.index++
      const value = this.factor()
      return value === null ? null : -value
    }
    if (ch === '(') {
      this.index++
      const value = this.expression()
      if (value === null || this.index >= this.text.length || this.text.charAt(this.index) !== ')') {
        return null
      }
      this.index++
      return value
    }
    return this.number()
  }

  private number(): number | null {
    const start = this.index
    let dots = 0
    while (this.index < this.text.length) {
      const ch = this.text.charAt(this.index)
      if (ch === '.') {
        dots++
        this.index++
      } else if (ch >= '0' && ch <= '9') {
        this.index++
      } else {
        break
      }
    }
    if (this.index === start || dots > 1) {
      return null
    }
    const value = Number(this.text.substring(start, this.index))
    return Number.isFinite(value) ? value : null
  }
}

const ARITHMETIC_PREFIXES: string[] = ['计算', '算一下', '算一算', '算', 'calculate', "what's", 'what is']

function arithmeticExpression(text: string): string | null {
  let value = text.trim()
  for (const prefix of ARITHMETIC_PREFIXES) {
    if (value.toLowerCase().startsWith(prefix)) {
      value = value.substring(prefix.length).trim()
      break
    }
  }
  value = value.replace(/[×xX]/g, '*').replace(/÷/g, '/').replace(/除以/g, '/')
    .replace(/乘以/g, '*').replace(/[加]/g, '+').replace(/[减]/g, '-')
    .replace(/[乘]/g, '*').replace(/\s+/g, '')
  if (value.length === 0 || value.length > 80) {
    return null
  }
  if (!/[0-9]/.test(value) || !/[+\-*/%]/.test(value)) {
    return null
  }
  if (!/^[0-9+\-*/%().]+$/.test(value)) {
    return null
  }
  // Do not treat an ISO date as a subtraction: 2026-11-23 is a date, not 1992.
  if (/^\d{4}-\d{1,2}-\d{1,2}$/.test(value)) {
    return null
  }
  return value
}

function formatNumber(value: number): string {
  const rounded = Math.round(value * 1e10) / 1e10
  return Number.isInteger(rounded) ? `${rounded}` : `${rounded}`
}

/**
 * Return a local reply for a deterministic scenario, or null to let the agent
 * handle it. Exact matches only; arithmetic is the one regex-shaped exception,
 * and still only literal numbers/operators/parentheses.
 */
export function matchLocalIntent(text: string, context: LocalGateContext = new LocalGateContext()): LocalGateReply | null {
  const value = normalizeLocalGateText(text)
  if (value.length === 0) {
    return null
  }
  // The bare phrase and the same phrase with one trailing tone particle are
  // the same intent; every other variation still falls through to the agent.
  const base = stripToneSuffix(value)
  if (inList(IDENTITY, value, base)) {
    return new LocalGateReply('identity',
      '我是 HarmonyGo，一个跑在鸿蒙设备上的 dsh 外壳；这条回复由本机规则直接给出，没有调用云端模型。')
  }
  if (inList(HELP, value, base)) {
    return new LocalGateReply('help',
      '我可以对话、读写工作区文件、生成和预览 Office 文档、联网搜索，也可以在实验设置里跑 Python。具体的工具和开关在输入框旁的菜单里。')
  }
  if (inList(TIME, value, base)) {
    return new LocalGateReply('time', timeReply(context.now))
  }
  if (inList(DATE, value, base)) {
    return new LocalGateReply('date', dateReply(context.now))
  }
  if (inList(GREETINGS, value, base)) {
    return new LocalGateReply('greeting', '你好，我在。要处理什么？')
  }
  if (inList(THANKS, value, base)) {
    return new LocalGateReply('thanks', '不客气。')
  }
  if (inList(BYES, value, base)) {
    return new LocalGateReply('bye', '再见。')
  }
  let expression = arithmeticExpression(value)
  if (expression === null && base.length > 0) {
    expression = arithmeticExpression(base)
  }
  if (expression !== null) {
    const result = new ArithmeticParser().parse(expression)
    if (result !== null) {
      return new LocalGateReply('math', `${expression} = ${formatNumber(result)}`)
    }
  }
  return null
}

/**
 * 2026-12-04 07:4x（B5）：把 `matchLocalIntent` 包一层，产出**可回放的决定**。
 *
 * confidence 的语义（**不是「回答对不对」，是「命中方式有多确定」**）：
 *   | 情况 | confidence | 理由 |
 *   |---|---|---|
 *   | 精确命中白名单 | 0.95 | `exact:<intent>`——白名单是硬编码，几乎不会误判 |
 *   | 剥掉语气词后命中 | 0.90 | `tone-stripped:<intent>`——多走了一步规整，略低 |
 *   | 算术正则命中 | 0.85 | `regex:math`——正则是宽松匹配，比白名单更容易误判 |
 *   | 未命中 | 0.00 | `no-match`——交给 agent |
 *   | 空文本 | 0.00 | `empty`——连判断都没有 |
 *
 * **为什么这些数字是「先验」而不是「实测」**：`LocalGateCache` 只存 hit/miss 聚合，
 * 没有 intent 级命中率。**先把结构做出来，把 confidence 写进 chain**，
 * 等 chain 攒够数据再用实测命中率替换先验——**替换时判据是「同一条查询的 confidence 变了」**。
 */
export function routeLocalIntent(text: string, context: LocalGateContext = new LocalGateContext()): LocalRouteDecision {
  const out = new LocalRouteDecision()
  const value = normalizeLocalGateText(text)
  if (value.length === 0) {
    out.reason = 'empty'
    return out
  }
  const base = stripToneSuffix(value)
  const reply = matchLocalIntent(text, context)
  if (reply === null) {
    out.reason = 'no-match'
    return out
  }
  out.handled = true
  out.intent = reply.intent
  out.reply = reply.reply
  // 2026-12-04 07:5x 修：**`stripToneSuffix` 不剥时返回空串，不是原值**（`LocalGate.ets:99-109`）。
  // 我第一版写 `value !== base` 判断「是否剥过」，对「你好」这种无语气词的输入恒为真 →
  // 精确命中被误判成 tone-stripped（confidence 0.9 而非 0.95）。
  // **正确判据：`base.length > 0` 才说明真的剥掉了一个语气词。**
  // 这个错是刚补的 B5 测试抓到的——**这就是 B5 说「本地门卫没有行为测试」的代价：没有测试，猜错 API 不会红。**
  const stripped = base.length > 0
  const exact = 0.95
  const looser = 0.90
  if (reply.intent === 'math') {
    out.confidence = 0.85
    out.reason = 'regex:math'
  } else if (stripped) {
    out.confidence = looser
    out.reason = `tone-stripped:${reply.intent}`
  } else {
    out.confidence = exact
    out.reason = `exact:${reply.intent}`
  }
  return out
}
