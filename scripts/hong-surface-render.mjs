#!/usr/bin/env node
/**
 * hong-surface-render — 「可渲染性」验证：把下发产物 `surface.json` 按 A2UI `@path` 绑定解出来。
 *
 * 为什么有它：`surface.json` 存在只证明「我们写出了 JSON」，不证明「渲染器能渲染它」。
 * A2UI 的核心约定是组件属性里的 `{"@path": "/x"}` 从 `dataModel` 取值——**所有绑定都能解析**，
 * 才是「可直接渲染的结构化响应」。这个脚本就是一个**参考渲染器**：不画界面，只把树走一遍、
 * 解析每条绑定、打印渲染结果；有解析不了的绑定 → FAIL（exit 1）。
 *
 * 它不是 ArkTS 渲染器，也不是卡片（卡片仍走 ArkTS 读 operator-view.json）。
 * 作用只有一个：给「A2UI 下发产物」一个**可验收的判据**，而不是「文件在就算通了」。
 *
 * 用法：
 *   node scripts/hong-surface-render.mjs                 # 从设备拉 surface.json 渲染
 *   node scripts/hong-surface-render.mjs --file <path>   # 本地文件
 *   node scripts/hong-surface-render.mjs --selftest      # 离线断言（进 hong-base-check 基线）
 *
 * 退出码：0 = 全部绑定解析成功；1 = 有绑定解析不了/消息非法；2 = 未验（无设备/无文件）
 */

import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { listTargets, resolveDevice } from "./lib/hong-device.mjs";
import { validateMessage } from "../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/a2ui.js";

const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
const DEVICE_SURFACE = "/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/ontology/surface.json";

/**
 * 解析一条 `@path`（只支持 `/a/b` 这种对象路径；A2UI v1.0 的绑定是简单 JSON Pointer 子集）。
 * @returns {{found: boolean, value?: unknown}}
 */
export function resolvePath(dataModel, path) {
	if (typeof path !== "string" || !path.startsWith("/")) return { found: false };
	let current = dataModel;
	for (const raw of path.slice(1).split("/")) {
		const key = raw.replace(/~1/g, "/").replace(/~0/g, "~");
		if (current === null || typeof current !== "object" || !(key in current)) return { found: false };
		current = current[key];
	}
	return { found: true, value: current };
}

/**
 * 走一遍组件树，把每个绑定解出来。
 * @returns {{ok: boolean, lines: string[], unresolved: string[]}}
 */
export function renderSurface(message) {
	const surface = message?.createSurface;
	if (surface === null || typeof surface !== "object") return { ok: false, lines: [], unresolved: ["no_createSurface"] };
	const components = Array.isArray(surface.components) ? surface.components : [];
	const dataModel = surface.dataModel ?? {};
	const lines = [];
	const unresolved = [];
	for (const component of components) {
		const attrs = [];
		for (const [key, value] of Object.entries(component)) {
			if (key === "id" || key === "component" || key === "children") continue;
			if (value !== null && typeof value === "object" && typeof value["@path"] === "string") {
				const resolved = resolvePath(dataModel, value["@path"]);
				if (resolved.found) attrs.push(`${key}=${JSON.stringify(resolved.value)}`);
				else {
					unresolved.push(`${component.id}.${key} -> ${value["@path"]}`);
					attrs.push(`${key}=<unresolved ${value["@path"]}>`);
				}
			}
		}
		lines.push(`${component.component ?? "?"}#${component.id ?? "?"}${attrs.length > 0 ? ` { ${attrs.join(", ")} }` : ""}`);
	}
	const roots = components.filter((component) => component.id === "root");
	if (roots.length !== 1) unresolved.push("root_missing_or_duplicated");
	for (const child of roots[0]?.children ?? []) {
		if (!components.some((component) => component.id === child)) unresolved.push(`child_not_found:${child}`);
	}
	return { ok: unresolved.length === 0, lines, unresolved };
}

function selftest() {
	const good = {
		version: "1.0",
		createSurface: {
			surfaceId: "formkit.card",
			dataModel: { memoryCount: 2, name: "陈景翀" },
			components: [
				{ id: "root", component: "Column", children: ["memoryCount", "name"] },
				{ id: "memoryCount", component: "Text", text: { "@path": "/memoryCount" } },
				{ id: "name", component: "Text", text: { "@path": "/name" } },
			],
		},
	};
	const goodResult = renderSurface(good);
	const missing = JSON.parse(JSON.stringify(good));
	missing.createSurface.components[1].text = { "@path": "/nope" };
	const missingResult = renderSurface(missing);
	const dangling = JSON.parse(JSON.stringify(good));
	dangling.createSurface.components[0].children = ["ghost"];
	const danglingResult = renderSurface(dangling);
	const checks = [
		["valid renders", goodResult.ok, true],
		["two bindings resolved", goodResult.lines.filter((line) => line.includes("=")).length, 2],
		["value from dataModel", goodResult.lines.some((line) => line.includes('text=2')), true],
		["missing path -> unresolved", missingResult.ok, false],
		["missing path reported", missingResult.unresolved[0], "memoryCount.text -> /nope"],
		["dangling child -> unresolved", danglingResult.ok, false],
		["resolvePath nested", resolvePath({ a: { b: 7 } }, "/a/b").value, 7],
		["resolvePath missing", resolvePath({ a: 1 }, "/b").found, false],
	];
	let failed = 0;
	for (const [label, actual, expected] of checks) {
		if (JSON.stringify(actual) !== JSON.stringify(expected)) {
			console.log(`✗ ${label}: ${JSON.stringify(actual)} ≠ ${JSON.stringify(expected)}`);
			failed += 1;
		}
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ hong-surface-render selftest：${checks.length} 项断言通过`);
}

function report(raw, where) {
	let message;
	try {
		message = JSON.parse(raw);
	} catch {
		console.log(`FAIL  ${where}  -> not_json`);
		return 1;
	}
	const verdict = validateMessage(message);
	if (!verdict.ok) {
		console.log(`FAIL  ${where}  -> ${verdict.reasons.join(", ")}`);
		return 1;
	}
	const { ok, lines, unresolved } = renderSurface(message);
	console.log(`surface：${where}`);
	for (const line of lines) console.log(`  ${line}`);
	if (ok) {
		console.log(`PASS  ${where}（所有 @path 绑定都能从 dataModel 解析）`);
		return 0;
	}
	console.log(`FAIL  ${where}  -> ${unresolved.join(", ")}`);
	return 1;
}

function main(argv) {
	if (argv.includes("--selftest")) {
		selftest();
		return 0;
	}
	const fileIndex = argv.indexOf("--file");
	if (fileIndex >= 0) {
		const path = argv[fileIndex + 1];
		if (!path || !existsSync(path)) {
			console.log(`未验  读不到 --file：${path}`);
			return 2;
		}
		return report(readFileSync(path, "utf8"), path);
	}
	const resolved = resolveDevice();
	if (resolved === null) {
		console.log(`未验  无设备（hdc list targets = ${JSON.stringify(listTargets())}）`);
		return 2;
	}
	const dir = mkdtempSync(join(tmpdir(), "hong-surface-"));
	const local = join(dir, "surface.json");
	try {
		execFileSync(HDC, ["-t", resolved.serial, "file", "recv", DEVICE_SURFACE, local], { encoding: "utf8", timeout: 60000 });
	} catch {
		/* 看落地文件 */
	}
	if (!existsSync(local)) {
		console.log(`未验  设备 ${resolved.serial} 上没有 surface.json（A2UI 下发未写入）`);
		rmSync(dir, { recursive: true, force: true });
		return 2;
	}
	const raw = readFileSync(local, "utf8");
	rmSync(dir, { recursive: true, force: true });
	console.log(`设备：${resolved.serial}`);
	return report(raw, "设备 surface.json");
}

if (import.meta.url === `file://${process.argv[1]}`) {
	process.exit(main(process.argv.slice(2)));
}
