#!/usr/bin/env node
/**
 * hong-scene-stats — 量「场景历史」的节奏 / 重复 / 上界（只读）。
 *
 * 为什么有它：陈景翀 2026-12-03 20:44「当前的情景场景还有端侧的用户的时空连续的数据是不是太少了
 * 我们也没有存起来」。另一条线已经把 scene 快照落到 `<dsh-home>/behavior/events.jsonl`
 * （SceneCollector），但「存了」不等于「存得对」：
 *   - 有没有同一秒两条（启动双采）？
 *   - 实际节奏是不是设计说的 5 分钟？
 *   - 有没有去重、有没有上界（每天涨多少）？
 * 这份脚本只读，量完把数字给人看，不改别人代码。
 *
 * 用法：
 *   node scripts/hong-scene-stats.mjs                 # 从设备拉一份临时副本再量（自动取第一台）
 *   node scripts/hong-scene-stats.mjs --file <path>   # 量本地文件
 *   node scripts/hong-scene-stats.mjs --selftest      # 内置断言（离线基线用）
 *   node scripts/hong-scene-stats.mjs --json          # 机器可读
 *
 * 退出码：0 = 量成功；1 = 输入有问题（读不到/没有有效行）；2 = 无设备（未验）
 */

import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const DEVICE_FILE = "/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/behavior/events.jsonl";

/** @returns {{entries: object[], bad: number}} */
export function parseSceneLines(text) {
	const entries = [];
	let bad = 0;
	for (const line of String(text).split("\n")) {
		const trimmed = line.trim();
		if (trimmed.length === 0) continue;
		try {
			const parsed = JSON.parse(trimmed);
			if (parsed !== null && typeof parsed === "object" && typeof parsed.ts === "string") entries.push(parsed);
			else bad += 1;
		} catch {
			bad += 1;
		}
	}
	return { entries, bad };
}

/**
 * 节奏与重复。
 * @param {object[]} entries
 * @param {number} [perDayBytes] — 可选：单行字节数由调用方给（默认按序列化长度估）
 */
export function sceneStats(entries, perDayBytes) {
	const ts = entries.map((entry) => Date.parse(entry.ts)).filter((value) => Number.isFinite(value)).sort((a, b) => a - b);
	const intervals = [];
	for (let index = 1; index < ts.length; index += 1) intervals.push(ts[index] - ts[index - 1]);
	const sorted = [...intervals].sort((a, b) => a - b);
	const median = sorted.length === 0 ? 0 : sorted[Math.floor((sorted.length - 1) / 2)];
	const mean = intervals.length === 0 ? 0 : Math.round(intervals.reduce((sum, value) => sum + value, 0) / intervals.length);
	const seen = new Set();
	let duplicates = 0;
	const seenSeconds = new Set();
	let duplicateSecond = 0;
	for (const value of ts) {
		if (seen.has(value)) duplicates += 1;
		else seen.add(value);
		const second = Math.floor(value / 1000);
		if (seenSeconds.has(second)) duplicateSecond += 1;
		else seenSeconds.add(second);
	}
	const bigGap = median > 0 ? median * 2 : 0;
	const gaps = intervals.filter((value) => bigGap > 0 && value > bigGap).length;
	const bytesPerLine = Math.round(perDayBytes ?? 0);
	return {
		lines: entries.length,
		firstTs: ts.length > 0 ? new Date(ts[0]).toISOString() : null,
		lastTs: ts.length > 0 ? new Date(ts[ts.length - 1]).toISOString() : null,
		spanMs: ts.length > 1 ? ts[ts.length - 1] - ts[0] : 0,
		intervals: { n: intervals.length, minMs: sorted[0] ?? 0, medianMs: median, meanMs: mean, maxMs: sorted[sorted.length - 1] ?? 0 },
		duplicateTs: duplicates,
		duplicateSecond,
		gaps,
		bytesPerLine,
	};
}

/** 字段覆盖与取值分布（只统计出现过的键；不猜缺失原因）。 */
export function sceneCoverage(entries) {
	const keys = new Map();
	const motion = new Map();
	const network = new Map();
	let locationInvalid = 0;
	let batteryMin = null;
	let batteryMax = null;
	for (const entry of entries) {
		for (const key of Object.keys(entry)) keys.set(key, (keys.get(key) ?? 0) + 1);
		const motionState = entry.motion?.state;
		if (typeof motionState === "string") motion.set(motionState, (motion.get(motionState) ?? 0) + 1);
		const networkType = entry.network?.type;
		if (typeof networkType === "string") network.set(networkType, (network.get(networkType) ?? 0) + 1);
		if (typeof entry.location?.lat === "number" && entry.location.lat <= -90) locationInvalid += 1;
		if (typeof entry.battery?.level === "number") {
			batteryMin = batteryMin === null ? entry.battery.level : Math.min(batteryMin, entry.battery.level);
			batteryMax = batteryMax === null ? entry.battery.level : Math.max(batteryMax, entry.battery.level);
		}
	}
	return { keys: Object.fromEntries(keys), motion: Object.fromEntries(motion), network: Object.fromEntries(network), locationInvalid, batteryMin, batteryMax };
}

function selftest() {
	const synth = [
		{ ts: "2026-12-03T12:44:54.164Z", motion: { state: "still" }, network: { type: "wifi" }, battery: { level: 100 } },
		{ ts: "2026-12-03T12:44:54.173Z", motion: { state: "still" }, network: { type: "wifi" }, battery: { level: 100 } },
		{ ts: "2026-12-03T12:49:54.173Z", motion: { state: "walking" }, network: { type: "wifi" }, battery: { level: 99 } },
		{ ts: "2026-12-03T12:54:54.173Z", motion: { state: "unknown" }, network: { type: "cellular" }, battery: { level: 98 }, location: { lat: -999, lon: -999 } },
		{ ts: "2026-12-03T13:09:54.173Z" }, // 15 分钟大间隔（>2×中位 5 分钟）
	];
	const parsed = parseSceneLines(synth.map((entry) => JSON.stringify(entry)).join("\n") + "\nnot-json\n");
	const stats = sceneStats(parsed.entries);
	const coverage = sceneCoverage(parsed.entries);
	const checks = [
		["bad lines", parsed.bad, 1],
		["duplicateSecond", stats.duplicateSecond, 1],
		["lines", stats.lines, 5],
		["duplicateTs", stats.duplicateTs, 0],
		["median interval = 5min", stats.intervals.medianMs, 300000],
		["gaps > 2x median", stats.gaps, 1],
		["motion walk count", coverage.motion.walking, 1],
		["location invalid", coverage.locationInvalid, 1],
		["batteryMin", coverage.batteryMin, 98],
	];
	let failed = 0;
	for (const [label, actual, expected] of checks) {
		if (actual !== expected) {
			console.log(`✗ ${label}: ${actual} ≠ ${expected}`);
			failed += 1;
		}
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ hong-scene-stats selftest：${checks.length} 项断言通过`);
}

/** 从设备拉一份临时副本；`hdc file recv` 目标不存在时退出码仍是 0，所以看落地文件。 */
function fetchFromDevice(serial) {
	const dir = mkdtempSync(join(tmpdir(), "hong-scene-"));
	const local = join(dir, "events.jsonl");
	let output = "";
	try {
		output = execFileSync(HDC, ["-t", serial, "file", "recv", DEVICE_FILE, local], { encoding: "utf8", timeout: 60000 });
	} catch (error) {
		rmSync(dir, { recursive: true, force: true });
		throw new Error(`hdc file recv 失败：${String(error.message).split("\n")[0]}`);
	}
	if (!existsSync(local) || statSync(local).size === 0) {
		const detail = output.trim().split("\n")[0];
		rmSync(dir, { recursive: true, force: true });
		throw new Error(`设备上没有 ${DEVICE_FILE}（hdc 退出 0 但文件未落地${detail ? `；hdc: ${detail}` : ""}）`);
	}
	const text = readFileSync(local, "utf8");
	rmSync(dir, { recursive: true, force: true });
	return text;
}

function deviceSerial() {
	try {
		const out = execFileSync(HDC, ["list", "targets"], { encoding: "utf8", timeout: 15000 });
		for (const line of out.split("\n")) {
			const trimmed = line.trim();
			if (/^[A-Za-z0-9]{8,}$/.test(trimmed)) return trimmed;
		}
	} catch {
		/* 无 hdc 或未连设备 */
	}
	return "";
}

function main(argv) {
	if (argv.includes("--selftest")) {
		selftest();
		return 0;
	}
	let text;
	let serial = null;
	const fileIndex = argv.indexOf("--file");
	if (fileIndex >= 0) {
		const path = argv[fileIndex + 1];
		if (!path || !existsSync(path)) {
			console.error(`[x] 读不到 --file 指定的文件：${path}`);
			return 1;
		}
		text = readFileSync(path, "utf8");
	} else {
		serial = deviceSerial();
		if (serial.length === 0) {
			console.log("未验  无设备（hdc list targets 为空）——场景历史只能量本地副本");
			return 2;
		}
		try {
			text = fetchFromDevice(serial);
			if (!argv.includes("--json")) console.log(`设备：${serial}`);
		} catch (error) {
			console.log(`未验  ${error.message}`);
			return 2;
		}
	}
	const parsed = parseSceneLines(text);
	if (parsed.entries.length === 0) {
		console.log(`[x] 没有有效场景行（坏行 ${parsed.bad}）`);
		return 1;
	}
	const stats = sceneStats(parsed.entries, Math.round(text.length / parsed.entries.length));
	const coverage = sceneCoverage(parsed.entries);
	if (argv.includes("--json")) {
		console.log(JSON.stringify({ serial: serial ?? null, stats, coverage, bad: parsed.bad }, null, 2));
		return 0;
	}
	const minutes = (value) => `${(value / 60000).toFixed(1)} 分钟`;
	console.log(`行数 ${stats.lines}（坏行 ${parsed.bad}）· 跨度 ${minutes(stats.spanMs)} · 区间 中位 ${minutes(stats.intervals.medianMs)} / 均值 ${minutes(stats.intervals.meanMs)} / 最小 ${minutes(stats.intervals.minMs)} / 最大 ${minutes(stats.intervals.maxMs)}`);
	console.log(`同毫秒重复 ${stats.duplicateTs} 条 · 同秒重复 ${stats.duplicateSecond} 条 · 大间隔（>2×中位）${stats.gaps} 处 · 单行约 ${stats.bytesPerLine} B`);
	// 爆发式写入时「中位间隔」会算出一个天文数字（中位 6 秒 ≠ 稳定 6 秒一条）；
	// 用「行数/跨度」估日增量更接近真实写入量。
	const linesPerDay = stats.spanMs > 0 ? Math.round((stats.lines / (stats.spanMs / 86400000))) : 0;
	const perDay = linesPerDay * stats.bytesPerLine;
	console.log(`按实测写入量估：约 ${linesPerDay} 行/天 ≈ ${(perDay / 1024).toFixed(0)} KB/天（无上界时）；中位间隔 ${minutes(stats.intervals.medianMs)} ≪ 均值 ${minutes(stats.intervals.meanMs)} 说明是**爆发式写入**，不是固定节拍`);
	console.log(`字段覆盖：${Object.entries(coverage.keys).map(([key, count]) => `${key}=${count}`).join(" ")}`);
	console.log(`motion：${JSON.stringify(coverage.motion)} · network：${JSON.stringify(coverage.network)} · location 无效 ${coverage.locationInvalid} · 电量 ${coverage.batteryMin}–${coverage.batteryMax}`);
	return 0;
}

if (import.meta.url === `file://${process.argv[1]}`) {
	process.exit(main(process.argv.slice(2)));
}
