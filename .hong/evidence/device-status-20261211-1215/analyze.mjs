#!/usr/bin/env node
/**
 * 2026-12-11 12:15 槽（schedule-d4bcbd4d「鸿 · 自我构建」）——「停摆复现监视」的离线复算（只读）。
 *
 * 输入：同目录 `scene-tail-80.jsonl` = `hdc shell tail -80 <dsh-home>/behavior/events.jsonl` 原样落盘
 *       （场景流，5 分钟一拍；不是观测流 `ontology/behavior/events.jsonl`——两者同名不同目录）。
 *
 * 判据（先写判据再看数，2026-12-11 12:16 定）：
 *   ① 窗口内 >320s 的拍间隔只允许 1 个 = 已知停摆 08:01:25.449→08:51:46.224（3020.775s）；
 *      出现第 2 个 = 新停摆，必须写进 next.md 并做最小还原（12-08 配方 `aa start`，不 force-stop）。
 *   ② 08:50 基准（00:56:46.133Z）之后行数 = floor(span/300) 正常拍 + 1 背景行（逐行闭合，不丢不重）。
 *   ③ 背景行（app.foreground=false）间隔应 ≈130min；其后的「复原拍」跨拍 ≈300s（背景行不打断节拍）。
 *
 * 退出码：0 = 三条全过；1 = 有判据不成立（打印哪条）。
 */
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const BASELINE = "2026-12-11T00:56:46.133Z"; // 08:50 槽终版（本地 08:56:46.133）
const KNOWN_STALL = 3020.775; // 08:01:25.449 → 08:51:46.224
const KNOWN_STALL_FROM = "2026-12-11T00:01:25.449Z";

const rows = readFileSync(join(HERE, "scene-tail-80.jsonl"), "utf8")
	.split("\n")
	.map((l) => l.trim())
	.filter(Boolean)
	.map((l) => JSON.parse(l));

const t = (ts) => Date.parse(ts);
const sec = (a, b) => (t(b) - t(a)) / 1000;
const fmt = (x) => (Math.round(x * 1000) / 1000).toFixed(3);

const problems = [];
console.log(`窗口：${rows.length} 行 · ${rows[0].ts} → ${rows[rows.length - 1].ts}`);

// ① 拍间隔
const deltas = [];
for (let i = 1; i < rows.length; i++) deltas.push({ i, from: rows[i - 1].ts, to: rows[i].ts, d: sec(rows[i - 1].ts, rows[i].ts) });
const big = deltas.filter((x) => x.d > 320);
console.log(`拍间隔：n=${deltas.length} max=${fmt(Math.max(...deltas.map((x) => x.d)))}s min=${fmt(Math.min(...deltas.map((x) => x.d)))}s`);
for (const b of big) console.log(`  >320s：${b.from} → ${b.to} = ${fmt(b.d)}s`);
const newStalls = big.filter((b) => Math.abs(b.d - KNOWN_STALL) > 0.01 || b.from !== KNOWN_STALL_FROM);
if (newStalls.length) problems.push(`① 出现 ${newStalls.length} 个新停摆间隔`);
else console.log(`① PASS：>320s 间隔只有 1 个，且 = 已知停摆 ${fmt(KNOWN_STALL)}s（${KNOWN_STALL_FROM}）`);

// ② 行数对账（从 08:50 基准起）
const after = rows.filter((r) => t(r.ts) > t(BASELINE));
const spanMin = (t(after[after.length - 1].ts) - t(BASELINE)) / 60000;
const normal = Math.floor(spanMin * 60 / 300);
const bg = after.filter((r) => r.app.foreground === false).length;
console.log(`基准后：${after.length} 行 · 跨度 ${fmt(spanMin)}min · 正常拍 ${normal} + 背景行 ${bg} = ${normal + bg}`);
if (after.length !== normal + bg) problems.push(`② 行数不闭合：${after.length} ≠ ${normal}+${bg}`);
else console.log("② PASS：行数逐行闭合（不丢不重）");

// ③ 背景行间隔 + 复原拍
const bgRows = rows.filter((r) => r.app.foreground === false);
const bgIdx = bgRows.map((r) => rows.indexOf(r));
for (let k = 1; k < bgRows.length; k++) {
	const gap = sec(bgRows[k - 1].ts, bgRows[k].ts);
	console.log(`③ 背景行 ${k}：${bgRows[k - 1].ts} → ${bgRows[k].ts} = ${fmt(gap)}s（≈130min=${fmt(7800)}s，偏差 ${fmt(gap - 7800)}s）`);
	if (Math.abs(gap - 7800) > 5) problems.push(`③ 背景行间隔 ${fmt(gap)}s 偏离 130min > 5s`);
}
for (const i of bgIdx) {
	if (i + 1 >= rows.length || i - 1 < 0) continue;
	console.log(`   复原拍：${rows[i + 1].ts}（+${fmt(sec(rows[i].ts, rows[i + 1].ts))}s）· 跨拍 ${fmt(sec(rows[i - 1].ts, rows[i + 1].ts))}s`);
	if (Math.abs(sec(rows[i - 1].ts, rows[i + 1].ts) - 300) > 2) problems.push("③ 背景行打断了 300s 节拍");
}
if (!problems.some((p) => p.startsWith("③"))) console.log("③ PASS：背景行 130min 节拍 + 跨拍 ≈300s 未被打破");

console.log(problems.length ? `\nFAIL：\n- ${problems.join("\n- ")}` : "\nPASS：三条判据全过（无新停摆）");
process.exit(problems.length ? 1 : 0);
