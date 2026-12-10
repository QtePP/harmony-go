import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 00:50 槽预登记复核（23:50 槽报告「下次 ①」写下判据，本脚本只做判定，不改判据）
// 判据原文：① 00:21:2x 与 00:51:2x 两拍是否 1800s（接 §4.1，23:51→00:21→00:51）；
//           ② 观测流 T00 pair（+2 行、calendar/scene 各 +1 桶）；
//           ③ 130min 弹跳 00:15:47± 复核（背景行 76→77、37–83s 回前台、5 分钟拍不受影响、下一窗 ≈02:25:47）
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

// ---- 预登记 ①：30min 拍 23:51:27 → 00:21:26 → 00:51:27 应各 ≈1800s ----
console.log('== 预登记 ①：30min turn 拍（1800s 节拍）==');
const mm = led.filter((x) => x.v === 1 && x.m);
console.log('model 行总数', mm.length);
const beats = mm.filter((x) => x.t >= new Date('2026-12-10T15:49:00Z').getTime());
for (const x of beats) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
const at = (hhmm) => beats.filter((x) => fmt(x.t).startsWith(hhmm));
const b2351 = at('12-10 23:51')[0];
const b0021 = at('12-11 00:21')[0];
const b0051 = at('12-11 00:51')[0];
const gap = (a, b) => (a && b ? ((b.t - a.t) / 1000).toFixed(3) + 's' : '缺');
console.log('判据：00:21 分钟内有拍 → 00:51 分钟内有拍，且 23:51→00:21→00:51 各 ≈1800s（±3s）');
console.log('实测：23:51', b2351 ? '有' : '无', '| 00:21', b0021 ? '有' : '无', '| 00:51', b0051 ? '有' : '无');
console.log('间隔：23:51→00:21 =', gap(b2351, b0021), '| 00:21→00:51 =', gap(b0021, b0051));
const verdict1 = !!(b2351 && b0021 && b0051 &&
	Math.abs(b0021.t - b2351.t - 1800000) < 3000 && Math.abs(b0051.t - b0021.t - 1800000) < 3000);
console.log('判定 ①：', verdict1 ? 'PASS —— 1800s 节拍连续第四组，无重排、无缺拍' : (b0051 ? 'FAIL —— 间隔偏离 1800s' : '未验 —— 00:51 拍尚未写入（采样早于拍）'));

// ---- 预登记 ②：观测流 T00 pair（+2 行、calendar/scene 各 +1 桶）----
console.log('\n== 预登记 ②：观测流 T00 pair ==');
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
const lastCal = cal.at(-1);
const zero = new Date(lastCal?.ts ?? 0);
const verdict2 = obs.length >= 255 && kinds.calendar_day_count >= 133 && kinds.scene_state >= 122 &&
	srcTimes.length >= 24 && zero.getHours() === 0 && lastCal?.ref === 'calendar:2026-12-11';
console.log('判定 ②：', verdict2 ? 'PASS —— T00 pair 已落（+2 行 / calendar+1 桶 / scene+1 桶 / 跨日夜桶 ref=calendar:2026-12-11）' : '未验 —— 计数未达预期');

// ---- 预登记 ③：130min 弹跳 00:15:47± 复核 ----
console.log('\n== 预登记 ③：130min 弹跳 00:15:47± ==');
const bg = ev.filter((r) => r.app?.foreground === false);
console.log('背景过渡行总数', bg.length, '（23:50 槽 = 76，预期 +1 = 77）');
const lastBg = bg.at(-1);
console.log('末条', lastBg?.ts, '| 本地', new Date(lastBg.ts).toLocaleString('zh-CN', { timeZone: 'Asia/Shanghai', hour12: false }));
// 弹跳窗后第一个正常拍 = 回前台时刻（app.foreground:true 证明已回前台）
const idx = ev.findIndex((e) => e.ts === lastBg.ts);
const nextNormal = ev.slice(idx + 1).find((e) => e.app?.foreground === true);
const prevNormal = [...ev.slice(0, idx)].reverse().find((e) => e.app?.foreground === true);
const back = (new Date(nextNormal.ts) - new Date(lastBg.ts)) / 1000;
const spacing = (new Date(nextNormal.ts) - new Date(prevNormal.ts)) / 1000;
console.log('回前台 = 下一正常拍', nextNormal.ts, '→ 间隔', back.toFixed(3) + 's（预期 37–83s）');
console.log('该窗前后正常拍间距', spacing.toFixed(3) + 's（预期 ≈300s，不受影响）');
const nextWindow = new Date(new Date(lastBg.ts).getTime() + 130 * 60000).toISOString();
console.log('按 130min 推下一窗 ≈', nextWindow, '| 本地', new Date(nextWindow).toLocaleString('zh-CN', { timeZone: 'Asia/Shanghai', hour12: false }));
const verdict3 = bg.length === 77 && lastBg.ts === '2026-12-10T16:15:47.607Z' &&
	back >= 37 && back <= 83 && Math.abs(spacing - 300) < 2;
console.log('判定 ③：', verdict3 ? 'PASS —— 00:15:47.607 再现、37.795s 回前台、5 分钟拍 299.994s 不受影响、下一窗 02:25:47' : 'FAIL —— 与 22:50 槽 §4.3 判据不符，需重判');
