import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 08:50 槽预登记复核（06:50 槽报告「下次」写下判据，本脚本只做判定，不改判据）
// 判据原文（.hong/next.md 2026-12-11 06:5x 节「下次」①）：
//   ⓐ 130min 弹跳窗 08:55:49.379±5s（末条 = 06:45:49.379+130min）；新判据：回前台 34–41s / 跨拍≈300s /
//      背景行 80→81 / 直方图 `130` 桶 66→67；旧带 37–83s 已作废（跨相位）。
//   ⓑ turn 四拍 07:21 / 07:51 / 08:21 / 08:51 各 ≈1800s、model 行 385→389。
//   ⓒ 观测流 T07 + T08 pair（+4 行、calendar 141/141、scene 130/130、srcTime 32、stale_source 0、跨日 ref 不串）。
// 本槽额外事实（判据外，必须一并报）：08:01:25.449Z 后 App #BACKGROUND 冻结，08:51:45 `aa start` 还原前台。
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
const near = (a, b) => !!(a && b && Math.abs(b.t - a.t - 1800000) < 3000);

// ---- 预登记 ⓑ：turn 四拍 1800s 节拍 ----
console.log('== 预登记 ⓑ：turn 四拍（07:21 / 07:51 / 08:21 / 08:51，≈1800s 节拍）==');
const mm = led.filter((x) => x.v === 1 && x.m);
console.log('model 行总数', mm.length, '（06:50 槽 = 385，预期 +4 = 389）');
const beats = mm.filter((x) => x.t >= new Date('2026-12-10T23:00:00Z').getTime());
for (const x of beats) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const at = (hhmm) => beats.filter((x) => fmt(x.t).includes(hhmm));
const b0721 = at('07:21')[0];
const b0751 = at('07:51')[0];
const b0821 = at('08:21')[0];
const b0851 = at('08:51')[0];
const b0852 = beats.filter((x) => fmt(x.t).includes('08:52'))[0];
const gap = (a, b) => (a && b ? ((b.t - a.t) / 1000).toFixed(3) + 's' : '缺');
console.log('判定窗内：07:21', b0721 ? '有' : '无', '| 07:51', b0751 ? '有' : '无', '| 08:21', b0821 ? '有' : '无', '| 08:51', b0851 ? '有' : '无', '| 08:52', b0852 ? '有' : '无');
console.log('间隔：07:21→07:51 =', gap(b0721, b0751), '| 07:51→08:21 =', gap(b0751, b0821), '| 08:21→08:51 =', gap(b0821, b0851));
const verdictB = !!(b0721 && b0751 && b0821 && b0851 &&
	near(b0721, b0751) && near(b0751, b0821) && near(b0821, b0851) && mm.length === 389);
console.log('判定 ⓑ：', verdictB ? 'PASS —— 四拍全在，1800s 节拍连续第十一组，model 行 385→389' : 'FAIL —— 拍或间隔与判据不符（看 08:21 是否缺拍）');

// ---- 预登记 ⓒ：观测流 T07 + T08 pair ----
console.log('\n== 预登记 ⓒ：观测流 T07 + T08 pair ==');
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
const bucket = (o) => {
	const d = new Date(o.ts);
	return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}T${d.getHours()}`;
};
const cal = obs.filter((o) => o.kind === 'calendar_day_count');
const sc = obs.filter((o) => o.kind === 'scene_state');
const srcTimes = obs.filter((o) => o.srcTime !== undefined);
console.log('总行', obs.length, '（06:50 槽 = 267，预期 +4 = 271）| kinds', JSON.stringify(kinds));
console.log('calendar', cal.length, '条 /', new Set(cal.map(bucket)).size, '桶（预期 141/141）| scene', sc.length, '条 /', new Set(sc.map(bucket)).size, '桶（预期 130/130）');
console.log('srcTime 条数', srcTimes.length, '（预期 32）| stale_source 行', obs.filter((o) => o.kind === 'stale_source').length);
const localParts = (ts) => {
	const d = new Date(new Date(ts).getTime() + 8 * 3600000);
	return { day: d.toISOString().slice(0, 10), hour: d.getUTCHours() };
};
const hourPairs = (hourLocal) => obs.filter((o) => {
	const p = localParts(o.ts);
	return p.day === '2026-12-11' && p.hour === hourLocal;
});
for (const h of [7, 8]) {
	const rows = hourPairs(h);
	console.log(`T0${h} 桶行数`, rows.length, '| ts', rows.map((o) => o.ts).join(' , '));
}
console.log('last calendar:', JSON.stringify(cal.at(-1)));
console.log('last scene:  ', JSON.stringify(sc.at(-1)));
console.log('last-sample:', JSON.stringify(lastSample), '| scene:', JSON.stringify(lastSampleScene));
const t07 = hourPairs(7), t08 = hourPairs(8);
const lastCal = cal.at(-1);
const verdictC = obs.length === 271 && kinds.calendar_day_count === 141 && kinds.scene_state === 130 &&
	srcTimes.length === 32 && obs.filter((o) => o.kind === 'stale_source').length === 0 &&
	t07.length === 2 && t08.length === 2 && lastCal?.ref === 'calendar:2026-12-11' &&
	lastSample.bucket === '2026-12-11T8' && lastSample.recorded === true &&
	lastSampleScene.bucket === '2026-12-11T8' && lastSampleScene.recorded === true;
console.log('判定 ⓒ：', verdictC ? 'PASS —— T07/T08 各按每小时 1 对落盘，srcTime 语义生效' : 'FAIL —— 行数/桶/桶内容与判据不符');

// ---- 预登记 ⓐ：130min 弹跳窗 08:55:49.379±5s ----
console.log('\n== 预登记 ⓐ：130min 弹跳窗 08:55:49.379±5s ==');
const normals = ev.filter((e) => e.app?.foreground === true && e.app?.durationMs >= 0);
const bgs = ev.filter((e) => e.app?.foreground === false);
const lastBg = bgs.at(-1);
console.log('背景行数', bgs.length, '（06:50 槽 = 80，预期 81）| 末条', lastBg?.ts, '（预期 ≈2026-12-11T00:55:49.379Z）');
const lastBgMs = new Date(lastBg.ts).getTime();
const expMs = new Date('2026-12-11T00:55:49.379Z').getTime();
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
console.log('直方图(分钟):', JSON.stringify(hist), '（130 桶 06:50 槽 = 66，预期 67）');
const dur = after ? (new Date(after.ts).getTime() - lastBgMs) / 1000 : -1;
const verdictA = bgs.length === 81 && Math.abs(lastBgMs - expMs) <= 5000 &&
	dur >= 34 && dur <= 41 && hist[130] === 67 &&
	(before && after ? Math.abs(span - 300) < 1 : false);
console.log('判定 ⓐ：', verdictA ? 'PASS —— 08:55:49.379 按预判窗再现、34–41s 回前台、拍不受影响' : 'FAIL —— 弹跳窗与判据不符（本槽 App 曾冻结 50 分钟，计时基线可能被打断，需归因）');

// ---- 判据外必报：停写/还原 ----
console.log('\n== 判据外必报：停写窗 + 还原 ==');
const lastBefore = normals.filter((e) => e.ts <= '2026-12-11T00:01:25.449Z').at(-1);
const firstAfterStall = normals.filter((e) => e.ts > '2026-12-11T00:01:25.449Z')[0];
const stallS = lastBefore && firstAfterStall ? (new Date(firstAfterStall.ts) - new Date(lastBefore.ts)) / 1000 : -1;
console.log('停前末拍', lastBefore?.ts, '→ 还原后首拍', firstAfterStall?.ts, '= 停写', stallS.toFixed(3) + 's =', (stallS / 60).toFixed(3) + 'min');
const post = normals.filter((e) => e.ts >= '2026-12-11T00:51:00Z');
console.log('还原后正常拍:', post.map((e) => `${e.ts}(dm=${e.app.durationMs})`).join(' | '));
