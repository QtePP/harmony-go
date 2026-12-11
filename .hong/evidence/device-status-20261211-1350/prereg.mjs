#!/usr/bin/env node
/**
 * 13:50 槽预登记复核（判据来自 12:50 槽报告「下次」，本脚本只判定，不改判据）。
 *
 * 判据原文（.hong/next.md 2026-12-11 12:5x 节「下次」①）：
 *   ⓐ 130min 弹跳窗 ≈ 2026-12-11T05:15:47.700Z（本地 13:15:47.700）±5s
 *      （bg 行 82→83 / hist `130` 桶 68→69 / 末条落窗 / 后一正常拍 foreground:true / 相邻正常拍≈300s）
 *   ⓑ turn 拍 13:21 / 13:51 各 ≈1800s、model 行 396→398
 *   ⓒ 观测流 T13 +2 行 → 281（calendar 146/146、scene 135/135、srcTime 37、stale_source 0、尾桶 T13 recorded:true）
 *   ⓓ 停摆复现监视（见 analyze.mjs）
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

// ---- ⓐ 130min 弹跳窗 ----
console.log("== 预登记 ⓐ：130min 弹跳窗 13:15:47.700±5s（相位感知新判据）==");
const normals = ev.filter((e) => e.app?.foreground === true);
const bgs = ev.filter((e) => e.app?.foreground === false);
const lastBg = bgs.at(-1);
const exp = new Date("2026-12-11T05:15:47.700Z").getTime();
console.log(`背景行数 ${bgs.length}（12:50 槽 = 82，预期 83）| 末条 ${lastBg?.ts}（预期 ≈2026-12-11T05:15:47.700Z）`);
const dev = (new Date(lastBg.ts).getTime() - exp) / 1000;
console.log(`末条偏差 ${dev.toFixed(3)}s（判据 ±5s）`);
const after = normals.find((e) => new Date(e.ts).getTime() > new Date(lastBg.ts).getTime());
const before = normals.filter((e) => new Date(e.ts).getTime() < new Date(lastBg.ts).getTime()).at(-1);
console.log(`后一正常拍 ${after?.ts} foreground=${after?.app?.foreground}（判据 true）`);
console.log(`相邻正常拍 ${before?.ts} → ${after?.ts} = ${sec(before.ts, after.ts).toFixed(3)}s（判据 ≈300s）`);
const bt = bgs.map((e) => new Date(e.ts).getTime()).sort((a, b) => a - b);
const hist = {};
for (let i = 1; i < bt.length; i++) { const g = Math.round((bt[i] - bt[i-1]) / 60000); hist[g] = (hist[g] || 0) + 1; }
console.log(`直方图(分钟) ${JSON.stringify(hist)}（130 桶 12:50 槽 = 68，预期 69）`);
console.log(`注：不用 34–41s「回前台时长」带（08:50 槽已证明它只是相位差，跨相位无效）`);
const aOK = bgs.length === 83 && Math.abs(dev) <= 5000 && after?.app?.foreground === true
  && Math.abs(sec(before.ts, after.ts) - 300) < 2 && hist[130] === 69;
console.log(`判定 ⓐ：${aOK ? "PASS — 弹跳按墙钟 130min 窗再现、不打断 5 分钟节拍" : "FAIL — 见上逐项"}`);

// ---- ⓑ turn 拍 ----
console.log("\n== 预登记 ⓑ：turn 拍 13:21 / 13:51，≈1800s，model 行 396→398 ==");
const mm = led.filter((x) => x.v === 1 && x.m);
console.log(`model 行总数 ${mm.length}（12:50 槽 = 396，预期 398）`);
const beats = mm.filter((x) => x.t >= new Date("2026-12-11T05:17:00Z").getTime());
for (const x of beats) console.log(" ", fmt(x.t), "out=" + x.out, "session=" + String(x.s).slice(0, 8));
const want = ["13:21", "13:51"];
const picked = want.map((hhmm) => beats.find((x) => fmt(x.t).includes(hhmm)));
const gaps = [];
for (let i = 1; i < picked.length; i++) if (picked[i] && picked[i-1]) gaps.push(sec(new Date(picked[i-1].t).toISOString(), new Date(picked[i].t).toISOString()));
console.log(`两拍到位 ${picked.filter(Boolean).length}/2`);
console.log(`相邻间隔 ${gaps.map((g) => g.toFixed(1)).join("/")}s（判据 ≈1800s±3s）`);
const bOK = picked.every(Boolean) && mm.length === 398 && gaps.length === 1 && Math.abs(gaps[0] - 1800) < 3000;
console.log(`判定 ⓑ：${bOK ? "PASS — 两拍全在、间隔 1800s±3s、model 396→398" : "FAIL — 见上逐项"}`);

// ---- ⓒ 观测流 ----
console.log("\n== 预登记 ⓒ：观测流 T13（+2 行 → 281）==");
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
const cal = obs.filter((o) => o.kind === "calendar_day_count");
const sc = obs.filter((o) => o.kind === "scene_state");
const bucket = (o) => { const d = new Date(new Date(o.ts).getTime() + 8 * 3600000); return `${d.getUTCFullYear()}-${d.getUTCMonth()+1}-${d.getUTCDate()}T${d.getUTCHours()}`; };
console.log(`总行 ${obs.length}（12:50 槽 = 279，预期 281）| kinds ${JSON.stringify(kinds)}`);
console.log(`calendar ${cal.length} 条/${new Set(cal.map(bucket)).size} 桶（预期 146/146）| scene ${sc.length} 条/${new Set(sc.map(bucket)).size} 桶（预期 135/135）`);
console.log(`srcTime 条数 ${obs.filter((o) => o.srcTime !== undefined).length}（预期 37）| stale_source ${obs.filter((o) => o.kind === "stale_source").length}（预期 0）`);
const t13 = obs.filter((o) => bucket(o) === "2026-12-11T13");
console.log(`T13 桶 ${t13.length} 行 | ${t13.map((o) => o.ts + (o.srcTime ? `(src ${o.srcTime})` : "")).join(" , ")}`);
const lastCal = cal.at(-1), lastSc = sc.at(-1);
console.log(`last calendar: ${JSON.stringify(lastCal)}`);
console.log(`last scene:    ${JSON.stringify(lastSc)}`);
console.log(`last-sample: ${JSON.stringify(lastSample)} | scene: ${JSON.stringify(lastSampleScene)}`);
const cOK = obs.length === 281 && kinds.calendar_day_count === 146 && kinds.scene_state === 135
  && obs.filter((o) => o.srcTime !== undefined).length === 37
  && obs.filter((o) => o.kind === "stale_source").length === 0
  && t13.length === 2
  && bucket(lastCal) === "2026-12-11T13" && lastCal.ref === "calendar:2026-12-11"
  && lastSample.bucket === "2026-12-11T13" && lastSample.recorded === true
  && lastSampleScene.bucket === "2026-12-11T13" && lastSampleScene.recorded === true;
console.log(`判定 ⓒ：${cOK ? "PASS — T13 一对落盘、srcTime 37、stale 0、尾桶 T13 recorded" : "FAIL — 见上逐项"}`);

const ok = aOK && bOK && cOK;
console.log(`\n${ok ? "PASS：三项预登记全过" : "FAIL：至少一项不成立"}`);
process.exit(ok ? 0 : 1);
