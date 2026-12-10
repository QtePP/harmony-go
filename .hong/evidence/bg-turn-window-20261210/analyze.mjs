// 判「后台时 30 分钟 turn 节拍是否也停」：用盘上已有的背景窗做回看（不新增量纲，只回看）
// 输入：../device-status-20261210-1950/{behavior-events.jsonl, context-ledger.jsonl}（原始 recv）
// 口径：
//   - 「App 不在前台」= 5 分钟事件流出现 >360s 空档（写入端前台专属：12-10 12:50 槽已用 aa dump 独立证实该空档=#BACKGROUND）
//   - 「到期拍」= 从上一条 turn +1800s 递推、落在空档内的时刻（H1 后台照跑时应在这些时刻看到 turn）
//   - 「实际」= context-ledger 的 model 行（每次真 turn 一行）；深 = 距空档任一端 >60s（排除边界过渡时刻）
//   - 只统计 12-06 起（当日 1800s 级间隔 40/41，节拍才稳）
import { readFileSync } from "node:fs";

const D = new URL("../device-status-20261210-1950/", import.meta.url);
const ev = readFileSync(new URL("behavior-events.jsonl", D), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const led = readFileSync(new URL("context-ledger.jsonl", D), "utf8").trim().split("\n").map((l) => { try { return JSON.parse(l); } catch { return null; } }).filter(Boolean);
const fmt = (t) => new Date(t).toLocaleString("sv-SE", { timeZone: "Asia/Shanghai" });
const ms = (s) => new Date(s).getTime();
const turns = led.filter((r) => r.v === 1 && typeof r.t === "number").sort((a, b) => a.t - b.t);
const tt = ev.map((r) => ms(r.ts));

// A. 75 个 fg:false 窗的真实长度（不是全 37–83s）
const bg = [];
for (let i = 0; i < ev.length - 1; i++) if (ev[i].app && ev[i].app.foreground === false) bg.push({ start: ms(ev[i].ts), end: ms(ev[i + 1].ts) });
const L = bg.map((b) => (b.end - b.start) / 1000);
const short = bg.filter((b) => (b.end - b.start) / 1000 <= 120);
const shortHits = short.filter((b) => turns.some((t) => t.t >= b.start && t.t <= b.end));
console.log("== A. 75 个 fg:false 窗的真实长度分布 ==");
console.log(JSON.stringify({ total: bg.length, "≤120s": L.filter((x) => x <= 120).length, "121–600s": L.filter((x) => x > 120 && x <= 600).length, "601–900s": L.filter((x) => x > 600 && x <= 900).length, ">900s": L.filter((x) => x > 900).length, shortWindowSeconds: Math.round(short.reduce((s, b) => s + (b.end - b.start), 0) / 1000) }, null, 1));
console.log(`短窗（≤120s）${short.length} 个合计 ${Math.round(short.reduce((s, b) => s + (b.end - b.start), 0) / 1000)}s ≈ ${(short.reduce((s, b) => s + (b.end - b.start), 0) / 1800).toFixed(2)} 个 turn 周期；压中 turn ${shortHits.length}/${short.length}`);

// B. 全事件流空档 = 所有「不在前台」区间（不管有没有写 fg:false 行）
const gaps = [];
for (let i = 1; i < tt.length; i++) { const g = (tt[i] - tt[i - 1]) / 1000; if (g > 360) gaps.push({ start: tt[i - 1], end: tt[i], s: g }); }
const gapsSince = gaps.filter((g) => fmt(g.start) >= "2026-12-06");
const totalGapMin = gapsSince.reduce((s, g) => s + g.s, 0) / 60;
console.log("\n== B. 事件流空档（>6min = App 不在前台；12-06 起） ==");
console.log(`空档 ${gapsSince.length} 个，合计 ${totalGapMin.toFixed(0)}min（=${(totalGapMin * 60 / 1800).toFixed(1)} 个 turn 周期）`);

// C. 每个空档：到期拍 vs 实际 turn
let dueTotal = 0, actualTotal = 0, deepTotal = 0, fastResume = 0, withDue = 0;
console.log("\n# | 空档 | 时长 | 到期拍数 | 实际(深) | 恢复后首 turn");
for (const g of gapsSince) {
  const lastBefore = [...turns].reverse().find((r) => r.t <= g.start);
  const dues = [];
  if (lastBefore) { let due = lastBefore.t; while (due < g.end) { due += 1_800_000; if (due > g.start) dues.push(due); } }
  const inside = turns.filter((r) => r.t > g.start && r.t < g.end);
  const deep = inside.filter((r) => r.t > g.start + 60_000 && r.t < g.end - 60_000);
  const firstAfter = turns.find((r) => r.t >= g.end);
  const fast = firstAfter && firstAfter.t - g.end <= 20_000;
  dueTotal += dues.length; actualTotal += inside.length; deepTotal += deep.length; if (fast) fastResume++; if (dues.length) withDue++;
  console.log(`#${gapsSince.indexOf(g) + 1} | ${fmt(g.start)} → ${fmt(g.end)} | ${(g.s / 60).toFixed(1)}min | ${dues.length} | ${inside.length}(${deep.length}) | ${firstAfter ? Math.round((firstAfter.t - g.end) / 1000) + "s" : "-"}${fast ? " ✓" : ""}`);
}
console.log(`\n合计：空档 ${gapsSince.length} 个（其中 ${withDue} 个跨度 ≥1 个到期拍），到期拍 ${dueTotal}；空档内实际 turn ${actualTotal}（深 ${deepTotal}）；恢复后 ≤20s 补拍 ${fastResume}/${gapsSince.length}`);
console.log(`判据：H1「后台照跑」→ 应在 ${dueTotal} 个到期拍上看到 turn；H0「后台停」→ 0。实见（深）：${deepTotal}。`);
