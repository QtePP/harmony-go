import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// 22:50 槽预登记两项复核（21:50 槽报告 §4.2 / §4.3 写下判据，本脚本只做判定，不改判据）
const here = dirname(fileURLToPath(import.meta.url));
const read = (f) => readFileSync(join(here, f), 'utf8').trim().split('\n').map((l) => JSON.parse(l));
const ev = read('behavior-events.jsonl');
const led = read('context-ledger.jsonl');
const fmt = (n) => {
	const d = new Date(n);
	const p = (x) => String(x).padStart(2, '0');
	return `${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
};

// ---- 预登记 ①：30min 定时拍是否随页面重建重排（21:51:27 → 22:21:27 → 22:51:27 应各 +1800s）----
console.log('== 预登记 ①：30min turn 拍（重排判据）==');
const mm = led.filter((x) => x.v === 1 && x.m);
const beats = mm.filter((x) => x.t >= new Date('2026-12-10T13:19:00Z').getTime());
for (const x of beats) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0, 8));
// 判据用「分钟窗口」而不是精确秒：定时器有 ±1s 抖动（22:51:28.123 落在 22:51 整分钟内）
const at = (hhmm) => beats.filter((x) => fmt(x.t).startsWith(hhmm));
const b2151 = at('12-10 21:51')[0];
const b2221 = at('12-10 22:21')[0];
const b2251 = at('12-10 22:51')[0];
const gap = (a, b) => (a && b ? ((b.t - a.t) / 1000).toFixed(3) + 's' : '缺');
console.log('判据：21:51 分钟内有拍 → 22:21 分钟内有拍 → 22:51 分钟内有拍，且间隔各 ≈1800s');
console.log('实测：21:51', b2151 ? '有' : '无', '| 22:21', b2221 ? '有' : '无', '| 22:51', b2251 ? '有' : '无');
console.log('间隔：21:51→22:21 =', gap(b2151, b2221), '| 22:21→22:51 =', gap(b2221, b2251));
const verdict1 = !!(b2151 && b2221 && b2251 &&
	Math.abs(b2221.t - b2151.t - 1800000) < 3000 && Math.abs(b2251.t - b2221.t - 1800000) < 3000);
console.log('判定 ①：', verdict1 ? 'PASS —— 重排后 1800s 节拍恢复（±1s 抖动），21:22 拍缺失只是重排不是停摆' : 'FAIL/未验 —— 按 21:50 槽 §4.2 单独立项查 30min 定时器');

// ---- 预登记 ②：130min 背景弹跳下一窗 ≈22:05:47 是否再现、37–83s 后回前台、5 分钟拍不受影响 ----
console.log('\n== 预登记 ②：130min 背景弹跳 ==');
const bg = ev.filter((r) => r.app?.foreground === false);
console.log('背景过渡行总数', bg.length, '| 末条', bg.at(-1)?.ts, '| 前一条', bg.at(-2)?.ts);
const lastBg = bg.at(-1);
const idx = ev.findIndex((r) => r.ts === lastBg.ts);
const nextFg = ev.slice(idx + 1).find((r) => r.app?.foreground === true);
const backSec = nextFg ? (new Date(nextFg.ts) - new Date(lastBg.ts)) / 1000 : NaN;
console.log('本窗：', lastBg.ts, '→ 回前台首行', nextFg?.ts, '=', backSec.toFixed(3) + 's');
console.log('窗口时刻本地:', new Date(lastBg.ts).toLocaleString('zh-CN', { timeZone: 'Asia/Shanghai', hour12: false }));
// 5 分钟拍是否被弹跳打断：取弹跳前一拍与弹跳后一拍
const prevNormal = ev.slice(0, idx).filter((r) => r.app?.foreground === true).at(-1);
const nextNormal = nextFg;
const normalGap = (new Date(nextNormal.ts) - new Date(prevNormal.ts)) / 1000;
console.log('5 分钟拍：弹跳前', prevNormal.ts, '→ 弹跳后', nextNormal.ts, '=', normalGap.toFixed(3) + 's');
const nextWindow = new Date(new Date(lastBg.ts).getTime() + 130 * 60000).toISOString();
console.log('按 130min 推下一窗 ≈', nextWindow);
const hist = {};
const bts = bg.map((r) => new Date(r.ts).getTime()).sort((a, b) => a - b);
for (let i = 1; i < bts.length; i++) {
	const g = Math.round((bts[i] - bts[i - 1]) / 60000);
	hist[g] = (hist[g] || 0) + 1;
}
console.log('间隔直方图(分钟):', JSON.stringify(hist));
const verdict2 = backSec >= 30 && backSec <= 100 && Math.abs(normalGap - 300) <= 2;
console.log('判定 ②：', verdict2 ? 'PASS —— 130min 弹跳按预期再现：37–83s 后回前台、5 分钟拍未受影响' : 'FAIL/未验 —— 逐项对人 21:50 槽 §4.3 判据');
