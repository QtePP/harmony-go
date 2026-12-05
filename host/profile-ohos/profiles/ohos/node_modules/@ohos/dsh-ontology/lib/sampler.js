/**
 * @ohos/dsh-ontology/sampler — one behaviour-sampling tick, with its edges injected.
 *
 * Why this file exists: `index.js` used to do the whole sampling step inline
 * (throttle + read + parse + write), which meant only the parser was under
 * test. The decision logic — same-hour skip, missing file, permission denied,
 * "record threw" — was untestable without a device. Here the edges
 * (`readDeviceState`, `record`, clock) are parameters, so the rules themselves
 * are covered by `test/sampler.test.mjs`, and `index.js` keeps a thin caller.
 *
 * Rules (from `docs/BASE-SIGNALS.md` §5.3):
 *   - at most one sample per local hour (bucket shared with the de-dup rule);
 *   - unreadable is its own reason, never recorded as a count of 0;
 *   - unknown shapes are skipped, never guessed;
 *   - a failed record must not escape, and must not re-hammer the same hour.
 *
 * @param {{now: number, lastBucket: string, readDeviceState: () => string|null, record: (observation: object) => void}} deps
 * @returns {{lastBucket: string, recorded: boolean, reason: string}} the next throttle state and why.
 */
import { hourBucket, parseDeviceStateCalendar } from "./observe.js";
import { observationFromScene } from "./scene-observe.js";

export function sampleDeviceState({ now, lastBucket, readDeviceState, record }) {
	const when = new Date(now);
	if (!Number.isFinite(now) || Number.isNaN(when.getTime())) {
		return { lastBucket, recorded: false, reason: "bad_time" };
	}
	const bucket = hourBucket(when.toISOString());
	if (bucket === null) return { lastBucket, recorded: false, reason: "bad_time" };
	if (bucket === lastBucket) return { lastBucket: bucket, recorded: false, reason: "same_hour" };

	const text = typeof readDeviceState === "function" ? readDeviceState() : null;
	if (typeof text !== "string") return { lastBucket: bucket, recorded: false, reason: "no_file" };

	const parsed = parseDeviceStateCalendar(text, now);
	if (parsed.observation === undefined) {
		return { lastBucket: bucket, recorded: false, reason: parsed.reason ?? "unknown_shape" };
	}

	try {
		record(parsed.observation);
	} catch (error) {
		return { lastBucket: bucket, recorded: false, reason: error?.recordSkipped === true ? "record_skipped" : "record_failed" };
	}
	return { lastBucket: bucket, recorded: true, reason: "recorded" };
}

/**
 * Make one tick's decision visible on disk.
 *
 * Why: the sampler is best-effort and silent by design, so "no behaviour events
 * yet" looks identical to "sampling keeps failing" — the exact trap v11 named
 * (an empty reading that nobody can tell apart from a broken one). Writing the
 * last decision to `behavior/last-sample.json` costs one small file per hour and
 * turns silence into a readable fact: `recorded:false, reason:"no_file"` means
 * the App never wrote `DEVICE-STATE.md`, not that the calendar is empty.
 *
 * @param {{lastBucket: string, recorded: boolean, reason: string}} result - a `sampleDeviceState` result.
 * @param {number} nowMs - epoch ms of the tick.
 * @returns {{v: 1, ts: string, bucket: string, recorded: boolean, reason: string}} the state line.
 */
export function sampleState(result, nowMs) {
	const date = new Date(nowMs);
	if (Number.isNaN(date.getTime())) throw new TypeError("nowMs must be a valid epoch millisecond value");
	return {
		v: 1,
		ts: date.toISOString(),
		bucket: String(result.lastBucket ?? ""),
		recorded: result.recorded === true,
		reason: String(result.reason ?? "unknown"),
	};
}

/**
 * 把「写一条观测」包成「只有真写进去才算成功」。
 *
 * 为什么单独抽出来：2026-12-04 真机发现 `last-sample.json` 写 `recorded:true`，但 `events.jsonl`
 * 没多一行——因为 `observeEvent` 对「同 kind 同小时」返回的是 `{ok:true, recorded:false}`
 * （它把「跳过」当正常返回），而上一版守卫只判 `ok !== true` 就漏了。
 * 这个函数把判据写死成 **`ok===true 且 recorded===true` 才算写成功**，否则抛错，
 * 让 sampler 记 `record_failed`，诊断不再说谎。
 *
 * @param {{kind: string}} observation — 要写的观测（原样传给它）。
 * @param {(observation: object) => {ok: boolean, recorded?: boolean, summary?: string}} observer — 实际写入器（`observeEvent`）。
 * @returns {object} observer 的返回值（已确认真的写了）。
 */
export function recordViaObserver(observation, observer) {
	const result = observer(observation);
	if (result === null || typeof result !== "object") {
		const error = new Error("observer returned no result");
		error.recordFailed = true;
		throw error;
	}
	if (result.ok !== true) {
		const error = new Error(`observer rejected: ${String(result.summary ?? "unknown")}`);
		error.recordFailed = true;
		throw error;
	}
	if (result.recorded !== true) {
		// 2026-12-05 20:35 真机：同 kind 同小时被观察器跳过时，之前一律记 `record_failed`——
		// 那只说明「没写」，没说明「写坏了」。跳过与失败必须分开，否则诊断会把正常去重当故障。
		const error = new Error(`observer skipped: ${String(result.summary ?? "same hour")}`);
		error.recordSkipped = true;
		throw error;
	}
	return result;
}

/**
 * 采样「场景历史」里最新一条快照 → 一个 `scene_state` 观测。
 *
 * 与 `sampleDeviceState` 同一套理由：每小时最多一条、失败静默、reason 可区分。
 * 读的是 `behavior/events.jsonl` 的**最后一行**（只取最后一行，不回扫整份历史）。
 *
 * @param {{now: number, lastBucket?: string, readScene?: () => (string|null), record: (observation: object) => void}} deps
 * @returns {{lastBucket: string, recorded: boolean, reason: string}}
 */
export function sampleScene({ now, lastBucket = "", readScene, record }) {
	const when = new Date(now);
	if (!Number.isFinite(now) || Number.isNaN(when.getTime())) return { lastBucket, recorded: false, reason: "bad_time" };
	const bucket = hourBucket(when.toISOString());
	if (bucket === null) return { lastBucket, recorded: false, reason: "bad_time" };
	if (bucket === lastBucket) return { lastBucket: bucket, recorded: false, reason: "same_hour" };

	const text = typeof readScene === "function" ? readScene() : null;
	if (typeof text !== "string") return { lastBucket: bucket, recorded: false, reason: "no_file" };

	const lines = text.split("\n").map((line) => line.trim()).filter((line) => line.length > 0);
	if (lines.length === 0) return { lastBucket: bucket, recorded: false, reason: "no_file" };
	let snapshot;
	try {
		snapshot = JSON.parse(lines[lines.length - 1]);
	} catch {
		return { lastBucket: bucket, recorded: false, reason: "unreadable" };
	}
	const observation = observationFromScene(snapshot);
	if (observation === null) return { lastBucket: bucket, recorded: false, reason: "unknown_shape" };

	try {
		record(observation);
	} catch (error) {
		return { lastBucket: bucket, recorded: false, reason: error?.recordSkipped === true ? "record_skipped" : "record_failed" };
	}
	return { lastBucket: bucket, recorded: true, reason: "recorded" };
}
