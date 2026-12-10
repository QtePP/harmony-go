import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 23:50 槽预登记复核（22:50 槽报告「下次 ①」写下判据，本脚本只做判定，不改判据）
// 判据原文：① 23:21:2x 与 23:51:2x 两拍是否 1800s（接 §4.1）；② 观测流 T23 pair（+2 行、srcTime 23）；
//           ③ 130min 弹跳 00:15:47 落在本槽之外 → 留给 00:50 槽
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

// ---- 预登记 ①：30min 拍 22:51:28 → 23:21:27 → 23:51:2x 应各 +1800s ----
console.log('== 预登记 ①：30min turn 拍（1800s 节拍）==');
const mm = led.filter((x) => x.v === 1 && x.m);
console.log('model 行总数', mm.length);
const beats = mm.filter((x) => x.t >= new Date('2026-12-10T13:49:00Z').getTime());
for (const x of beats) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const at = (hhmm) => beats.filter((x) => fmt(x.t).startsWith(hhmm));
const b2251 = at('12-10 22:51')[0];
const b2321 = at('12-10 23:21')[0];
const b2351 = at('12-10 23:51')[0];
const gap = (a, b) => (a && b ? ((b.t - a.t) / 1000).toFixed(3) + 's' : '缺');
console.log('判据：23:21 分钟内有拍 → 23:51 分钟内有拍，且 22:51→23:21→23:51 各 ≈1800s');
console.log('实测：22:51', b2251 ? '有' : '无', '| 23:21', b2321 ? '有' : '无', '| 23:51', b2351 ? '有' : '无');
console.log('间隔：22:51→23:21 =', gap(b2251, b2321), '| 23:21→23:51 =', gap(b2321, b2351));
const verdict1 = !!(b2251 && b2321 && b2351 &&
	Math.abs(b2321.t - b2251.t - 1800000) < 3000 && Math.abs(b2351.t - b2321.t - 1800000) < 3000);
console.log('判定 ①：', verdict1 ? 'PASS —— 1800s 节拍连续第三组，无重排' : (b2351 ? 'FAIL —— 间隔偏离 1800s' : '未验 —— 23:51 拍尚未写入（采样早于拍）'));

// ---- 预登记 ②：观测流 T23 pair（+2 行、srcTime 23、recorded:true）----
console.log('\n== 预登记 ②：观测流 T23 pair ==');
const kinds = {};
for (const o of obs) kinds[o.kind] = (kinds[o.kind] || 0) + 1;
const bucket = (o) => {
	const d = new Date(o.ts);
	return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}T${d.getHours()}`;
};
const cal = obs.filter((o) => o.kind === 'calendar_day_count');
const sc = obs.filter((o) => o.kind === 'scene_state');
const srcTimes = obs.filter((o) => o.srcTime !== undefined);
console.log('总行', obs.length, '| kinds', JSON.stringify(kinds));
console.log('calendar', cal.length, '条 /', new Set(cal.map(bucket)).size, '桶 | scene', sc.length, '条 /', new Set(sc.map(bucket)).size, '桶');
console.log('srcTime 条数', srcTimes.length, '| stale_source 行', obs.filter((o) => o.kind === 'stale_source').length);
console.log('last calendar:', JSON.stringify(cal.at(-1)));
console.log('last scene:  ', JSON.stringify(sc.at(-1)));
const sb = new Date(srcTimes.at(-1)?.ts ?? 0);
const verdict2 = obs.length >= 253 && kinds.calendar_day_count >= 132 && kinds.scene_state >= 121 &&
	srcTimes.length >= 23 && sb.getHours() === 23;
console.log('判定 ②：', verdict2 ? 'PASS —— T23 pair 已落（+2 行 / srcTime 23）' : '未验 —— 计数未达预期');

// ---- 预登记 ③：130min 弹跳本槽无新窗（末条应仍是 22:05:47.666；下一窗 00:15:47 留给 00:50 槽）----
console.log('\n== 预登记 ③：130min 弹跳（本槽应无新窗）==');
const bg = ev.filter((r) => r.app?.foreground === false);
console.log('背景过渡行总数', bg.length, '| 末条', bg.at(-1)?.ts);
console.log('末条本地:', new Date(bg.at(-1).ts).toLocaleString('zh-CN', { timeZone: 'Asia/Shanghai', hour12: false }));
const nextWindow = new Date(new Date(bg.at(-1).ts).getTime() + 130 * 60000).toISOString();
console.log('按 130min 推下一窗 ≈', nextWindow, '（本地 00:15:47）');
const verdict3 = bg.at(-1)?.ts === '2026-12-10T14:05:47.666Z';
console.log('判定 ③：', verdict3 ? 'PASS —— 本槽内无新弹跳行，符合「下一窗 00:15:47 在本槽之外」的预判' : 'FAIL —— 末条已变，需按 22:50 槽 §4.2 重判');
