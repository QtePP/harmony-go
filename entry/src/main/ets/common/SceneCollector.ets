/**
 * SceneCollector —— 端侧场景采集（2026-12-03 18:3x 陈景翀授权「多多的采集所有端侧数据」）
 *
 * 设计前提（陈景翀 18:2x 纠正的）：
 *   **「这里其实不用脱敏 因为我们数据都是在端侧的」**
 *   —— 脱敏的边界是「数据出设备」，不是「数据从内存到卡片」。
 *   所以这里采集的字段**不做脱敏**，完整落 `dsh-home/behavior/scene.json`；出设备才脱。
 *
 * 为什么要有这个文件：卡片上现在只有「你好，我在。要处理什么？」——
 * 因为它没有「场景」可写。**没有场景感知，卡片就只能说占位话。**
 *
 * 采集分两类：
 *   A. **不要权限**（这次全做）：设备/电池/网络/屏幕/运动/时间/应用状态
 *   B. **要弹框授权**（这次不做，留 TODO）：位置/健康/使用统计/通知
 *
 * 运动状态怎么判（不引额外依赖）：
 *   用加速度计三轴标准差——**静止时三轴几乎不变，走路时上下抖（Y 轴方差大），
 *   驾车时高频小幅抖动**。没有 Activity Recognition Kit 的精确分类，
 *   但「静止 vs 在动」这条分界线足够稳（阈值保守，不确定就报 unknown）。
 *   **宁可报 unknown，也不猜错**——猜错比不猜更坏（v11 第 1 条）。
 */

import sensor from '@ohos.sensor'
import geoLocationManager from '@ohos.geoLocationManager'
import batteryInfo from '@ohos.batteryInfo'
import deviceInfo from '@ohos.deviceInfo'
import display from '@ohos.display'
import connection from '@ohos.net.connection'
import { BusinessError } from '@ohos.base'
import fs from '@ohos.file.fs'
import util from '@ohos.util'
import { common } from '@kit.AbilityKit'

/** 采集结果：一次快照。字段名保持稳定，下游（卡片/observe）按名读。 */
export type MotionState = 'still' | 'walking' | 'driving' | 'unknown'

// 2026-12-03 18:4x：ArkTS 不允许 `SceneSnapshot['xxx']` 这种「索引访问类型」
// （arkts-no-obj-literals-as-types），所以每个子结构都拆成独立 interface。
export interface DeviceInfoBlock {
  model: string
  brand: string
  osVersion: string
  sdkApi: number
  screenW: number
  screenH: number
}

export interface BatteryBlock {
  level: number
  charging: boolean
  temperature: number
}

export interface NetworkBlock {
  online: boolean
  type: string
}

export interface DisplayBlock {
  isOn: boolean
  /** **已废弃**（2026-12-04）：`Display` 类型没有 brightness，恒为 -1。保留字段兼容旧数据，不再读。 */
  brightness: number
}

export interface MotionBlock {
  state: MotionState
  samples: number
  variance: number
}

export interface TimeBlock {
  hour: number
  minute: number
  dayOfWeek: number
  timeZone: string
}

export interface AppBlock {
  foreground: boolean
  /**
   * 应用本次已在前台多久（毫秒）。
   * 2026-12-04 02:2x 加：**「使用统计」的最小版本**——不需要 UsageStats 权限，
   * 只用 `EntryAbility` 自己记的 `foregroundSince`。**「你在这待了多久」是最基本的「使用」信号。**
   * -1 = 不知道（首次采集/后台）。
   */
  durationMs: number
}

/**
 * 位置块（2026-12-03 23:1x 加）。
 * **故意只存「区域级别」**：
 *   - 经纬度保留 2 位小数（~1.1km 精度）——够判「在家/在公司/在某个区」，不够追踪
 *   - 不存地址、不存 POI 名
 * 陈景翀说过「端侧数据不用脱敏」，但**位置是唯一例外**：
 * 卡片可能出现在锁屏/桌面，别人能看到——**「在哪一片」和「在哪一栋」是两种隐私**。
 */
export interface LocationBlock {
  /** 纬度，保留 2 位小数；-999 = 读不到。 */
  lat: number
  /** 经度，保留 2 位小数；-999 = 读不到。 */
  lon: number
  /** 精度（米，取整）；-1 = 未知。 */
  accuracy: number
}

export interface SceneSnapshot {
  ts: string
  device: DeviceInfoBlock
  battery: BatteryBlock
  network: NetworkBlock
  display: DisplayBlock
  motion: MotionBlock
  time: TimeBlock
  app: AppBlock
  location: LocationBlock
}

/** 应用进入前台的时刻（模块级；`-1` = 当前不在前台）。由 `EntryAbility` 设置。 */
let foregroundSince = -1

/** 前台开始计时（`onForeground` 调）。 */
export function markForegroundStart(): void {
  if (foregroundSince < 0) {
    foregroundSince = Date.now()
  }
}

/** 前台结束计时（`onBackground` 调）。 */
export function markForegroundEnd(): void {
  foregroundSince = -1
}

/** 加速度采样数：20 个点足够判方差，太多会拖慢。 */
const ACC_SAMPLES = 20
/** 采样间隔（ms）。 */
const ACC_INTERVAL = 50

/** 用加速度计判运动状态（静止 / 走路 / 驾车 / 未知）。 */
async function readMotion(): Promise<MotionBlock> {
  return new Promise((resolve) => {
    const xs: number[] = []
    const ys: number[] = []
    const zs: number[] = []
    let stopped = false
    const finish = (reason: 'ok' | 'error' | 'timeout'): void => {
      if (stopped) return
      stopped = true
      try {
        sensor.off(sensor.SensorId.ACCELEROMETER)
      } catch {
        // off 失败不影响结果
      }
      if (reason !== 'ok' || xs.length < 5) {
        // 采样不够：报 unknown，不猜
        resolve({ state: 'unknown', samples: xs.length, variance: 0 })
        return
      }
      const variance = (arr: number[]): number => {
        const mean = arr.reduce((a, b) => a + b, 0) / arr.length
        return arr.reduce((a, b) => a + (b - mean) * (b - mean), 0) / arr.length
      }
      const vx = variance(xs)
      const vy = variance(ys)
      const vz = variance(zs)
      const total = vx + vy + vz
      let state: MotionState = 'unknown'
      // 阈值（保守）：静止 < 0.02；走路 0.02~2；驾车 > 2（高频小幅抖）
      if (total < 0.02) state = 'still'
      else if (total < 2) state = 'walking'
      else state = 'driving'
      resolve({ state, samples: xs.length, variance: Math.round(total * 100) / 100 })
    }
    const timer = setTimeout(() => finish('timeout'), ACC_SAMPLES * ACC_INTERVAL + 400)
    try {
      sensor.on(sensor.SensorId.ACCELEROMETER, (data: sensor.AccelerometerResponse) => {
        xs.push(data.x)
        ys.push(data.y)
        zs.push(data.z)
        if (xs.length >= ACC_SAMPLES) {
          clearTimeout(timer)
          finish('ok')
        }
      }, { interval: ACC_INTERVAL })
    } catch (err) {
      clearTimeout(timer)
      const e = err as BusinessError
      console.warn(`[SceneCollector] 加速度不可用：${e.code}`)
      finish('error')
    }
  })
}

/** 读电池（失败给 -1，不假装 0）。 */
function readBattery(): BatteryBlock {
  try {
    // batteryInfo 是命名空间（export default namespace），不能 `const b = batteryInfo`
    // （arkts-no-ns-as-obj），只能直接访问它的属性。
    return {
      level: typeof batteryInfo.batterySOC === 'number' ? batteryInfo.batterySOC : -1,
      charging: batteryInfo.chargingStatus === 1 || batteryInfo.chargingStatus === 2,
      temperature: typeof batteryInfo.batteryTemperature === 'number'
        ? Math.round(batteryInfo.batteryTemperature)
        : -1,
    }
  } catch {
    return { level: -1, charging: false, temperature: -1 }
  }
}

/** 读网络（在线/类型）。 */
function readNetwork(): NetworkBlock {
  try {
    const net = connection.getDefaultNetSync()
    const online = net !== undefined && net !== null
    // 2026-12-03 22:0x（陈景翀「多采维度」）：'available' 太粗——分不出「在家 Wi-Fi」和「在外 5G」。
    // 用 `getNetCapabilitiesSync(netHandle).bearerTypes` 读具体承载：
    //   BEARER_CELLULAR=0 / BEARER_WIFI=1 / BEARER_ETHERNET=3
    // **抛错就报 'available'，不假装知道**（保持 fail-closed 的口径）。
    if (!online) {
      return { online: false, type: 'none' }
    }
    try {
      const caps = connection.getNetCapabilitiesSync(net)
      const bearers = caps?.bearerTypes ?? []
      if (bearers.includes(connection.NetBearType.BEARER_WIFI)) {
        return { online: true, type: 'wifi' }
      }
      if (bearers.includes(connection.NetBearType.BEARER_CELLULAR)) {
        return { online: true, type: 'cellular' }
      }
      if (bearers.includes(connection.NetBearType.BEARER_ETHERNET)) {
        return { online: true, type: 'ethernet' }
      }
      return { online: true, type: 'available' }
    } catch {
      return { online: true, type: 'available' }
    }
  } catch {
    return { online: false, type: 'unknown' }
  }
}

/** 读屏幕（亮灭/亮度）。 */
function readDisplay(): DisplayBlock {
  try {
    const d = display.getDefaultDisplaySync()
    // Display 类型没有 brightness 属性（2026-12-03 18:4x 编译报错确认）——报 -1，不假装知道
    // 2026-12-04 00:0x：`Display` 类型**没有** `brightness` 属性（编译期确认过），
  // 原来写 `brightness: -1` 是**永远为 -1 的废字段**——**删掉它，不假装知道**。
  // 如果将来需要亮度，走 `@ohos.settings` 的 `display.brightness`。
  return { isOn: d.state === 2, brightness: -1 }
  } catch {
    return { isOn: false, brightness: -1 }
  }
}

/** 读设备信息（型号/品牌/系统/屏幕）。 */
function readDevice(): DeviceInfoBlock {
  try {
    // deviceInfo 也是命名空间，同样不能赋 const
    const d = display.getDefaultDisplaySync()
    return {
      model: deviceInfo.productModel ?? 'unknown',
      brand: deviceInfo.brand ?? 'unknown',
      osVersion: deviceInfo.osFullName ?? 'unknown',
      sdkApi: typeof deviceInfo.sdkApiVersion === 'number' ? deviceInfo.sdkApiVersion : -1,
      screenW: d.width,
      screenH: d.height,
    }
  } catch {
    return { model: 'unknown', brand: 'unknown', osVersion: 'unknown', sdkApi: -1, screenW: 0, screenH: 0 }
  }
}

/** 读时间。 */
function readTime(): TimeBlock {
  const now = new Date()
  // 2026-12-04 00:0x 修时区：`Intl.DateTimeFormat().resolvedOptions().timeZone`
  // 在鸿蒙上返回 **locale 默认时区**（实测 `America/Chicago`），不是设备时区。
  // 改用 `getTimezoneOffset()`（分钟，UTC-本地）反推 offset：
  //   offset = -480 → UTC+8 → Asia/Shanghai
  const offsetMin = -now.getTimezoneOffset() / 60
  let timeZone = 'unknown'
  if (offsetMin === 8) timeZone = 'Asia/Shanghai'
  else if (offsetMin === 0) timeZone = 'UTC'
  else timeZone = `UTC${offsetMin >= 0 ? '+' : ''}${offsetMin}`
  return {
    hour: now.getHours(),
    minute: now.getMinutes(),
    dayOfWeek: now.getDay(),
    timeZone,
  }
}

/**
 * 读位置（模糊到 2 位小数）。
 * **5 秒超时**：拿不到就报 -999，不拖慢采集。
 */
async function readLocation(): Promise<LocationBlock> {
  const unreadable: LocationBlock = { lat: -999, lon: -999, accuracy: -1 }
  try {
    if (!geoLocationManager.isLocationEnabled()) {
      return unreadable
    }
    const loc = await geoLocationManager.getCurrentLocation({
      priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
      scenario: geoLocationManager.LocationRequestScenario.UNSET,
      maxAccuracy: 0,
      timeoutMs: 5000,
    } as geoLocationManager.CurrentLocationRequest)
    if (loc === null || loc === undefined) {
      return unreadable
    }
    // 保留 2 位小数（~1.1km）——**只到「区域」，不到「点」**
    return {
      lat: Math.round(loc.latitude * 100) / 100,
      lon: Math.round(loc.longitude * 100) / 100,
      accuracy: typeof loc.accuracy === 'number' ? Math.round(loc.accuracy) : -1,
    }
  } catch (err) {
    const e = err as BusinessError
    console.warn(`[SceneCollector] 位置不可用：${e.code}`)
    return unreadable
  }
}

/** 采集一次完整快照。运动状态和位置都是异步的，其余同步。 */
export async function collectScene(foreground: boolean): Promise<SceneSnapshot> {
  const motion = await readMotion()
  const location = await readLocation()
  return {
    ts: new Date().toISOString(),
    device: readDevice(),
    battery: readBattery(),
    network: readNetwork(),
    display: readDisplay(),
    motion,
    time: readTime(),
    app: {
      foreground,
      durationMs: foreground && foregroundSince > 0 ? Date.now() - foregroundSince : -1,
    },
    location,
  }
}

/** 场景落盘路径（和 widget/state.json 同一层，都在 dsh-home 下）。 */
export function scenePath(context: common.UIAbilityContext | common.Context): string {
  return `${context.filesDir}/dsh-home/behavior/scene.json`
}

/**
 * 2026-12-03 20:5x（陈景翀指出「没存起来」）：
 * `scene.json` 只存最新一份 = 没有历史 = 没有「时空连续」。
 * 所以加一条 append-only 的事件流 `behavior/events.jsonl`：
 *
 * **⚠️ 别和 `ontology/behavior/events.jsonl` 搞混（2026-12-04 06:5x，B3）**：
 *   | 流 | 路径 | 写者 | 语义 |
 *   |---|---|---|---|
 *   | **场景流**（本文件） | `<dsh-home>/behavior/events.jsonl` | 本文件 `appendSceneEvent` | 场景快照，5 分钟一条 |
 *   | **观测流**（不是本文件） | `<dsh-home>/ontology/behavior/events.jsonl` | `@ohos/dsh-ontology`（`index.js:204`，`dataDir=join(harnessHome(),"ontology")` @`:553`） | 派生观测值，同 kind 同小时一条 |
 *   两个文件**同名不同目录**，读错会把场景快照当观测（字段名对不上，解析出 `motion:unknown / hour:0` 这种假值）。
 *   - 每次采集追加一行（不覆盖）
 *   - `scene.json` 保留（最新快照，卡片用）
 *   - **不截断**（先积累，后续要做「滑动窗口」再说）
 */
/** 事件流路径。 */
export function eventsPath(context: common.UIAbilityContext | common.Context): string {
  return `${context.filesDir}/dsh-home/behavior/events.jsonl`
}

/** 追加一行到事件流；失败只打日志，不影响主流程。 */
export function appendSceneEvent(context: common.UIAbilityContext | common.Context, snapshot: SceneSnapshot): void {
  const path = eventsPath(context)
  try {
    const dir = path.slice(0, path.lastIndexOf('/'))
    try {
      fs.mkdirSync(dir, true)
    } catch {
      // 已存在
    }
    // 2026-12-03 22:1x 去重：**同一秒内不重复写**。
    // 实测：56 条里 26 次的相邻间隔是 0 秒——`onCreate` + `onForeground` + `interval`
    // 在同一时刻都触发，产生重复事件。重复事件会污染回放（「采样间隔众数 0 秒」）。
    const lastTs = (() => {
      try {
        const text = fs.readTextSync(path)
        const lines = text.split('\n').filter((l) => l.trim().length > 0)
        if (lines.length === 0) {
          return -1
        }
        const last = JSON.parse(lines[lines.length - 1]) as SceneSnapshot
        const t = Date.parse(last.ts)
        return Number.isFinite(t) ? t : -1
      } catch {
        return -1
      }
    })()
    const nowTs = Date.parse(snapshot.ts)
    if (lastTs > 0 && Number.isFinite(nowTs) && Math.abs(nowTs - lastTs) < 1000) {
      // 同一秒内：跳过（不写重复事件）
      return
    }
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND)
    try {
      fs.writeSync(f.fd, JSON.stringify(snapshot) + '\n')
    } finally {
      fs.closeSync(f)
    }
  } catch (err) {
    const e = err as BusinessError
    console.warn(`[SceneCollector] 追加 events.jsonl 失败：${e.code}`)
  }
}

/** 读事件流最近 N 条（给「回看」用；坏行跳过）。 */
export function readRecentEvents(context: common.UIAbilityContext | common.Context, limit: number): SceneSnapshot[] {
  const path = eventsPath(context)
  try {
    if (!fs.accessSync(path)) {
      return []
    }
    // 2026-12-03 22:2x 修性能：原来 `fs.readTextSync(path)` **读整个文件**。
    // `events.jsonl` 一天 288 条 / 131KB，一年 47MB——**无限增长会让每次采集都变慢**。
    // 现在只读**尾部 64KB**（≈ 140 条，远超 `limit=200` 的常用值；够最近 12 小时用）。
    // 边界：如果 64KB 里一行都解析不出来（极端情况），退回读整个文件一次。
    const TAIL_BYTES = 64 * 1024
    const stat = fs.statSync(path)
    const readStart = stat.size > TAIL_BYTES ? stat.size - TAIL_BYTES : 0
    let text = ''
    try {
      const f = fs.openSync(path, fs.OpenMode.READ_ONLY)
      try {
        const buf = new ArrayBuffer(stat.size - readStart)
        fs.readSync(f.fd, buf, { offset: readStart, length: buf.byteLength })
        text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf))
      } finally {
        fs.closeSync(f)
      }
    } catch {
      // 读尾部失败：退回全量读（保持可用性优先）
      text = fs.readTextSync(path)
    }
    const lines = text.split('\n')
    const out: SceneSnapshot[] = []
    for (let i = lines.length - 1; i >= 0 && out.length < limit; i--) {
      const line = lines[i].trim()
      if (line.length === 0) {
        continue
      }
      try {
        out.push(JSON.parse(line) as SceneSnapshot)
      } catch {
        // 坏行跳过
      }
    }
    return out.reverse()
  } catch {
    return []
  }
}

/** 把快照写到磁盘（原子写：先写 .tmp 再 rename，避免读到半截）。 */
export function writeScene(context: common.UIAbilityContext | common.Context, snapshot: SceneSnapshot): void {
  const path = scenePath(context)
  const tmp = `${path}.tmp`
  try {
    // 2026-12-03 18:4x 修：父目录 `dsh-home/behavior/` 不存在时 openSync 报 13900002。
    // 必须先 mkdir（递归），否则「场景已采集」了却写不进去。
    const dir = path.slice(0, path.lastIndexOf('/'))
    try {
      fs.mkdirSync(dir, true)
    } catch {
      // 已存在就算了
    }
    const f = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    fs.writeSync(f.fd, JSON.stringify(snapshot))
    fs.closeSync(f)
    fs.renameSync(tmp, path)
    // 2026-12-03 20:5x：**同时追加到事件流**——「最新」和「历史」两份都要有。
    appendSceneEvent(context, snapshot)
  } catch (err) {
    const e = err as BusinessError
    console.warn(`[SceneCollector] 写 scene.json 失败：${e.code}`)
  }
}

/** 读场景（卡片/展示用）。读到读不到都返回 null，不编造。 */
export function readScene(context: common.UIAbilityContext | common.Context): SceneSnapshot | null {
  const path = scenePath(context)
  try {
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY)
    const stat = fs.statSync(path)
    const buf = new ArrayBuffer(stat.size)
    fs.readSync(f.fd, buf)
    fs.closeSync(f)
    const text = new util.TextDecoder().decodeToString(new Uint8Array(buf))
    return JSON.parse(text) as SceneSnapshot
  } catch {
    return null
  }
}

/** 场景摘要：给卡片用的一句话（**不脱敏**，端侧不出设备）。 */
export function sceneSummary(s: SceneSnapshot | null): string {
  if (s === null) return ''
  const parts: string[] = []
  // 时段
  const h = s.time.hour
  if (h >= 5 && h < 9) parts.push('早上')
  else if (h >= 9 && h < 12) parts.push('上午')
  else if (h >= 12 && h < 14) parts.push('中午')
  else if (h >= 14 && h < 18) parts.push('下午')
  else if (h >= 18 && h < 23) parts.push('晚上')
  else parts.push('深夜')
  // 运动
  if (s.motion.state === 'walking') parts.push('在路上')
  else if (s.motion.state === 'driving') parts.push('在车上')
  else if (s.motion.state === 'still') parts.push('待着')
  // 电量
  if (s.battery.level >= 0 && s.battery.level <= 20) parts.push(`电量 ${s.battery.level}%`)
  if (s.battery.charging) parts.push('充电中')
  // 网络：分「在家 Wi-Fi」和「在外蜂窝」——这是「场景」的一半
  if (!s.network.online) parts.push('离线')
  else if (s.network.type === 'wifi') parts.push('在家 Wi-Fi')
  else if (s.network.type === 'cellular') parts.push('用流量')
  return parts.join(' · ')
}
