#!/usr/bin/env node
/**
 * hong-device-status — 一条命令看清「鸿现在在设备上是什么状态」（只读）。
 *
 * 为什么有它：每轮开工我都要手工敲四五条命令（`date`、锁屏 grep、`context-ledger` 尾巴、
 * `behavior/events.jsonl` 小时桶、`card-metrics` 末行、`last-sample*.json`）才敢下判断——
 * 而这些恰恰是最容易读错的地方（2026-12-05 我就把「没有 turn」读成「App 停了」，其实 App 活着、只是锁屏）。
 * 这个脚本把它们并成一次输出：**设备是否在线 / 是否锁屏 / App 是否在跑 / 最近一轮 turn 多久前 /
 * 今天观测了几个小时桶 / 两个 last-sample 的 reason / 卡片注册与最后推送**。
 *
 * 用法：
 *   node scripts/hong-device-status.mjs                 # 人读
 *   node scripts/hong-device-status.mjs --json          # 机器可读
 *   node scripts/hong-device-status.mjs --selftest      # 离线断言（进 hong-base-check 基线）
 *
 * 边界：只读设备（shell 读文件/截图判断锁屏），不改任何东西、不 force-stop、不翻页。
 * 退出码：0 = 读到设备；2 = 未验（无设备/读不到）。
 */

import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chooseDevice, resolveDevice } from "./lib/hong-device.mjs";
import { parsePowerState } from "./hong-card-check.mjs";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const FILES = "/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files";
const DSH = `${FILES}/dsh-home`;

function hdc(serial, args, timeout = 60000) {
	return execFileSync(HDC, ["-t", serial, ...args], { encoding: "utf8", timeout });
}

function deviceSerial() {
	// 2026-12-05 18:0x：多台设备同时连上（新手机没装 App、旧平板装着），
	// 「取第一台」会读错机器 → 统一交给 lib/hong-device 选「装了 HarmonyGo 的那台」。
	return resolveDevice()?.serial ?? "";
}

/**
 * 解析观测流：按 kind 统计行数、小时桶数、重复、以及最近一个桶。
 * @param {string} jsonl
 * @param {string} [nowIso] - 用来判断「今天」的参考时刻（默认取最后一行的时间）。
 */
export function summarizeObservations(jsonl, nowIso) {
	const rows = [];
	for (const line of String(jsonl).split("\n")) {
		const trimmed = line.trim();
		if (!trimmed.startsWith("{")) continue;
		try {
			const parsed = JSON.parse(trimmed);
			if (typeof parsed.ts === "string" && typeof parsed.kind === "string") rows.push(parsed);
		} catch {
			/* 坏行跳过 */
		}
	}
	const byKind = new Map();
	for (const row of rows) {
		const when = new Date(row.ts);
		if (Number.isNaN(when.getTime())) continue;
		const bucket = `${when.getFullYear()}-${when.getMonth() + 1}-${when.getDate()}T${when.getHours()}`;
		if (!byKind.has(row.kind)) byKind.set(row.kind, { rows: 0, buckets: new Set() });
		const entry = byKind.get(row.kind);
		entry.rows += 1;
		entry.buckets.add(bucket);
	}
	const kinds = {};
	for (const [kind, entry] of byKind) {
		const buckets = [...entry.buckets].sort();
		kinds[kind] = {
			rows: entry.rows,
			buckets: buckets.length,
			duplicates: entry.rows - buckets.length,
			lastBucket: buckets[buckets.length - 1] ?? null,
		};
	}
	return { rows: rows.length, kinds, referenceIso: nowIso ?? (rows.length > 0 ? rows[rows.length - 1].ts : null) };
}

/**
 * 某一天各 kind 覆盖了哪些小时（0–23）。用来一眼看「今天缺哪几个小时」。
 * @param {string} jsonl - events.jsonl 内容。
 * @param {string} day - `YYYY-M-D`（本地时区）。
 * @returns {Record<string, {covered: number[], missing: number[]}>}
 */
export function hourCoverage(jsonl, day) {
	const byKind = new Map();
	for (const line of String(jsonl).split("\n")) {
		const trimmed = line.trim();
		if (!trimmed.startsWith("{")) continue;
		let row;
		try {
			row = JSON.parse(trimmed);
		} catch {
			continue;
		}
		if (typeof row.ts !== "string" || typeof row.kind !== "string") continue;
		const when = new Date(row.ts);
		if (Number.isNaN(when.getTime())) continue;
		const rowDay = `${when.getFullYear()}-${when.getMonth() + 1}-${when.getDate()}`;
		if (rowDay !== day) continue;
		if (!byKind.has(row.kind)) byKind.set(row.kind, new Set());
		byKind.get(row.kind).add(when.getHours());
	}
	const all = Array.from({ length: 24 }, (_, hour) => hour);
	const out = {};
	for (const [kind, hours] of byKind) {
		const covered = all.filter((hour) => hours.has(hour));
		out[kind] = { covered, missing: all.filter((hour) => !hours.has(hour)) };
	}
	return out;
}

/** 把 epoch ms 变成「几分钟前」的可读串。 */
export function ageLabel(epochMs, nowMs) {
	if (!Number.isFinite(epochMs)) return "未知";
	const diff = Math.max(0, nowMs - epochMs);
	const minutes = Math.round(diff / 60000);
	if (minutes < 60) return `${minutes} 分钟前`;
	const hours = Math.floor(minutes / 60);
	const rest = minutes % 60;
	return `${hours} 小时${rest > 0 ? ` ${rest} 分钟` : ""}前`;
}

/** 最后一行 JSON 的指定字段（`context-ledger` / `card-metrics` 共用）。 */
export function lastNumericField(jsonl, field) {
	const lines = String(jsonl).split("\n").map((line) => line.trim()).filter((line) => line.startsWith("{"));
	for (let index = lines.length - 1; index >= 0; index -= 1) {
		try {
			const parsed = JSON.parse(lines[index]);
			if (Number.isFinite(parsed[field])) return parsed[field];
			if (Number.isFinite(parsed.serial?.[field])) return parsed.serial[field];
		} catch {
			/* 跳过坏行 */
		}
	}
	return null;
}

function selftest() {
	const obs = [
		{ kind: "a", ts: "2026-12-05T01:05:00.000Z" },
		{ kind: "a", ts: "2026-12-05T01:55:00.000Z" },
		{ kind: "a", ts: "2026-12-05T02:05:00.000Z" },
		{ kind: "b", ts: "2026-12-05T02:05:00.000Z" },
	];
	const summary = summarizeObservations(obs.map((row) => JSON.stringify(row)).join("\n"));
	const checks = [
		["rows", summary.rows, 4],
		["a rows", summary.kinds.a.rows, 3],
		["a buckets", summary.kinds.a.buckets, 2],
		["a duplicates (同小时两条)", summary.kinds.a.duplicates, 1],
		["b buckets", summary.kinds.b.buckets, 1],
		["age <1h", ageLabel(0, 30 * 60000), "30 分钟前"],
		["age hours", ageLabel(0, 2 * 3600 * 1000), "2 小时前"],
		["last numeric", lastNumericField('{"ts":1}\n{"ts":1796421649093}', "ts"), 1796421649093],
		["chooseDevice prefers installed", chooseDevice(["new-phone", "old-tablet"], (s2) => s2 === "old-tablet").serial, "old-tablet"],
		["chooseDevice explicit wins", chooseDevice(["a", "b"], () => true, "b").serial, "b"],
		["chooseDevice all-missing falls back to first", chooseDevice(["a", "b"], () => false).serial, "a"],
		["chooseDevice no device", chooseDevice([], () => false), null],
		["hourCoverage 跨日不混", hourCoverage('{"kind":"k","ts":"2026-12-07T01:00:00Z"}\n{"kind":"k","ts":"2026-12-06T02:00:00Z"}', "2026-12-7")["k"].covered.length, 1],
		["hourCoverage 本地小时换算", hourCoverage('{"kind":"k","ts":"2026-12-07T04:00:00Z"}', "2026-12-7")["k"].covered, [12]],
		["hourCoverage 缺失小时数", hourCoverage('{"kind":"k","ts":"2026-12-07T04:00:00Z"}', "2026-12-7")["k"].missing.length, 23],
	];
	let failed = 0;
	for (const [label, actual, expected] of checks) {
		if (JSON.stringify(actual) !== JSON.stringify(expected)) {
			console.log(`✗ ${label}: ${JSON.stringify(actual)} ≠ ${JSON.stringify(expected)}`);
			failed += 1;
		}
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ hong-device-status selftest：${checks.length} 项断言通过`);
}

function readDeviceFile(serial, path) {
	try {
		return hdc(serial, ["shell", `cat ${path} 2>/dev/null`]);
	} catch {
		return "";
	}
}

function main(argv) {
	if (argv.includes("--selftest")) {
		selftest();
		return 0;
	}
	const resolved = resolveDevice();
	if (resolved === null) {
		console.log("未验  无设备（hdc list targets 为空）");
		return 2;
	}
	const serial = resolved.serial;
	if (resolved.targets.length > 1) {
		const others = resolved.targets.filter((target) => target !== serial);
		console.log(`多台设备：选用 ${serial}${resolved.hasApp ? "（装了 HarmonyGo）" : ""}；其余 ${others.join(", ")}（无 App，已跳过）`);
	}
	if (!resolved.hasApp) {
		console.log(`注意  这台 ${serial} 上没装 HarmonyGo——下面的空数据是「这台没装」，不是「底座数据丢了」`);
	}
	const now = Date.now();
	const dateLine = hdc(serial, ["shell", "date"]).trim().split("\n")[0];
	const pid = hdc(serial, ["shell", "pidof com.qtepp.harmonygo 2>/dev/null"]).trim();
	let locked = null;
	try {
		const dir = mkdtempSync(join(tmpdir(), "hong-dev-status-"));
		const local = join(dir, "layout.json");
		hdc(serial, ["shell", "uitest dumpLayout -p /data/local/tmp/hong-device-status.json >/dev/null 2>&1"]);
		const transfer = hdc(serial, ["file", "recv", "/data/local/tmp/hong-device-status.json", local]);
		if (transfer.includes("finish")) locked = readFileSync(local, "utf8").includes("ScreenLockRootComponent");
		rmSync(dir, { recursive: true, force: true });
	} catch {
		/* 锁屏判断失败不算错 */
	}

	const ledger = lastNumericField(readDeviceFile(serial, `${DSH}/context-ledger.jsonl`), "t");
	const eventsText = readDeviceFile(serial, `${DSH}/ontology/behavior/events.jsonl`);
	const observations = summarizeObservations(eventsText);
	const lastSample = readDeviceFile(serial, `${DSH}/ontology/behavior/last-sample.json`).trim();
	const lastSampleScene = readDeviceFile(serial, `${DSH}/ontology/behavior/last-sample-scene.json`).trim();
	const forms = readDeviceFile(serial, `${DSH}/widget/forms.json`).trim();
	const lastPush = lastNumericField(readDeviceFile(serial, `${DSH}/widget/card-metrics.jsonl`), "ts");

	const report = {
		serial,
		deviceDate: dateLine,
		locked,
		appPid: pid || null,
		lastTurnAge: ledger === null ? "未知" : ageLabel(ledger, now),
		observationRows: observations.rows,
		kinds: observations.kinds,
		lastSample,
		lastSampleScene,
		forms,
		lastCardPushAge: lastPush === null ? "未知" : ageLabel(lastPush, now),
	};
	if (argv.includes("--json")) {
		console.log(JSON.stringify(report, null, 2));
		return 0;
	}
	console.log(`设备：${serial} · ${dateLine}`);
	// 2026-12-08 06:1x：屏幕状态是「采样为什么停/为什么连续」的关键协变量——
	// 之前只有零散点（22:00 DIM），判不了「新进程更持久」还是「没人碰设备」。现在每轮都记。
	let screenState = "";
	try {
		screenState = parsePowerState(hdc(serial, ["shell", "hidumper -s PowerManagerService -a -s"])).state ?? "";
	} catch {
		screenState = "";
	}
	console.log(`锁屏：${locked === null ? "未知" : locked ? "是（1）" : "否（0）"} · App：${pid ? `在跑 pid=${pid}` : "未在跑"}`
		+ ` · 屏幕：${screenState || "读不到"}`);
	console.log(`最近一轮 turn：${report.lastTurnAge}`);
	const kinds = Object.entries(observations.kinds);
	console.log(`观测流：${observations.rows} 行 · ${kinds.map(([kind, info]) => `${kind} ${info.rows}条/${info.buckets}桶${info.duplicates > 0 ? `（重复 ${info.duplicates}）` : ""}`).join(" · ") || "（无）"}`);
	console.log(`last-sample（日历）：${lastSample || "（无）"}`);
	// 2026-12-07 04:0x：观测停了 7h28m，根因是「advisory 前台专属」——App 页面在后台就没有 turn、没有采样。
	// 与其让人怀疑采样代码，不如在这里直接给出下一步动作。
	try {
		const sampleTs = Date.parse(JSON.parse(lastSample).ts);
		if (Number.isFinite(sampleTs)) {
			const idleHours = Math.round(((Date.now() - sampleTs) / 3600000) * 10) / 10;
			if (idleHours >= 2) {
				console.log(`提示  观测已 ${idleHours} 小时没推进：advisory 是「前台专属」（Index.ets onPageShow 才排定时器）；`
					+ `可 hdc shell "aa start -a EntryAbility -b com.qtepp.harmonygo" 把 App 拉前台——一次约带来一拍。`);
			}
		}
	} catch {
		/* last-sample 不是 JSON 就不提示 */
	}
	console.log(`last-sample（场景）：${lastSampleScene || "（无）"}`);
	console.log(`卡片注册：${forms || "（无 forms.json）"} · 最后 push：${report.lastCardPushAge}`);
	if (argv.includes("--hours")) {
		const now = new Date();
		const day = `${now.getFullYear()}-${now.getMonth() + 1}-${now.getDate()}`;
		const coverage = hourCoverage(eventsText, day);
		if (Object.keys(coverage).length === 0) {
			console.log(`今日（${day}）还没有观测行`);
		} else {
			for (const [kind, info] of Object.entries(coverage)) {
				console.log(`今日小时（${kind}）：已覆盖 ${info.covered.length}/24 → [${info.covered.join(",")}]；缺 [${info.missing.join(",")}]`);
			}
		}
	}
	return 0;
}

if (import.meta.url === `file://${process.argv[1]}`) {
	process.exit(main(process.argv.slice(2)));
}
