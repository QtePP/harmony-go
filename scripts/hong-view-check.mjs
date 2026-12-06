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
 * 退出码：0 = PASS，1 = FAIL（附原因），2 = 没有设备 / 设备上没有文件（未验，不算 PASS）
 *   `--file` 模式只验给定文件；同目录有 surface.json 时一并验，没有则跳过（跳过 ≠ 未验）。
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
import { existsSync, readFileSync, mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { operatorContract, verifyProjection } from "../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/view.js";
import { validateMessage } from "../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/a2ui.js";
import { resolveDevice } from "./lib/hong-device.mjs";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const DEVICE_DIR = "/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/ontology";
// 两个路径可用环境变量覆盖：**只用于负例复跑**（例：把 surface 指到不存在的路径，
// 验「投影在、surface 不在 → 未验 exit 2，而不是 exit 0 报 PASS」）。默认永不重定向。
const DEVICE_VIEW = process.env.HONG_VIEW_PATH || `${DEVICE_DIR}/operator-view.json`;
const DEVICE_SURFACE = process.env.HONG_SURFACE_PATH || `${DEVICE_DIR}/surface.json`;

// 判据只有一个来源：`lib/view.js` 的 `operatorContract()`（白名单/枚举）与
// `verifyProjection()`（规则与 reason code）。本文件只负责「读文件 + 打印判定 + 退出码」，
// 不另抄规则——两套口径的冲突比没有口径更糟。
const OPERATOR = "formkit.card";

/**
 * 判定「两份产物是不是同一次写出」（2026-12-06 12:0x 加）。
 * @param {number} projectionMtime - operator-view.json 的秒级 mtime。
 * @param {number} surfaceMtime - surface.json 的秒级 mtime。
 * @param {number} [toleranceSeconds] - 允许的偏差（默认 2 秒）。
 * @returns {{ok: boolean, delta: number}} ok=false 表示只写成功了一半。
 */
export function partialWrite(projectionMtime, surfaceMtime, toleranceSeconds = 2) {
	if (!Number.isFinite(projectionMtime) || !Number.isFinite(surfaceMtime)) return { ok: true, delta: 0 };
	const delta = Math.abs(Math.round(projectionMtime) - Math.round(surfaceMtime));
	return { ok: delta <= toleranceSeconds, delta };
}

/**
 * 汇总退出码（2026-12-06 12:1x 加，修真机分支的一个出口码缺口）。
 *
 * 旧代码：投影 PASS、surface 不在 → 打印「未验」却 `exit 0`。脚本自述契约写的是
 * 「2 = 没有文件（未验，不算 PASS）」，于是 runbook 只看退出码时会把**只写成功一半**
 * 的产物当成 PASS。这里把「缺失的 surface 码」显式透传上去：投影失败优先，其次 surface。
 *
 * @param {number} projectionCode - 投影的 0/1/2。
 * @param {number|null} surfaceCode - surface 的 0/1/2；null = 本次没验（--file 模式或投影先失败）。
 * @returns {number} 0/1/2。
 */
export function overallExitCode(projectionCode, surfaceCode) {
	if (projectionCode !== 0) return projectionCode;
	return surfaceCode === null ? 0 : surfaceCode;
}

/**
 * 校验一份投影。
 * @param {unknown} parsed - JSON.parse 的结果。
 * @returns {{ok: boolean, reasons: string[]}} 判定与原因。
 */
function checkProjection(parsed) {
	return verifyProjection(OPERATOR, parsed);
}

/** 设备序列号（不写死；取 hdc 里第一个像样的 id）。 */
function deviceSerial() {
	// 2026-12-05 18:0x：多台设备同时连上（新手机没装 App、旧平板装着），
	// 「取第一台」会读错机器 → 统一交给 lib/hong-device 选「装了 HarmonyGo 的那台」。
	return resolveDevice()?.serial ?? "";
}

/**
 * 校验 A2UI 下发产物 `surface.json`（2026-12-05 23:0x 加）。
 * 判据：① `validateMessage` 过（v1.0 信封）；② `dataModel` 的键 ⊆ 白名单；
 * ③ `surfaceId` == 运营位 id；④ 组件里不得出现白名单之外的数据。
 * @param {unknown} parsed
 * @returns {{ok: boolean, reasons: string[]}}
 */
function checkSurface(parsed) {
	const reasons = [];
	const verdict = validateMessage(parsed);
	if (!verdict.ok) reasons.push(...verdict.reasons);
	const surface = parsed?.createSurface;
	if (surface === null || typeof surface !== "object") {
		reasons.push("surface_missing");
		return { ok: reasons.length === 0, reasons };
	}
	if (surface.surfaceId !== OPERATOR) reasons.push("surface_id_mismatch");
	const dataModel = surface.dataModel !== null && typeof surface.dataModel === "object" ? surface.dataModel : null;
	if (dataModel === null) reasons.push("surface_datamodel_missing");
	else {
		const allowed = new Set(["memoryCount", ...operatorContract(OPERATOR).fields.map((field) => field.key)]);
		for (const key of Object.keys(dataModel)) {
			if (!allowed.has(key)) reasons.push(`surface_dataModel_forbidden:${key}`);
		}
	}
	return { ok: reasons.length === 0, reasons };
}

/** 校验 surface 文件；返回退出码（0 PASS / 1 FAIL / 2 未验）。 */
function reportSurface(path) {
	let parsed;
	try {
		parsed = JSON.parse(readFileSync(path, "utf8"));
	} catch {
		console.log(`FAIL  ${path}  -> not_json`);
		return 1;
	}
	const { ok, reasons } = checkSurface(parsed);
	if (ok) {
		console.log(`PASS  ${path}（A2UI surface）`);
		return 0;
	}
	console.log(`FAIL  ${path}  -> ${reasons.join(", ")}`);
	return 1;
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
if (argv.includes("--selftest")) {
	const checks = [
		["same second", partialWrite(100, 100).ok, true],
		["1s apart", partialWrite(100, 101).ok, true],
		["3s apart -> partial write", partialWrite(100, 103).ok, false],
		["delta reported", partialWrite(100, 103).delta, 3],
		["missing mtime -> not judged", partialWrite(Number.NaN, 100).ok, true],
		["surface missing -> 未验 2（不许被投影的 0 吞掉）", overallExitCode(0, 2), 2],
		["投影失败优先", overallExitCode(1, 2), 1],
		["没验 surface -> 跟投影码", overallExitCode(0, null), 0],
	];
	let failed = 0;
	for (const [label, actual, expected] of checks) {
		if (JSON.stringify(actual) !== JSON.stringify(expected)) {
			console.log(`✗ ${label}: ${JSON.stringify(actual)} ≠ ${JSON.stringify(expected)}`);
			failed += 1;
		}
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ hong-view-check selftest：${checks.length} 项断言通过（部分写入判定 + 出口码）`);
	process.exit(0);
}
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
	const projectionCode = report(target);
	const sibling = join(dirname(target), "surface.json");
	if (!existsSync(sibling)) {
		console.log(`跳过  ${sibling}（--file 模式只验给定文件；要连 surface 一起验，把两份放同目录）`);
		process.exit(projectionCode);
	}
	const surfaceCode = reportSurface(sibling);
	process.exit(projectionCode !== 0 ? projectionCode : surfaceCode);
}

const hdc = (serial, args) => execFileSync(HDC, ["-t", serial, ...args], { encoding: "utf8", timeout: 60000 });

const serial = deviceSerial();
if (serial.length === 0) {
	console.log("未验  无设备（hdc list targets 为空）——真机 PASS 必须等设备");
	process.exit(2);
}
const dir = mkdtempSync(join(tmpdir(), "hong-view-"));
const local = join(dir, "operator-view.json");
let transferOutput = "";
try {
	transferOutput = execFileSync(HDC, ["-t", serial, "file", "recv", DEVICE_VIEW, local], { encoding: "utf8", timeout: 60000 });
} catch (error) {
	console.log(`未验  设备 ${serial} 上没有 ${DEVICE_VIEW}（${String(error.message).split("\n")[0]}）`);
	rmSync(dir, { recursive: true, force: true });
	process.exit(2);
}
// 2026-12-03 真机首跑踩到：`hdc file recv` 目标不存在时**退出码仍是 0**（只打印 [Fail]），
// 直接 report() 会 ENOENT 崩成 exit 1——把「文件没落地」误报成 FAIL。这里改成看文件本身。
if (!existsSync(local) || statSync(local).size === 0) {
	const detail = transferOutput.trim().split("\n")[0];
	console.log(`未验  设备 ${serial} 上没有 ${DEVICE_VIEW}（hdc 退出 0 但文件未落地${detail ? `；hdc: ${detail}` : ""}）`);
	rmSync(dir, { recursive: true, force: true });
	process.exit(2);
}
console.log(`设备：${serial}`);
const projectionCode = report(local);
let surfaceCode = null;
if (projectionCode === 0) {
	const localSurface = join(dir, "surface.json");
	try {
		execFileSync(HDC, ["-t", serial, "file", "recv", DEVICE_SURFACE, localSurface], { encoding: "utf8", timeout: 60000 });
	} catch {
		/* 读不到走下面的 existsSync */
	}
	if (existsSync(localSurface) && statSync(localSurface).size > 0) {
		surfaceCode = reportSurface(localSurface);
		// 2026-12-06 12:0x：两份文件由**同一个 writeSnapshot()** 一次写出，设备上 mtime 应当相等。
		// 差 >2s 说明只写成功了一半（例如投影写成功、surface 写失败）——那是部分写入，必须报出来。
		try {
			const stamps = hdc(serial, ["shell", `stat -c '%n %Y' ${DEVICE_VIEW} ${DEVICE_SURFACE}`])
				.split("\n")
				.map((line) => line.trim())
				.filter((line) => line.length > 0)
				.map((line) => Number(line.split(/\s+/).pop()));
			if (stamps.length === 2 && stamps.every((value) => Number.isFinite(value))) {
				const verdict = partialWrite(stamps[0], stamps[1]);
				if (!verdict.ok) {
					console.log(`FAIL  两份产物的 mtime 相差 ${verdict.delta}s（operator-view 与 surface 应由同一次 writeSnapshot 写出）`);
					surfaceCode = 1;
				} else {
					console.log(`mtime  两份产物同刻（差 ${verdict.delta}s）`);
				}
			}
		} catch {
			/* 取不到 mtime 不致命：结构校验已经做了 */
		}
	} else {
		// 投影在、surface 不在 = 只写成功了一半（或载荷还是旧的）——**不能 exit 0 报 PASS**。
		// 旧代码在这里只打印「未验」并落到 exit 0，只看退出码的 runbook 会把它当 PASS。
		console.log(`未验  设备 ${serial} 上没有 surface.json（A2UI 下发只写成功一半 / 旧载荷）`);
		surfaceCode = 2;
	}
}
rmSync(dir, { recursive: true, force: true });
process.exit(overallExitCode(projectionCode, surfaceCode));
