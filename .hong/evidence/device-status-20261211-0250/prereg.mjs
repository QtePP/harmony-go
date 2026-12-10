import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 02:50 槽预登记复核（00:50 槽报告「下次」写下判据，本脚本只做判定，不改判据）
// 判据原文（跨过不存在的 01:50 槽 → 并入本槽一次判）：
//   ① 30min turn 拍：00:51:27 → 01:21 → 01:51 → 02:21 → 02:51 各 ≈1800s（±3s），model 行 373→377（+4）
//   ② 观测流 T01 + T02 pair：总行 255→259（+4）、calendar 133→135（+2 桶）、scene 122→124（+2 桶）、
//      srcTime 24→26、stale_source 0；T01=01:21 拍、T02=02:21 拍，桶 ref=calendar:2026-12-11 不串日
//   ③ 130min 弹跳窗 02:25:47±：背景行 77→78、末条 = 18:25:47.780Z（本地 02:25:47.780）、
//      37–83s 回前台、该窗前后 5 分钟拍 ≈300s 不受影响、直方图 130 桶 63→64、下一窗 ≈04:35:47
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

// ---- 预登记 ①：30min turn 拍 1800s 节拍 ----
console.log('== 预登记 ①：30min turn 拍（1800s 节拍，跨过不存在的 01:50 槽 → 判四拍）==');
const mm = led.filter((x) => x.v === 1 && x.m);
console.log('model 行总数', mm.length, '（00:50 槽 = 373，预期 +4 = 377）');
const beats = mm.filter((x) => x.t >= new Date('2026-12-10T16:45:00Z').getTime());
for (const x of beats) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const at = (prefix) => beats.filter((x) => fmt(x.t).startsWith(prefix));
const b0051 = at('12-11 00:51')[0];
const b0121 = at('12-11 01:21')[0];
const b0151 = at('12-11 01:51')[0];
const b0221 = at('12-11 02:21')[0];
const b0251 = at('12-11 02:51')[0];
const gap = (a, b) => (a && b ? ((b.t - a.t) / 1000).toFixed(3) + 's' : '缺');
console.log('判据：00:51 / 01:21 / 01:51 / 02:21 / 02:51 分钟窗内均有拍，相邻各 ≈1800s（±3s），model 行 +4');
console.log('实测：00:51', b0051 ? '有' : '无', '| 01:21', b0121 ? '有' : '无', '| 01:51', b0151 ? '有' : '无', '| 02:21', b0221 ? '有' : '无', '| 02:51', b0251 ? '有' : '无');
console.log('间隔：00:51→01:21 =', gap(b0051, b0121), '| 01:21→01:51 =', gap(b0121, b0151), '| 01:51→02:21 =', gap(b0151, b0221), '| 02:21→02:51 =', gap(b0221, b0251));
const near = (a, b) => !!(a && b && Math.abs(b.t - a.t - 1800000) < 3000);
const verdict1 = !!(b0051 && b0121 && b0151 && b0221 && b0251 &&
	near(b0051, b0121) && near(b0121, b0151) && near(b0151, b0221) && near(b0221, b0251) && mm.length === 377);
console.log('判定 ①：', verdict1 ? 'PASS —— 四拍全在，1800s 节拍连续第八组（跨 01:50 空槽仍无重排、无缺拍），model 行 373→377' : 'FAIL —— 拍或间隔与判据不符');
console.log('说明：01:50 不是本任务槽位（`schedule-4c9f4a3c` BYHOUR=0,2,4,6,8,12,13,18,19,20,21,22,23），00:50 交接里的「01:50 槽」按「下一槽 02:50 一并判」执行。');

// ---- 预登记 ②：观测流 T01 + T02 pair ----
console.log('\n== 预登记 ②：观测流 T01 + T02 pair ==');
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
const bucket = (o) => {
	const d = new Date(o.ts);
	return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}T${d.getHours()}`;
};
const cal = obs.filter((o) => o.kind === 'calendar_day_count');
const sc = obs.filter((o) => o.kind === 'scene_state');
const srcTimes = obs.filter((o) => o.srcTime !== undefined);
console.log('总行', obs.length, '（00:50 槽 = 255，预期 +4 = 259）| kinds', JSON.stringify(kinds));
console.log('calendar', cal.length, '条 /', new Set(cal.map(bucket)).size, '桶（预期 135/135）| scene', sc.length, '条 /', new Set(sc.map(bucket)).size, '桶（预期 124/124）');
console.log('srcTime 条数', srcTimes.length, '（预期 26）| stale_source 行', obs.filter((o) => o.kind === 'stale_source').length);
const localParts = (ts) => {
	const d = new Date(new Date(ts).getTime() + 8 * 3600000);
	return { day: d.toISOString().slice(0, 10), hour: d.getUTCHours() };
};
const hourPairs = (hourLocal) => obs.filter((o) => {
	const p = localParts(o.ts);
	return p.day === '2026-12-11' && p.hour === hourLocal;
});
for (const h of [1, 2]) {
	const rows = hourPairs(h);
	console.log(`T0${h} 桶行数`, rows.length, '| kinds', JSON.stringify(rows.map((o) => o.kind)));
}
console.log('last calendar:', JSON.stringify(cal.at(-1)));
console.log('last scene:  ', JSON.stringify(sc.at(-1)));
const t01 = hourPairs(1), t02 = hourPairs(2);
const lastCal = cal.at(-1);
const verdict2 = obs.length === 259 && kinds.calendar_day_count === 135 && kinds.scene_state === 124 &&
	srcTimes.length === 26 && obs.filter((o) => o.kind === 'stale_source').length === 0 &&
	t01.length === 2 && t02.length === 2 && lastCal?.ref === 'calendar:2026-12-11';
console.log('判定 ②：', verdict2 ? 'PASS —— T01/T02 各 +1 对已落（255→259 行、calendar 135/135、scene 124/124、srcTime 26、跨日 ref 不串）' : 'FAIL —— 计数与判据不符');

// ---- 预登记 ③：130min 弹跳 02:25:47± ----
console.log('\n== 预登记 ③：130min 弹跳 02:25:47± ==');
const bg = ev.filter((r) => r.app?.foreground === false);
console.log('背景过渡行总数', bg.length, '（00:50 槽 = 77，预期 +1 = 78）');
const lastBg = bg.at(-1);
console.log('末条', lastBg?.ts, '| 本地', new Date(lastBg.ts).toLocaleString('sv-SE', { timeZone: 'Asia/Shanghai' }));
const idx = ev.findIndex((e) => e.ts === lastBg.ts);
const nextNormal = ev.slice(idx + 1).find((e) => e.app?.foreground === true);
const prevNormal = [...ev.slice(0, idx)].reverse().find((e) => e.app?.foreground === true);
const back = (new Date(nextNormal.ts) - new Date(lastBg.ts)) / 1000;
const spacing = (new Date(nextNormal.ts) - new Date(prevNormal.ts)) / 1000;
console.log('回前台 = 下一正常拍', nextNormal.ts, '→ 间隔', back.toFixed(3) + 's（预期 37–83s）');
console.log('该窗前后正常拍间距', spacing.toFixed(3) + 's（预期 ≈300s，不受影响）');
const bt = bg.map((r) => new Date(r.ts).getTime()).sort((a, b) => a - b);
const gaps = bt.slice(1).map((t, i) => Math.round((t - bt[i]) / 60000));
const histogram = {};
for (const g of gaps) histogram[g] = (histogram[g] || 0) + 1;
console.log('间隔直方图(分钟):', JSON.stringify(histogram), '（130 桶预期 63→64）');
const nextWindow = new Date(new Date(lastBg.ts).getTime() + 130 * 60000).toISOString();
console.log('按 130min 推下一窗 ≈', nextWindow, '| 本地', new Date(nextWindow).toLocaleString('sv-SE', { timeZone: 'Asia/Shanghai' }));
const verdict3 = bg.length === 78 && lastBg.ts === '2026-12-10T18:25:47.780Z' &&
	back >= 37 && back <= 83 && Math.abs(spacing - 300) < 2 && histogram['130'] === 64;
console.log('判定 ③：', verdict3 ? 'PASS —— 02:25:47.780 按预测窗再现、37.663s 回前台、5 分钟拍 300.0s 不受影响、下一窗 04:35:47.780' : 'FAIL —— 与 00:50 槽 §4.3 判据不符，需重判');
