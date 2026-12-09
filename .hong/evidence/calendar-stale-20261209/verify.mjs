#!/usr/bin/env node
/**
 * calendar-stale-20261209 / verify.mjs
 *
 * 用设备上真实的 DEVICE-STATE.md（启动快照「时间：2026-12-08 00:00」）对比：
 *   修复前（HEAD 版 lib/observe.js）→ 把 12-08 启动快照记成 12-09 当天的 0
 *   修复后（工作区版）            → stale_source，不写观测
 * 同时统计已落盘观测流里有多少行是「12-09 当天却用 12-08 快照」的可证伪样本。
 *
 * 复跑：node .hong/evidence/calendar-stale-20261209/verify.mjs
 */
import { readFileSync, writeFileSync } from "node:fs";
import { execFileSync } from "node:child_process";

const ROOT = "/Users/apple/dshharmony";
const HERE = `${ROOT}/.hong/evidence/calendar-stale-20261209`;
const PLUGIN = `${ROOT}/host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology`;

// 旧版（HEAD）拷到 /tmp 再 import，避免与工作区同名模块缓存冲突
const oldSrc = execFileSync("git", ["show", `HEAD:host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/observe.js`], { cwd: ROOT, encoding: "utf8" });
writeFileSync("/tmp/old-observe-calendar-stale.mjs", oldSrc);
const { parseDeviceStateCalendar: parseOld } = await import("/tmp/old-observe-calendar-stale.mjs");
const { parseDeviceStateCalendar: parseNew } = await import(`${PLUGIN}/lib/observe.js`);

const deviceText = readFileSync(`${HERE}/DEVICE-STATE.md`, "utf8");
const stampLine = deviceText.split("\n").find((l) => l.startsWith("- 时间："));
console.log("设备快照自身声明：", stampLine ?? "(无)");

// 采样时刻：设备当前本地时间（CST），取观测流里 12-09 那几行的真实时刻
const at = new Date("2026-12-09T04:52:00+08:00").getTime();
console.log("采样时刻（本地）：", new Date(at).toString());

const before = parseOld(deviceText, at);
const after = parseNew(deviceText, at);
console.log("修复前 →", JSON.stringify(before));
console.log("修复后 →", JSON.stringify(after));

// 已落盘观测流：12-09 当天（ref=calendar:2026-12-09）的行 = 可证伪样本
const rows = readFileSync(`${HERE}/obs-before-deploy.jsonl`, "utf8").trim().split("\n").map((l) => JSON.parse(l));
const cal = rows.filter((r) => r.kind === "calendar_day_count");
const stale = cal.filter((r) => r.ref === "calendar:2026-12-09");
console.log(`观测流总行 ${rows.length} · calendar ${cal.length} 行 · 12-09 当天 ${stale.length} 行（全部基于 12-08 启动快照 = 可证伪）`);
const ok = before.observation !== undefined && before.observation.value === 0 && after.reason === "stale_source";
console.log(ok ? "✓ PASS：旧版写假 0，新版 fail-closed" : "✗ FAIL");
process.exit(ok ? 0 : 1);
