import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 08:50 槽设备巡检分析（只读；证据目录内跑，不改设备）
// 基准 = 06:50 槽终版：1868 行 @ 2026-12-10T22:56:25.396Z（本地 06:56:25.396）
//   正常拍 1745 / 背景过渡行 80 / 其他 43
// 本槽特殊性：08:01:25.449Z 后 App 转 #BACKGROUND 冻结，08:51:45 用 `aa start` 还原前台；
//   interval 停写 3020.775s（=50m20.775s），还原后首拍 00:51:46.224Z（durationMs=163，计时重置）。
const here = dirname(fileURLToPath(import.meta.url));
const read = (f) => readFileSync(join(here, f), 'utf8').trim().split('\n').map((l) => JSON.parse(l));
const ev = read('behavior-events.jsonl');
const obs = read('ontology-obs.jsonl');
const led = read('context-ledger.jsonl');
const fmt = (n) => {
	const d = new Date(n);
	const p = (x) => String(x).padStart(2, '0');
	return `${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
};

// ---- 5 分钟 interval ----
const normals = ev.filter((e) => e.app?.foreground === true && e.app?.durationMs >= 0);
const bgs = ev.filter((e) => e.app?.foreground === false);
const bgsAfter = bgs.filter((e) => e.ts >= '2026-12-11T00:00:00Z');
console.log('== 5 分钟 interval ==');
console.log('总行', ev.length, '| 正常拍', normals.length, '| 背景过渡行', bgs.length, '| 其他', ev.length - normals.length - bgs.length);
console.log('本槽内（08:50 前）背景行:', bgsAfter.map((e) => e.ts).join(' | ') || '（无）');
const tail8 = normals.slice(-8);
for (const e of tail8) console.log(' ', e.ts, 'durationMs=' + e.app.durationMs, 'hm=' + e.time.hour + ':' + e.time.minute);

// 停写窗定位：最后一条 08:01 拍 → 还原后首拍
const lastBefore = normals.filter((e) => e.ts <= '2026-12-11T00:01:25.449Z').at(-1);
const firstAfter = normals.filter((e) => e.ts > '2026-12-11T00:01:25.449Z')[0];
console.log('\n== 停写窗（08:01:25 → aa start 后首拍）==');
console.log('停前末拍', lastBefore?.ts, 'durationMs=' + lastBefore?.app.durationMs);
console.log('还原后首拍', firstAfter?.ts, 'durationMs=' + firstAfter?.app.durationMs);
if (lastBefore && firstAfter) {
	const gapS = (new Date(firstAfter.ts) - new Date(lastBefore.ts)) / 1000;
	console.log('停写时长', gapS.toFixed(3) + 's =', (gapS / 60).toFixed(3) + 'min');
}
const resetRows = normals.filter((e) => e.app.durationMs < 5000);
console.log('durationMs 重置行数:', resetRows.length, '| 末 3 行:', resetRows.slice(-3).map((e) => `${e.ts}(${e.app.durationMs}ms)`).join(' | '));

// 基线对账：06:50 槽终版 1868 行（正常 1745 / 背景 80 / 其他 43）
console.log('\n== 行数对账（基准 = 06:50 槽终版 1868 行）==');
console.log('本槽终版行数', ev.length, '| Δ =', ev.length - 1868, '| 正常拍', normals.length, '(Δ ' + (normals.length - 1745) + ') | 背景行', bgs.length, '(Δ ' + (bgs.length - 80) + ') | 其他', ev.length - normals.length - bgs.length, '(Δ ' + (ev.length - normals.length - bgs.length - 43) + ')');

// 130min 背景弹跳
const bt = bgs.map((e) => new Date(e.ts).getTime()).sort((a, b) => a - b);
const gaps = bt.slice(1).map((t, i) => Math.round((t - bt[i]) / 60000));
const hist = {};
for (const g of gaps) hist[g] = (hist[g] || 0) + 1;
console.log('\n== 背景过渡行（130min 弹跳）==');
console.log('条数', bgs.length, '| 末条', bgs.at(-1)?.ts, '| 末 3 条:', bgs.slice(-3).map((e) => e.ts).join(' '));
console.log('间隔直方图(分钟):', JSON.stringify(hist));
if (bgs.length) {
	const lastBg = new Date(bgs.at(-1).ts).getTime();
	console.log('按 130min 推下一窗 ≈', new Date(lastBg + 130 * 60000).toISOString());
}

// ---- 观测流 ----
console.log('\n== 观测流（ontology/behavior/events.jsonl）==');
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
console.log('总行', obs.length, '| kinds:', JSON.stringify(kinds));
const bucket = (o) => {
	const d = new Date(o.ts);
	return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}T${d.getHours()}`;
};
const cal = obs.filter((o) => o.kind === 'calendar_day_count');
const sc = obs.filter((o) => o.kind === 'scene_state');
console.log('calendar', cal.length, '条 /', new Set(cal.map(bucket)).size, '桶 | scene', sc.length, '条 /', new Set(sc.map(bucket)).size, '桶');
console.log('srcTime 条数', obs.filter((o) => o.srcTime !== undefined).length, '| stale_source kind 行', obs.filter((o) => o.kind === 'stale_source').length);
console.log('last calendar:', JSON.stringify(cal.at(-1)));
console.log('last scene:  ', JSON.stringify(sc.at(-1)));

// ---- context-ledger model 行（真 turn）----
console.log('\n== context-ledger model 行（真 turn）==');
const mm = led.filter((x) => x.v === 1 && x.m);
console.log('总行', led.length, '| model 行', mm.length);
for (const x of mm.slice(-8)) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const beats = mm.slice(-5);
console.log('最近 4 次间隔(秒):');
for (let i = 1; i < beats.length; i += 1) {
	console.log(' ', fmt(beats[i - 1].t), '→', fmt(beats[i].t), '=', ((beats[i].t - beats[i - 1].t) / 1000).toFixed(3) + 's');
}
