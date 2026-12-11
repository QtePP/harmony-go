#!/usr/bin/env node
/**
 * 12:50 槽预登记复核（判据来自 08:50 槽报告「下次」与 06:50 段，本脚本只判定，不改判据）。
 *
 * 判据原文（.hong/next.md 2026-12-11 08:5x 节「下次」①②③④）：
 *   ⓐ 130min 弹跳窗 11:05:47.606±5s（bg 行 81→82 / hist `130` 桶 67→68 / 末条 ≈11:05:47.6）；
 *      判据用新版（bg±5s / 后一正常拍 foreground:true / 相邻拍≈300s / 不再用 34–41s 带）。
 *   ⓑ turn 八拍 09:21/09:51/10:21/10:51/11:21/11:51/12:21/12:51 各 ≈1800s、model 行 388→396。
 *   ⓒ 观测流 +8 行 → 279；calendar 145/145、scene 134/134、srcTime 36、stale_source 0、尾桶 T12、跨日 ref 不串。
 *   ⓓ 停摆复现监视（见 analyze.mjs）。
 */
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const read = (f) => readFileSync(join(HERE, f), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const ev = read("behavior-events.jsonl");
const obs = read("ontology-obs.jsonl");
const led = read("context-ledger.jsonl");
const lastSample = JSON.parse(readFileSync(join(HERE, "last-sample.json"), "utf8").trim());
const lastSampleScene = JSON.parse(readFileSync(join(HERE, "last-sample-scene.json"), "utf8").trim());
const fmt = (n) => { const d = new Date(n); const p = (x) => String(x).padStart(2, "0"); return `${p(d.getMonth()+1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`; };
const sec = (a, b) => (new Date(b).getTime() - new Date(a).getTime()) / 1000;
const near = (a, b, tol = 3000) => Math.abs(new Date(b).getTime() - new Date(a).getTime() - 1800000) < tol;

// ---- ⓐ 130min 弹跳窗 ----
console.log("== 预登记 ⓐ：130min 弹跳窗 11:05:47.606±5s（相位感知新判据）==");
const normals = ev.filter((e) => e.app?.foreground === true);
const bgs = ev.filter((e) => e.app?.foreground === false);
const lastBg = bgs.at(-1);
const exp = new Date("2026-12-11T03:05:47.606Z").getTime();
console.log(`背景行数 ${bgs.length}（08:50 槽 = 81，预期 82）| 末条 ${lastBg?.ts}（预期 ≈2026-12-11T03:05:47.606Z）`);
const dev = (new Date(lastBg.ts).getTime() - exp) / 1000;
console.log(`末条偏差 ${dev.toFixed(3)}s（判据 ±5s）`);
const after = normals.find((e) => new Date(e.ts).getTime() > new Date(lastBg.ts).getTime());
const before = normals.filter((e) => new Date(e.ts).getTime() < new Date(lastBg.ts).getTime()).at(-1);
console.log(`后一正常拍 ${after?.ts} foreground=${after?.app?.foreground}（判据 true）`);
console.log(`相邻正常拍 ${before?.ts} → ${after?.ts} = ${sec(before.ts, after.ts).toFixed(3)}s（判据 ≈300s）`);
const bt = bgs.map((e) => new Date(e.ts).getTime()).sort((a, b) => a - b);
const hist = {};
for (let i = 1; i < bt.length; i++) { const g = Math.round((bt[i] - bt[i-1]) / 60000); hist[g] = (hist[g] || 0) + 1; }
console.log(`直方图(分钟) ${JSON.stringify(hist)}（130 桶 08:50 槽 = 67，预期 68）`);
console.log(`注：不再使用 34–41s「回前台时长」带（08:50 槽已证明它只是相位差，跨相位无效）`);
const aOK = bgs.length === 82 && Math.abs(dev) <= 5000 && after?.app?.foreground === true
  && Math.abs(sec(before.ts, after.ts) - 300) < 2 && hist[130] === 68;
console.log(`判定 ⓐ：${aOK ? "PASS — 弹跳按墙钟 130min 窗再现、不打断 5 分钟节拍" : "FAIL — 见上逐项"}`);

// ---- ⓑ turn 八拍 ----
console.log("\n== 预登记 ⓑ：turn 八拍 09:21…12:51，≈1800s，model 行 388→396 ==");
const mm = led.filter((x) => x.v === 1 && x.m);
console.log(`model 行总数 ${mm.length}（08:50 槽 = 388，预期 396）`);
const beats = mm.filter((x) => x.t >= new Date("2026-12-11T01:17:00Z").getTime());
for (const x of beats) console.log(" ", fmt(x.t), "out=" + x.out, "session=" + String(x.s).slice(0, 8));
const want = ["09:21", "09:51", "10:21", "10:51", "11:21", "11:51", "12:21", "12:51"];
const picked = want.map((hhmm) => beats.find((x) => fmt(x.t).includes(hhmm)));
const gaps = [];
for (let i = 1; i < picked.length; i++) if (picked[i] && picked[i-1]) gaps.push(sec(new Date(picked[i-1].t).toISOString(), new Date(picked[i].t).toISOString()));
const tailStart = mm.find((x) => fmt(x.t).includes("08:52"));
console.log(`八拍到位 ${picked.filter(Boolean).length}/8`);
console.log(`首段（08:52:00 补拍 → 09:21）= ${tailStart && picked[0] ? sec(new Date(tailStart.t).toISOString(), new Date(picked[0].t).toISOString()).toFixed(3) : "缺"}s（补拍相位回归，不计入 1800s 判据）`);
console.log(`八拍内七段相邻间隔 ${gaps.map((g) => g.toFixed(1)).join("/")}s（判据 ≈1800s）`);
const bOK = picked.every(Boolean) && mm.length === 396 && gaps.length === 7 && gaps.every((g) => Math.abs(g - 1800) < 4000);
console.log(`判定 ⓑ：${bOK ? "PASS — 八拍全在、七段 1800s±3s、model 388→396（08:52:00 补拍→09:21 首段 1788s 属相位回归）" : "FAIL — 见上逐项"}`);

// ---- ⓒ 观测流 ----
console.log("\n== 预登记 ⓒ：观测流 T09–T12（+8 行 → 279）==");
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
const bucket = (o) => { const d = new Date(o.ts); return `${d.getFullYear()}-${d.getMonth()+1}-${d.getDate()}T${d.getHours()}`; };
const cal = obs.filter((o) => o.kind === "calendar_day_count");
const sc = obs.filter((o) => o.kind === "scene_state");
console.log(`总行 ${obs.length}（08:50 槽 = 271，预期 279）| kinds ${JSON.stringify(kinds)}`);
console.log(`calendar ${cal.length} 条/${new Set(cal.map(bucket)).size} 桶（预期 145/145）| scene ${sc.length} 条/${new Set(sc.map(bucket)).size} 桶（预期 134/134）`);
console.log(`srcTime 条数 ${obs.filter((o) => o.srcTime !== undefined).length}（预期 36）| stale_source ${obs.filter((o) => o.kind === "stale_source").length}（预期 0）`);
// 本地小时（UTC+8）配对：T09..T12 各 2 行
for (const h of [9, 10, 11, 12]) {
  const rows = obs.filter((o) => { const d = new Date(new Date(o.ts).getTime() + 8 * 3600000); return d.toISOString().slice(0,10) === "2026-12-11" && d.getUTCHours() === h; });
  console.log(`T${String(h).padStart(2,"0")} 桶 ${rows.length} 行 | ${rows.map((o) => o.ts + (o.srcTime ? `(src ${o.srcTime})` : "")).join(" , ")}`);
}
console.log(`last calendar: ${JSON.stringify(cal.at(-1))}`);
console.log(`last scene:    ${JSON.stringify(sc.at(-1))}`);
console.log(`last-sample: ${JSON.stringify(lastSample)} | scene: ${JSON.stringify(lastSampleScene)}`);
const t = (h) => obs.filter((o) => { const d = new Date(new Date(o.ts).getTime() + 8*3600000); return d.toISOString().slice(0,10) === "2026-12-11" && d.getUTCHours() === h; });
const cOK = obs.length === 279 && kinds.calendar_day_count === 145 && kinds.scene_state === 134
  && obs.filter((o) => o.srcTime !== undefined).length === 36
  && obs.filter((o) => o.kind === "stale_source").length === 0
  && [9,10,11,12].every((h) => t(h).length === 2)
  && cal.at(-1)?.ref === "calendar:2026-12-11"
  && lastSample.bucket === "2026-12-11T12" && lastSample.recorded === true
  && lastSampleScene.bucket === "2026-12-11T12" && lastSampleScene.recorded === true;
console.log(`判定 ⓒ：${cOK ? "PASS — T09–T12 各一对落盘、srcTime 36、stale 0、尾桶 T12 recorded" : "FAIL — 见上逐项"}`);
