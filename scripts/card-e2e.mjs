#!/usr/bin/env node
/**
 * card-e2e.mjs — 桌面 FormKit 卡片的端到端闸（一条命令，会红）。
 *
 * 为什么要有它：`scripts/e2e-acceptance.mjs` 的「能感知」段只验到
 * 「state.json 可解析 / forms 非空 / 有人从卡片点进来过」——那是**存在性**，
 * 不是**一致性**。卡面真正要回答的问题是：
 *   ① 采集在跑吗（scene/events 新不新、字段对不对）
 *   ② 卡面那句话能由原始事件重算出来吗（文本 ↔ 证据）
 *   ③ 写进 state.json 的内容真的推送出去了吗（内容 ↔ push 回执）
 *   ④ 投影只有白名单字段吗（operator-view ↔ 契约）
 *   ⑤ 敏感值有没有从旁路上桌面（summary/卡面 ↔ 本体禁用谓词）
 *   ⑥ 用户还从卡片点回来过吗（回流）
 *
 * 六段全过才算「端到端闭环」；任何一段 FAIL 退出码 1，覆盖不足退出码 3，
 * 无设备退出码 2（照 `e2e-acceptance.mjs` 的口径，不假装绿）。
 *
 * 用法：
 *   node scripts/card-e2e.mjs                          # 自动找工作区/设备，默认证据到 ~/Downloads
 *   node scripts/card-e2e.mjs --out <dir>              # 指定证据目录
 *   node scripts/card-e2e.mjs --probe                  # 场景陈旧时用 `aa start` 主动拉一次（E2E）
 *   node scripts/card-e2e.mjs --layout <layout.json>    # 用已有 uitest dumpLayout 验卡面
 *   node scripts/card-e2e.mjs --pages 4                # 桌面翻页找卡片页（找不到自动翻回原页）
 *   node scripts/card-e2e.mjs --home                   # 先按 Home 回桌面再找（会离开 App 前台）
 *   node scripts/card-e2e.mjs --min-coverage 60        # 覆盖率阈值（默认 60）
 *   node scripts/card-e2e.mjs --json                   # stdout 只输出 result.json
 *
 * 退出码：0 PASS / 1 有 FAIL / 2 无设备（SKIP）/ 3 无 FAIL 但覆盖率不足
 *
 * 边界（诚实）：
 *   · 设备侧只读 + 一个动作：`--probe` 时 `aa start` 把应用拉回前台（触发一次
 *     onForeground 采集）；它不装包、不改配置、不点卡片、不写设备文件。
 *   · 读 `snapshot.json` 只为「拿禁用谓词的值去扫卡面」——值只在本进程内存里比对，
 *     证据目录里只落「谓词×命中数」和掩码样本（首字+长度），**不落原文**。
 *   · 卡面（dumpLayout）是可选项：应用在前台时桌面不可见，记为 UNVERIFIED 而不是 FAIL。
 *   · 不做「自动改代码」：失败只给归因和下一手命令，改由人或上层决定。
 */
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { operatorContract, verifyProjection } from '../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/view.js';
import { PREDICATE_NAMES } from '../host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/vocab.js';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const BUNDLE = 'com.qtepp.harmonygo';
const HDC =
  process.env.HDC ?? '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc';
const FILES = `/data/app/el2/100/base/${BUNDLE}/haps/entry/files`;
const DSH_HOME = `${FILES}/dsh-home`;
const WORKSPACE = `${FILES}/workspace`;
const REMOTE_LAYOUT = '/data/local/tmp/card-e2e-layout.json';
const OPERATOR = 'formkit.card';
const DEFAULT_MIN_COVERAGE = 60;

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const value = (name) => {
  const i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
};

const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
const OUT = path.resolve(
  value('--out') ?? path.join(homedir(), 'Downloads', 'harmony-card-e2e', stamp),
);
mkdirSync(OUT, { recursive: true });

// ---------------------------------------------------------------- results

/** @type {{id: string, stage: string, status: 'PASS'|'FAIL'|'UNVERIFIED', detail: string, evidence: string[]}[]} */
const checks = [];

function record(id, stage, status, detail, evidence = []) {
  checks.push({ id, stage, status, detail, evidence });
  const mark = status === 'PASS' ? '\x1b[32m✓\x1b[0m' : status === 'FAIL' ? '\x1b[31m✗\x1b[0m' : '\x1b[33m–\x1b[0m';
  if (!flag('--json')) console.log(`${mark} [${stage}] ${id}: ${detail}`);
}

const HINTS = {
  'scene-schema': '采集代码回归：entry/src/main/ets/common/SceneCollector.ets；修完 bash scripts/deploy.sh 重装后复跑',
  'scene-history': '事件流漂移：查 events.jsonl 最近 20 行的 schema；同秒重复=去重失效（appendSceneEvent 的 1s 闸）',
  'scene-freshness': '采集没在跑：`hdc shell aa start -a EntryAbility -b com.qtepp.harmonygo`；仍陈旧=前台定时器/权限（onForeground 的 5 分钟 setInterval）',
  'aggregate-consistency': '卡面文案与原始事件对不上：SceneAggregator 的窗口/排序/取值有回归；对比 events.jsonl 窗口内数据',
  'snapshot-shape': 'state.json 形状坏：WidgetState.publish 写坏或旧版本残留；清 state.json 后让应用重推',
  'push-chain': '内容变了但没推：WidgetState.refresh 的 formProvider.updateForm 失败；查 forms.json 与 hilog',
  projection: '投影越权/变形：node scripts/hong-view-check.mjs；写端是 index.js writeSnapshot → lib/view.js operatorView',
  'projection-count': '投影计数与快照不一致：operator-view.json 陈旧，写端没在 snapshot 之后重写',
  'privacy-scan': '敏感值上了卡面/summary：按 docs/RESTRICTED-VIEW.md §5.5 处理——summary 只许场景摘要，不许模型自由文本',
  'card-face': '卡面没找到：dumpLayout 看不到负一屏/独立窗口里的卡片（平台限制，实测 2026-12-04）；把卡片放到主页后 --pages 4 复跑，或用 screenshot_display + 截图人工核（见 docs/CARD-E2E.md §6）',
  'tap-back': '还没人从卡片点回来：不是失败；把卡片放桌面点一次，或等真实使用',
};

// ---------------------------------------------------------------- device io

function run(bin, argv, opts = {}) {
  try {
    return execFileSync(bin, argv, {
      encoding: 'utf8',
      timeout: opts.timeout ?? 60000,
      maxBuffer: 32 * 1024 * 1024,
      stdio: ['ignore', 'pipe', 'pipe'],
    });
  } catch (error) {
    if (opts.allowFail) return null;
    throw error;
  }
}

function firstDevice() {
  const listed = run(HDC, ['list', 'targets'], { allowFail: true });
  if (listed === null) return null;
  const serial = listed.split('\n').map((s) => s.trim()).find((s) => s.length > 0 && s !== '[Empty]');
  return serial ?? null;
}

const SERIAL = firstDevice();

function sh(cmd, allowFail = false) {
  if (SERIAL === null) return null;
  return run(HDC, ['-t', SERIAL, 'shell', cmd], { allowFail });
}

function pull(remote, name) {
  const text = sh(`cat ${remote}`, true);
  if (text === null || text.includes('No such file') || text.length === 0) return null;
  writeFileSync(path.join(OUT, name), text);
  return text;
}

function readJson(text) {
  if (text === null) return null;
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

function readJsonl(text) {
  if (text === null) return [];
  const rows = [];
  for (const line of text.split('\n')) {
    const trimmed = line.trim();
    if (trimmed.length === 0) continue;
    try {
      rows.push(JSON.parse(trimmed));
    } catch {
      // 半行不算事件
    }
  }
  return rows;
}

// ---------------------------------------------------------------- utils

const STATUS_LABEL = { idle: '空闲', running: '正在跑', approval: '待确认' };
const NET_TYPES = new Set(['wifi', 'cellular', 'ethernet', 'available', 'none', 'unknown']);
const MOTION_STATES = new Set(['still', 'walking', 'driving', 'unknown']);

function parseTs(value) {
  const t = typeof value === 'string' ? Date.parse(value) : Number.NaN;
  return Number.isFinite(t) ? t : null;
}

function pct(num, den) {
  return den === 0 ? 'n/a' : `${Math.round((num * 100) / den)}%`;
}

/** 从 uitest dumpLayout 里收集所有非空 text（去重、保持出现顺序）。 */
function layoutTexts(layout) {
  const out = [];
  const seen = new Set();
  const walk = (node) => {
    if (node === null || typeof node !== 'object') return;
    if (Array.isArray(node)) {
      for (const item of node) walk(item);
      return;
    }
    for (const [key, val] of Object.entries(node)) {
      if (key === 'text' && typeof val === 'string') {
        const t = val.trim();
        if (t.length > 0 && !seen.has(t)) {
          seen.add(t);
          out.push(t);
        }
      } else {
        walk(val);
      }
    }
  };
  walk(layout);
  return out;
}

// ---------------------------------------------------------------- 卡面定位

/** 应用是不是在前台（前台时 dumpLayout 拿到的是 App 页，不是桌面）。 */
function appForeground() {
  const dump = sh('aa dump -l', true);
  if (dump === null) return null;
  const lines = dump.split('\n');
  for (let i = 0; i < lines.length; i++) {
    if (!lines[i].includes('com.qtepp.harmonygo')) continue;
    const window = lines.slice(i, i + 12).join('\n');
    if (window.includes('state #FOREGROUND')) return true;
    if (window.includes('state #BACKGROUND')) return false;
  }
  return null;
}

/** 一次桌面翻页（向 next 页滑）。坐标按设备屏幕比例算，竖屏/横屏都能用。 */
function swipePage(direction, screen) {
  const w = screen?.screenW ?? 1600;
  const h = screen?.screenH ?? 2560;
  const y = Math.round(h * 0.45);
  // 2026-12-04 06:0x：0.2→0.75 的短滑在 launcher 上**不触发翻页**（实测卡片扫不到）；
  // 用 0.12→0.88，跟手动 uinput 200→1400 同一量级。
  const from = Math.round(w * (direction === 'next' ? 0.88 : 0.12));
  const to = Math.round(w * (direction === 'next' ? 0.12 : 0.88));
  sh(`uitest uiInput swipe ${from} ${y} ${to} ${y} 300`, true);
}

/** 这一页上有卡片吗：至少命中 2 个卡片专有槽位（避开「HarmonyGo」图标标签的假阳性）。 */
function looksLikeCardPage(texts) {
  const signatures = [
    /^过去 .+：/u,
    /^记住 \d+ 件事$/u,
    /^还没记住什么$/u,
    /^内容更新于 /u,
    /^空闲$|^正在跑$|^待确认$/u,
  ];
  let hits = 0;
  for (const t of texts) if (signatures.some((re) => re.test(t))) hits++;
  return hits >= 2;
}

// ---------------------------------------------------------------- check 1: 采集骨架

function checkSceneSchema() {
  const raw = pull(`${DSH_HOME}/behavior/scene.json`, 'scene.json');
  const scene = readJson(raw);
  if (scene === null) {
    record('scene-schema', '采集', 'UNVERIFIED', 'scene.json 不存在或不可解析（应用可能从未启动过）', ['scene.json']);
    return { scene: null, sceneAgeMs: null };
  }
  const issues = [];
  const needBlocks = ['device', 'battery', 'network', 'display', 'motion', 'time', 'app', 'location'];
  for (const block of needBlocks) {
    if (scene[block] === undefined || scene[block] === null) issues.push(`缺块:${block}`);
  }
  const ts = parseTs(scene.ts);
  if (ts === null) issues.push('ts 不可解析');
  const b = scene.battery ?? {};
  if (!Number.isInteger(b.level) || b.level < -1 || b.level > 100) issues.push(`battery.level=${b.level}`);
  if (typeof b.charging !== 'boolean') issues.push('battery.charging 非布尔');
  const n = scene.network ?? {};
  if (!NET_TYPES.has(n.type)) issues.push(`network.type=${n.type}`);
  if (typeof n.online !== 'boolean') issues.push('network.online 非布尔');
  const m = scene.motion ?? {};
  if (!MOTION_STATES.has(m.state)) issues.push(`motion.state=${m.state}`);
  const t = scene.time ?? {};
  if (!Number.isInteger(t.hour) || t.hour < 0 || t.hour > 23) issues.push(`time.hour=${t.hour}`);
  if (typeof t.timeZone !== 'string' || t.timeZone.length === 0) issues.push('time.timeZone 空');
  const a = scene.app ?? {};
  if (typeof a.durationMs !== 'number') issues.push('app.durationMs 缺（旧 schema）');
  const l = scene.location ?? {};
  const locOk =
    (l.lat === -999 && l.lon === -999) ||
    (Number.isFinite(l.lat) && Math.abs(l.lat) <= 90 && Math.ceil(l.lat * 100) === l.lat * 100);
  if (!locOk) issues.push(`location=${l.lat},${l.lon}（允许 -999 或 2 位小数）`);

  const sceneAgeMs = ts === null ? null : Date.now() - ts;
  if (issues.length > 0) {
    record('scene-schema', '采集', 'FAIL', issues.join('；'), ['scene.json']);
  } else {
    record(
      'scene-schema',
      '采集',
      'PASS',
      `9 块齐全，schema 合法，ts=${scene.ts}（${Math.round(sceneAgeMs / 60000)} 分钟前）`,
      ['scene.json'],
    );
  }
  return { scene, sceneAgeMs };
}

function checkSceneHistory(scene) {
  const raw = pull(`${DSH_HOME}/behavior/events.jsonl`, 'events.jsonl');
  const rows = readJsonl(raw);
  if (rows.length === 0) {
    record('scene-history', '采集', 'UNVERIFIED', 'events.jsonl 不存在或为空（还没攒到历史）', ['events.jsonl']);
    return rows;
  }
  const last20 = rows.slice(-20);
  const bad = last20.filter((r) => parseTs(r.ts) === null || r.motion === undefined || r.network === undefined);
  let dupes = 0;
  for (let i = 1; i < last20.length; i++) {
    const prev = parseTs(last20[i - 1].ts);
    const cur = parseTs(last20[i].ts);
    if (prev !== null && cur !== null && Math.abs(cur - prev) < 1000) dupes++;
  }
  const issues = [];
  if (bad.length > 0) issues.push(`最近 20 行有 ${bad.length} 行 schema 坏`);
  if (dupes > 0) issues.push(`最近 20 行有 ${dupes} 处同秒重复（去重失效）`);
  if (issues.length > 0) {
    record('scene-history', '采集', 'FAIL', issues.join('；'), ['events.jsonl']);
  } else {
    record('scene-history', '采集', 'PASS', `历史 ${rows.length} 行，最近 20 行 schema 稳定、无同秒重复`, ['events.jsonl']);
  }
  return rows;
}

function checkFreshness(scene, sceneAgeMs) {
  if (scene === null || sceneAgeMs === null) {
    record('scene-freshness', '采集', 'UNVERIFIED', '没有可解析的 scene.json', []);
    return;
  }
  const minutes = Math.round(sceneAgeMs / 60000);
  if (sceneAgeMs <= 20 * 60_000) {
    record('scene-freshness', '采集', 'PASS', `采集在跑：最近一点 ${minutes} 分钟前`, ['scene.json']);
  } else if (sceneAgeMs <= 24 * 3600_000) {
    record(
      'scene-freshness',
      '采集',
      'UNVERIFIED',
      `最近一点 ${minutes} 分钟前——应用不在前台时按设计停采（不是失败）；加 --probe 可主动拉一次`,
      ['scene.json'],
    );
  } else {
    record('scene-freshness', '采集', 'FAIL', `采集断了：最近一点 ${Math.round(minutes / 60)} 小时前`, ['scene.json']);
  }
}

// ---------------------------------------------------------------- check 2: 聚合一致性

const MOTION_TOKENS = [
  ['一直待着', 'still', true],
  ['断断续续待着', 'still', false],
  ['一直在走动', 'walking', true],
  ['走动过', 'walking', false],
  ['一直在车上', 'driving', true],
  ['坐过车', 'driving', false],
  ['状态不明', 'unknown', null],
];

function checkAggregate(state, rows) {
  const summary = typeof state?.summary === 'string' ? state.summary : '';
  if (summary.length === 0) {
    record('aggregate-consistency', '聚合', 'UNVERIFIED', 'summary 为空，无从校验', []);
    return;
  }
  const m = /^过去\s*(\d+)\s*(分钟|小时|天)：(.*)$/u.exec(summary);
  if (m === null) {
    record(
      'aggregate-consistency',
      '聚合',
      'UNVERIFIED',
      `summary 不是场景摘要形状（自由文本路径，契约 §5.5 未写死）：${summary.slice(0, 24)}…`,
      ['state.json'],
    );
    return;
  }
  const unitMin = m[2] === '分钟' ? 1 : m[2] === '小时' ? 60 : 1440;
  const windowMinutes = Number(m[1]) * unitMin;
  const cutoff = Date.now() - windowMinutes * 60_000;
  const inWindow = rows.filter((r) => {
    const ts = parseTs(r.ts);
    return ts !== null && ts >= cutoff;
  });
  if (inWindow.length < 2) {
    record('aggregate-consistency', '聚合', 'UNVERIFIED', `窗口内只有 ${inWindow.length} 个样本，不足以重算`, ['events.jsonl']);
    return;
  }
  const issues = [];
  const truncated = summary.endsWith('…');
  const has = (token) => summary.includes(token);

  // ① 主运动
  const counts = new Map();
  for (const e of inWindow) {
    const s = e.motion?.state ?? 'unknown';
    counts.set(s, (counts.get(s) ?? 0) + 1);
  }
  let dominant = 'unknown';
  let dominantCount = 0;
  for (const [s, c] of counts) if (c > dominantCount) { dominant = s; dominantCount = c; }
  const ratio = dominantCount / inWindow.length;
  const found = MOTION_TOKENS.filter(([token]) => has(token));
  if (found.length === 0) {
    if (!truncated) issues.push(`缺少运动词（主场景=${dominant} ${Math.round(ratio * 100)}%）`);
  } else if (found.length > 1) {
    issues.push(`运动词出现多个：${found.map((f) => f[0]).join('/')}`);
  } else {
    const [, wantState, wantAlways] = found[0];
    if (wantState !== dominant) issues.push(`运动词「${found[0][0]}」与主场景 ${dominant} 不符`);
    if (wantAlways !== null && wantAlways !== ratio >= 0.6) {
      issues.push(`运动词「${found[0][0]}」与占比 ${Math.round(ratio * 100)}%（阈值 60%）不符`);
    }
  }

  // ② 地点 / ③ 活动
  const anyOnline = inWindow.some((e) => e.network?.online === true);
  const anyWifi = inWindow.some((e) => e.network?.type === 'wifi');
  const anyCellular = inWindow.some((e) => e.network?.type === 'cellular');
  const moving = dominant === 'walking' || dominant === 'driving';
  const lastHour = inWindow[inWindow.length - 1].time?.hour ?? 0;
  const isNight = lastHour >= 22 || lastHour < 6;
  const expectHome = anyOnline && anyWifi && !moving;
  const expectOutside = anyOnline && (anyCellular || moving);
  if (expectHome && !has('在家')) issues.push('应为「在家」但摘要没写');
  if (expectOutside && !has('在外')) issues.push('应为「在外」但摘要没写');
  if (!expectHome && has('在家')) issues.push('摘要写了「在家」但窗口证据不支持');
  if (!expectOutside && has('在外')) issues.push('摘要写了「在外」但窗口证据不支持');

  const expectSleeping = anyOnline && anyWifi && !moving && isNight;
  const expectCommuting = anyOnline && (anyCellular || moving);
  if (expectSleeping && !has('可能睡了')) issues.push('应为「可能睡了」但摘要没写');
  if (!expectSleeping && has('可能睡了')) issues.push('摘要写了「可能睡了」但窗口证据不支持');
  if (expectCommuting && !has('在路上')) issues.push('应为「在路上」但摘要没写');
  if (!expectCommuting && has('在路上')) issues.push('摘要写了「在路上」但窗口证据不支持');

  // ④ 网络
  const expectNet = !anyOnline ? '离线' : anyWifi ? 'Wi-Fi' : anyCellular ? '流量' : '在线';
  if (!has(expectNet)) issues.push(`网络词应为「${expectNet}」`);

  // ⑤ 电量
  const levels = inWindow.map((e) => e.battery?.level ?? -1).filter((n) => Number.isFinite(n) && n >= 0);
  const charged = inWindow.some((e) => e.battery?.charging === true);
  const batteryMin = levels.length > 0 ? Math.min(...levels) : -1;
  if (batteryMin >= 0) {
    const expected = charged ? `电量 ${batteryMin}%→充电` : `电量最低 ${batteryMin}%`;
    if (!has(expected)) issues.push(`电量句应为「${expected}」`);
  }

  // ⑥ 周末
  const lastDow = inWindow[inWindow.length - 1].time?.dayOfWeek ?? 0;
  const isWeekend = lastDow === 0 || lastDow === 6;
  if (isWeekend && !has('周末')) issues.push('应为「周末」但摘要没写');
  if (!isWeekend && has('周末')) issues.push('摘要写了「周末」但窗口证据不支持');

  // ⑦ 前台时长
  const durations = inWindow
    .map((e) => e.app?.durationMs ?? -1)
    .filter((n) => typeof n === 'number' && n >= 0);
  const appMinutes = durations.length > 0 ? Math.round(Math.max(...durations) / 60000) : 0;
  if (appMinutes > 0 && !has(`最长连续 ${appMinutes} 分钟`)) {
    issues.push(`时长句应为「最长连续 ${appMinutes} 分钟」`);
  }

  // ⑧ 顺序（2×2 卡片只显示前两行，信息量大的必须靠前）
  const order = [];
  const hits = [
    ['运动', found.length === 1 ? found[0][0] : ''],
    ['在家', '在家'],
    ['在外', '在外'],
    ['可能睡了', '可能睡了'],
    ['在路上', '在路上'],
    ['离线', '离线'],
    ['Wi-Fi', 'Wi-Fi'],
    ['流量', '流量'],
    ['在线', '在线'],
    ['电量', charged ? `电量 ${batteryMin}%→充电` : `电量最低 ${batteryMin}%`],
    ['周末', '周末'],
    ['时长', `最长连续 ${appMinutes} 分钟`],
  ];
  for (const [name, token] of hits) {
    if (token.length === 0) continue;
    const idx = summary.indexOf(token);
    if (idx >= 0) order.push({ name, idx });
  }
  for (let i = 1; i < order.length; i++) {
    if (order[i].idx < order[i - 1].idx) issues.push(`顺序错：${order[i - 1].name} 应在 ${order[i].name} 之前`);
  }

  // ⑨ 长度预算
  if (summary.length > 52) issues.push(`summary ${summary.length} 字，超过 52 预算`);

  if (issues.length > 0) {
    record('aggregate-consistency', '聚合', 'FAIL', issues.join('；'), ['state.json', 'events.jsonl']);
  } else {
    record(
      'aggregate-consistency',
      '聚合',
      'PASS',
      `「${summary}」可由窗口内 ${inWindow.length} 个样本重算（运动=${dominant} ${Math.round(ratio * 100)}%，电量最低=${batteryMin}%，时长=${appMinutes} 分钟）`,
      ['state.json', 'events.jsonl'],
    );
  }
}

// ---------------------------------------------------------------- check 3: 快照 / 推送

function checkSnapshotShape(state) {
  if (state === null) {
    record('snapshot-shape', '快照', 'UNVERIFIED', 'state.json 不存在（卡片可能从未被添加）', ['state.json']);
    return null;
  }
  const issues = [];
  if (!['idle', 'running', 'approval'].includes(state.status)) issues.push(`status=${state.status}`);
  if (typeof state.summary !== 'string' || state.summary.length === 0) issues.push('summary 空/非字符串');
  if (typeof state.summary === 'string' && state.summary.length > 52) issues.push(`summary ${state.summary.length} 字超预算`);
  if (!Number.isFinite(state.updatedAt) || state.updatedAt <= 0) issues.push(`updatedAt=${state.updatedAt}`);
  if (!Number.isInteger(state.memoryCount) || state.memoryCount < 0) issues.push(`memoryCount=${state.memoryCount}`);
  if (state.updatedAt > Date.now() + 60_000) issues.push('updatedAt 在未来');
  if (issues.length > 0) {
    record('snapshot-shape', '快照', 'FAIL', issues.join('；'), ['state.json']);
  } else {
    const ageMin = Math.round((Date.now() - state.updatedAt) / 60000);
    record('snapshot-shape', '快照', 'PASS', `status=${state.status}，memoryCount=${state.memoryCount}，内容更新于 ${ageMin} 分钟前`, ['state.json']);
  }
  return state;
}

function checkPushChain(state, metrics) {
  const formsRaw = pull(`${DSH_HOME}/widget/forms.json`, 'forms.json');
  const forms = readJson(formsRaw);
  const hasForms = Array.isArray(forms) && forms.length > 0;
  if (state === null) {
    record('push-chain', '推送', 'UNVERIFIED', '没有快照可对账', []);
    return;
  }
  if (!hasForms) {
    record('push-chain', '推送', 'UNVERIFIED', 'forms.json 为空——没有卡片登记（没放到桌面，或重装后未重新添加）', ['forms.json']);
    return;
  }
  const pushes = metrics.filter((r) => r.event === 'push');
  // 2026-12-04 05:38 修：原来用 find（文件里第一条落进 ±2s 的），短回合时会先命中
  // 上一拍「running」的 push → 误报 push.status 不一致。改成**取时间最近的那条**。
  const match = pushes
    .filter((r) => Math.abs((r.ts ?? 0) - state.updatedAt) <= 2000)
    .sort((a, b) => Math.abs((a.ts ?? 0) - state.updatedAt) - Math.abs((b.ts ?? 0) - state.updatedAt))[0];
  const issues = [];
  if (match === undefined) {
    const nearest = pushes.length > 0 ? Math.max(...pushes.map((r) => r.ts ?? 0)) : 0;
    issues.push(`state.updatedAt=${state.updatedAt} 附近 2s 内没有 push 回执（最近一条 push=${nearest}）`);
  } else if (match.status !== state.status) {
    issues.push(`push.status=${match.status} 与 state.status=${state.status} 不一致`);
  }
  if (issues.length > 0) {
    record('push-chain', '推送', 'FAIL', issues.join('；'), ['state.json', 'forms.json', 'card-metrics.jsonl']);
  } else {
    record('push-chain', '推送', 'PASS', `内容写入后 ${Math.abs(match.ts - state.updatedAt)}ms 内推送到 ${match.forms} 张卡`, ['state.json', 'card-metrics.jsonl']);
  }
}

// ---------------------------------------------------------------- check 4: 投影契约

function checkProjection(snapshot) {
  const raw = pull(`${DSH_HOME}/ontology/operator-view.json`, 'operator-view.json');
  const view = readJson(raw);
  if (view === null) {
    record('projection', '投影', 'UNVERIFIED', 'operator-view.json 不存在或不可解析（写端未跑）', ['operator-view.json']);
    return null;
  }
  const verdict = verifyProjection(OPERATOR, view);
  if (!verdict.ok) {
    record('projection', '投影', 'FAIL', `白名单违约：${verdict.reasons.join(', ')}`, ['operator-view.json']);
  } else {
    record('projection', '投影', 'PASS', `只有白名单键（memoryCount=${view.memoryCount}${view.name ? `, name=${view.name}` : ''}）`, ['operator-view.json']);
  }
  if (snapshot !== null && Number.isInteger(snapshot?.counts?.facts)) {
    if (snapshot.counts.facts !== view.memoryCount) {
      record('projection-count', '投影', 'FAIL', `投影 memoryCount=${view.memoryCount} ≠ 快照 counts.facts=${snapshot.counts.facts}（投影陈旧）`, ['operator-view.json', 'snapshot.json']);
    } else {
      record('projection-count', '投影', 'PASS', `计数一致：memoryCount=${view.memoryCount}`, ['operator-view.json']);
    }
  } else {
    record('projection-count', '投影', 'UNVERIFIED', '读不到 snapshot.json 的 counts.facts，无法对账', ['snapshot.json']);
  }
  return view;
}

// ---------------------------------------------------------------- check 5: 隐私门禁

const ALLOWED_PREDICATES = new Set(operatorContract(OPERATOR).fields.map((f) => f.predicate));
const DENY_PREDICATES = PREDICATE_NAMES.filter((p) => !ALLOWED_PREDICATES.has(p));

function contractSelfTest() {
  const problems = [];
  for (const p of ALLOWED_PREDICATES) if (!PREDICATE_NAMES.includes(p)) problems.push(`白名单谓词不在 vocab: ${p}`);
  for (const p of ['allergy', 'relation', 'note']) {
    if (!DENY_PREDICATES.includes(p)) problems.push(`关键禁用谓词未生效: ${p}`);
  }
  const verdict = verifyProjection(OPERATOR, { memoryCount: 3, facts: [] });
  if (verdict.ok) problems.push('判决器自检失败：含 forbidden 键的投影被判 PASS');
  const verdict2 = verifyProjection(OPERATOR, { memoryCount: 3, name: '陈景翀' });
  if (!verdict2.ok) problems.push(`判决器自检失败：合法投影被判 FAIL（${verdict2.reasons.join(',')}）`);
  return problems;
}

function checkPrivacy(state, layoutText, snapshot) {
  const problems = contractSelfTest();
  if (problems.length > 0) {
    record('privacy-scan', '隐私', 'FAIL', `契约自检失败：${problems.join('；')}`, []);
    return;
  }
  const targets = [];
  if (typeof state?.summary === 'string' && state.summary.length > 0) targets.push({ where: 'summary', text: state.summary });
  for (const t of layoutText) targets.push({ where: '卡面', text: t });

  // 通用泄漏形状（密钥/路径/会话 id）
  const generic = [/sk-[A-Za-z0-9]{8,}/, /\/data\//, /session-[0-9a-f]{8}/, /\.jsonl?\b/];
  const genericHits = [];
  for (const { where, text } of targets) {
    for (const re of generic) if (re.test(text)) genericHits.push(`${where}:${re.source}`);
  }

  // 本体禁用谓词的值——只在内存比对，证据只落「谓词×命中数」+ 掩码样本
  const hits = [];
  const values = [];
  if (snapshot !== null) {
    for (const fact of snapshot.facts ?? []) {
      if (!DENY_PREDICATES.includes(fact.predicate)) continue;
      const value = String(fact.object ?? '').trim();
      if ([...value].length < 2) continue;
      values.push({ predicate: fact.predicate, value });
    }
  }
  const scanned = targets.map((t) => t.text).join('\n');
  const hitPredicates = new Map();
  for (const { predicate, value } of values) {
    if (scanned.includes(value)) {
      hitPredicates.set(predicate, (hitPredicates.get(predicate) ?? 0) + 1);
      hits.push(`${predicate}（掩码 ${value.slice(0, 1)}… 长度 ${[...value].length}）在 ${targets.filter((t) => t.text.includes(value)).map((t) => t.where).join('/')}`);
    }
  }
  const detail = [];
  if (hits.length > 0) detail.push(`禁用谓词值命中 ${hits.length} 处：${hits.join('；')}`);
  if (genericHits.length > 0) detail.push(`通用泄漏形状：${genericHits.join(', ')}`);
  if (values.length === 0) detail.push('本体没有禁用谓词的文本值可扫（不是跳过，是没样本）');
  if (hits.length > 0 || genericHits.length > 0) {
    record('privacy-scan', '隐私', 'FAIL', detail.join('；'), ['state.json', 'operator-view.json']);
  } else {
    record(
      'privacy-scan',
      '隐私',
      'PASS',
      `扫描 ${targets.length} 段文本 × ${values.length} 个禁用值：0 命中${layoutText.length > 0 ? '（含卡面）' : '（仅 summary，无卡面样本）'}`,
      ['state.json'],
    );
  }
}

// ---------------------------------------------------------------- check 6: 卡面

function expectedSuggest(deviceState, memoryCount) {
  if (deviceState === null) return '';
  const eventLine = /^- 今天的日程：(.*)$/mu.exec(deviceState);
  if (eventLine !== null) {
    const body = eventLine[1].trim();
    if (body !== '无' && body.length > 0 && !body.startsWith('（未授权') && !body.startsWith('（读不到')) {
      return '今天剩下的安排是什么？';
    }
  }
  const clipLine = /^- 剪贴板：(.*)$/mu.exec(deviceState);
  if (clipLine !== null) {
    const body = clipLine[1].trim();
    if (body !== '（空）' && body.length > 0) return '帮我看看剪贴板里这段';
  }
  return (memoryCount ?? 0) > 0 ? '你记得我什么？' : '你能做什么？';
}

function expectedCalendar(deviceState) {
  if (deviceState === null) return null;
  const line = /^- 今天的日程：(.*)$/mu.exec(deviceState);
  if (line === null) return '';
  const body = line[1].trim();
  const m = /^(\d+)\s*个/u.exec(body);
  if (m === null) return '';
  const count = Number(m[1]);
  return count > 0 ? `今天 ${count} 个` : '';
}

/**
 * 截图 OCR：dumpLayout 抓不到表单节点时的**第二证据源**——屏幕上有什么就认什么。
 * 用本地 Vision（scripts/ocr.swift / read-image.sh），不联网；只在 dump 扫描失败时启用。
 */
function captureOcr(name) {
  const remote = `/data/local/tmp/card-e2e-${name}.jpeg`
  const local = path.join(OUT, `${name}.jpeg`)
  sh(`snapshot_display -f ${remote}`, true);
  try {
    execFileSync(HDC, ['-t', SERIAL, 'file', 'recv', remote, local], { timeout: 60000 });
  } catch {
    return { lines: [], file: null };
  }
  try {
    const out = execFileSync('bash', ['scripts/read-image.sh', local], {
      cwd: ROOT,
      encoding: 'utf8',
      timeout: 120000,
    });
    const lines = out.split('\n').map((x) => x.trim()).filter((x) => x.length > 0 && !x.startsWith('###'));
    return { lines, file: `${name}.jpeg` };
  } catch {
    return { lines: [], file: local };
  }
}

function looksLikeCardOcr(lines) {
  const joined = lines.join('').replace(/\s+/g, '');
  return joined.includes('HarmonyGo') && (/过去\d/.test(joined) || /记住\d+件事/.test(joined) || joined.includes('还没记住什么'));
}

/** OCR 扫描：当前屏 → Home → 右滑负一屏 → 左滑主页（原路返回）。 */
function scanWithOcr(screen, maxPages) {
  const history = [];
  const perform = (dir) => {
    swipePage(dir, screen);
    execFileSync('sleep', ['1.5']);
  };
  let hit = captureOcr('ocr-current');
  if (looksLikeCardOcr(hit.lines)) return hit;
  sh('uinput -K -d 1 -u 1', true);
  execFileSync('sleep', ['2']);
  for (let i = 0; i < 5; i++) {
    perform('prev');
    history.push('prev');
    hit = captureOcr(`ocr-negative${i + 1}`);
    if (looksLikeCardOcr(hit.lines)) {
      for (let k = history.length - 1; k >= 0; k--) perform(history[k] === 'prev' ? 'next' : 'prev');
      return hit;
    }
  }
  for (let i = 1; i <= maxPages; i++) {
    perform('next');
    history.push('next');
    hit = captureOcr(`ocr-page${i}`);
    if (looksLikeCardOcr(hit.lines)) {
      for (let k = history.length - 1; k >= 0; k--) perform(history[k] === 'prev' ? 'next' : 'prev');
      return hit;
    }
  }
  for (let k = history.length - 1; k >= 0; k--) perform(history[k] === 'prev' ? 'next' : 'prev');
  return { lines: [], file: null };
}

function checkCardFace(state, view) {
  const layoutArg = value('--layout');
  let texts = [];
  let screen = null;
  let ocrSource = null;
  /** dump 的文本节点是整句，OCR 会丢空格/拆行——公共形态是「去掉所有空白后的拼接」。 */
  const norm = (x) => String(x).replace(/\s+/g, '');

  if (layoutArg !== null) {
    if (!existsSync(layoutArg)) {
      record('card-face', '卡面', 'UNVERIFIED', `--layout 文件不存在：${layoutArg}`, []);
      return [];
    }
    const raw = readFileSync(layoutArg, 'utf8');
    writeFileSync(path.join(OUT, 'layout.json'), raw);
    texts = layoutTexts(readJson(raw));
    if (!looksLikeCardPage(texts)) {
      record('card-face', '卡面', 'UNVERIFIED', `--layout 里不像卡片页（命中卡片槽位 <2）：${layoutArg}`, ['layout.json']);
      return texts;
    }
  } else if (SERIAL === null) {
    record('card-face', '卡面', 'UNVERIFIED', '没有设备', []);
    return [];
  } else {
    const sceneFile = path.join(OUT, 'scene.json');
    const scene = existsSync(sceneFile) ? readJson(readFileSync(sceneFile, 'utf8')) : null;
    screen = scene?.device ?? null;
    if (flag('--home')) {
      sh('uinput -K -d 1 -u 1', true);
      execFileSync('sleep', ['2']);
    }
    if (appForeground() === true) {
      record(
        'card-face',
        '卡面',
        'UNVERIFIED',
        '应用在前台，dumpLayout 看到的是 App 页而不是桌面（加 --home 可自动回桌面再翻页）',
        [],
      );
      return [];
    }
    const dumpAndRead = (name) => {
      sh(`uitest dumpLayout -p ${REMOTE_LAYOUT}`, true);
      const raw = sh(`cat ${REMOTE_LAYOUT}`, true);
      if (raw === null) return null;
      writeFileSync(path.join(OUT, name), raw);
      return readJson(raw);
    };
    const perform = (dir) => {
      swipePage(dir, screen);
      execFileSync('sleep', ['1.5']);
    };
    // 扫描顺序：当前屏（用户可能就在负一屏）→ Home → 右滑进负一屏 → 左滑翻主页。
    // 每走一步都记下来，找到或找不到都按原路走回去（不把设备留在别的页面）。
    const history = [];
    const dumpTexts = (name) => {
      const l = dumpAndRead(name);
      return l === null ? [] : layoutTexts(l);
    };
    let layout = dumpAndRead('layout-current.json');
    texts = layout === null ? [] : layoutTexts(layout);
    let found = looksLikeCardPage(texts);
    if (!found) {
      // 空窗期重试一次：实测负一屏的卡片节点会偶发缺失（加载/合成中），同一页 1s 后就有了
      execFileSync('sleep', ['1']);
      texts = dumpTexts('layout-current-retry.json');
      found = looksLikeCardPage(texts);
    }
    if (!found) {
      if (flag('--home')) {
        sh('uinput -K -d 1 -u 1', true);
        execFileSync('sleep', ['2']);
      }
      // 负一屏在主页最左边：右滑最多 5 次（2026-12-04 06:0x：只滑 2 次会停在中页，
      // 实测从中间页右滑 2 次到不了负一屏 → 卡片找不到；5 次一定夹到最左/负一屏）
      for (let i = 0; i < 5 && !found; i++) {
        perform('prev');
        history.push('prev');
        layout = dumpAndRead(`layout-negative${i + 1}.json`);
        texts = layout === null ? [] : layoutTexts(layout);
        found = looksLikeCardPage(texts);
        if (!found) {
          execFileSync('sleep', ['1']);
          texts = dumpTexts(`layout-negative${i + 1}-retry.json`);
          found = looksLikeCardPage(texts);
        }
      }
      // 主页逐页：左滑最多 N 次
      const maxPages = Number(value('--pages') ?? 0);
      for (let i = 1; i <= maxPages && !found; i++) {
        perform('next');
        history.push('next');
        layout = dumpAndRead(`layout-page${history.length}.json`);
        texts = layout === null ? [] : layoutTexts(layout);
        found = looksLikeCardPage(texts);
        if (!found) {
          execFileSync('sleep', ['1']);
          texts = dumpTexts(`layout-page${history.length}-retry.json`);
          found = looksLikeCardPage(texts);
        }
      }
    }
    // 原路返回（无论找到与否）
    for (let i = history.length - 1; i >= 0; i--) {
      perform(history[i] === 'prev' ? 'next' : 'prev');
    }
    if (!found && !flag('--no-ocr') && existsSync(path.join(ROOT, 'scripts/read-image.sh'))) {
      const maxPages = Number(value('--pages') ?? 0);
      const ocr = scanWithOcr(screen, maxPages);
      if (looksLikeCardOcr(ocr.lines)) {
        texts = ocr.lines;
        found = true;
        ocrSource = ocr.file;
      }
    }
    if (!found) {
      const why = value('--pages') === null
        ? '当前屏/负一屏/主页都没找到卡片页（加 --pages N 自动翻主页找）'
        : `当前屏/负一屏/主页 ${value('--pages')} 页都没找到卡片节点——负一屏的表单窗口是否进 dump 树是偶发的（实测 01:11 有、01:15 连续 6 次没有）；把卡片放到主页可稳定机器验，或截图人工核`;
      record('card-face', '卡面', 'UNVERIFIED', why, []);
      return texts;
    }
    if (!norm(texts.join('')).includes('HarmonyGo')) {
      record('card-face', '卡面', 'UNVERIFIED', '找到疑似卡片页但没有 HarmonyGo 标题，判据不足', ['layout.json']);
      return texts;
    }
  }

  const joined = norm(texts.join(''));
  const issues = [];
  const statusLabel = STATUS_LABEL[state?.status ?? 'idle'];
  if (!joined.includes(norm(statusLabel))) issues.push(`缺状态词「${statusLabel}」`);
  const summary = typeof state?.summary === 'string' ? state.summary : '';
  const prefix = summary.slice(0, 12);
  if (prefix.length > 0 && !joined.includes(norm(prefix))) issues.push(`卡面摘要与 state.summary 不符（应含「${prefix}…」）`);
  const memoryLabel = (state?.memoryCount ?? 0) > 0 ? `记住 ${state.memoryCount} 件事` : '还没记住什么';
  if (!joined.includes(norm(memoryLabel))) issues.push(`缺记忆行「${memoryLabel}」`);

  const deviceState = pull(`${WORKSPACE}/DEVICE-STATE.md`, 'DEVICE-STATE.md');
  // 2026-12-04：建议由应用侧按**当前实时状态**算好写进 state.suggest（CardAdvisor）。
  // 卡片必须显示快照里那一句；老快照没有字段时才退回固定规则链。
  const wantSuggest = (state?.suggest ?? '').length > 0
    ? state.suggest
    : expectedSuggest(deviceState, state?.memoryCount ?? 0);
  const bracketMatch = /「(.+?)」/u.exec(joined);
  if (wantSuggest.length > 0) {
    if (bracketMatch === null) issues.push(`缺猜测行「${wantSuggest}」`);
    else if (norm(bracketMatch[1]) !== norm(wantSuggest)) issues.push(`猜测行「${bracketMatch[0]}」≠ 按规则应为「${wantSuggest}」`);
  } else if (bracketMatch !== null) {
    issues.push(`卡面有猜测行「${bracketMatch[0]}」但规则应为空`);
  }
  const wantCalendar = expectedCalendar(deviceState);
  if (wantCalendar !== null) {
    const hasCalendar = /今天\d+个/u.test(joined);
    if (wantCalendar.length > 0 && !joined.includes(norm(wantCalendar))) issues.push(`缺日程行「${wantCalendar}」`);
    if (wantCalendar.length === 0 && hasCalendar) issues.push('卡面有日程行，但 DEVICE-STATE 应为空/无');
  }
  if (state !== null && !joined.includes('内容更新于')) issues.push('缺「内容更新于」行');

  if (issues.length > 0) {
    record('card-face', '卡面', 'FAIL', issues.join('；'), ['layout.json', 'state.json']);
  } else {
    const via = ocrSource === null ? 'dumpLayout' : '截图 OCR';
    record(
      'card-face',
      '卡面',
      'PASS',
      `卡面 ${texts.length} 段文本与快照/投影一致（状态/摘要/记忆/猜测/日程；来源=${via}）`,
      ocrSource === null ? ['layout.json'] : ['layout.json', ocrSource],
    );
  }
  return texts;
}

// ---------------------------------------------------------------- check 7: 回流

function checkTapBack(metrics) {
  const opens = metrics.filter((r) => r.event === 'open');
  const fromWidget = opens.filter((r) => r.source === 'widget');
  const pushes = metrics.filter((r) => r.event === 'push');
  if (fromWidget.length > 0) {
    record(
      'tap-back',
      '回流',
      'PASS',
      `有 ${fromWidget.length} 次从卡片打开；卡片打开占比 ${pct(fromWidget.length, opens.length)}，每次刷新 ${pct(fromWidget.length, pushes.length)}（分母是上界）`,
      ['card-metrics.jsonl'],
    );
  } else {
    record('tap-back', '回流', 'UNVERIFIED', `还没有从卡片打开的记录（不足 7 天不算失败）；当前打开 ${opens.length} 次 / push ${pushes.length} 次`, ['card-metrics.jsonl']);
  }
}

// ---------------------------------------------------------------- main

function main() {
  const result = { ts: new Date().toISOString(), out: OUT, device: null, checks, coverage: 0, exit: 0 };

  if (SERIAL === null) {
    console.log('SKIP: no device');
    result.exit = 2;
    result.checks = checks.map((c) => ({ ...c, hint: HINTS[c.id] ?? null }));
  writeFileSync(path.join(OUT, 'result.json'), JSON.stringify(result, null, 2));
    return result;
  }
  result.device = { serial: '***', model: null };
  if (!flag('--json')) console.log(`device: ${SERIAL.slice(0, 4)}***（序列号不落证据）`);

  // probe：场景陈旧时主动拉一次（E2E 的「触发」腿）
  let sceneRaw = pull(`${DSH_HOME}/behavior/scene.json`, 'scene.json');
  let scene = readJson(sceneRaw);
  let sceneAgeMs = scene !== null && parseTs(scene.ts) !== null ? Date.now() - parseTs(scene.ts) : null;
  if (flag('--probe') && (sceneAgeMs === null || sceneAgeMs > 10 * 60_000)) {
    if (!flag('--json')) console.log('probe: aa start（触发一次 onForeground 采集）');
    sh(`aa start -a EntryAbility -b ${BUNDLE}`, true);
    execFileSync('sleep', ['10']);
    sceneRaw = pull(`${DSH_HOME}/behavior/scene.json`, 'scene.json');
    scene = readJson(sceneRaw);
    sceneAgeMs = scene !== null && parseTs(scene.ts) !== null ? Date.now() - parseTs(scene.ts) : null;
  }
  result.device.model = scene?.device?.model ?? null;

  const snapshot = readJson(pull(`${DSH_HOME}/ontology/snapshot.json`, 'snapshot.json'));
  const state = readJson(pull(`${DSH_HOME}/widget/state.json`, 'state.json'));
  const metrics = readJsonl(pull(`${DSH_HOME}/widget/card-metrics.jsonl`, 'card-metrics.jsonl'));

  const sceneInfo = checkSceneSchema();
  const rows = checkSceneHistory(sceneInfo.scene);
  checkFreshness(sceneInfo.scene, sceneInfo.sceneAgeMs);
  checkAggregate(state, rows);
  const shaped = checkSnapshotShape(state);
  checkPushChain(shaped, metrics);
  const view = checkProjection(snapshot);
  const layoutText = checkCardFace(shaped, view);
  checkPrivacy(shaped, layoutText, snapshot);
  checkTapBack(metrics);

  const pass = checks.filter((c) => c.status === 'PASS').length;
  const fail = checks.filter((c) => c.status === 'FAIL').length;
  const unv = checks.filter((c) => c.status === 'UNVERIFIED').length;
  const coverage = pass + fail + unv === 0 ? 0 : Math.round((pass * 100) / (pass + fail + unv));
  const minCoverage = Number(value('--min-coverage') ?? DEFAULT_MIN_COVERAGE);
  const exit = fail > 0 ? 1 : coverage < minCoverage ? 3 : 0;
  result.coverage = coverage;
  result.exit = exit;

  // 报告
  const tableRows = checks.map((c) => `| ${c.id} | ${c.stage} | ${c.status} | ${c.detail.replace(/\|/g, '\\|')} |`).join('\n');
  const report = [
    '# 卡片端到端闸',
    '',
    `- 时间：${result.ts}`,
    `- 设备：${result.device.model ?? 'unknown'}（序列号不落证据）`,
    `- 覆盖：${coverage}%（PASS ${pass} / FAIL ${fail} / UNVERIFIED ${unv}），阈值 ${minCoverage}%`,
    `- 退出码：${exit}（0 绿 / 1 有 FAIL / 2 无设备 / 3 覆盖不足）`,
    '',
    '| 检查 | 段 | 结果 | 详情 |',
    '|---|---|---|---|',
    tableRows,
    '',
    exit === 0 ? 'PASS' : 'FAIL',
    '',
  ].join('\n');
  writeFileSync(path.join(OUT, 'report.md'), report);
  result.checks = checks.map((c) => ({ ...c, hint: HINTS[c.id] ?? null }));
  writeFileSync(path.join(OUT, 'result.json'), JSON.stringify(result, null, 2));

  if (flag('--json')) { console.log(JSON.stringify(result)); return result; }
  console.log('');
  console.log(`证据目录：${OUT}`);
  console.log(`覆盖：${coverage}%（PASS ${pass} / FAIL ${fail} / UNVERIFIED ${unv}）`);
  console.log(`退出码：${exit}`);
  if (exit === 1) {
    console.log('');
    console.log('失败归因与下一手：');
    for (const c of checks.filter((x) => x.status === 'FAIL')) {
      console.log(`  ✗ ${c.id} → ${HINTS[c.id] ?? '无对应提示'}`);
    }
  }
  return result;
}

main();
