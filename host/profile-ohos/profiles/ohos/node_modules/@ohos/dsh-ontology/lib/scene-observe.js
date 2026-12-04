/**
 * @ohos/dsh-ontology/scene-observe — turn one scene snapshot into a bounded observation.
 *
 * 为什么有它：陈景翀 2026-12-03 20:44「端侧的时空连续的数据是不是太少了 我们也没有存起来」——
 * 另一条线已经把快照写进 `<dsh-home>/behavior/events.jsonl`，但那是**文件**，底座层读不到「行为」。
 * 这个模块把最新一条快照压成一个**有界**的观测（`scene_state`，8 个取值），交给 sampler 去重后落
 * `ontology/behavior/events.jsonl`；原始数值（加速度方差、亮度、坐标）**不出这个函数**。
 *
 * 边界：
 *   - 只读快照里的 `motion.state` 与 `display.isOn` 两个字段，其余一概不看；
 *   - 形状不对、缺字段 → null（fail closed，不猜）。
 *
 * @see docs/BASE-SIGNALS.md — 观测契约
 */

const MOTION_VALUES = Object.freeze(["still", "walking", "driving", "unknown"]);

/**
 * @param {unknown} snapshot - a parsed scene snapshot (`{ts, motion:{state}, display:{isOn}}`).
 * @returns {{kind: "scene_state", value: string, ref: string, ts?: string}|null}
 */
export function observationFromScene(snapshot) {
	if (snapshot === null || typeof snapshot !== "object") return null;
	const scene = /** @type {Record<string, any>} */ (snapshot);
	const rawMotion = scene.motion !== null && typeof scene.motion === "object" ? scene.motion.state : undefined;
	const rawDisplay = scene.display !== null && typeof scene.display === "object" ? scene.display.isOn : undefined;
	if (typeof rawDisplay !== "boolean") return null;
	const motion = MOTION_VALUES.includes(rawMotion) ? rawMotion : "unknown";
	const ts = typeof scene.ts === "string" && !Number.isNaN(Date.parse(scene.ts)) ? scene.ts : undefined;
	if (ts === undefined) return null;
	return {
		kind: "scene_state",
		value: `${motion}/${rawDisplay ? "on" : "off"}`,
		ref: `scene:${ts}`,
		ts,
	};
}
