// 离线模拟真实链路：DEVICE-STATE.md → parseDeviceStateCalendar → index.js 的字段转发 → normalizeObservation → events 行
import { coerceObservationValue, parseDeviceStateCalendar, normalizeObservation } from "/Users/apple/dshharmony/.build/payload/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/observe.js";

const text = "- 时间：2026-12-09 19:23\n- 剪贴板：（空）\n- 今天的日程：无\n";

// 1) 同一天 21:30 采样：源快照 19:23 写，记录时刻 21:30 —— 两个时刻必须分开
const now = new Date(2026, 11, 9, 21, 30).getTime();
const parsed = parseDeviceStateCalendar(text, now);
const forwarded = {
  kind: parsed.observation.kind,
  value: String(parsed.observation.value),
  ref: parsed.observation.ref,
  ts: parsed.observation.ts,
  srcTime: parsed.observation.srcTime,
};
const row = normalizeObservation({ ...forwarded, value: coerceObservationValue(forwarded.kind, forwarded.value) });
const { ok } = { ok: row !== null };
if (!row) { console.error("normalizeObservation rejected the forwarded row"); process.exit(1); }
console.log("同一天采样:", JSON.stringify({ ...row, value: Number(row.value) }));

// 2) 跨午夜 00:05 采样：源快照是 12-09 的 → 拒绝归属 12-10（fail closed）
const midnight = new Date(2026, 11, 10, 0, 5).getTime();
console.log("跨午夜采样:", JSON.stringify(parseDeviceStateCalendar(text, midnight)));

// 3) 没有时间部分的 stamp：日可用，但 srcTime 不硬编造
const noTime = parseDeviceStateCalendar("- 时间：2026-12-09\n- 今天的日程：无\n", now);
console.log("只有日期的 stamp:", JSON.stringify(noTime.observation));
