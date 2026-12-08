#!/usr/bin/env node
/**
 * hong-page-watch — 抓「页面从前台变后台」的那一刻（2026-12-08 判别用）。
 *
 * 为什么有这个脚本（被指出后的自检）：12-08 17:16 的「自然停止」，我当时把「系统切后台」列成**未验证候选**，
 * 但恢复段的括注已经写了「18:01 aa start 时页面不在前台」（aa start 能产生新 turn = onPageShow 触发 = 之前页面未显示）。
 * 这和 12-07 记的「页面在后台时 setInterval 被挂起」是同一形状——**证据就在那句括注里**。
 * 缺的不是假设，是**切后台那一刻的时序**：什么状态先变、变了多久后 turn 停。
 *
 * 所以这个脚本每 `--every` 秒记一行：屏幕状态、顶层窗口 bundle（App / 桌面）、最近 turn 距今、last bucket；
 * 一旦顶层从 App 变非 App，打 `PAGE_LEFT` 事件行；一旦最近 turn 超过 `--stall` 分钟，打 `STALL` 行。
 * 只读（dumpLayout/hidumper/cat），不 force-stop、不按 Home。
 *
 * 用法：
 *   node scripts/hong-page-watch.mjs --minutes 120 --every 120
 *   node scripts/hong-page-watch.mjs --selftest
 *
 * 退出码：0 = 跑完时间段；2 = 无设备/未验；1 = 参数错误。
 */

import { execFileSync } from "node:child_process";
import { appendFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { resolveDevice } from "./lib/hong-device.mjs";
import { parsePowerState } from "./hong-card-check.mjs";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const DSH = "/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home";
const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const LOG = join(ROOT, ".hong", "evidence", "page-watch.tsv");
const APP_BUNDLE = "com.qtepp.harmonygo";

const hdc = (serial, args, timeout = 60000) => execFileSync(HDC, ["-t", serial, ...args], { encoding: "utf8", timeout });

/**
 * 从 dumpLayout 原文判定顶层窗口是谁。
 * @param {string} layoutText
 * @returns {"app" | "launcher" | "lockscreen" | "unknown"}
 */
export function topWindowOf(layoutText) {
	const body = String(layoutText);
	if (/LockRootComponent|LockWidgetView/.test(body)) return "lockscreen";
	// dumpLayout 的头几个 bundleName 里，第一个出现的就是顶层（实测 App 在前台时是 com.qtepp.harmonygo）
	const appAt = body.indexOf(`"bundleName":"${APP_BUNDLE}`);
	const launcherAt = body.indexOf('"bundleName":"com.ohos.sceneboard');
	if (appAt >= 0 && (launcherAt < 0 || appAt < launcherAt)) return "app";
	if (launcherAt >= 0) return "launcher";
	return "unknown";
}

/**
 * 纯函数：判断这一拍是不是「页面刚离开前台」。
 * @param {string} previous 上一拍 topWindowOf 结果
 * @param {string} current 这一拍 topWindowOf 结果
 */
export function isPageLeft(previous, current) {
	return previous === "app" && current !== "app";
}

/**
 * 纯函数：最近 turn 的时间戳（ms）→ 距今分钟数。
 * @param {number} lastTurnMs
 * @param {number} nowMs
 */
export function minutesSince(lastTurnMs, nowMs) {
	if (!Number.isFinite(lastTurnMs)) return Number.POSITIVE_INFINITY;
	return Math.max(0, Math.floor((nowMs - lastTurnMs) / 60000));
}

/** 最近一轮 turn 的 epoch ms（context-ledger 里最后一条带 t 的行）。 */
export function lastTurnMsOf(ledgerJsonl) {
	const lines = String(ledgerJsonl).split("\n").map((line) => line.trim()).filter((line) => line.startsWith("{"));
	for (let index = lines.length - 1; index >= 0; index -= 1) {
		try {
			const row = JSON.parse(lines[index]);
			if (Number.isFinite(row.t)) return row.t;
		} catch {
			/* 坏行跳过 */
		}
	}
	return Number.NaN;
}

function selftest() {
	const checks = [
		["app layout", topWindowOf('{"children":[{"bundleName":"com.qtepp.harmonygo"}]}'), "app"],
		["launcher first", topWindowOf('{"children":[{"bundleName":"com.ohos.sceneboard"},{"bundleName":"com.qtepp.harmonygo"}]}'), "launcher"],
		["lock", topWindowOf('{"type":"LockRootComponent"}'), "lockscreen"],
		["unknown", topWindowOf("{}"), "unknown"],
		["left app→launcher", isPageLeft("app", "launcher"), true],
		["not left app→app", isPageLeft("app", "app"), false],
		["minutes", minutesSince(1_000_000, 1_000_000 + 90_000), 1],
		["last turn ms", lastTurnMsOf('{"v":1,"t":123}\n{"v":2,"k":"e","t":456}'), 456],
	];
	let failed = 0;
	for (const [label, actual, expected] of checks) {
		if (JSON.stringify(actual) !== JSON.stringify(expected)) {
			console.log(`✗ ${label}: ${JSON.stringify(actual)} ≠ ${JSON.stringify(expected)}`);
			failed += 1;
		}
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ hong-page-watch selftest：${checks.length} 项断言通过（顶层窗口/离开判定/最近 turn）`);
}

function numericArg(argv, name, fallback) {
	const index = argv.indexOf(name);
	if (index < 0) return fallback;
	const value = Number(argv[index + 1]);
	return Number.isFinite(value) && value > 0 ? value : fallback;
}

function main(argv) {
	if (argv.includes("--selftest")) {
		selftest();
		return 0;
	}
	const minutes = numericArg(argv, "--minutes", 120);
	const everySeconds = numericArg(argv, "--every", 120);
	const stallMinutes = numericArg(argv, "--stall", 40);
	const resolved = resolveDevice();
	if (resolved === null) {
		console.log("未验  无设备");
		return 2;
	}
	const serial = resolved.serial;
	console.log(`page-watch：设备 ${serial}，每 ${everySeconds}s 记一行，共 ${minutes} 分钟；日志 ${LOG}`);
	mkdirSync(dirname(LOG), { recursive: true });
	let previous = "unknown";
	const startedAt = Date.now();
	while (Date.now() - startedAt < minutes * 60000) {
		const now = Date.now();
		let power = "";
		let layout = "";
		let ledger = "";
		let lastSample = "";
		try {
			power = parsePowerState(hdc(serial, ["shell", "hidumper -s PowerManagerService -a -s"])).state ?? "";
		} catch {
			power = "read-fail";
		}
		try {
			hdc(serial, ["shell", "uitest dumpLayout -p /data/local/tmp/pw.json >/dev/null 2>&1"]);
			layout = hdc(serial, ["shell", "cat /data/local/tmp/pw.json"]);
		} catch {
			layout = "";
		}
		try {
			ledger = hdc(serial, ["shell", `tail -20 ${DSH}/context-ledger.jsonl`]);
		} catch {
			ledger = "";
		}
		try {
			lastSample = hdc(serial, ["shell", `cat ${DSH}/ontology/behavior/last-sample.json`]);
		} catch {
			lastSample = "";
		}
		const top = topWindowOf(layout);
		const since = minutesSince(lastTurnMsOf(ledger), now);
		let bucket = "";
		try {
			bucket = String(JSON.parse(lastSample).bucket ?? "");
		} catch {
			bucket = "unreadable";
		}
		const stamp = new Date(now).toISOString();
		appendFileSync(LOG, `${stamp}\t${power}\t${top}\tlastTurn=${since}min\tbucket=${bucket}\n`);
		if (isPageLeft(previous, top)) appendFileSync(LOG, `${stamp}\tPAGE_LEFT\t${previous}->${top}\tlastTurn=${since}min\n`);
		if (since >= stallMinutes) appendFileSync(LOG, `${stamp}\tSTALL\tsince=${since}min\tscreen=${power}\ttop=${top}\n`);
		previous = top;
		console.log(`${stamp} screen=${power} top=${top} lastTurn=${since}min bucket=${bucket}`);
		try {
			execFileSync("sleep", [String(everySeconds)], { timeout: (everySeconds + 30) * 1000 });
		} catch {
			/* 忽略 */
		}
	}
	return 0;
}

if (import.meta.url === `file://${process.argv[1]}`) {
	process.exit(main(process.argv.slice(2)));
}
