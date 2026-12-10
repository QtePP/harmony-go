import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 06:50 槽设备巡检分析（只读；证据目录内跑，不改设备）
// 基准 = 04:50 槽终版：1843 行 @ 2026-12-10T20:56:25.360Z（本地 04:56:25.360）
//   正常拍 1721 / 背景过渡行 79 / 其他 43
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

// ---- 5 分钟 interval（判据 = 相邻正常拍尾两行 ts 差；行数只当辅证）----
const normals = ev.filter((e) => e.app?.foreground === true && e.app?.durationMs >= 0);
const bgs = ev.filter((e) => e.app?.foreground === false);
console.log('== 5 分钟 interval ==');
console.log('总行', ev.length, '| 正常拍', normals.length, '| 背景过渡行', bgs.length, '| 其他', ev.length - normals.length - bgs.length);
const tail6 = normals.slice(-6);
for (const e of tail6) console.log(' ', e.ts, 'durationMs=' + e.app.durationMs, 'hm=' + e.time.hour + ':' + e.time.minute);
const dts = tail6.slice(1).map((e, i) => (new Date(e.ts) - new Date(tail6[i].ts)) / 1000);
const ddur = tail6.slice(1).map((e, i) => e.app.durationMs - tail6[i].app.durationMs);
console.log('Δ秒:', dts.map((x) => x.toFixed(3)).join(' / '));
console.log('durationMs Δ:', ddur.join(' / '));

// 基线对账：04:50 槽终版 1843 行（正常拍 1721 / 背景行 79 / 其他 43）
console.log('\n== 行数对账（基准 = 04:50 槽终版 1843 行）==');
console.log('本槽终版行数', ev.length, '| Δ =', ev.length - 1843, '| 正常拍', normals.length, '(Δ ' + (normals.length - 1721) + ') | 背景行', bgs.length, '(Δ ' + (bgs.length - 79) + ') | 其他', ev.length - normals.length - bgs.length, '(Δ ' + (ev.length - normals.length - bgs.length - 43) + ')');

// durationMs 重置行（页面重建，非异常）
const resets = ev.filter((e) => e.app?.foreground === true && e.app.durationMs >= 0 && e.app.durationMs < 5000);
console.log('\n== durationMs 重置行（页面重建，非异常）==');
for (const e of resets.slice(-2)) console.log(' ', e.ts, 'durationMs=' + e.app.durationMs);

// 130min 背景弹跳
const bt = bgs.map((e) => new Date(e.ts).getTime()).sort((a, b) => a - b);
const gaps = bt.slice(1).map((t, i) => Math.round((t - bt[i]) / 60000));
const hist = {};
for (const g of gaps) hist[g] = (hist[g] || 0) + 1;
console.log('\n== 背景过渡行（130min 弹跳）==');
console.log('条数', bgs.length, '| 末条', bgs.at(-1)?.ts, '| 末 3 条:', bgs.slice(-3).map((e) => e.ts).join(' '));
console.log('间隔直方图(分钟):', JSON.stringify(hist));
const lastBg = new Date(bgs.at(-1).ts).getTime();
console.log('按 130min 推下一窗 ≈', new Date(lastBg + 130 * 60000).toISOString());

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
for (const x of mm.slice(-10)) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const beats = mm.slice(-5);
console.log('最近 4 次间隔(秒):');
for (let i = 1; i < beats.length; i += 1) {
	console.log(' ', fmt(beats[i - 1].t), '→', fmt(beats[i].t), '=', ((beats[i].t - beats[i - 1].t) / 1000).toFixed(3) + 's');
}
