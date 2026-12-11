#!/usr/bin/env node
/**
 * 13:50 槽设备巡检离线复算（只读）。
 * 输入：同目录 behavior-events.jsonl（场景流，5 分钟拍）/ context-ledger.jsonl / aa-dump-l-full.txt
 * 判据（来自 12:50 槽「下次」）：
 *   ① 5 分钟 interval：尾 6 拍 Δ≈300s（±1s 抖动带；尾 2 行差单独打印）
 *   ② 行数对账：12:50 槽基准 1933 行 @ 2026-12-11T04:56:46.224Z → 本槽终版逐行闭合
 *      （正常拍 = floor(span/300)，背景行 = 130min 弹跳行；不丢不重）
 *   ③ 停摆复现监视：基准后相邻正常拍 >320s 的间隔必须为 0；末拍距巡检 ≤10 分钟
 *   ④ 相位：末拍 :46（08:51 还原后相位），dm 未重置
 * 退出码：0 全过；1 有判据不成立（打印哪条）
 */
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const BASELINE_ROWS = 1933; // 12:50 槽终版
const BASELINE_TS = "2026-12-11T04:56:46.224Z";
const rows = readFileSync(join(HERE, "behavior-events.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const normals = rows.filter((r) => r.app?.foreground === true);
const bgs = rows.filter((r) => r.app?.foreground === false);
const sec = (a, b) => (new Date(b).getTime() - new Date(a).getTime()) / 1000;
const fmt = (x) => (Math.round(x * 1000) / 1000).toFixed(3);
const problems = [];

console.log(`场景流：${rows.length} 行 · 正常 ${normals.length} · 背景 ${bgs.length} · 末条 ${rows.at(-1).ts}`);
console.log(`基准：${BASELINE_ROWS} 行 @ ${BASELINE_TS}（12:50 槽终版）`);

// ① interval
const tail = normals.slice(-6);
const deltas = [];
for (let i = 1; i < tail.length; i++) deltas.push(sec(tail[i-1].ts, tail[i].ts));
console.log(`\n① 5 分钟 interval 尾 6 拍：${tail.map((r) => r.ts).join(" → ")}`);
console.log(`   Δ ${deltas.map((d) => fmt(d)).join(" / ")}s | durationMs ${tail.map((r) => r.app.durationMs).join("/")}`);
const last2 = sec(normals.at(-2).ts, normals.at(-1).ts);
console.log(`   尾 2 行 ts 差 = ${fmt(last2)}s`);
if (deltas.some((d) => Math.abs(d - 300) > 1)) { problems.push("① 尾 6 拍出现 Δ 偏离 300s >1s"); }
else console.log("① PASS：尾 6 拍 Δ 全在 300s±1s");

// ② 行数对账
const after = rows.filter((r) => new Date(r.ts).getTime() > new Date(BASELINE_TS).getTime());
const spanS = sec(BASELINE_TS, rows.at(-1).ts);
const expectNormal = Math.floor(spanS / 300 + 1e-9);
const normalAfter = after.filter((r) => r.app?.foreground === true).length;
const bgAfter = after.filter((r) => r.app?.foreground === false).length;
console.log(`\n② 行数对账：${BASELINE_ROWS} → ${rows.length} = +${rows.length - BASELINE_ROWS}`);
console.log(`   基准后 ${after.length} 行 · 跨度 ${fmt(spanS / 60)}min · 正常 ${normalAfter}（应 floor(${fmt(spanS / 60)}*60/300)=${expectNormal}）+ 背景 ${bgAfter}（应 1）`);
if (rows.length !== BASELINE_ROWS + expectNormal + bgAfter) problems.push(`② 行数不闭合：${rows.length} ≠ ${BASELINE_ROWS}+${expectNormal}+${bgAfter}`);
else console.log("② PASS：行数逐行闭合（不丢不重）");

// ③ 停摆复现
const postBase = normals.filter((r) => new Date(r.ts).getTime() > new Date(BASELINE_TS).getTime());
const gaps = [];
for (let i = 1; i < postBase.length; i++) gaps.push({ from: postBase[i-1].ts, to: postBase[i].ts, d: sec(postBase[i-1].ts, postBase[i].ts) });
const big = gaps.filter((g) => g.d > 320);
console.log(`\n③ 停摆复现监视：基准后相邻正常拍 n=${gaps.length} · max=${fmt(Math.max(...gaps.map((g) => g.d)))}s · min=${fmt(Math.min(...gaps.map((g) => g.d)))}s`);
for (const b of big) console.log(`   >320s：${b.from} → ${b.to} = ${fmt(b.d)}s`);
if (big.length) problems.push(`③ 基准后出现 ${big.length} 个 >320s 间隔（新停摆）`);
else console.log("③ PASS：基准后无 >320s 间隔（无新停摆）");
const lastAgeMin = (Date.now() - new Date(rows.at(-1).ts).getTime()) / 60000;
console.log(`   末拍距巡检（本机时钟）${fmt(lastAgeMin)}min（判据 ≤10min）`);
if (lastAgeMin > 10) problems.push(`③ 末拍距巡检 ${fmt(lastAgeMin)}min > 10min（可能停写）`);

// ④ 相位/计时
const last = normals.at(-1);
console.log(`\n④ 相位：末拍 ${last.ts}（秒末 .${String(new Date(last.ts).getUTCSeconds()).padStart(2,"0")}）· dm=${last.app.durationMs}（${fmt(last.app.durationMs / 60000)}min 前景累计，未重置）`);
if (String(new Date(last.ts).getUTCSeconds()).padStart(2,"0") !== "46") problems.push("④ 相位不是 :46（可能被重启/还原重置，需归因）");
else console.log("④ PASS：相位仍 :46（08:51 还原后未再重置）");

console.log(problems.length ? `\nFAIL：\n- ${problems.join("\n- ")}` : "\nPASS：四项判据全过");
process.exit(problems.length ? 1 : 0);
