import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 06:50 槽预登记复核（04:50 槽报告「下次」写下判据，本脚本只做判定，不改判据）
// 判据原文：
//   ① turn 四拍 05:21 / 05:51 / 06:21 / 06:51 各 ≈1800s（±3s），model 行 381→385（+4）
//   ② 观测流 T05 + T06 pair：总行 263→267（+4）、calendar 137→139（+2 桶）、scene 126→128（+2 桶）、
//      srcTime 28→30、stale_source 0；last-sample 两桶 = 2026-12-11T6
//   ③ 130min 弹跳窗 06:45:47.580±：背景行 79→80、末条 ≈2026-12-10T22:45:47.580Z（本地 06:45:47.580）、
//      37–83s 回前台、该窗前后 5 分钟拍 ≈300s 不受影响、直方图 130 桶 65→66、下一窗 ≈08:55:47.580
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
console.log('== 预登记 ①：turn 四拍（05:21 / 05:51 / 06:21 / 06:51，≈1800s 节拍）==');
const mm = led.filter((x) => x.v === 1 && x.m);
console.log('model 行总数', mm.length, '（04:50 槽 = 381，预期 +4 = 385）');
const beats = mm.filter((x) => x.t >= new Date('2026-12-10T20:45:00Z').getTime());
for (const x of beats) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const at = (prefix) => beats.filter((x) => fmt(x.t).startsWith(prefix));
const b0451 = at('12-11 04:51')[0];
const b0521 = at('12-11 05:21')[0];
const b0551 = at('12-11 05:51')[0];
const b0621 = at('12-11 06:21')[0];
const b0651 = at('12-11 06:51')[0];
const gap = (a, b) => (a && b ? ((b.t - a.t) / 1000).toFixed(3) + 's' : '缺');
console.log('判据：05:21 / 05:51 / 06:21 / 06:51 分钟窗内均有拍，相邻各 ≈1800s（±3s），model 行 +4');
console.log('实测：05:21', b0521 ? '有' : '无', '| 05:51', b0551 ? '有' : '无', '| 06:21', b0621 ? '有' : '无', '| 06:51', b0651 ? '有' : '无');
console.log('间隔：04:51→05:21 =', gap(b0451, b0521), '| 05:21→05:51 =', gap(b0521, b0551), '| 05:51→06:21 =', gap(b0551, b0621), '| 06:21→06:51 =', gap(b0621, b0651));
const near = (a, b) => !!(a && b && Math.abs(b.t - a.t - 1800000) < 3000);
const close = (a, b, ms) => Math.abs(a - b) < ms;
const verdict1 = !!(b0521 && b0551 && b0621 && b0651 &&
	near(b0521, b0551) && near(b0551, b0621) && near(b0621, b0651) && mm.length === 385);
console.log('判定 ①：', verdict1 ? 'PASS —— 四拍全在，1800s 节拍连续第十组，model 行 381→385' : 'FAIL —— 拍或间隔与判据不符');

// ---- 预登记 ②：观测流 T05 + T06 pair ----
console.log('\n== 预登记 ②：观测流 T05 + T06 pair ==');
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
const bucket = (o) => {
	const d = new Date(o.ts);
	return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}T${d.getHours()}`;
};
const cal = obs.filter((o) => o.kind === 'calendar_day_count');
const sc = obs.filter((o) => o.kind === 'scene_state');
const srcTimes = obs.filter((o) => o.srcTime !== undefined);
console.log('总行', obs.length, '（04:50 槽 = 263，预期 +4 = 267）| kinds', JSON.stringify(kinds));
console.log('calendar', cal.length, '条 /', new Set(cal.map(bucket)).size, '桶（预期 139/139）| scene', sc.length, '条 /', new Set(sc.map(bucket)).size, '桶（预期 128/128）');
console.log('srcTime 条数', srcTimes.length, '（预期 30）| stale_source 行', obs.filter((o) => o.kind === 'stale_source').length);
const localParts = (ts) => {
	const d = new Date(new Date(ts).getTime() + 8 * 3600000);
	return { day: d.toISOString().slice(0, 10), hour: d.getUTCHours() };
};
const hourPairs = (hourLocal) => obs.filter((o) => {
	const p = localParts(o.ts);
	return p.day === '2026-12-11' && p.hour === hourLocal;
});
for (const h of [5, 6]) {
	const rows = hourPairs(h);
	console.log(`T0${h} 桶行数`, rows.length, '| kinds', JSON.stringify(rows.map((o) => o.kind)));
}
console.log('last calendar:', JSON.stringify(cal.at(-1)));
console.log('last scene:  ', JSON.stringify(sc.at(-1)));
console.log('last-sample:', JSON.stringify(lastSample), '| scene:', JSON.stringify(lastSampleScene));
const t05 = hourPairs(5), t06 = hourPairs(6);
const lastCal = cal.at(-1);
const verdict2 = obs.length === 267 && kinds.calendar_day_count === 139 && kinds.scene_state === 128 &&
	srcTimes.length === 30 && obs.filter((o) => o.kind === 'stale_source').length === 0 &&
	t05.length === 2 && t06.length === 2 && lastCal?.ref === 'calendar:2026-12-11' &&
	lastSample.bucket === '2026-12-11T6' && lastSample.recorded === true &&
	lastSampleScene.bucket === '2026-12-11T6' && lastSampleScene.recorded === true;
console.log('判定 ②：', verdict2 ? 'PASS —— T05/T06 各按每小时 1 对正常落盘，srcTime 语义生效' : 'FAIL —— 行数/桶/桶内容与判据不符');

// ---- 预登记 ③：130min 弹跳窗 06:45:47.580 ----
console.log('\n== 预登记 ③：130min 弹跳窗 06:45:47.580± ==');
const normals = ev.filter((e) => e.app?.foreground === true && e.app?.durationMs >= 0);
const bgs = ev.filter((e) => e.app?.foreground === false);
const lastBg = bgs.at(-1);
console.log('背景行数', bgs.length, '（04:50 槽 = 79，预期 80）| 末条', lastBg?.ts, '（预期 ≈2026-12-10T22:45:47.580Z）');
const lastBgMs = new Date(lastBg.ts).getTime();
const expMs = new Date('2026-12-10T22:45:47.580Z').getTime();
console.log('末条偏差', ((lastBgMs - expMs) / 1000).toFixed(3) + 's');
const after = normals.find((e) => new Date(e.ts).getTime() > lastBgMs);
console.log('回前台（下一正常拍）', after?.ts, '=', after ? ((new Date(after.ts).getTime() - lastBgMs) / 1000).toFixed(3) + 's' : '缺');
const before = normals.filter((e) => new Date(e.ts).getTime() < lastBgMs).at(-1);
const span = before && after ? ((new Date(after.ts).getTime() - new Date(before.ts).getTime()) / 1000) : -1;
console.log('该窗跨拍 5 分钟拍', before?.ts, '→', after?.ts, '=', span.toFixed(3) + 's（该窗落在两拍之间）');
const bt = bgs.map((e) => new Date(e.ts).getTime()).sort((a, b) => a - b);
const gaps = bt.slice(1).map((t, i) => Math.round((t - bt[i]) / 60000));
const hist = {};
for (const g of gaps) hist[g] = (hist[g] || 0) + 1;
console.log('直方图(分钟):', JSON.stringify(hist), '（130 桶 04:50 槽 = 65，预期 66）');
console.log('按 130min 推下一窗 ≈', new Date(lastBgMs + 130 * 60000).toISOString());
const dur = after ? (new Date(after.ts).getTime() - lastBgMs) / 1000 : -1;
const verdict3 = bgs.length === 80 && close(lastBgMs, expMs, 3000) &&
	dur >= 37 && dur <= 83 && hist[130] === 66 &&
	(before && after ? Math.abs(span - 300) < 1 : false);
console.log('判定 ③：', verdict3 ? 'PASS —— 06:45:47.580 按预判窗再现、37–83s 回前台、拍不受影响' : 'FAIL —— 弹跳窗与判据不符');
void after;
