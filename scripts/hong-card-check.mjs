#!/usr/bin/env node
/**
 * hong-card-check — 会重试的「卡面验收探测器」（v13：别指望自己仔细，给判断装工具）。
 *
 * 为什么要重试：2026-12-04 凌晨我按一次 Home、dump 一次布局没看到卡片，就推演出
 * 「卡片不在负一屏/前 3 页」——真相是 launcher 有多个主屏页，卡片一直在别的页。
 * 一次采样当全域，是今晚 17 个错里最常见的一种形状（4 次）。所以这个探测器：
 *   1. 最多 3 次尝试，每次之间**换页**（Home → 负一屏 → 左右翻页）；
 *   2. 只在**找到卡片独有文案**时才算成功；
 *   3. 找不到 = 「未验」（exit 2），**不是**「卡片没了」——没找到只说明这次没找到；
 *   4. 找到之后再查非白名单字符串（默认 花生/过敏/allergy/relation 等），命中 = FAIL（exit 1）。
 *
 * 用法：
 *   node scripts/hong-card-check.mjs                          # 设备：最多 3 次尝试
 *   node scripts/hong-card-check.mjs --file <layout.json>     # 离线布局
 *   node scripts/hong-card-check.mjs --selftest               # 离线断言（进 hong-base-check 基线）
 *   node scripts/hong-card-check.mjs --forbid 花生,过敏       # 覆盖非白名单词表
 *   node scripts/hong-card-check.mjs --wake                   # 屏幕熄屏时先唤醒（验完自动再熄屏，2026-12-05）
 *
 * 退出码：0 = 找到且无泄漏；1 = 找到但有泄漏（FAIL）；2 = 未验（无设备/没找到布局文件/所有路径都没找到）
 *
 * 2026-12-05 加「屏幕状态闸」：真机实测 `PowerManagerService` = SLEEP 时，FormMgr 里**所有** form 都是
 * `INVISIBLE` + `RECYCLED`、`hasFormVisible=0`——launcher 熄屏根本不渲染卡片。那几轮「7 条路径都没找到」
 * 不是卡片被移走，是屏幕没亮。所以先问屏幕、再问 FormMgr 位置（DESKTOP / NEGATIVE_SCREEN），最后才翻页。
 */

import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { resolveDevice } from "./lib/hong-device.mjs";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const DEVICE_LAYOUT = "/data/local/tmp/hong-card-check.json";
const DEFAULT_FORBID = ["花生", "过敏", "allergy", "relation", "王芳", "communication_style"];

/** 卡片独有文案：出现任一条即认为「卡片在屏上」。（取自 WidgetState.bindings 的固定串） */
// 2026-12-04 19:0x：OCR 会吞空格、把冒号读成全角——标记必须容忍这两种形变
// （「记住2件事」「内容更新于：19:00」），否则 OCR 明明读到了卡片却判成没找到。
const CARD_MARKERS = [
	/记住\s*\d+\s*件?事?/,
	/还没记住什么/,
	/你记得我什么/,
	/更新于\s*[：:]?\s*\d{1,2}\s*[：:]\s*\d{2}/,
	/过去\s*\d+\s*(小时|分钟)/,
];

/**
 * 分析一份 dumpLayout JSON。
 * @param {string} text — `uitest dumpLayout` 输出（可能带 "DumpLayout saved to:" 前导行，容忍）
 * @param {string[]} [forbid]
 * @returns {{parsed: boolean, found: boolean, markers: string[], cardLines: string[], leaks: Array<{pattern: string, count: number}>}}
 */
export function analyzeLayout(text, forbid = DEFAULT_FORBID) {
	const body = String(text);
	const parsed = body.includes("{");
	let jsonText = body;
	if (parsed) {
		const start = body.indexOf("{");
		jsonText = body.slice(start);
	}
	let markers = [];
	let cardLines = [];
	let launcherTexts = [];
	if (parsed) {
		try {
			const layout = JSON.parse(jsonText);
			// 2026-12-04 12:0x 真机误报（v14）：把 App 聊天窗里的「你记得我什么？」和旧对话里的
			// 「花生/过敏」当成了卡片内容 → 假 FAIL。卡片在 launcher 窗口里，聊天在 com.qtepp 窗口里，
			// 所以按**窗口归属**取文本：只认 `com.ohos.sceneboard`（桌面/负一屏）里的文本。
			const texts = [];
			const walk = (node, bundle) => {
				if (node === null || typeof node !== "object") return;
				const own = typeof node.bundleName === "string" ? node.bundleName : bundle;
				if (typeof node.text === "string" && own === "com.ohos.sceneboard") texts.push(node.text);
				for (const value of Object.values(node)) walk(value, own);
			};
			walk(layout, null);
			launcherTexts = texts;
			for (const marker of CARD_MARKERS) {
				const hit = texts.filter((line) => marker.test(line));
				if (hit.length > 0) {
					markers.push(String(marker));
					cardLines.push(...hit);
				}
			}
			cardLines = [...new Set(cardLines)];
		} catch {
			/* parsed=false 走下面 */
		}
	}
	const leakSource = launcherTexts.join("\n");
	const leaks = [];
	for (const word of forbid) {
		const count = leakSource.split(word).length - 1;
		if (count > 0) leaks.push({ pattern: word, count });
	}
	return { parsed, found: markers.length > 0, markers, cardLines, leaks, launcherTexts };
}

/** `<dsh-home>/widget/forms.json` = 已注册的卡片 id 数组（第二信号：找不到文案但注册表非空 ≠ 卡片没了）。 */
export function parseFormRegistry(jsonText) {
	try {
		const parsed = JSON.parse(String(jsonText));
		if (!Array.isArray(parsed)) return { ok: false, count: 0 };
		return { ok: true, count: parsed.length };
	} catch {
		return { ok: false, count: 0 };
	}
}

/** `card-metrics.jsonl` 末行 = 最后一次卡片推送（时间 + forms 数）。 */
export function parseLastPush(jsonlTail) {
	const lines = String(jsonlTail).split("\n").map((line) => line.trim()).filter((line) => line.startsWith("{"));
	for (let index = lines.length - 1; index >= 0; index -= 1) {
		try {
			const entry = JSON.parse(lines[index]);
			if (Number.isFinite(entry.ts)) return { ok: true, ts: new Date(entry.ts).toISOString(), forms: Number(entry.forms ?? 0), event: String(entry.event ?? "") };
		} catch {
			/* 跳过坏行 */
		}
	}
	return { ok: false, ts: null, forms: 0, event: "" };
}

/** `hidumper -s PowerManagerService -a -s` → 屏幕是否亮着。
 *
 * 2026-12-05 真机：`Current State: SLEEP` 时 launcher 不渲染卡片（FormMgr 全部 INVISIBLE/RECYCLED），
 * 「找不到卡片」必须先排除「屏幕根本没亮」——否则会把熄屏误读成「卡片被移走」。
 */
export function parsePowerState(dumpText) {
	const match = /Current State:\s*([A-Z_]+)/.exec(String(dumpText));
	if (!match) return { ok: false, state: null, screenOn: null, overrideTimeoutMs: null };
	const state = match[1];
	// SLEEP = 熄屏；DOZE = 打盹（屏幕暗）；AWAKE/INACTIVE = 亮屏。拿不准时只把 SLEEP 当熄屏（宁可少判）。
	const override = /OverrideTimeout=(-?\d+)ms/.exec(String(dumpText));
	return {
		ok: true,
		state,
		screenOn: state !== "SLEEP",
		// 唤醒后屏幕可能很快又睡（本机 2026-12-05 实测 override=10s）→ 唤醒前临时改长，验完恢复成原值
		overrideTimeoutMs: override ? Number(override[1]) : null,
	};
}

/** `hidumper -s FormMgr -a -r` → 每张已绑定卡片的**落位**（DESKTOP / NEGATIVE_SCREEN / AI_SUGGESTION…）。
 *
 * 2026-12-05 实测本机两张卡：`105636407=DESKTOP`、`1253384991=NEGATIVE_SCREEN`。
 * 知道该去哪一屏，比「盲翻 7 页」省事；`visibility/status` 用来区分「注册着但没渲染」和「真的没了」。
 */
export function parseFormLocations(dumpText) {
	const out = [];
	// 注意：`-a -r` 的输出里 "RunningFormInfo" 表头只出现一次、下面连着 N 个 block，
	// 所以按 "FormId [" 切块，不能按表头切（2026-12-05 自己踩：按表头切只解析出第 1 张卡）。
	for (const part of String(dumpText).split(/FormId \[/).slice(1)) {
		const [idPart, ...restParts] = part.split("]");
		const formId = /^\s*(\d+)\s*$/.exec(idPart);
		if (!formId) continue;
		const block = restParts.join("]");
		const grab = (key) => {
			const match = new RegExp(`${key}\\s*\\[\\s*([^\\]]*?)\\s*\\]`).exec(block);
			return match ? match[1] : null;
		};
		out.push({
			formId: formId[1],
			bundleName: grab("bundleName"),
			formName: grab("formName"),
			location: grab("formLocation"),
			visibility: grab("formVisibility"),
			status: grab("formStatus"),
		});
	}
	return out;
}

function selftest() {
	const window = (bundle, children) => ({ type: "root", bundleName: bundle, children });
	const card = window("com.ohos.sceneboard", [
		{ type: "root", children: [
			{ type: "text", text: "空闲" },
			{ type: "text", text: "过去 1 小时：一直待着，电量最低 100%，Wi-Fi" },
			{ type: "text", text: "记住 2 件事" },
			{ type: "text", text: "「你记得我什么？」" },
			{ type: "text", text: "内容更新于 22:55" },
		] },
	]);
	const okCase = analyzeLayout(JSON.stringify(card));
	const leakCase = analyzeLayout(JSON.stringify(window("com.ohos.sceneboard", [{ type: "text", text: "记住 2 件事" }, { type: "text", text: "你对花生过敏" }])));
	const absentCase = analyzeLayout(JSON.stringify(window("com.ohos.sceneboard", [{ type: "text", text: "华为视频" }])));
	const garbage = analyzeLayout("DumpLayout saved to: /x\nnot json at all");
	// 2026-12-05 真机原文缩样（hidumper -s FormMgr -a -r 的两张卡）
	const formSample = [
		"  ================RunningFormInfo=================",
		"  FormId [ 105636407 ] ",
		"    formName [ harmonygo_status ] ",
		"    bundleName [ com.qtepp.harmonygo ] ",
		"    formVisibility [ INVISIBLE ] ",
		"    formLocation [ DESKTOP ]",
		"    formStatus [ RECYCLED ]",
		"  FormId [ 1253384991 ] ",
		"    formName [ harmonygo_status ] ",
		"    bundleName [ com.qtepp.harmonygo ] ",
		"    formVisibility [ INVISIBLE ] ",
		"    formLocation [ NEGATIVE_SCREEN ]",
		"    formStatus [ RECYCLED ]",
	].join("\n");
	const formLocations = parseFormLocations(formSample);
	const checks = [
		["card found", okCase.found, true],
		["card lines ≥ 3", okCase.cardLines.length >= 3, true],
		["no leak when clean", okCase.leaks.length, 0],
		["leak detected (花生+过敏 两个词都命中)", leakCase.leaks.length >= 1, true],
		["leak words include 花生", leakCase.leaks.some((leak) => leak.pattern === "花生"), true],
		["absent = not found", absentCase.found, false],
		["garbage = not found", garbage.found, false],
		["describe app boot", describeScreen('{"bundleName":"com.qtepp.harmonygo","text":"正在准备运行时"}'), "App 启动屏（还在解包/连桥）"],
		["OCR finds card (no spaces / full-width colon)", analyzeText("06:01旺 9\n空闲\n还是那两条，没多也没少：\n记住2件事\n内容更新于：19:00\n「趁现在有空，给家人打个电话」").found, true],
		["OCR detects sensitive words", analyzeText("空闲\n你对花生过敏").leaks.length >= 1, true],
		["OCR no card when only icons", analyzeText("HarmonyGo\nCube Agent\n99+").found, false],
		["chat window is NOT the card", analyzeLayout(JSON.stringify(window("com.qtepp.harmonygo", [{ type: "text", text: "你记得我什么？" }, { type: "text", text: "你对花生过敏" }]))).found, false],
		["chat window leaks are ignored", analyzeLayout(JSON.stringify(window("com.qtepp.harmonygo", [{ type: "text", text: "记住 2 件事" }, { type: "text", text: "你对花生过敏" }]))).leaks.length, 0],
		["loose marker (no brackets)", analyzeLayout(JSON.stringify({ bundleName: "com.ohos.sceneboard", text: "你记得我什么？" })).found, true],
		["loose marker (更新于)", analyzeLayout(JSON.stringify({ bundleName: "com.ohos.sceneboard", text: "更新于 06:01" })).found, true],
		["forms registry count", parseFormRegistry('["1253384991","105636407"]').count, 2],
		["forms registry bad json", parseFormRegistry("nope").ok, false],
		["last push ts", parseLastPush('{"ts":1796335305469,"event":"push","forms":2}\n{"ts":1796335305525,"event":"push","forms":2}').forms, 2],
		["describe desktop", describeScreen('{"bundleName":"com.ohos.sceneboard"}'), "桌面（含负一屏）"],
		["describe lock screen", describeScreen('{"type":"LockRootComponent","children":[]}'), "锁屏（设备已锁屏，桌面/卡片未加载）"],
		["OCR lock screen detected", isLockScreenText("现在时间\n12:04\n12/05 星期六"), true],
		["OCR desktop is not lock screen", isLockScreenText("HarmonyGo\n空闲\n记住 2 件事"), false],
		["power SLEEP → 熄屏", parsePowerState("POWER STATE DUMP:\nCurrent State: SLEEP  Reason: 12  Time: 265262537").screenOn, false],
		["power AWAKE → 亮屏", parsePowerState("Current State: AWAKE   Reason: REFRESH   Time: 1").screenOn, true],
		["power 读不到 ≠ 熄屏", parsePowerState("no state line").ok, false],
		["power override=10000 读出", parsePowerState("Current State: SLEEP\nScreenOffTime: Timeout=-1ms  OverrideTimeout=10000ms").overrideTimeoutMs, 10000],
		["form locations 2 张（表头只出现一次也要全解析）", formLocations.length, 2],
		["form 105636407 在 DESKTOP", formLocations[0].location, "DESKTOP"],
		["form 1253384991 在 NEGATIVE_SCREEN", formLocations[1].location, "NEGATIVE_SCREEN"],
		["App 在前台 → OCR 不能当卡面判据", screenUsable(true), "contaminated"],
		["App 不在前台 → 可以判", screenUsable(false), "judge"],
		// 2026-12-10：`keyEvent 3` 在本机不是 Home（真机受控实验见 .hong/evidence/keyevent-home-20261210/），
		// 这条锁住「Home 必须是字面量」，防止有人改回数字键。
		["nav Home 用字面量 keyEvent Home", navCommands({ actions: ["home"] })[0]?.join(" ") ?? "", "shell uitest uiInput keyEvent Home"],
		["nav 不含无效的 keyEvent 3", navCommands({ actions: ["home"] }).some((argv) => argv.join(" ").includes("keyEvent 3")), false],
		["nav 左翻 1 次 = 1 条 swipe", navCommands({ actions: ["home", "left"] }).length, 2],
		// 2026-12-10：桌面上的卡片 frame id 就是 `CardsView_CardFrame_com.qtepp.harmonygo_<uuid>`，
		// 所以「布局里含 harmonygo」会把桌面误判成 App 前台（旧探针的回归根因）。
		["布局根窗口是 App → 前台", isAppForegroundLayout('{"attributes":{"bundleName":"com.qtepp.harmonygo"},"children":[]}'), true],
		["桌面卡片 frame id 含 harmonygo ≠ App 前台", isAppForegroundLayout('{"attributes":{"id":"CardsView_CardFrame_com.qtepp.harmonygo_9579f728","bundleName":"com.ohos.sceneboard"},"children":[]}'), false],
	];
	let failed = 0;
	for (const [label, actual, expected] of checks) {
		if (actual !== expected) {
			console.log(`✗ ${label}: ${JSON.stringify(actual)} ≠ ${JSON.stringify(expected)}`);
			failed += 1;
		}
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ hong-card-check selftest：${checks.length} 项断言通过（找到/缺失/泄漏/垃圾输入）`);
}

function hdc(serial, args) {
	return execFileSync(HDC, ["-t", serial, ...args], { encoding: "utf8", timeout: 60000 });
}

function deviceSerial() {
	// 2026-12-05 18:0x：多台设备同时连上（新手机没装 App、旧平板装着），
	// 「取第一台」会读错机器 → 统一交给 lib/hong-device 选「装了 HarmonyGo 的那台」。
	return resolveDevice()?.serial ?? "";
}

/**
 * 五条**确定**路径（不是「再翻一格」——那样依赖上一步落点，2026-12-04 04:00 就这样 3 次都没找到）：
 *   0 原地 · 1 Home · 2 Home+左翻1 · 3 Home+左翻2 · 4 Home+右滑（负一屏）
 * 屏幕 1600×2560，左翻 = 从右往左滑，右滑 = 从左往右滑（负一屏）。
 */
const PATHS = [
	{ label: "原地", actions: [] },
	{ label: "Home", actions: ["home"] },
	{ label: "Home+左翻1", actions: ["home", "left"] },
	{ label: "Home+左翻2", actions: ["home", "left", "left"] },
	{ label: "Home+右滑(负一屏)", actions: ["home", "right"] },
	{ label: "Home+左翻3", actions: ["home", "left", "left", "left"] },
	{ label: "Home+左翻4", actions: ["home", "left", "left", "left", "left"] },
];

const settle = (ms) => execFileSync("sleep", [(ms / 1000).toFixed(1)], { timeout: ms + 5000 });

/**
 * 一条路径要注入的按键/滑动手势（纯函数，selftest 可断言）。
 *
 * 2026-12-10 04:5x 修：Home 必须用**字面量** `keyEvent Home`，
 * `keyEvent 3` 在本机**不是 Home**，按了完全没有效果（只把屏 DIM→AWAKE）。
 * 证据（受控实验 `.hong/evidence/keyevent-home-20261210/`，2026-12-10 04:56）：
 *   App 在前台（`bundleName: com.qtepp.harmonygo`）→ `keyEvent 3` → 仍是 App；
 *   → `keyEvent Home` → `com.ohos.sceneboard`（桌面）；再 `aa start` 还原（pid 不变）。
 * 旧行为的真实代价：App 不在前台时按 Home 不生效，于是后面的滑动会落在**别的 App** 上。
 *
 * @param {{actions: string[]}} path - PATHS 里一条。
 * @returns {string[][]} hdc 参数数组（不含 `-t <serial>`）。
 */
export function navCommands(path) {
	const commands = [];
	for (const action of path.actions) {
		if (action === "home") commands.push(["shell", "uitest uiInput keyEvent Home"]);
		if (action === "left") commands.push(["shell", "uitest uiInput swipe 1450 1280 120 1280 400"]);
		if (action === "right") commands.push(["shell", "uitest uiInput swipe 50 1280 1500 1280 400"]);
	}
	return commands;
}

function gotoPath(serial, path) {
	for (const args of navCommands(path)) {
		hdc(serial, args);
		settle(600); // 2026-12-04 18:2x：不等动画落定会 dump 到上一屏（图标页），假「未找到」
	}
	settle(400);
}

/**
 * 截图 + OCR（复用大肥鱼的 read-image.sh；路径可用 HONG_OCR 覆盖）。
 * @returns {string} OCR 文本
 */
function captureScreenshotAndOcr(serial) {
	const deviceShot = "/data/local/tmp/hong-card-check.jpeg";
	const localShot = join(mkdtempSync(join(tmpdir(), "hong-card-")), "shot.jpeg");
	hdc(serial, ["shell", `snapshot_display -f ${deviceShot}`]);
	const transfer = hdc(serial, ["file", "recv", deviceShot, localShot]);
	if (!existsSync(localShot) || !readFileSync(localShot).length) {
		throw new Error(`截图没落地（hdc: ${String(transfer).trim().split("\n")[0]}）`);
	}
	const ocrScript = process.env.HONG_OCR ?? "/Users/apple/大肥鱼/scripts/read-image.sh";
	return execFileSync("bash", [ocrScript, localShot], { encoding: "utf8", timeout: 120000 });
}

function dumpDeviceLayout(serial) {
	hdc(serial, ["shell", `uitest dumpLayout -p ${DEVICE_LAYOUT}`]);
	const text = hdc(serial, ["shell", `cat ${DEVICE_LAYOUT}`]);
	if (!text.includes("{")) throw new Error("dumpLayout 输出里没有 JSON");
	return text;
}

function main(argv) {
	if (argv.includes("--selftest")) {
		selftest();
		return 0;
	}
	const forbidIndex = argv.indexOf("--forbid");
	const forbid = forbidIndex >= 0 ? String(argv[forbidIndex + 1] ?? "").split(",").filter((word) => word.length > 0) : DEFAULT_FORBID;
	const fileIndex = argv.indexOf("--file");
	if (fileIndex >= 0) {
		const path = argv[fileIndex + 1];
		if (!path || !existsSync(path)) {
			console.log(`未验  读不到 --file 指定的布局：${path}`);
			return 2;
		}
		const localText = readFileSync(path, "utf8");
		return report(analyzeLayout(localText, forbid), "本地布局", localText);
	}
	const serial = deviceSerial();
	if (serial.length === 0) {
		console.log("未验  无设备（hdc list targets 为空）");
		return 2;
	}
	console.log(`设备：${serial}`);
	const noNav = argv.includes("--no-nav");
	const deviceFiles = "/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget";
	const formSignal = { forms: -1, lastPushTs: null };
	try {
		const registry = parseFormRegistry(hdc(serial, ["shell", `cat ${deviceFiles}/forms.json`]));
		const push = parseLastPush(hdc(serial, ["shell", `tail -n 3 ${deviceFiles}/card-metrics.jsonl`]));
		formSignal.forms = registry.count;
		formSignal.lastPushTs = push.ts;
		console.log(`卡片注册表：forms=${registry.ok ? registry.count : "读不到"} · 最后 push ${push.ts ?? "（无）"}${push.ok ? ` (forms=${push.forms})` : ""}`);
	} catch {
		/* 读不到注册表不致命：继续按屏幕找 */
	}
	// 2026-12-05：先问「屏幕亮着吗」「卡片落在哪一屏」，再翻页。熄屏时 launcher 不渲染卡片，
	// 那几轮「7 条路径都没找到」是屏幕没亮，不是卡片被移走（见文件头注释）。
	let cards = [];
	try {
		cards = parseFormLocations(hdc(serial, ["shell", "hidumper -s FormMgr -a -r"])).filter((card) => card.bundleName === "com.qtepp.harmonygo");
	} catch {
		/* 读不到 FormMgr 不致命：退回翻页 */
	}
	if (cards.length > 0) {
		console.log(`卡片落位：${cards.map((card) => `${card.formId}=${card.location}(${card.visibility}/${card.status})`).join(" · ")}`);
	}
	let power = { ok: false, state: null, screenOn: null };
	try {
		power = parsePowerState(hdc(serial, ["shell", "hidumper -s PowerManagerService -a -s"]));
	} catch {
		/* 读不到电源状态就照常验，不阻断 */
	}
	let wokeByUs = false;
	let previousOverride = null;
	const done = (code) => {
		// 2026-12-05 20:0x：我们杀了 App 就得把它还回去——验收不该改变用户设备状态。
		if (appWasRunning && argv.includes("--force-stop")) {
			try {
				hdc(serial, ["shell", "aa start -a EntryAbility -b com.qtepp.harmonygo >/dev/null 2>&1"]);
				console.log("已重新打开 App（验收前它本来在跑）");
			} catch {
				/* 拉不起来（例如锁屏）就交给用户 */
			}
		}
		if (wokeByUs) {
			try {
				hdc(serial, ["shell", previousOverride && previousOverride > 0 ? `power-shell timeout -o ${previousOverride}` : "power-shell timeout -r"]);
			} catch {
				/* 恢复失败不致命 */
			}
			try {
				hdc(serial, ["shell", "power-shell suspend"]);
				console.log("（屏幕是我们用 --wake 唤醒的：超时已还原、屏幕已重新熄屏）");
			} catch {
				/* 恢复失败不致命 */
			}
		}
		return code;
	};
	if (power.ok && power.screenOn === false) {
		if (!argv.includes("--wake")) {
			console.log(`未验  屏幕熄屏（PowerManagerService = ${power.state}）：熄屏时 launcher 不渲染卡片`
				+ `（FormMgr 里 ${cards.length > 0 ? `${cards.length} 张卡都是 INVISIBLE/RECYCLED` : "所有 form 都是 INVISIBLE/RECYCLED"}、hasFormVisible=0）。`
				+ "这不是「卡片被移走」；要真机验收请加 --wake（验完自动熄屏）。");
			return done(2);
		}
		try {
			previousOverride = power.overrideTimeoutMs;
			hdc(serial, ["shell", "power-shell timeout -o 90000"]);
			hdc(serial, ["shell", "power-shell wakeup"]);
			wokeByUs = true;
			settle(2500);
			power = parsePowerState(hdc(serial, ["shell", "hidumper -s PowerManagerService -a -s"]));
		} catch {
			/* 走下面的再判 */
		}
		if (!power.ok || power.screenOn === false) {
			console.log(`未验  唤醒失败（power-shell wakeup 后仍是 ${power.state ?? "读不到状态"}）→ 本轮没有屏可验`);
			return done(2);
		}
		console.log(`已唤醒屏幕（power-shell wakeup）→ 当前 ${power.state}`);
	} else if (power.ok) {
		console.log(`屏幕：${power.state}`);
	}
	// 2026-12-05 20:0x：验收不该顺手把陈景翀的 App 杀掉。
	// 只有「App 窗口确实在前台」时才需要 force-stop（它在时会挡住 Home/桌面）；
	// App 不在前台就跳过——尤其 --no-nav 单页验收，凭什么要杀进程。
	//
	// 2026-12-10 04:5x：改成**可复测**的探针 + `let`。force-stop 之后前台已经变成桌面，
	// 旧代码沿用杀之前的 `true`，于是 report() 一律按「App 在前台」判未验——
	// 7 条路径里即使真找到卡片也永远 PASS 不了（12-10 04:58 真机实测：path「原地」+OCR 已找到文案，
	// 却被过期的 appForeground 判成 contaminated exit 2）。
	const probeAppForeground = (serial) => {
		try {
			// 2026-12-10 04:5x 修：不能问「布局里有没有 harmonygo」——桌面上的卡片节点 id 就是
			// `CardsView_CardFrame_com.qtepp.harmonygo_<uuid>`（04:5x 真机取证），所以卡片只要在
			// **可见页**上，旧探针就把桌面误判成「App 在前台」→ --force-stop/默认路径永远 未验 exit 2。
			// 只看**根窗口**的 bundleName：App 真在前台时，布局里第一个 bundleName 才是它。
			const top = hdc(serial, ["shell", "uitest dumpLayout -p /data/local/tmp/hong-card-precheck.json >/dev/null 2>&1; "
				+ "grep -o '\"bundleName\":\"[^\"]*\"' /data/local/tmp/hong-card-precheck.json | head -1"]).trim();
			return isAppForegroundLayout(top);
		} catch {
			return true; // 读不到就按「可能在」处理，宁可多停一次也别验收失败
		}
	};
	let appForeground = probeAppForeground(serial);
	const appWasRunning = (() => {
		try {
			return hdc(serial, ["shell", "pidof com.qtepp.harmonygo 2>/dev/null"]).trim().length > 0;
		} catch {
			return false;
		}
	})();
	if (argv.includes("--force-stop")) {
		try {
			hdc(serial, ["shell", "aa force-stop com.qtepp.harmonygo"]);
			execFileSync("sleep", ["2"], { timeout: 10000 });
			console.log("已 force-stop App（它在前台会挡住桌面；验收结束会自动重新打开）");
			// 2026-12-10 04:5x：杀完重新探一次前台。系统（或看门狗）可能已把它拉回来，
			// 所以不假设 false，探针说真话——探针说了算，前置的 appForeground 不算。
			appForeground = probeAppForeground(serial);
		} catch {
			/* 失败就照常试 */
		}
	}
	if (noNav) {
		console.log("--no-nav：不 force-stop、不按 Home、不翻页——只截当前屏（与 real-device-verify 同姿势）");
		if (appForeground) console.log("注意：App 窗口在前台，OCR 可能混入 App 内容，结果需人工分辨");
	}
	const paths = noNav ? [{ label: "当前屏(什么都不动)", actions: [] }] : PATHS;
	for (let attempt = 0; attempt < paths.length; attempt += 1) {
		const path = paths[attempt];
		try {
			gotoPath(serial, path);
			const raw = dumpDeviceLayout(serial);
			const screenKind = describeScreen(raw);
			if (screenKind.startsWith("锁屏")) {
				console.log(`未验  ${screenKind}——我没有解锁凭据、也不应该尝试解锁；`
					+ "请陈景翀把手机解锁（桌面可见）后再跑，单屏用 --no-nav 即可。");
				return done(2);
			}
			const result = analyzeLayout(raw, forbid);
			if (result.found) return done(report(result, `路径「${path.label}」`, raw, appForeground));
			// dumpLayout 看不到 FormKit 卡片里的文字（2026-12-04 18:0x 真机）→ 同一屏截图 OCR 再判
			try {
				let ocr = captureScreenshotAndOcr(serial);
				if (isLockScreenText(ocr)) {
					console.log("未验  截图 OCR 是锁屏（现在时间/解锁字样）：桌面没加载，不是卡片没了");
					return done(2);
				}
				let ocrResult = analyzeText(ocr, forbid);
				if (!ocrResult.found) {
					settle(700); // 卡片可能还在重绘：再截一次
					ocr = captureScreenshotAndOcr(serial);
					ocrResult = analyzeText(ocr, forbid);
				}
				if (ocrResult.found) return done(report(ocrResult, `路径「${path.label}」+OCR`, ocr, appForeground));
				console.log(`  路径「${path.label}」：dumpLayout 与 OCR（2 次）都没找到卡片文案`);
			} catch (error) {
				console.log(`  路径「${path.label}」：dumpLayout 没找到、OCR 失败（${String(error.message).split("\n")[0]}）`);
			}
		} catch (error) {
			console.log(`  路径「${path.label}」：${String(error.message).split("\n")[0]}`);
		}
	}
	const registryNote = formSignal.forms > 0
		? `（注册表里还有 forms=${formSignal.forms}、最后 push ${formSignal.lastPushTs ?? "未知"} → 卡片注册着，只是这些屏没找到文案）`
		: "（注册表也读不到，无法交叉验证）";
	console.log(`未验  ${paths.length} 条路径都没找到卡片——这只说明「这次没找到」，不等于「卡片没了」${registryNote}`);
	return done(2);
}

/**
 * 分析一段**纯文本**（OCR 结果）——与 analyzeLayout 用同一套标记/词表。
 *
 * 为什么需要它：2026-12-04 18:0x 真机发现 `uitest dumpLayout` **看不到 FormKit 卡片里的文字**
 * （截图 OCR 明明有「记住2件事」，同刻 dumpLayout 只有 13 个文本节点、全是图标）。
 * 所以卡面验收不能只靠 dumpLayout，必须有 OCR 这一路。
 *
 * @param {string} text OCR 文本
 * @param {string[]} [forbid]
 */
export function analyzeText(text, forbid = DEFAULT_FORBID) {
	const lines = String(text).split("\n").map((line) => line.trim()).filter((line) => line.length > 0);
	const markers = [];
	const cardLines = [];
	for (const marker of CARD_MARKERS) {
		const hit = lines.filter((line) => marker.test(line));
		if (hit.length > 0) {
			markers.push(String(marker));
			cardLines.push(...hit);
		}
	}
	const leaks = [];
	for (const word of forbid) {
		const count = lines.join("\n").split(word).length - 1;
		if (count > 0) leaks.push({ pattern: word, count });
	}
	return { found: markers.length > 0, markers, cardLines: [...new Set(cardLines)], leaks };
}

/** OCR 文本是否像**锁屏**（dumpLayout 失败、只剩截图时用）。 */
export function isLockScreenText(text) {
	return /现在时间|滑动解锁|输入密码|指纹解锁|上滑解锁/.test(String(text));
}

/**
 * 纯函数：这段布局是不是说明「App 窗口在最前台」。
 *
 * 只看**根窗口**的 bundleName（布局里第一个 `"bundleName":"…"`）。
 * 反例（2026-12-10 04:5x 真机取证）：桌面布局里有
 * `CardsView_CardFrame_com.qtepp.harmonygo_<uuid>` 这样的**节点 id**，
 * 但根 bundleName 是 `com.ohos.sceneboard`——按「布局里含 harmonygo」判，
 * 卡片只要在可见页上就会把桌面误判成「App 在前台」。
 *
 * @param {string} text 布局原文（或已抽出的第一个 bundleName 行）
 * @returns {boolean}
 */
export function isAppForegroundLayout(text) {
	const match = /"bundleName":"([^"]*)"/.exec(String(text));
	return match?.[1] === "com.qtepp.harmonygo";
}

/**
 * 说明「这一屏是什么」——未验时给原因，别让人误读成「卡片没了」。
 * @param {string} text dumpLayout 原文
 */
export function describeScreen(text) {
	const body = String(text);
	// 2026-12-05 真机：熄屏后 `power-shell wakeup` 只到**锁屏**（LockRootComponent/LockWidgetView），
	// 桌面根本没加载——那几轮「7 条路径都没找到」扫的是锁屏。仪器必须先认出自己看的是哪一屏。
	if (/LockRootComponent|LockWidgetView/.test(body)) return "锁屏（设备已锁屏，桌面/卡片未加载）";
	if (/正在准备运行时|解包 dsh 运行时载荷|正在连接 dsh/.test(body)) return "App 启动屏（还在解包/连桥）";
	if (body.includes('"bundleName":"com.qtepp.harmonygo')) return "App 内（聊天/设置等）";
	if (body.includes('"bundleName":"com.ohos.sceneboard')) return "桌面（含负一屏）";
	return "未知屏";
}

/**
 * 纯函数：当前屏能不能当卡面判据。App 在前台 → 不能（OCR 是 App 内容）。
 * @param {boolean} appForeground
 * @returns {"judge" | "contaminated"}
 */
export function screenUsable(appForeground) {
	return appForeground === true ? "contaminated" : "judge";
}

function report(result, where, rawText, appForeground = false) {
	// 2026-12-07 20:0x：App 窗口在前台时，OCR 抓到的是聊天内容——
	// 实测把「你记得我什么？hi / 花生 / 过敏」当成卡面文案，判成「FAIL 泄漏」= **假 FAIL**。
	// 卡面判据只在桌面/负一屏成立；App 在前台时这条链不成立，只能报未验。
	if (screenUsable(appForeground) === "contaminated") {
		console.log(`未验  ${where}：App 窗口在前台（当前屏=${describeScreen(rawText ?? "")}），`
			+ "OCR 抓到的是 App 内容，不能当卡面判据（不是卡片没了，也不是泄漏）");
		return 2;
	}
	if (!result.found) {
		console.log(`未验  ${where} 里没有卡片文案（解析成功=${result.parsed ?? "OCR"}；这一屏=${describeScreen(rawText ?? "")}）`);
		return 2;
	}
	console.log(`找到  ${where} · 卡片文案 ${result.cardLines.length} 条：`);
	for (const line of result.cardLines.slice(0, 6)) console.log(`    ${line}`);
	if (result.leaks.length === 0) {
		console.log("PASS  非白名单词表 0 命中");
		return 0;
	}
	console.log("FAIL  非白名单命中：" + result.leaks.map((leak) => `${leak.pattern}×${leak.count}`).join(" "));
	return 1;
}

if (import.meta.url === `file://${process.argv[1]}`) {
	process.exit(main(process.argv.slice(2)));
}
