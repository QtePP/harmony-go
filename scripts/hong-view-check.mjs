#!/usr/bin/env node
/**
 * hong-view-check.mjs — 受限视图投影的自检（`docs/RESTRICTED-VIEW.md` §3 的机器版）
 *
 * 它回答一个问题：**运营位拿到的那份投影，是不是只有白名单字段？**
 * 投影 = `<dsh-home>/ontology/operator-view.json`（`lib/view.js operatorView()` 产出、
 * `index.js writeSnapshot()` 写入、`WidgetState.readMemoryCount()` 读取）。
 *
 * 用法：
 *   node scripts/hong-view-check.mjs --file <path>   # 只校验本地文件（离线，测脚本本身用）
 *   node scripts/hong-view-check.mjs                 # 自动找设备 → hdc file recv → 校验
 *
 * 退出码：0 = PASS，1 = FAIL（附原因），2 = 没有设备 / 没有文件（未验，不算 PASS）
 *
 * 判据（与 docs/RESTRICTED-VIEW.md §3 白名单逐字一致）：
 *   - 必须是 JSON 对象，且 `memoryCount` 是非负整数；
 *   - 键集合必须 ⊆ {memoryCount, name, language, communicationStyle}；
 *   - `facts` / `pinned` / `pending` / `deleted` / `counts` 一个都不许出现；
 *   - `name` ≤8 字；`language` ∈ {中文, English}；`communicationStyle` ∈ {简洁, 详细}。
 *
 * 边界：只读（设备侧只 hdc file recv），不写设备、不写仓库。
 */
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { operatorContract } from "../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/view.js";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const DEVICE_VIEW =
	"/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/ontology/operator-view.json";

// 白名单/枚举只有一个来源：lib/view.js 的 operatorContract()（本文件不另抄一份，
// 否则改了一处、另一处照旧 —— 两套口径的冲突比没有口径更糟）。

const CONTRACT = operatorContract("formkit.card");
const ALLOWED = ["memoryCount", ...CONTRACT.fields.map((field) => field.key)];
const FORBIDDEN = ["facts", "pinned", "pending", "deleted", "counts"];
const NAME_FIELD = CONTRACT.fields.find((field) => field.key === "name");
const LANGUAGE_FIELD = CONTRACT.fields.find((field) => field.key === "language");
const STYLE_FIELD = CONTRACT.fields.find((field) => field.key === "communicationStyle");

/**
 * 校验一份投影。
 * @param {unknown} parsed - JSON.parse 的结果。
 * @returns {{ok: boolean, reasons: string[]}} 判定与原因。
 */
function checkProjection(parsed) {
	const reasons = [];
	if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
		return { ok: false, reasons: ["not_a_json_object"] };
	}
	const keys = Object.keys(parsed);
	for (const key of keys) {
		if (FORBIDDEN.includes(key)) reasons.push(`forbidden_key:${key}`);
		else if (!ALLOWED.includes(key)) reasons.push(`unexpected_key:${key}`);
	}
	const count = parsed.memoryCount;
	if (typeof count !== "number" || !Number.isInteger(count) || count < 0) {
		reasons.push("memoryCount_not_non_negative_int");
	}
	if (parsed.name !== undefined) {
		if (typeof parsed.name !== "string" || parsed.name.trim().length === 0) reasons.push("name_not_text");
		else if ([...parsed.name].length > NAME_FIELD.max) reasons.push("name_too_long");
	}
	if (parsed.language !== undefined && !LANGUAGE_FIELD.values.includes(parsed.language)) reasons.push("language_not_closed");
	if (parsed.communicationStyle !== undefined && !STYLE_FIELD.values.includes(parsed.communicationStyle)) {
		reasons.push("style_not_closed");
	}
	return { ok: reasons.length === 0, reasons };
}

/** 设备序列号（不写死；取 hdc 里第一个像样的 id）。 */
function deviceSerial() {
	const out = execFileSync(HDC, ["list", "targets"], { encoding: "utf8", timeout: 15000 });
	const serial = out
		.split("\n")
		.map((line) => line.trim())
		.find((line) => /^[A-Za-z0-9]{8,}$/.test(line));
	return serial ?? "";
}

/** @param {string} path - 本地投影文件。 */
function report(path) {
	const raw = readFileSync(path, "utf8");
	let parsed;
	try {
		parsed = JSON.parse(raw);
	} catch {
		console.log(`FAIL  ${path}  -> not_json`);
		return 1;
	}
	const { ok, reasons } = checkProjection(parsed);
	console.log(`投影：${raw.replace(/\s+/g, " ").trim()}`);
	if (ok) {
		console.log(`PASS  ${path}`);
		return 0;
	}
	console.log(`FAIL  ${path}  -> ${reasons.join(", ")}`);
	return 1;
}

const argv = process.argv.slice(2);
const fileIndex = argv.indexOf("--file");
if (fileIndex >= 0) {
	const target = argv[fileIndex + 1];
	if (typeof target !== "string" || target.length === 0) {
		console.error("用法：node scripts/hong-view-check.mjs --file <path>");
		process.exit(2);
	}
	if (!existsSync(target)) {
		console.log(`未验  ${target}  -> file_not_found`);
		process.exit(2);
	}
	process.exit(report(target));
}

const serial = deviceSerial();
if (serial.length === 0) {
	console.log("未验  无设备（hdc list targets 为空）——真机 PASS 必须等设备");
	process.exit(2);
}
const dir = mkdtempSync(join(tmpdir(), "hong-view-"));
const local = join(dir, "operator-view.json");
try {
	execFileSync(HDC, ["-t", serial, "file", "recv", DEVICE_VIEW, local], { encoding: "utf8", timeout: 60000 });
} catch (error) {
	console.log(`未验  设备 ${serial} 上没有 ${DEVICE_VIEW}（${String(error.message).split("\n")[0]}）`);
	rmSync(dir, { recursive: true, force: true });
	process.exit(2);
}
console.log(`设备：${serial}`);
const code = report(local);
rmSync(dir, { recursive: true, force: true });
process.exit(code);
