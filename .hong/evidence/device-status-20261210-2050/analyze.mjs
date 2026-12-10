import { readFileSync } from 'node:fs';
const ev = readFileSync('behavior-events.jsonl', 'utf8').trim().split('\n').map(l => JSON.parse(l));
const obs = readFileSync('ontology-obs.jsonl', 'utf8').trim().split('\n').map(l => JSON.parse(l));
const led = readFileSync('context-ledger.jsonl', 'utf8').trim().split('\n').map(l => l ? JSON.parse(l) : null).filter(Boolean);

// ---- interval ----
const normals = ev.filter(e => e.app?.foreground === true && e.app?.durationMs >= 0);
const bgs = ev.filter(e => e.app?.foreground === false);
const last3 = normals.slice(-3);
console.log('== interval ==');
console.log('总行', ev.length, '正常拍', normals.length, '背景过渡行', bgs.length);
console.log('尾3正常拍:');
for (const e of last3) console.log(' ', e.ts, 'durationMs=' + e.app.durationMs, 'hour=' + e.time.hour + ':' + e.time.minute);
const dt = last3.slice(1).map((e, i) => (new Date(e.ts) - new Date(last3[i].ts)) / 1000);
console.log('Δ秒:', dt.map(x => x.toFixed(3)).join(' / '));
console.log('durationMs Δ:', last3.slice(1).map((e, i) => e.app.durationMs - last3[i].app.durationMs).join(' / '));
// bg transition 间隔
const bt = bgs.map(e => new Date(e.ts).getTime()).sort((a,b)=>a-b);
const gaps = bt.slice(1).map((t,i)=>Math.round((t-bt[i])/60000));
const hist = {}; for (const g of gaps) hist[g] = (hist[g]||0)+1;
console.log('\n== 背景过渡行 ==');
console.log('条数', bgs.length, '首条', bgs[0]?.ts, '末条', bgs.at(-1)?.ts);
console.log('间隔直方图(分钟):', JSON.stringify(hist));
console.log('最近5条:', bgs.slice(-5).map(e=>e.ts).join(' '));

// ---- obs ----
console.log('\n== 观测流 ==');
const kinds = {}; for (const o of obs) kinds[o.kind] = (kinds[o.kind]||0)+1;
console.log('总行', obs.length, '| kinds:', JSON.stringify(kinds));
const cal = new Set(obs.filter(o=>o.kind==='calendar_day_count').map(o=>o.ref));
const sc = new Set(obs.filter(o=>o.kind==='scene_state').map(o=>o.ref));
console.log('calendar 桶', cal.size, '| scene 桶', sc.size);
const srcTime = obs.filter(o=>o.srcTime !== undefined);
console.log('srcTime 条数', srcTime.length, '| stale_source 条数', obs.filter(o=>o.kind==='stale_source').length);
const dst = srcTime.map(o=>o.srcTime).sort();
console.log('srcTime 范围', dst[0], '→', dst.at(-1));
const lsCal = obs.filter(o=>o.kind==='calendar_day_count').at(-1);
const lsSc = obs.filter(o=>o.kind==='scene_state').at(-1);
console.log('last calendar:', JSON.stringify(lsCal));
console.log('last scene:  ', JSON.stringify(lsSc));

// ---- turn ----
console.log('\n== context-ledger model 行（真 turn）==');
const mm = led.filter(x => x.v===1 && x.m);
console.log('总 model 行', mm.length);
const fmt = (n) => { const d = new Date(n); const p = (x)=>String(x).padStart(2,'0'); return `${d.getFullYear()}-${p(d.getMonth()+1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`; };
const last10 = mm.slice(-10);
for (const x of last10) console.log(' ', fmt(x.t), 'out=' + x.out, 'session=' + String(x.s).slice(0,8));
console.log('最近6次间隔(秒):');
const l6 = mm.slice(-7);
for (let i=1;i<l6.length;i++) console.log(' ', fmt(l6[i-1].t), '→', fmt(l6[i].t), '=', Math.round((l6[i].t-l6[i-1].t)/1000) + 's');
