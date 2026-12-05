/**
 * 选设备：多台设备同时连上时，**选装了 HarmonyGo 的那台**，不是「第一台」。
 *
 * 为什么有它（2026-12-05 18:00 现场）：`hdc list targets` 同时列出
 *   - `6HT0125B29000226`（HOP-AL10，新手机，**没装** HarmonyGo）
 *   - `6MFGK26527000022`（旧平板，装着 HarmonyGo、有 dsh-home 数据）
 * 而各脚本原来都取「第一台」→ `hong-device-status` 报「无 forms.json / 观测流 0 行 / App 未在跑」，
 * 看上去像「底座数据全丢了」，其实是看错了机器（v14：错的是读数的那台设备）。
 *
 * 约定：`HONG_DEVICE`（或 `HONG_SERIAL`）显式指定序列号时优先；否则取「装了 HarmonyGo」的第一台；
 * 都不满足才退回第一台并标 `hasApp:false`——让调用方自己决定要不要当「未验」。
 *
 * 只读：只跑 `hdc list targets` 与 `hdc shell bm dump -a`，不装机、不改设备。
 */

import { execFileSync } from "node:child_process";

export const HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc";
export const APP_BUNDLE = "com.qtepp.harmonygo";

/** 跑一条 hdc 命令（带超时；失败抛错，由调用方决定怎么处理）。 */
export function hdc(serial, args, timeout = 60000) {
	return execFileSync(HDC, ["-t", serial, ...args], { encoding: "utf8", timeout });
}

/** `hdc list targets` → 序列号数组（按 hdc 输出顺序）。 */
export function listTargets() {
	try {
		const out = execFileSync(HDC, ["list", "targets"], { encoding: "utf8", timeout: 15000 });
		const serials = [];
		for (const line of out.split("\n")) {
			const trimmed = line.trim();
			if (/^[A-Za-z0-9]{8,}$/.test(trimmed)) serials.push(trimmed);
		}
		return serials;
	} catch {
		return [];
	}
}

/** 该设备上是否装了 HarmonyGo（`bm dump -a` 里有没有这个 bundle）。 */
export function hasApp(serial, bundle = APP_BUNDLE) {
	try {
		const out = hdc(serial, ["shell", `bm dump -a 2>/dev/null`], 20000);
		return out.includes(bundle);
	} catch {
		return false;
	}
}

/**
 * 纯函数：在候选序列号里挑一台。
 * @param {string[]} targets - `hdc list targets` 的结果。
 * @param {(serial: string) => boolean} installed - 判断某台是否装了 App。
 * @param {string} [explicit] - 显式指定的序列号（优先，且必须在 targets 里）。
 * @returns {{serial: string, hasApp: boolean} | null} 没有设备时返回 null。
 */
export function chooseDevice(targets, installed, explicit) {
	if (targets.length === 0) return null;
	if (typeof explicit === "string" && explicit.length > 0 && targets.includes(explicit)) {
		return { serial: explicit, hasApp: installed(explicit) };
	}
	for (const serial of targets) {
		if (installed(serial)) return { serial, hasApp: true };
	}
	return { serial: targets[0], hasApp: false };
}

/**
 * 解析出本轮该用哪台设备。
 * @returns {{serial: string, hasApp: boolean, targets: string[]} | null}
 */
export function resolveDevice() {
	const targets = listTargets();
	const explicit = process.env.HONG_DEVICE ?? process.env.HONG_SERIAL ?? "";
	const choice = chooseDevice(targets, hasApp, explicit);
	return choice === null ? null : { ...choice, targets };
}

if (import.meta.url === `file://${process.argv[1]}` && process.argv.includes("--selftest")) {
	const checks = [
		["prefer installed", chooseDevice(["p", "t"], (serial) => serial === "t").serial, "t"],
		["explicit wins", chooseDevice(["p", "t"], () => true, "t").serial, "t"],
		["fallback first", chooseDevice(["p", "t"], () => false).serial, "p"],
		["empty", chooseDevice([], () => false), null],
	];
	let failed = 0;
	for (const [label, actual, expected] of checks) {
		if (JSON.stringify(actual) !== JSON.stringify(expected)) {
			console.log(`✗ ${label}: ${JSON.stringify(actual)} ≠ ${JSON.stringify(expected)}`);
			failed += 1;
		}
	}
	if (failed > 0) process.exit(1);
	console.log(`✓ hong-device selftest：${checks.length} 项断言通过`);
}
