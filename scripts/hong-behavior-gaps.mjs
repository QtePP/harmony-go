#!/usr/bin/env node
/**
 * hong-behavior-gaps — 「已采到的场景快照」和「底座记下的观测」差了几个小时桶（只读）。
 *
 * 为什么有它（2026-12-09 凌晨，底座线）：
 *   `docs/BASE-SIGNALS.md` 已证「采样的小时节拍由 advisory turn 驱动，turn 依赖 App 页面在前台」；
 *   而 `SceneCollector` 在后台仍写 `<dsh-home>/behavior/events.jsonl`（WorkScheduler 约 2 小时一条）。
 *   旧实现 `sampleScene()` 只取**最后一行** → 后台那几个小时的快照，等回到前台时已被跳过。
 *   本轮加了留迟补洞（`lib/scene-backfill.js`），这个脚本是它的**验收仪器**：
 *     ① 数「原始快照有桶、底座没有观测」的缺口；
 *     ② 用**和线上同一条路径**（`sceneBacklog` → `normalizeObservation` → `shouldRecord`）模拟这次回填会写几条；
 *     ③ `--at <ISO>` 可回放到过去某一刻，验「当时那拍本来能补回哪些桶」——历史是 append-only，可复算。
 *
 * 用法：
 *   node scripts/hong-behavior-gaps.mjs                    # 设备上拉两份流（只读），按当前时刻算
 *   node scripts/hong-behavior-gaps.mjs --hours 24         # 回看窗口（默认 24，与线上 BACKFILL_HOURS 一致）
 *   node scripts/hong-behavior-gaps.mjs --at 2026-12-08T04:05:00Z   # 回放到过去某一刻
 *   node scripts/hong-behavior-gaps.mjs --dir <path>       # 用本地已拉下来的两份文件（离线复跑）
 *   node scripts/hong-behavior-gaps.mjs --selftest         # 内置断言（离线基线）
 *   node scripts/hong-behavior-gaps.mjs --json             # 机器可读
 *
 * 退出码：0 = 算完（0 个缺口也是成功）；1 = 输入有问题（文件读不到/形状不对）；2 = 无设备（未验）
 *
 * 边界：只读（设备侧只 `hdc file recv`）；不改设备、不改事件流、不写仓库。
 */
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { resolveDevice } from "./lib/hong-device.mjs";
import { hourBucket, normalizeObservation, shouldRecord } from "../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/observe.js";
import { sceneBacklog, readTailText } from "../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/scene-backfill.js";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const DEVICE_HOME = "/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home";
const RAW_FILE = "behavior/events.jsonl";
const OBSERVED_FILE = "ontology/behavior/events.jsonl";

/** 与线上 `index.js` 的 `BEHAVIOR_SCAN_LINES` 一致：观察器只扫尾 200 行做同小时去重。 */
const BEHAVIOR_SCAN_LINES = 200;

/**
 * 解析 JSONL，坏行忽略（与 `recentObservations` 同口径）。
 * @param {string} text
 * @returns {{rows: object[], bad: number}}
 */
export function parseRows(text) {
	const rows = [];
	let bad = 0;
	for (const line of String(text).split("\n")) {
		const trimmed = line.trim();
		if (trimmed.length === 0) continue;
		try {
			const parsed = JSON.parse(trimmed);
			if (parsed !== null && typeof parsed === "object") rows.push(parsed);
			else bad += 1;
		} catch {
			bad += 1;
		}
	}
	return { rows, bad };
}

/** @param {object[]} rows @param {string} kind @returns {Set<string>} 窗口内该 kind 的小时桶 */
function bucketsOf(rows, kind, from, to) {
	const buckets = new Set();
	for (const row of rows) {
		if (row.kind !== kind || typeof row.ts !== "string") continue;
		const at = Date.parse(row.ts);
		if (!Number.isFinite(at) || at < from || at > to) continue;
		const bucket = hourBucket(row.ts);
		if (bucket !== null) buckets.add(bucket);
	}
	return buckets;
}

/**
 * 用线上同一条路径模拟一次回填：`sceneBacklog` → `normalizeObservation` → `shouldRecord`（尾 200 行）。
 *
 * @param {{rawText: string, observedRows: object[], now: number, hours: number, max: number}} input
 * @returns {{candidates: object[], recorded: object[], skipped: number, failed: number, backlog: object}}
 *   `backlog` 原样透出 `sceneBacklog` 的 stats/reason，便于解释「为什么是 0 条」。
 */
export function simulateBackfill({ rawText, observedRows, now, hours, max }) {
	const previous = observedRows
		.filter((row) => typeof row.ts === "string" && Number.isFinite(Date.parse(row.ts)) && Date.parse(row.ts) <= now)
		.slice(-BEHAVIOR_SCAN_LINES);
	const currentBucket = hourBucket(new Date(now).toISOString()) ?? "";
	const backlog = sceneBacklog({ text: rawText, now, hours, max, excludeBucket: currentBucket });
	const recorded = [];
	let skipped = 0;
	let failed = 0;
	for (const candidate of backlog.observations) {
		const normalized = normalizeObservation(candidate);
		if (normalized === null) {
			failed += 1;
			continue;
		}
		const decision = shouldRecord(previous, normalized);
		if (!decision.record) {
			skipped += 1;
			continue;
		}
		previous.push(normalized);
		recorded.push(normalized);
	}
	return { candidates: backlog.observations, recorded, skipped, failed, backlog };
}

/**
 * 缺口报告：窗口内「原始快照有桶、底座 scene_state 没有行」的桶。
 *
 * @param {{rawRows: object[], observedRows: object[], now: number, hours: number}} input
 * @returns {{from: number, to: number, rawBuckets: Set<string>, observedBuckets: Set<string>, missing: string[]}}
 */
export function gapReport({ rawRows, observedRows, now, hours }) {
	const from = now - hours * 3600 * 1000;
	// 原始快照没有 kind 字段：按「ts 可解析」筛窗口内的桶。
	const rawBuckets = new Set();
	for (const row of rawRows) {
		if (typeof row.ts !== "string") continue;
		const at = Date.parse(row.ts);
		if (!Number.isFinite(at) || at < from || at > now) continue;
		const bucket = hourBucket(row.ts);
		if (bucket !== null) rawBuckets.add(bucket);
	}
	const observedBuckets = bucketsOf(observedRows, "scene_state", 0, now); // 桶的观测可能落在窗口起点之前（跨边界桶），不能按窗口裁掉
	const currentBucket = hourBucket(new Date(now).toISOString()) ?? "";
	const missing = [...rawBuckets].filter((bucket) => bucket !== currentBucket && !observedBuckets.has(bucket)).sort();
	return { from, to: now, rawBuckets, observedBuckets, missing };
}

/** `hdc file recv` 两份流到临时目录（只读）。 */
function pullFromDevice(serial, dir) {
	const raw = join(dir, "scene-events.jsonl");
	const observed = join(dir, "ontology-events.jsonl");
	execFileSync(HDC, ["-t", serial, "file", "recv", `${DEVICE_HOME}/${RAW_FILE}`, raw], { encoding: "utf8", timeout: 120000 });
	execFileSync(HDC, ["-t", serial, "file", "recv", `${DEVICE_HOME}/${OBSERVED_FILE}`, observed], { encoding: "utf8", timeout: 120000 });
	return { rawText: readFileSync(raw, "utf8"), observedText: readFileSync(observed, "utf8") };
}

/** @param {string[]} argv @returns {Record<string, string|boolean>} */
function parseArgs(argv) {
	const out = {};
	for (let index = 2; index < argv.length; index += 1) {
		const arg = argv[index];
		if (arg === "--json" || arg === "--selftest") out[arg.slice(2)] = true;
		else if (arg === "--hours" || arg === "--at" || arg === "--dir") {
			out[arg.slice(2)] = argv[index + 1];
			index += 1;
		}
	}
	return out;
}

function selftest() {
	const at = Date.parse("2026-12-08T04:05:00.000Z"); // 12:05 +08
	const raw = [
		JSON.stringify({ ts: "2026-12-08T03:10:00.000Z", motion: { state: "still" }, display: { isOn: true } }),
		JSON.stringify({ ts: "2026-12-08T02:30:00.000Z", display: { isOn: false } }),
		JSON.stringify({ ts: "2026-12-08T04:01:00.000Z", display: { isOn: true } }), // 当前小时，要排除
	].join("\n");
	const observed = [
		{ kind: "scene_state", value: "still/on", ref: "scene:x", ts: "2026-12-08T03:10:00.000Z" },
	];
	const sim = simulateBackfill({ rawText: raw, observedRows: observed, now: at, hours: 24, max: 48 });
	const gaps = gapReport({ rawRows: raw.split("\n").map((line) => JSON.parse(line)), observedRows: observed, now: at, hours: 24 });
	const checks = [
		["漏掉的那一小时（02:30Z → T10）被补回，ts/ref 取自原始快照", sim.recorded.length === 1 && sim.recorded[0].ts === "2026-12-08T02:30:00.000Z"],
		["已观测的 03:10Z 桶被观察器跳过，不重复写", sim.skipped === 1],
		["当前小时（04:01Z → T12）不补", gaps.missing.includes("2026-12-8T12") === false],
		["缺口报告只指向真缺的那个桶", gaps.missing.length === 1 && gaps.missing[0] === hourBucket("2026-12-08T02:30:00.000Z")],
		["回填产物满足观测契约", sim.candidates.every((entry) => normalizeObservation(entry) !== null)],
	];
	let failed = 0;
	for (const [name, ok] of checks) {
		console.log(`${ok ? "✓" : "✗"} ${name}`);
		if (!ok) failed += 1;
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ ${checks.length} 项断言通过`);
}

async function main() {
	const args = parseArgs(process.argv);
	if (args.selftest) return selftest();

	const now = typeof args.at === "string" ? Date.parse(args.at) : Date.now();
	if (!Number.isFinite(now)) throw new Error(`--at 不是可解析的时刻：${args.at}`);
	const hours = args.hours === undefined ? 24 : Number(args.hours);
	if (!Number.isFinite(hours) || hours <= 0) throw new Error(`--hours 必须是正数：${args.hours}`);

	let rawText;
	let observedText;
	let deviceLabel;
	let tempDir = null;
	if (typeof args.dir === "string") {
		rawText = readTailText(join(args.dir, "scene-events.jsonl"));
		const observedFile = join(args.dir, "ontology-events.jsonl");
		observedText = existsSync(observedFile) ? readFileSync(observedFile, "utf8") : null;
		deviceLabel = `本地文件 ${args.dir}`;
	} else {
		const device = resolveDevice();
		if (device === null || device.hasApp !== true) {
			console.error("未验 exit 2：没有装着 HarmonyGo 的设备（原始终端可能不在）");
			process.exit(2);
		}
		deviceLabel = `设备 ${device.serial}`;
		tempDir = mkdtempSync(join(tmpdir(), "hong-behavior-gaps-"));
		({ rawText, observedText } = pullFromDevice(device.serial, tempDir));
	}

	try {
		if (typeof rawText !== "string" || typeof observedText !== "string") {
			console.error("输入有问题 exit 1：原始快照或观测流读不到");
			process.exit(1);
		}
		const rawParse = parseRows(rawText);
		const observedParse = parseRows(observedText);
		const gaps = gapReport({ rawRows: rawParse.rows, observedRows: observedParse.rows, now, hours });
		const sim = simulateBackfill({ rawText, observedRows: observedParse.rows, now, hours, max: 48 });
		const max = 48;
		const report = {
			device: deviceLabel,
			at: new Date(now).toISOString(),
			windowHours: hours,
			raw: { lines: rawParse.rows.length, malformed: rawParse.bad },
			observed: { lines: observedParse.rows.length, malformed: observedParse.bad, sceneBuckets: gaps.observedBuckets.size },
			gaps: { hours: gaps.missing.length, buckets: gaps.missing },
			backfill: {
				status: sim.backlog.reason,
				stats: sim.backlog.stats,
				recorded: sim.recorded.length,
				skipped: sim.skipped,
				failed: sim.failed,
				rows: sim.recorded.map((entry) => ({ ts: entry.ts, value: entry.value, ref: entry.ref })),
			},
		};
		if (args.json) {
			console.log(JSON.stringify(report, null, 2));
			return;
		}
		console.log(`${deviceLabel} · 回放到 ${report.at} · 窗口 ${hours}h`);
		console.log(`原始快照：${report.raw.lines} 行（坏行 ${report.raw.malformed}）→ 窗口内 ${gaps.rawBuckets.size} 个桶`);
		console.log(`底座观测：${report.observed.lines} 行（坏行 ${report.observed.malformed}）→ 全流 scene_state ${gaps.observedBuckets.size} 个桶（判缺用；跨窗口边界的桶不会被误判）`);
		console.log(`缺口：${report.gaps.hours} 个小时桶「有原始快照、没有观测」（当前小时不计）`);
		for (const bucket of report.gaps.buckets) console.log(`  - ${bucket}`);
		console.log(`回填（线上同一路径）：原因 ${report.backfill.status ?? "有候选"} · 候选 ${report.backfill.stats.candidates} → 写入 ${report.backfill.recorded} / 跳过 ${report.backfill.skipped} / 失败 ${report.backfill.failed}`);
		for (const row of report.backfill.rows) console.log(`  + ${row.ts} ${row.value} (${row.ref})`);
	} finally {
		if (tempDir !== null) rmSync(tempDir, { recursive: true, force: true });
	}
}

if (import.meta.url === `file://${process.argv[1]}`) {
	main().catch((error) => {
		console.error(`hong-behavior-gaps 失败：${error?.message ?? error}`);
		process.exit(1);
	});
}
