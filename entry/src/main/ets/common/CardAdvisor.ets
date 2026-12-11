/**
 * CardAdvisor —— 桌面卡片上「按当前实时状态给建议」的纯函数（2026-12-04）
 *
 * 陈景翀 05:34：「当前没有自动推理生成重新刷新呀 …… 展现用户当前实时状态下的建议」
 *
 * 之前卡片的建议是固定规则链（有日程→问安排；有剪贴板→问剪贴板；有记忆→问记得什么），
 * 一旦没有日程和剪贴板，就永远停在「你记得我什么？」——**它不随时间、地点、电量、运动变**。
 * 这个文件把「当前状态」变成一条**可执行的动作建议**，由 `WidgetState.publish` 每次
 * 状态变化 / 5 分钟场景采集时重算并推送（前台 5 分钟一拍，后台 workScheduler 每 2 小时一拍）。
 *
 * 设计约束：
 *   - **纯函数**：只吃 `AdviceInput`，不读文件、不碰设备——所以能在 host-side 单测里逐条覆盖
 *     （`entry/src/test/CardAdvisor.test.ets`），不依赖真机。
 *   - **建议必须可执行**：一句话 ≤ `ADVICE_MAX` 字，写成用户能直接点的话，不写报告。
 *   - **优先级按「此刻最可能想做的事」排**，不按数据新鲜度：等确认 > 在跑 > 快没电 > 深夜 >
 *     早间日程 > 通勤 > 日程 > 剪贴板 > 记忆 > 兜底。
 *   - **不猜错**：任何输入缺失（-1/unknown）都只影响该条规则，不编造（例如电量未知就不提电量）。
 */

/** 卡片那行「建议」的字数上限（2×2 卡片一行放得下）。 */
export const ADVICE_MAX = 24

/** 一条建议的输入：全部是已经算好的标量，不传 context。 */
export interface AdviceInput {
  hour: number
  minute: number
  dayOfWeek: number
  /** still / walking / driving / unknown */
  motion: string
  /** 0–100；-1 = 读不到 */
  batteryLevel: number
  charging: boolean
  online: boolean
  /** wifi / cellular / ethernet / available / unknown / none */
  networkType: string
  /** 今天的日程条数；-1 = 未授权/读不到，0 = 明确没有 */
  calendarCount: number
  clipboardPresent: boolean
  memoryCount: number
  /** idle / running / approval */
  status: string
}

function clip(text: string): string {
  if (text.length <= ADVICE_MAX) {
    return text
  }
  return `${text.substring(0, ADVICE_MAX - 1)}…`
}

/**
 * 算一条「现在该做什么」的建议。
 *
 * @param input 当前实时状态（`WidgetState.adviseInput()` 组装）
 * @returns 一句 ≤24 字的动作建议；永不为空（兜底是「你能做什么？」）
 */
export function advise(input: AdviceInput): string {
  const moving = input.motion === 'walking' || input.motion === 'driving'
  const night = input.hour >= 23 || input.hour < 6
  const morning = input.hour >= 6 && input.hour < 9

  // ① 有件事件在等用户确认：这比任何建议都优先（不点就走不下去）。
  if (input.status === 'approval') {
    return clip('有件事等你确认')
  }
  // ② 正在跑：别打断，给一个「看结果」的入口。
  if (input.status === 'running') {
    return clip('上一轮还在跑，点我看结果')
  }
  // ③ 快没电：可执行、时效最强。
  if (input.batteryLevel >= 0 && input.batteryLevel <= 15 && !input.charging) {
    return clip(`电量 ${input.batteryLevel}%，先充上？`)
  }
  // ④ 深夜：不推荐做事，给一个「明天」的动作。
  if (night && input.batteryLevel >= 0) {
    return clip('夜深了，要定明早的闹钟吗？')
  }
  // ⑤ 早间有日程：先把今天过一遍。
  if (morning && input.calendarCount > 0) {
    return clip(`早，今天 ${input.calendarCount} 个日程，先看安排？`)
  }
  // ⑥ 在路上：给一个适合移动场景的动作。
  if (moving && input.online) {
    return clip('在路上，要不要听个总结？')
  }
  // ⑦ 今天还有日程：看安排。
  if (input.calendarCount > 0) {
    return clip(`今天还有 ${input.calendarCount} 个日程，先看安排？`)
  }
  // ⑧ 剪贴板里有东西：刚复制的内容就是意图。
  if (input.clipboardPresent) {
    return clip('剪贴板有东西，要我看看吗？')
  }
  // ⑨ 记得事：帮用户想起来。
  if (input.memoryCount > 0) {
    return clip('你记得我什么？')
  }
  return clip('你能做什么？')
}

/* ── 模型生成建议（每 N 分钟一次，2026-12-04 06:2x 陈景翀追加） ───────── */

/** 模型建议的刷新间隔（默认 30 分钟）。可按需调。 */
// 生产默认 30 分钟。2026-12-04 06:35-06:39 曾临时改 2 分钟做真机验证
// （实测 3 次生成：06:35 / 06:36:35 / 06:38:36，每次建议都不同、都推送），验证后改回。
export const MODEL_ADVICE_INTERVAL_MS = 30 * 60 * 1000

/**
 * 模型建议的「有效期」：在这段时间内，规则建议不许把它顶掉（除非状态变成
 * running/approval——那是即时状态，优先级更高）。取比刷新间隔多 5 分钟，
 * 避免两次生成之间卡片退回规则句。
 */
export const MODEL_ADVICE_TTL_MS = MODEL_ADVICE_INTERVAL_MS + 5 * 60 * 1000

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`
}

function motionWord(state: string): string {
  if (state === 'still') return '静止'
  if (state === 'walking') return '在走路'
  if (state === 'driving') return '在车上'
  return '运动未知'
}

function netWord(online: boolean, type: string): string {
  if (!online) return '离线'
  if (type === 'wifi') return 'Wi-Fi'
  if (type === 'cellular') return '流量'
  return '在线'
}

/**
 * 给模型的一句话状态（只放派生量，不放本体事实原文）：
 * 时间 / 运动 / 电量 / 网络 / 日程条数 / 剪贴板有无 / 记忆条数。
 *
 * 隐私：这些字段本来就在卡面上（`RESTRICTED-VIEW.md` 的派生值），
 * 不是事实原文；模型只说一句建议，不接触过敏、关系、工作等禁用谓词。
 */
export function buildAdvicePrompt(input: AdviceInput): string {
  const clock = `${pad2(input.hour)}:${pad2(input.minute)}`
  const battery = input.batteryLevel >= 0
    ? `电量 ${input.batteryLevel}%${input.charging ? '（充电中）' : ''}`
    : '电量未知'
  const calendar = input.calendarCount > 0
    ? `今天 ${input.calendarCount} 个日程`
    : (input.calendarCount === 0 ? '今天没有日程' : '日程读不到')
  const clip = input.clipboardPresent ? '剪贴板有内容' : '剪贴板空'
  return `你是桌面卡片助手。当前：${clock}，${motionWord(input.motion)}，${battery}，${netWord(input.online, input.networkType)}，`
    + `${calendar}，${clip}，鸿记住 ${input.memoryCount} 件事。`
    + `请只输出一句给用户「现在可以立刻做」的中文建议，不超过 18 个字；`
    + `不要引号、不要解释、不要调用任何工具、不要换行。`
}

/** 把模型输出收拾成卡片那一行：去引号/换行，只留第一句，限长。 */
export function cleanModelAdvice(raw: string): string {
  if (typeof raw !== 'string') {
    return ''
  }
  let text = raw.replace(/\s+/g, ' ').trim()
  text = text.replace(/^[「『"'\s]+/u, '').replace(/[」』"'\s]+$/u, '')
  // 只留第一句：模型常先寒暄再给建议。
  const cut = text.search(/[。！？!?；;]/u)
  if (cut > 0) {
    text = text.substring(0, cut)
  }
  text = text.trim()
  return text.length > ADVICE_MAX ? `${text.substring(0, ADVICE_MAX - 1)}…` : text
}

/**
 * 规则建议 vs 模型建议的仲裁（纯函数，单测覆盖）。
 *
 * 优先级：
 *   1. `running` / `approval` —— 即时状态永远用规则（「上一轮还在跑」「等确认」）；
 *   2. 上一句是模型生成、且还没过期（`MODEL_ADVICE_TTL_MS`）→ 保留模型句；
 *   3. 其余 → 用规则句。
 *
 * @param rule 本次规则算出来的建议
 * @param prevKind 快照里上一条建议来源：`rule` / `model`
 * @param prevSuggest 上一条建议文本
 * @param prevAt 上一条建议写入时刻（ms）
 * @param now 现在（ms）
 * @param status 运行状态
 * @returns `{text, kind}`（kind 写回快照）
 */
export function chooseAdvice(
  rule: string,
  prevKind: string,
  prevSuggest: string,
  prevAt: number,
  now: number,
  status: string,
): AdviceChoice {
  if (status === 'running' || status === 'approval') {
    return { text: rule, kind: 'rule' }
  }
  if (prevKind === 'model' && prevSuggest.length > 0 && prevAt > 0 && now - prevAt >= 0 && now - prevAt < MODEL_ADVICE_TTL_MS) {
    return { text: prevSuggest, kind: 'model' }
  }
  return { text: rule, kind: 'rule' }
}

/** `chooseAdvice` 的结果。 */
export interface AdviceChoice {
  text: string
  kind: string
}
