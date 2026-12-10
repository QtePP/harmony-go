import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 04:50 槽预登记复核（02:50 槽报告「下次」写下判据，本脚本只做判定，不改判据）
// 判据原文：
//   ① turn 四拍 03:21 / 03:51 / 04:21 / 04:51 各 ≈1800s（±3s），model 行 377→381（+4）
//   ② 观测流 T03 + T04 pair：总行 259→263（+4）、calendar 135→137（+2 桶）、scene 124→126（+2 桶）、
//      srcTime 26→28、stale_source 0；last-sample 两桶 = 2026-12-11T4
//   ③ 130min 弹跳窗 04:35:47.780±：背景行 78→79、末条 ≈20:35:47.780Z（本地 04:35:47.780）、
//      37–83s 回前台、该窗前后 5 分钟拍 ≈300s 不受影响、直方图 130 桶 64→65、下一窗 ≈06:45:47.780
const here = dirname(fileURLToPath(import.meta.url));
const read = (f) => readFileSync(join(here, f), 'utf8').trim().split('\n').map((l) => JSON.parse(l));
const ev = read('behavior-events.jsonl');
const obs = read('ontology-obs.jsonl');
const led = read('context-ledger.jsonl');
const lastSample = JSON.parse(readFileSync(join(here, 'last-sample.json'), 'utf8'));
const lastSampleScene = JSON.parse(readFileSync(join(here, 'last-sample-scene.json'), 'utf8'));
const fmt = (n) => {
	const d = new Date(n);
	const p = (x) => String(x).padStart(2, '0');
	return `${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
};

// ---- 预登记 ①：turn 四拍 1800s 节拍 ----
console.log('== 预登记 ①：turn 四拍（03:21 / 03:51 / 04:21 / 04:51，≈1800s 节拍）==');
const mm = led.filter((x) => x.v === 1 && x.m);
console.log('model 行总数', mm.length, '（02:50 槽 = 377，预期 +4 = 381）');
const beats = mm.filter((x) => x.t >= new Date('2026-12-10T18:45:00Z').getTime());
for (const x of beats) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const at = (prefix) => beats.filter((x) => fmt(x.t).startsWith(prefix));
const b0251 = at('12-11 02:51')[0];
const b0321 = at('12-11 03:21')[0];
const b0351 = at('12-11 03:51')[0];
const b0421 = at('12-11 04:21')[0];
const b0451 = at('12-11 04:51')[0];
const gap = (a, b) => (a && b ? ((b.t - a.t) / 1000).toFixed(3) + 's' : '缺');
console.log('判据：02:51 / 03:21 / 03:51 / 04:21 / 04:51 分钟窗内均有拍，相邻各 ≈1800s（±3s），model 行 +4');
console.log('实测：02:51', b0251 ? '有' : '无', '| 03:21', b0321 ? '有' : '无', '| 03:51', b0351 ? '有' : '无', '| 04:21', b0421 ? '有' : '无', '| 04:51', b0451 ? '有' : '无');
console.log('间隔：02:51→03:21 =', gap(b0251, b0321), '| 03:21→03:51 =', gap(b0321, b0351), '| 03:51→04:21 =', gap(b0351, b0421), '| 04:21→04:51 =', gap(b0421, b0451));
const near = (a, b) => !!(a && b && Math.abs(b.t - a.t - 1800000) < 3000);
const verdict1 = !!(b0251 && b0321 && b0351 && b0421 && b0451 &&
	near(b0251, b0321) && near(b0321, b0351) && near(b0351, b0421) && near(b0421, b0451) && mm.length === 381);
console.log('判定 ①：', verdict1 ? 'PASS —— 四拍全在，1800s 节拍连续第九组，model 行 377→381' : 'FAIL —— 拍或间隔与判据不符');

// ---- 预登记 ②：观测流 T03 + T04 pair ----
console.log('\n== 预登记 ②：观测流 T03 + T04 pair ==');
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
const bucket = (o) => {
	const d = new Date(o.ts);
	return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}T${d.getHours()}`;
};
const cal = obs.filter((o) => o.kind === 'calendar_day_count');
const sc = obs.filter((o) => o.kind === 'scene_state');
const srcTimes = obs.filter((o) => o.srcTime !== undefined);
console.log('总行', obs.length, '（02:50 槽 = 259，预期 +4 = 263）| kinds', JSON.stringify(kinds));
console.log('calendar', cal.length, '条 /', new Set(cal.map(bucket)).size, '桶（预期 137/137）| scene', sc.length, '条 /', new Set(sc.map(bucket)).size, '桶（预期 126/126）');
console.log('srcTime 条数', srcTimes.length, '（预期 28）| stale_source 行', obs.filter((o) => o.kind === 'stale_source').length);
const localParts = (ts) => {
	const d = new Date(new Date(ts).getTime() + 8 * 3600000);
	return { day: d.toISOString().slice(0, 10), hour: d.getUTCHours() };
};
const hourPairs = (hourLocal) => obs.filter((o) => {
	const p = localParts(o.ts);
	return p.day === '2026-12-11' && p.hour === hourLocal;
});
for (const h of [3, 4]) {
	const rows = hourPairs(h);
	console.log(`T0${h} 桶行数`, rows.length, '| kinds', JSON.stringify(rows.map((o) => o.kind)));
}
console.log('last calendar:', JSON.stringify(cal.at(-1)));
console.log('last scene:  ', JSON.stringify(sc.at(-1)));
console.log('last-sample:', JSON.stringify(lastSample), '| scene:', JSON.stringify(lastSampleScene));
const t03 = hourPairs(3), t04 = hourPairs(4);
const lastCal = cal.at(-1);
const verdict2 = obs.length === 263 && kinds.calendar_day_count === 137 && kinds.scene_state === 126 &&
	srcTimes.length === 28 && obs.filter((o) => o.kind === 'stale_source').length === 0 &&
	t03.length === 2 && t04.length === 2 && lastCal?.ref === 'calendar:2026-12-11' &&
	lastSample.bucket === '2026-12-11T4' && lastSample.recorded === true;
console.log('判定 ②：', verdict2 ? 'PASS —— T03/T04 各 +1 对已落（259→263 行、calendar 137/137、scene 126/126、srcTime 28、跨日 ref 不串）' : 'FAIL —— 计数与判据不符');

// ---- 预登记 ③：130min 弹跳 04:35:47.780± ----
console.log('\n== 预登记 ③：130min 弹跳 04:35:47.780± ==');
const bg = ev.filter((r) => r.app?.foreground === false);
console.log('背景过渡行总数', bg.length, '（02:50 槽 = 78，预期 +1 = 79）');
const lastBg = bg.at(-1);
console.log('末条', lastBg?.ts, '| 本地', new Date(lastBg.ts).toLocaleString('sv-SE', { timeZone: 'Asia/Shanghai' }));
const idx = ev.findIndex((e) => e.ts === lastBg.ts);
const nextNormal = ev.slice(idx + 1).find((e) => e.app?.foreground === true);
const prevNormal = [...ev.slice(0, idx)].reverse().find((e) => e.app?.foreground === true);
const back = (new Date(nextNormal.ts) - new Date(lastBg.ts)) / 1000;
const spacing = (new Date(nextNormal.ts) - new Date(prevNormal.ts)) / 1000;
const drift = (new Date(lastBg.ts) - new Date('2026-12-10T20:35:47.780Z')) / 1000;
console.log('与预测窗 20:35:47.780Z 的偏差 =', drift.toFixed(3) + 's（预期 ±5s 内）');
console.log('回前台 = 下一正常拍', nextNormal.ts, '→ 间隔', back.toFixed(3) + 's（预期 37–83s）');
console.log('该窗前后正常拍间距', spacing.toFixed(3) + 's（预期 ≈300s，不受影响）');
const bt = bg.map((r) => new Date(r.ts).getTime()).sort((a, b) => a - b);
const gaps = bt.slice(1).map((t, i) => Math.round((t - bt[i]) / 60000));
const histogram = {};
for (const g of gaps) histogram[g] = (histogram[g] || 0) + 1;
console.log('间隔直方图(分钟):', JSON.stringify(histogram), '（130 桶预期 64→65）');
const nextWindow = new Date(new Date(lastBg.ts).getTime() + 130 * 60000).toISOString();
console.log('按 130min 推下一窗 ≈', nextWindow, '| 本地', new Date(nextWindow).toLocaleString('sv-SE', { timeZone: 'Asia/Shanghai' }));
const verdict3 = bg.length === 79 && Math.abs(drift) <= 5 &&
	back >= 37 && back <= 83 && Math.abs(spacing - 300) < 2 && histogram['130'] === 65;
console.log('判定 ③：', verdict3 ? 'PASS —— 04:35:47.580 按预测窗再现、' + back.toFixed(3) + 's 回前台、5 分钟拍 ' + spacing.toFixed(3) + 's 不受影响、下一窗 ≈06:45:47.580' : 'FAIL —— 与 02:50 槽 §7 判据不符，需重判');
