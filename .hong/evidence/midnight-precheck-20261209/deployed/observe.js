/**
 * @ohos/dsh-ontology/observe — the contract for one end-side observation.
 *
 * Why this file exists: `docs/BASE-SIGNALS.md` found that the end side CAN see
 * calendar / clipboard / app-open / trigger signals, but nothing turns them
 * into durable candidates, and the 23-predicate vocabulary has no slot for
 * time/space behaviour. That design is waiting on one decision (extend the
 * vocabulary vs. a separate event stream). This module is the part that does
 * NOT depend on that decision: **what counts as a valid observation**.
 *
 * Rules enforced here (all drop-to-null, never guess):
 *   - `kind` must be one of the frozen kinds below — the model or the data
 *     cannot invent an observation type;
 *   - `value` is a bounded number or a closed enum, never free text — a
 *     calendar title, clipboard body or contact name must never reach storage;
 *   - `ref` is required: an observation without an evidence coordinate is not
 *     an observation (same rule as facts: no evidence, no entry);
 *   - the output is `status: "proposed"` + `source: "system"` — an observation
 *     never writes an asserted fact (R3 of docs/RESTRICTED-VIEW.md).
 *
 * @see docs/BASE-SIGNALS.md — §3 (event shape) / §5 (missing pieces)
 */

/**
 * Kind → value spec. Frozen: adding a kind is a code + docs change, never a
 * config/state change.
 *
 * @type {Readonly<Record<string, {shape: 'int', min: number, max: number} | {shape: 'enum', values: readonly string[]}>>}
 */
export const OBSERVATION_KINDS = Object.freeze({
	// How many calendar events today (count only; titles stay in DEVICE-STATE.md).
	calendar_day_count: Object.freeze({ shape: "int", min: 0, max: 100 }),
	// Busiest hour of the day, 0–23 (derived, no titles).
	calendar_busy_hour: Object.freeze({ shape: "int", min: 0, max: 23 }),
	// Clipboard content CLASS only — never the text itself.
	clipboard_kind: Object.freeze({ shape: "enum", values: Object.freeze(["text", "url", "address", "empty"]) }),
	// Hour at which the device was unlocked, 0–23.
	device_unlock_hour: Object.freeze({ shape: "int", min: 0, max: 23 }),
	// Coarse on-device state from a scene snapshot: `<motion>/<screen>`; never raw sensor values.
	// 2026-12-04 22:0x 加：场景历史（SceneCollector 的 behavior/events.jsonl）此前只是文件，
	// 底座读不到「行为」；这个 kind 把最新一条快照压成一个有界的、可去重的观测。
	scene_state: Object.freeze({
		shape: "enum",
		values: Object.freeze([
			"still/on",
			"still/off",
			"walking/on",
			"walking/off",
			"driving/on",
			"driving/off",
			"unknown/on",
			"unknown/off",
		]),
	}),
});

/** @type {readonly string[]} */
export const OBSERVATION_KIND_IDS = Object.freeze(Object.keys(OBSERVATION_KINDS));

/** Longest evidence coordinate we accept. */
const REF_MAX = 120;

/**
 * Validate one observation and return its canonical shape.
 *
 * @param {{kind?: string, value?: unknown, ref?: string, ts?: string}} [input] - raw observation.
 * @returns {{v: 1, kind: string, value: number|string, ref: string, source: 'system', status: 'proposed', ts?: string}|null}
 *   canonical observation, or null when any rule fails (fail closed).
 */
export function normalizeObservation(input) {
	if (input === null || typeof input !== "object") return null;
	const kind = typeof input.kind === "string" ? input.kind.trim() : "";
	const spec = OBSERVATION_KINDS[kind];
	if (spec === undefined) return null;

	const ref = typeof input.ref === "string" ? input.ref.trim() : "";
	if (ref.length === 0 || ref.length > REF_MAX) return null;

	const value = input.value;
	if (spec.shape === "int") {
		if (typeof value !== "number" || !Number.isInteger(value)) return null;
		if (value < spec.min || value > spec.max) return null;
	} else {
		if (typeof value !== "string" || !spec.values.includes(value)) return null;
	}

	/** @type {{v: 1, kind: string, value: number|string, ref: string, source: 'system', status: 'proposed', ts?: string}} */
	const out = { v: 1, kind, value, ref, source: "system", status: "proposed" };

	if (input.ts !== undefined) {
		if (typeof input.ts !== "string" || Number.isNaN(Date.parse(input.ts))) return null;
		out.ts = input.ts;
	}

	return out;
}

/**
 * Tool arguments arrive as JSON; the tool schema declares `value` as a string,
 * so an integer kind may arrive as "3". Coerce only the unambiguous form —
 * anything else passes through untouched and is rejected by
 * `normalizeObservation` (never guessed).
 *
 * @param {string} kind - observation kind.
 * @param {unknown} value - raw tool argument.
 * @returns {unknown} canonical-ish value for `normalizeObservation`.
 */
export function coerceObservationValue(kind, value) {
	const spec = OBSERVATION_KINDS[kind];
	if (spec === undefined) return undefined;
	if (spec.shape === "int" && typeof value === "string" && /^-?\d+$/.test(value.trim())) return Number(value.trim());
	return value;
}

/**
 * Why an observation was dropped, for logs and for the panel later.
 *
 * @param {unknown} input - raw observation.
 * @returns {string|null} reason code, or null when the observation is valid.
 */
export function rejectionOf(input) {
	if (input === null || typeof input !== "object") return "not_an_object";
	const kind = typeof input.kind === "string" ? input.kind.trim() : "";
	const spec = OBSERVATION_KINDS[kind];
	if (spec === undefined) return "unknown_kind";
	const ref = typeof input.ref === "string" ? input.ref.trim() : "";
	if (ref.length === 0) return "missing_ref";
	if (ref.length > REF_MAX) return "ref_too_long";
	const value = input.value;
	if (spec.shape === "int") {
		if (typeof value !== "number" || !Number.isInteger(value)) return "value_not_int";
		if (value < spec.min || value > spec.max) return "value_out_of_range";
	} else if (typeof value !== "string" || !spec.values.includes(value)) {
		return "value_not_in_enum";
	}
	if (input.ts !== undefined && (typeof input.ts !== "string" || Number.isNaN(Date.parse(input.ts)))) {
		return "bad_ts";
	}
	return null;
}

/**
 * Local-hour bucket of one instant, e.g. "2026-12-2T9".
 *
 * Exported so the sampler in `index.js` throttles on exactly the same bucket
 * the de-duplication rule uses (one definition, not two).
 *
 * @param {string} ts - ISO instant.
 * @returns {string|null} bucket key, or null when the instant is unparseable.
 */
export function hourBucket(ts) {
	const date = new Date(ts);
	if (Number.isNaN(date.getTime())) return null;
	return `${date.getFullYear()}-${date.getMonth() + 1}-${date.getDate()}T${date.getHours()}`;
}

/**
 * De-duplication rule from `docs/BASE-SIGNALS.md` §3: one observation per kind
 * per hour. An unchanged, repeated signal is not a new behaviour, and storing
 * every poll would turn the event stream into a sampling-rate counter.
 *
 * @param {Array<object>} previous - already-stored observations (malformed entries are ignored).
 * @param {object} observation - a normalized observation that carries `ts`.
 * @returns {{record: boolean, reason?: string}} whether to append it.
 */
export function shouldRecord(previous, observation) {
	if (observation === null || typeof observation !== "object" || typeof observation.ts !== "string") {
		throw new TypeError("observation must be normalized and carry ts");
	}
	const bucket = hourBucket(observation.ts);
	if (bucket === null) throw new TypeError("observation.ts must be a parseable instant");
	const list = Array.isArray(previous) ? previous : [];
	for (const entry of list) {
		if (entry === null || typeof entry !== "object") continue;
		if (entry.kind !== observation.kind) continue;
		if (typeof entry.ts !== "string") continue;
		if (hourBucket(entry.ts) === bucket) return { record: false, reason: "same_hour" };
	}
	return { record: true };
}

/** The writer's own timestamp (`NodeHost.writeDeviceState`: `- 时间：YYYY-MM-DD HH:mm`). */
const STAMP_PREFIX = "- 时间：";

/** Local `YYYY-MM-DD` — the same convention `calendar:<day>` refs and `ref` use. */
function localDay(date) {
	return `${String(date.getFullYear()).padStart(4, "0")}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}

/**
 * The local day the snapshot was written on, or `null` when there is no usable stamp.
 *
 * Why the stamp decides the day: `DEVICE-STATE.md` is written **only at app start**
 * (`NodeHost.writeDeviceState` is called from one place), so its calendar line means
 * "the count on the day the app started", not "today". Any `YYYY-MM-DD` that is not a
 * real date also lands here as `stale_source` — a stamp that cannot equal today is
 * rejected either way.
 *
 * @param {string} text - full `DEVICE-STATE.md` content.
 * @returns {string|null}
 */
function stampedDay(text) {
	const line = text.split("\n").find((candidate) => candidate.startsWith(STAMP_PREFIX));
	if (line === undefined) return null;
	const match = /^(\d{4})-(\d{2})-(\d{2})(?:[ T]\d{2}:\d{2})?$/.exec(line.slice(STAMP_PREFIX.length).trim());
	if (match === null) return null;
	return `${match[1]}-${match[2]}-${match[3]}`;
}

/**
 * Parse the calendar line the App writes into `DEVICE-STATE.md`
 * (`NodeHost.todayCalendarLabel`: `N 个，最近：<title>（HH:MM）` / `无` / `（未授权，读不到）`).
 *
 * This is the startup/每轮 sample source for `observe`: the App already writes
 * the line, so the Node side needs no bridge to know the event count. But the file
 * is a **startup snapshot**, so a count is only attributable to *today* when the
 * writer's own stamp says the file was written today:
 *   - no stamp / unparseable stamp → `no_stamp` (fail closed, never guess a day);
 *   - stamp day ≠ local today        → `stale_source` (2026-12-09 真机：12-08 启动的
 *     快照在 12-09 每小时被记成当天的 0；跨午夜同理);
 *   - unreadable calendar            → `unreadable`;
 *   - unknown shape                  → `unknown_shape`.
 * The title is parsed only far enough to be discarded — it must never leave here.
 *
 * @param {string} text - full `DEVICE-STATE.md` content.
 * @param {number} nowMs - epoch ms used for the day label and `ts`.
 * @returns {{observation?: object, reason?: string}} an `observe` input, or why not.
 */
export function parseDeviceStateCalendar(text, nowMs) {
	if (typeof text !== "string") return { reason: "no_line" };
	const date = new Date(nowMs);
	if (Number.isNaN(date.getTime())) throw new TypeError("nowMs must be a valid epoch millisecond value");
	const line = text.split("\n").find((candidate) => candidate.startsWith("- 今天的日程："));
	if (line === undefined) return { reason: "no_line" };
	const day = localDay(date);
	const fileDay = stampedDay(text);
	if (fileDay === null) return { reason: "no_stamp" };
	if (fileDay !== day) return { reason: "stale_source" };
	const body = line.slice("- 今天的日程：".length).trim();
	if (body.startsWith("（未授权") || body.startsWith("（读不到")) return { reason: "unreadable" };
	const base = {
		v: 1,
		kind: "calendar_day_count",
		ref: `calendar:${day}`,
		source: "system",
		status: "proposed",
		ts: date.toISOString(),
	};
	if (body === "无") return { observation: { ...base, value: 0 } };
	const match = /^(\d+)\s*个/.exec(body);
	if (match === null) return { reason: "unknown_shape" };
	return { observation: { ...base, value: Number(match[1]) } };
}
