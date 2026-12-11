#!/usr/bin/env node
/**
 * HarmonyGo 端到端验收闸（非交互，一条命令，会红）。
 *
 * 为什么要有它：`scripts/acceptance.mjs` 是「隐私/传输专项」的交互式清单——每项问
 * p/f/u、默认 u、只剩 UNVERIFIED 也 exit 0，结果它从来没红过。端到端验收需要的是
 * 一个「装得上 / 跑得通 / 能感知」三段、不靠人回答、覆盖不足就不许绿的门。
 *
 *   node scripts/e2e-acceptance.mjs                    # 默认非交互；有设备跑真机项
 *   node scripts/e2e-acceptance.mjs --no-interactive   # 显式写一遍也行（默认就是非交互）
 *   node scripts/e2e-acceptance.mjs --out <dir>        # 指定证据目录
 *   node scripts/e2e-acceptance.mjs --interactive      # 手点项逐条问 p/f/u（默认不问，记 UNVERIFIED）
 *   node scripts/e2e-acceptance.mjs --min-coverage 60  # 覆盖阈值（百分比，默认 60）
 *
 * 三段口径（端到端 = 从安装到用户能看见东西，缺一段都不算端到端）：
 *   装得上（install） ：应用已安装、版本与仓库一致、API 匹配、files/payload/dsh-home 关键文件在位
 *   跑得通（run）     ：进程活着、桥端口在监听、bridge-status 一致、日志无致命错误、boot-report 自检
 *   能感知（perceive）：卡片快照/卡片注册/用户从卡片打开过、界面在且可交互、
 *                       用户可见的状态变化有机器证据、对话已落盘
 *
 * 每条检查都带 `id / 段 / 判据 / 证据路径`：判据是「程序如何判 PASS/FAIL/UNVERIFIED」的
 * 文字口径（写进 report.md 与 result.json），证据是本次证据目录里的文件名。
 *
 * 退出码（记在最后一行的 result.json / stdout / report.md 里）：
 *   0  没有 FAIL，且 coverage ≥ 阈值（默认 60%）
 *   1  至少一条 FAIL（FAIL 优先于覆盖率——红比「覆盖不足」更需要先看见）
 *   2  没有 FAIL，但 coverage < 阈值（覆盖不足，不许算绿）
 *   3  没有设备（打印 `SKIP: no device`）；hdc 不可用时同样按 3 处理
 *
 * coverage = PASS / (PASS + FAIL + UNVERIFIED)。**UNVERIFIED 计入分母但不算分子**：
 * 手点项、读不到的证据、应用不在前台，都会把覆盖率往下拉，而不是被静默算作通过。
 *
 * 证据落在 `~/Downloads/harmony-acceptance/<时间戳>/`：
 *   device.txt / bundle-dump.txt / files-listing.txt / proc.txt / proc-net-tcp.txt /
 *   bridge-status.json / bridge.log / widget-state.json / widget-forms.json /
 *   card-metrics.jsonl / sessions.txt / ui-layout.json / ui-foreground.txt /
 *   repo-expectation.json / report.md / result.json
 *
 * 边界（诚实）：
 *   · 设备侧只做只读探测。会改变设备状态的动作只有一个：**应用不在运行/不在前台时
 *     用 `aa start` 把它拉起来**，然后等 pid 与 bridge-status 都 running 再往下判（这就是
 *     「跑得通」要验的冷启动路径）。不改配置、不写工作区、不发消息、不动接收窗口。
 *   · `hdc shell` 的退出码**不是**远端命令的退出码（实测 `ls 不存在` 远端 RC=1，hdc 仍 0）。
 *     所以所有判据都读远端输出；需要远端退出码时在命令里显式 `; echo RC=$?`。
 *   · 共享设备可能被别的会话重启：采集完后若 pid 变了，会重采进程/端口/bridge 再判，
 *     避免把「别人重启了应用」误判成我们的 FAIL。
 *   · 不读 `files/node.log`（@fellow99/node-bridge 会把启动 env dump 进去，可能含密钥），
 *     只记它的存在与大小。
 *   · 不把设备序列号写进仓库或证据：脚本只用它给 hdc -t，evidence 里只留型号/形态/系统版本。
 *   · 旧的 `scripts/acceptance.mjs`（A2/K2/A1/S1/S2/S3/S4/S5/S6 隐私/传输专项）保持不动；
 *     本闸不替代它，只回答「这一版装得上、跑得通、用户能感知到东西」。
 */
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline/promises';
import { fileURLToPath } from 'node:url';

// ---------------------------------------------------------------- 常量

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const BUNDLE = 'com.qtepp.harmonygo';
const BRIDGE_PORT = 4517;
/** HostBridge 在运行时从 4518 起自选端口（4518 可能被别的功能占），最多试 4 个。 */
const HOSTBRIDGE_PORTS = [4518, 4519, 4520, 4521];
/** dsh 0.2.2-rc.5 实测 tools(39)（Python 关）/ 41（Python 开）；低于 30 说明 profile 没挂全。 */
const MIN_TOOLS = 30;
const DEFAULT_MIN_COVERAGE = 60;
const HDC =
  process.env.HDC ??
  '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc';
const FILES = `/data/app/el2/100/base/${BUNDLE}/haps/entry/files`;
const DSH_HOME = `${FILES}/dsh-home`;
const REMOTE_LAYOUT_BASE = '/data/local/tmp';

// ---------------------------------------------------------------- 参数

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const opt = (name, fallback = undefined) => {
  const i = args.indexOf(name);
  return i >= 0 && args[i + 1] !== undefined ? args[i + 1] : fallback;
};

const INTERACTIVE = flag('--interactive');
const HELP = flag('--help') || flag('-h');
const MIN_COVERAGE = (() => {
  const raw = Number(opt('--min-coverage', String(DEFAULT_MIN_COVERAGE)));
  if (!Number.isFinite(raw) || raw < 0 || raw > 100) return DEFAULT_MIN_COVERAGE / 100;
  return raw / 100;
})();

// ---------------------------------------------------------------- 输出

const LOG = [];
const say = (line = '') => {
  console.log(line);
  LOG.push(line);
};
const hdr = (line) => {
  console.log(`\n${line}`);
  LOG.push(line);
};

// ---------------------------------------------------------------- 进程/设备调用

let SERIAL = '';

function run(cmd, argv, { timeout = 30000, maxBuffer = 16 * 1024 * 1024 } = {}) {
  const r = spawnSync(cmd, argv, { encoding: 'utf8', timeout, maxBuffer });
  return {
    code: r.status ?? -1,
    out: r.stdout ?? '',
    err: r.stderr ?? '',
    error: r.error ? String(r.error.message ?? r.error) : '',
  };
}

const hdc = (...argv) => run(HDC, ['-t', SERIAL, ...argv]);
const sh = (command, opts = {}) => run(HDC, ['-t', SERIAL, 'shell', command], opts);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function detectDevice() {
  if (!fs.existsSync(HDC)) return { devices: [], reason: `找不到 hdc：${HDC}` };
  const r = run(HDC, ['list', 'targets'], { timeout: 20000 });
  const devices = (r.out || '')
    .split('\n')
    .map((s) => s.trim())
    .filter((l) => l && !/^\[?empty\]?$/i.test(l) && !/^error/i.test(l));
  return {
    devices,
    raw: (r.out || r.err || '').trim(),
    reason: devices.length ? '' : `hdc list targets → ${(r.out || r.err || '(空)').trim()}`,
  };
}

// ---------------------------------------------------------------- 结果模型

const SEGMENTS = [
  ['install', '装得上'],
  ['run', '跑得通'],
  ['perceive', '能感知'],
];
const SEGMENT_LABEL = Object.fromEntries(SEGMENTS);

const CHECKS = [];
const verdicts = new Map();

function check({ id, segment, title, criterion, manual = false }) {
  const c = { id, segment, title, criterion, manual, verdict: 'UNVERIFIED', note: '', evidence: [], detail: [] };
  CHECKS.push(c);
  return c;
}

function detail(c, line) {
  c.detail.push(line);
  say(`    · ${line}`);
}

function setVerdict(c, verdict, note = '') {
  c.verdict = verdict;
  c.note = note;
  verdicts.set(c.id, verdict);
  const suffix = note ? ` — ${note}` : '';
  say(`  ${verdict.padEnd(10)} ${c.id} ${c.title}${suffix}`);
}

// ---------------------------------------------------------------- 证据目录

let OUT_DIR = '';

function pull(remote, name) {
  const dest = path.join(OUT_DIR, name);
  const r = run(HDC, ['-t', SERIAL, 'file', 'recv', remote, dest], { timeout: 60000 });
  const ok = r.code === 0 && fs.existsSync(dest) && fs.statSync(dest).size > 0;
  if (!ok) {
    ctx.errors.push({ stage: `pull:${name}`, message: (r.err || r.out || `exit ${r.code}`).trim().slice(0, 300) });
  }
  return { ok, name, abs: dest, err: (r.err || r.out || '').trim() };
}

function writeLocal(name, text) {
  fs.writeFileSync(path.join(OUT_DIR, name), text, 'utf8');
  return name;
}

function readLocalJson(name) {
  try {
    return JSON.parse(fs.readFileSync(path.join(OUT_DIR, name), 'utf8'));
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------- 采集

const ctx = {
  info: {},
  app: {},
  repo: {},
  files: {},
  proc: {},
  net: {},
  bridge: {},
  log: {},
  widget: {},
  ui: {},
  sessions: {},
  errors: [],
};

async function collectStage(name, fn) {
  try {
    await fn();
  } catch (error) {
    const message = String(error?.message ?? error).slice(0, 500);
    ctx.errors.push({ stage: name, message });
    say(`  ! 采集失败（${name}）：${message}`);
  }
}

/** `ls -lA` 一行 → {mode, uid, gid, size, name}。 */
function parseLsLine(line) {
  const m = /^([dl-][rwxStTs-]{9}[.+]?)\s+\d+\s+(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s+(\S+)\s+(.+)$/.exec(
    line.trim(),
  );
  if (!m) return null;
  return { mode: m[1], uid: Number(m[2]), gid: Number(m[3]), size: Number(m[4]), name: m[7].split('/').pop() };
}

function parseLs(text) {
  const map = new Map();
  for (const line of text.split('\n')) {
    const e = parseLsLine(line);
    if (e) map.set(e.name, e);
  }
  return map;
}

/** /proc/net/tcp 一行 → {localAddr, port, state, uid}（只保 127.0.0.1 的监听/连接）。 */
function parseProcNetTcp(text) {
  const rows = [];
  for (const line of text.split('\n')) {
    const parts = line.trim().split(/\s+/);
    if (parts.length < 10 || !/^\d+:$/.test(parts[0])) continue;
    const [addrHex, portHex] = parts[1].split(':');
    if (!addrHex || !portHex) continue;
    rows.push({
      addrHex,
      loopback: addrHex.toUpperCase() === '0100007F',
      port: parseInt(portHex, 16),
      state: parts[3],
      uid: Number(parts[7]),
      raw: line.trim(),
    });
  }
  return rows;
}

function parseDeviceInfo() {
  const get = (key) => {
    const r = sh(`param get ${key}`, { timeout: 15000 });
    const v = (r.out || '').trim();
    return v && v !== key ? v : '';
  };
  return {
    model: get('const.product.model'),
    devicetype: get('const.product.devicetype'),
    os: get('const.product.software.version') || get('const.ohos.fullname'),
    api: get('const.ohos.apiversion'),
  };
}

/** bm dump：取非零 versionCode 与非空 versionName（applicationInfo 里有 0/"" 的噪声）。 */
function parseAppInfo(bmText) {
  const versionCodes = [...bmText.matchAll(/"versionCode":\s*(\d+)/g)].map((m) => Number(m[1]));
  const versionNames = [...bmText.matchAll(/"versionName":\s*"([^"]*)"/g)]
    .map((m) => m[1])
    .filter(Boolean);
  const target = /"apiTargetVersion":\s*(\d+)/.exec(bmText)?.[1];
  const compatible = /"apiCompatibleVersion":\s*(\d+)/.exec(bmText)?.[1];
  return {
    installed: versionNames.length > 0 && versionCodes.some((n) => n > 0),
    versionName: versionNames[0] ?? '',
    versionCode: versionCodes.filter((n) => n > 0).sort((a, b) => b - a)[0] ?? 0,
    apiTargetVersion: target ? Number(target) : null,
    apiCompatibleVersion: compatible ? Number(compatible) : null,
  };
}

/** 仓库期望：AppScope/app.json5 的版本 + build-profile.json5 的 target/compatibleSdkVersion。 */
function parseRepoExpectation() {
  const appJson5 = fs.readFileSync(path.join(ROOT, 'AppScope', 'app.json5'), 'utf8');
  const buildProfile = fs.readFileSync(path.join(ROOT, 'build-profile.json5'), 'utf8');
  const quoted = (key) => new RegExp(`"${key}"\\s*:\\s*"([^"]+)"`).exec(appJson5)?.[1] ?? '';
  const unquoted = (key) =>
    new RegExp(`${key}\\s*:\\s*['"]([^'"]+)['"]`).exec(buildProfile)?.[1] ?? '';
  return {
    bundleName: quoted('bundleName'),
    versionName: quoted('versionName'),
    versionCode: Number(/versionCode"?\s*:\s*(\d+)/.exec(appJson5)?.[1] ?? 0),
    targetSdkVersion: unquoted('targetSdkVersion'),
    compatibleSdkVersion: unquoted('compatibleSdkVersion'),
  };
}

async function collectDevice() {
  ctx.info = parseDeviceInfo();
  const bm = sh(`bm dump -n ${BUNDLE}`, { timeout: 30000 });
  ctx.app = parseAppInfo(bm.out);
  ctx.app.dumpExit = bm.code;
  writeLocal('bundle-dump.txt', bm.out || bm.err || `(exit ${bm.code})`);
  ctx.repo = parseRepoExpectation();
  writeLocal(
    'repo-expectation.json',
    JSON.stringify({ source: 'AppScope/app.json5 + build-profile.json5', ...ctx.repo }, null, 2),
  );
  writeLocal(
    'device.txt',
    [
      `model=${ctx.info.model}`,
      `devicetype=${ctx.info.devicetype}`,
      `os=${ctx.info.os}`,
      `api=${ctx.info.api}`,
      `bundle=${BUNDLE}`,
      `installed=${ctx.app.installed}`,
      `versionName=${ctx.app.versionName}`,
      `versionCode=${ctx.app.versionCode}`,
      'serial=不写入（只用于 hdc -t）',
      '',
    ].join('\n'),
  );
}

async function collectFiles() {
  const listing = [];
  const push = (label, cmd) => {
    const r = sh(cmd, { timeout: 20000 });
    listing.push(`$ ${cmd.replace(DSH_HOME, '<dsh-home>').replace(FILES, '<files>')}`, r.out.trim() || `(exit ${r.code})`, '');
    return r;
  };
  const root = push('files', `ls -ld ${FILES}`);
  const rootList = push('files', `ls -lA ${FILES}`);
  const home = push('dsh-home', `ls -ld ${DSH_HOME}`);
  const homeList = push('dsh-home', `ls -lA ${DSH_HOME}`);
  push('profiles', `ls -l ${DSH_HOME}/profiles`);
  writeLocal('files-listing.txt', listing.join('\n'));

  const rootMap = parseLs(rootList.out);
  const homeMap = parseLs(homeList.out);
  ctx.files = {
    filesDir: root.code === 0 && /^d/.test((root.out || '').trim()),
    filesDirOwner: parseLsLine((root.out || '').split('\n')[0] || '')?.uid ?? null,
    root: rootMap,
    dshHome: home.code === 0 && /^d/.test((home.out || '').trim()),
    home: homeMap,
  };
}

async function collectProcess() {
  const pidof = sh(`pidof ${BUNDLE}`, { timeout: 15000 });
  const pid = Number((pidof.out || '').trim().split(/\s+/)[0]);
  const ps = sh(`ps -ef | grep ${BUNDLE} | grep -v grep`, { timeout: 15000 });
  let status = '';
  let uid = null;
  if (Number.isFinite(pid) && pid > 0) {
    const r = sh(`cat /proc/${pid}/status`, { timeout: 15000 });
    status = r.out;
    const u = /^Uid:\s*(\d+)/m.exec(status)?.[1];
    if (u) uid = Number(u);
  }
  ctx.proc = { pid: Number.isFinite(pid) && pid > 0 ? pid : null, uid, ps: ps.out.trim(), status };
  writeLocal('proc.txt', `pidof: ${pidof.out.trim() || `(exit ${pidof.code})`}\nps -ef:\n${ps.out.trim()}\n\n/proc/${pid}/status:\n${status}`);
}

async function collectNetwork() {
  const r = sh('cat /proc/net/tcp', { timeout: 15000 });
  ctx.net = { rows: parseProcNetTcp(r.out), ok: r.code === 0 };
  writeLocal('proc-net-tcp.txt', r.out || r.err || `(exit ${r.code})`);
  ctx.uid = ctx.proc.uid ?? ctx.files.filesDirOwner ?? null;
}

async function collectBridge() {
  const st = pull(`${DSH_HOME}/bridge-status.json`, 'bridge-status.json');
  ctx.bridge = { pulled: st.ok, json: st.ok ? readLocalJson('bridge-status.json') : null };
}

async function collectLog() {
  const size = sh(`wc -c < ${DSH_HOME}/bridge.log`, { timeout: 15000 });
  const bytes = Number((size.out || '').trim());
  const pulled = pull(`${DSH_HOME}/bridge.log`, 'bridge.log');
  if (!pulled.ok) {
    ctx.log = { ok: false, bytes };
    return;
  }
  const text = fs.readFileSync(pulled.abs, 'utf8');
  const lines = text.split('\n');
  // 本次启动起点 = 最后一个 ` boot: ` 标记，但排除 `boot: ohos runtime mounted`（它是启动终点）。
  const lastBootProfile = Math.max(
    ...lines.map((l, i) => (/\] boot: /.test(l) && !/\] boot: ohos runtime mounted/.test(l) ? i : -1)),
  );
  const lastMounted = Math.max(...lines.map((l, i) => (/\] boot: ohos runtime mounted/.test(l) ? i : -1)));
  ctx.log = {
    ok: true,
    bytes,
    lines,
    bootSlice: lastBootProfile >= 0 ? lines.slice(lastBootProfile) : [],
    postMount: lastMounted >= 0 ? lines.slice(lastMounted + 1) : [],
    lastMountedLine: lastMounted >= 0 ? lines[lastMounted] : '',
    hasBootMarker: lastBootProfile >= 0,
    hasMountMarker: lastMounted >= 0,
  };
}

async function collectWidget() {
  pull(`${DSH_HOME}/widget/state.json`, 'widget-state.json');
  pull(`${DSH_HOME}/widget/forms.json`, 'widget-forms.json');
  pull(`${DSH_HOME}/widget/card-metrics.jsonl`, 'card-metrics.jsonl');
  // 2026-12-04 03:2x 加：prompt 失败落盘（`Index.ets` 的 `recordPromptError` 写的）。
  // 这是「发消息失败」第一次变成**机器可读证据**——之前只在 UI 上，只能人看截图。
  pull(`${DSH_HOME}/diag/prompt-errors.jsonl`, 'prompt-errors.jsonl');
  // 2026-12-04 04:1x 加：**链路追踪**（`Index.ets` 的 `recordChain`）。
  // 每次请求按顺序记 `route → prompt-start → prompt-done|prompt-failed`。
  pull(`${DSH_HOME}/diag/chain.jsonl`, 'chain.jsonl');
  ctx.widget = {
    state: readLocalJson('widget-state.json'),
    forms: readLocalJson('widget-forms.json'),
    metrics: (() => {
      try {
        return fs
          .readFileSync(path.join(OUT_DIR, 'card-metrics.jsonl'), 'utf8')
          .split('\n')
          .map((l) => l.trim())
          .filter(Boolean)
          .map((l) => JSON.parse(l));
      } catch {
        return [];
      }
    })(),
  };
  // prompt 失败记录（可能不存在 = 还没失败过，这是好事）
  ctx.diag = {
    chain: (() => {
      const f = path.join(OUT_DIR, 'chain.jsonl');
      if (!fs.existsSync(f)) return [];
      try {
        return fs
          .readFileSync(f, 'utf8')
          .split('\n')
          .map((l) => l.trim())
          .filter(Boolean)
          .map((l) => JSON.parse(l));
      } catch {
        return [];
      }
    })(),
    promptErrors: (() => {
      const f = path.join(OUT_DIR, 'prompt-errors.jsonl');
      if (!fs.existsSync(f)) return [];
      try {
        return fs
          .readFileSync(f, 'utf8')
          .split('\n')
          .map((l) => l.trim())
          .filter(Boolean)
          .map((l) => JSON.parse(l));
      } catch {
        return [];
      }
    })(),
  };
}

async function collectSessions() {
  const r = sh(`find ${DSH_HOME}/sessions -name 'session.v4.jsonl.zstd'`, { timeout: 20000 });
  const files = (r.out || '')
    .split('\n')
    .map((l) => l.trim())
    .filter(Boolean);
  ctx.sessions = { ok: r.code === 0, count: files.length };
  writeLocal(
    'sessions.txt',
    `find ${DSH_HOME.replace(FILES, '<files>')}/sessions -name 'session.v4.jsonl.zstd'\n` +
      `${files.length} 个：\n${files.map((f) => f.replace(FILES, '<files>')).join('\n')}\n`,
  );
  void r;
}

/** 一次 UI 快照：dumpLayout → file recv → 解析。应用不在前台时用 aa start 拉一次。 */
async function collectUi() {
  const snap = async (tag) => {
    const remote = `${REMOTE_LAYOUT_BASE}/hg-e2e-${process.pid}-${Date.now()}-${tag}.json`;
    const dump = sh(`uitest dumpLayout -p ${remote}`, { timeout: 40000 });
    const pulled = pull(remote, 'ui-layout.json');
    sh(`rm -f ${remote}`, { timeout: 15000 });
    let layout = null;
    if (pulled.ok) {
      try {
        layout = JSON.parse(fs.readFileSync(pulled.abs, 'utf8'));
      } catch {
        layout = null;
      }
    }
    const root = layout?.children?.[0] ?? null;
    return { layout, root, dump: (dump.out || dump.err || '').trim(), ok: Boolean(layout) };
  };

  const notes = [];
  let brought = false;
  let shot = await snap('0');
  let fg = shot.root?.attributes?.bundleName ?? '';
  notes.push(`dump#0：${shot.dump || '(无输出)'} · 前台 bundle=${fg || '(未知)'}`);
  if (shot.ok && fg && fg !== BUNDLE) {
    const start = sh(`aa start -a EntryAbility -b ${BUNDLE}`, { timeout: 20000 });
    notes.push(`不在前台 → aa start：${(start.out || start.err || '').trim().split('\n')[0]}`);
    brought = true;
    await sleep(2000);
  }
  // 冷启动 / 界面重排：轮询到「前台是本应用 + 输入框 + 发送键」都出现为止（最多 8 次 × ~1.5s）。
  for (let i = 1; i <= 8; i += 1) {
    shot = await snap(String(i));
    fg = shot.root?.attributes?.bundleName ?? '';
    const { hasInput, hasSend } = shot.layout ? hasInputAndSend(shot.layout) : { hasInput: false, hasSend: false };
    notes.push(`dump#${i}：前台=${fg || '(未知)'} TextArea=${hasInput ? '在' : '缺'} 发送键=${hasSend ? '在' : '缺'}`);
    if (shot.ok && fg === BUNDLE && hasInput && hasSend) break;
    if (shot.ok && fg && fg !== BUNDLE) {
      const start = sh(`aa start -a EntryAbility -b ${BUNDLE}`, { timeout: 20000 });
      notes.push(`dump#${i} 仍不在前台 → aa start：${(start.out || start.err || '').trim().split('\n')[0]}`);
      brought = true;
    }
    await sleep(1500);
  }
  ctx.ui = {
    ok: shot.ok,
    layout: shot.layout,
    root: shot.root,
    foreground: fg,
    isForeground: fg === BUNDLE,
    broughtToFront: brought,
  };
  writeLocal('ui-foreground.txt', notes.join('\n') + '\n');
}

function walkLayout(node, visit) {
  if (!node) return;
  visit(node);
  for (const child of node.children ?? []) walkLayout(child, visit);
}

function layoutTexts(layout) {
  const out = [];
  walkLayout(layout, (n) => {
    const a = n.attributes ?? {};
    if (a.text) out.push({ type: a.type ?? '', text: String(a.text), bounds: a.bounds ?? '' });
  });
  return out;
}

function hasInputAndSend(layout) {
  // 注意：输入框为空时 TextArea 的 text 属性是空串，不能按「有文本的节点」过滤——要按组件类型扫。
  const attrs = [];
  walkLayout(layout, (n) => attrs.push(n.attributes ?? {}));
  const hasInput = attrs.some((a) => /^(TextArea|TextInput)$/i.test(a.type ?? ''));
  const hasSend = attrs.some((a) => /^Button$/i.test(a.type ?? '') && String(a.text ?? '').trim() === '发送');
  return { hasInput, hasSend };
}

function readPid() {
  const r = sh(`pidof ${BUNDLE}`, { timeout: 15000 });
  const pid = Number((r.out || '').trim().split(/\s+/)[0]);
  return Number.isFinite(pid) && pid > 0 ? pid : null;
}

function readBridgeStatusLive() {
  const r = sh(`cat ${DSH_HOME}/bridge-status.json`, { timeout: 15000 });
  try {
    return JSON.parse(r.out);
  } catch {
    return null;
  }
}

/**
 * 冷启动/重启前后都可用：等「pid 存在」且「bridge-status state==running 且 pid 一致」。
 * 进程不在且应用已安装时用 aa start 拉起一次（这是本闸唯一会改变设备状态的动作），
 * 最长等 60s；超时不假装就绪，交给 R1/R4 判 FAIL。
 */
async function ensureReady() {
  const notes = [];
  let startedByGate = false;
  let ready = false;
  const deadline = Date.now() + 60000;
  while (Date.now() < deadline) {
    const pid = readPid();
    if (pid) {
      const bs = readBridgeStatusLive();
      if (bs && bs.state === 'running' && Number(bs.pid) === pid) {
        notes.push(`pid=${pid} · bridge-status state=running pid=${bs.pid} → ready`);
        ready = true;
        break;
      }
      notes.push(`pid=${pid} · bridge-status ${bs ? `${bs.state} pid=${bs.pid}` : '不可读'} → 等 runtime 起来`);
      await sleep(1500);
      continue;
    }
    notes.push('pidof 空（进程不在）');
    if (!startedByGate && ctx.app.installed) {
      const r = sh(`aa start -a EntryAbility -b ${BUNDLE}`, { timeout: 20000 });
      notes.push(`aa start：${(r.out || r.err || '').trim().split('\n')[0]}`);
      startedByGate = true;
    }
    await sleep(2000);
  }
  if (!ready) notes.push(`60s 内未就绪（startedByGate=${startedByGate}）`);
  ctx.readiness = { ready, startedByGate, notes };
  writeLocal('readiness.txt', notes.join('\n') + '\n');
  return ready;
}

/** 采集期间若进程被别的会话重启，重采进程/端口/bridge，避免把别人的重启判成我们的 FAIL。 */
async function revalidateRuntime() {
  const pid = readPid();
  if (!pid || !ctx.proc.pid || pid === ctx.proc.pid) return;
  say(`  ! 采集期间进程变化（${ctx.proc.pid} → ${pid}），重采进程/端口/bridge-status`);
  await collectStage('process:recheck', collectProcess);
  await collectStage('network:recheck', collectNetwork);
  await collectStage('bridge:recheck', collectBridge);
}

// ---------------------------------------------------------------- 段 A：装得上

function checkInstall() {
  hdr('## 装得上（install）');

  const c1 = check({
    id: 'I1',
    segment: 'install',
    title: '应用已安装',
    criterion:
      '`bm dump -n com.qtepp.harmonygo` 退出 0，且输出里至少一个非零 versionCode 与非空 versionName → PASS；否则 FAIL。',
  });
  c1.evidence.push('bundle-dump.txt');
  detail(c1, `bm dump exit=${ctx.app.dumpExit} versionName=${ctx.app.versionName || '(空)'} versionCode=${ctx.app.versionCode || '(0)'}`);
  setVerdict(c1, ctx.app.installed ? 'PASS' : 'FAIL', ctx.app.installed ? '' : '包未安装或 bm dump 读不到版本');

  const c2 = check({
    id: 'I2',
    segment: 'install',
    title: '安装版本与仓库一致',
    criterion:
      '安装包 versionName/versionCode 与仓库 `AppScope/app.json5` 完全一致 → PASS；不一致 → FAIL（装的是旧构建，先 `bash scripts/deploy.sh`）；仓库文件读不到 → UNVERIFIED。',
  });
  c2.evidence.push('repo-expectation.json', 'bundle-dump.txt');
  detail(c2, `仓库 ${ctx.repo.versionName || '?'}（${ctx.repo.versionCode || '?'}） vs 设备 ${ctx.app.versionName || '?'}（${ctx.app.versionCode || '?'}）`);
  if (!ctx.repo.versionName || !ctx.app.versionName) {
    setVerdict(c2, 'UNVERIFIED', '版本信息缺失，无法比对');
  } else if (ctx.repo.versionName === ctx.app.versionName && ctx.repo.versionCode === ctx.app.versionCode) {
    setVerdict(c2, 'PASS');
  } else {
    setVerdict(c2, 'FAIL', `装的是 ${ctx.app.versionName}（${ctx.app.versionCode}），仓库是 ${ctx.repo.versionName}（${ctx.repo.versionCode}）`);
  }

  const c3 = check({
    id: 'I3',
    segment: 'install',
    title: 'API 匹配（设备 26 / 安装包 target / 仓库 target）',
    criterion:
      '设备 `const.ohos.apiversion` 主版本 == 安装包 `apiTargetVersion` 主版本（API 号 = 数值 / 10000000）== 仓库 `build-profile.json5` 的 targetSdkVersion 与 compatibleSdkVersion 主版本 → PASS；任一不一致 → FAIL；任一缺失 → UNVERIFIED。',
  });
  c3.evidence.push('bundle-dump.txt', 'repo-expectation.json', 'device.txt');
  const devApi = Number(ctx.info.api);
  const installedApi = ctx.app.apiTargetVersion ? Math.floor(ctx.app.apiTargetVersion / 10000000) : null;
  const repoTarget = parseInt(String(ctx.repo.targetSdkVersion || ''), 10);
  const repoCompatible = parseInt(String(ctx.repo.compatibleSdkVersion || ''), 10);
  detail(
    c3,
    `设备 API=${devApi || '?'} · 安装包 target=${installedApi ?? '?'}（${ctx.app.apiTargetVersion ?? '?'}）· 仓库 target=${Number.isFinite(repoTarget) ? repoTarget : '?'} compatible=${Number.isFinite(repoCompatible) ? repoCompatible : '?'}（${ctx.repo.targetSdkVersion || '?'}/${ctx.repo.compatibleSdkVersion || '?'}）`,
  );
  if (!devApi || !installedApi || !Number.isFinite(repoTarget) || !Number.isFinite(repoCompatible)) {
    setVerdict(c3, 'UNVERIFIED', 'API 信息缺失，无法比对');
  } else if (devApi === installedApi && devApi === repoTarget && devApi === repoCompatible) {
    setVerdict(c3, 'PASS');
  } else {
    setVerdict(c3, 'FAIL', `设备 ${devApi} / 安装包 ${installedApi} / 仓库 ${repoTarget}·${repoCompatible} 不一致`);
  }

  const c4 = check({
    id: 'I4',
    segment: 'install',
    title: 'files 目录与载荷在位',
    criterion:
      '`files` 目录存在（`ls -ld` 首字符 d）且 `payload/` 目录存在且 `payload.stamp` 大小 ≥1 字节 → PASS；否则 FAIL。',
  });
  c4.evidence.push('files-listing.txt');
  const stamp = ctx.files.root?.get('payload.stamp');
  const hasPayload = ctx.files.root?.get('payload')?.mode?.startsWith('d') ?? false;
  detail(c4, `files=${ctx.files.filesDir ? '在' : '不在'} · payload/=${hasPayload ? '在' : '不在'} · payload.stamp=${stamp ? `${stamp.size}B` : '不在'}`);
  setVerdict(
    c4,
    ctx.files.filesDir && hasPayload && stamp && stamp.size > 0 ? 'PASS' : 'FAIL',
    ctx.files.filesDir && hasPayload && stamp && stamp.size > 0 ? '' : 'files/payload 缺失（载荷未解包？）',
  );

  const c5 = check({
    id: 'I5',
    segment: 'install',
    title: 'dsh-home 关键文件在位',
    criterion:
      '`dsh-home` 存在，且 `bridge.log`（>0B）、`bridge-status.json`、`sessions/`（目录）、`profiles/ohos`（目录）都在 → PASS；任一缺失 → FAIL。',
  });
  c5.evidence.push('files-listing.txt');
  const home = ctx.files.home ?? new Map();
  const has = (name, kind) => {
    const e = home.get(name);
    if (!e) return false;
    if (kind === 'dir') return e.mode.startsWith('d');
    if (kind === 'file') return e.mode.startsWith('-') && e.size > 0;
    return true;
  };
  const keyFiles = {
    'bridge.log': has('bridge.log', 'file'),
    'bridge-status.json': has('bridge-status.json', 'file'),
    sessions: has('sessions', 'dir'),
  };
  const profiles = (() => {
    const r = sh(`ls -l ${DSH_HOME}/profiles/ohos`, { timeout: 15000 });
    return r.code === 0 && (r.out || '').trim().length > 0;
  })();
  detail(c5, `dsh-home=${ctx.files.dshHome ? '在' : '不在'} · ${Object.entries(keyFiles).map(([k, v]) => `${k}=${v ? '在' : '缺'}`).join(' · ')} · profiles/ohos=${profiles ? '在' : '缺'}`);
  const c5ok = ctx.files.dshHome && Object.values(keyFiles).every(Boolean) && profiles;
  setVerdict(c5, c5ok ? 'PASS' : 'FAIL', c5ok ? '' : 'dsh-home 关键文件缺失');

  const c6 = check({
    id: 'I6',
    segment: 'install',
    title: '密钥文件权限 0600',
    criterion:
      '`dsh-home/.api-key` 存在时权限必须是 `-rw-------`（0600）→ PASS；存在但权限更宽 → FAIL；文件不存在（用户清空/未配置密钥）→ UNVERIFIED，不判失败。',
  });
  c6.evidence.push('files-listing.txt');
  const apiKey = home.get('.api-key');
  if (!apiKey) {
    detail(c6, '.api-key 不在（未配置密钥）');
    setVerdict(c6, 'UNVERIFIED', '未配置密钥，权限无从校验');
  } else {
    const perm = apiKey.mode.slice(1);
    detail(c6, `.api-key mode=${apiKey.mode}（期望 -rw-------）`);
    setVerdict(c6, perm === 'rw-------' ? 'PASS' : 'FAIL', perm === 'rw-------' ? '' : `权限 ${apiKey.mode} 宽于 0600`);
  }
}

// ---------------------------------------------------------------- 段 B：跑得通

function checkRun() {
  hdr('## 跑得通（run）');

  const c1 = check({
    id: 'R1',
    segment: 'run',
    title: '进程活着',
    criterion: '`pidof com.qtepp.harmonygo` 返回一个数字 pid → PASS；空/非数字 → FAIL。',
  });
  c1.evidence.push('proc.txt');
  detail(c1, `pid=${ctx.proc.pid ?? '(无)'}${ctx.proc.ps ? ` · ps: ${ctx.proc.ps.split('\n')[0]}` : ''}`);
  setVerdict(c1, ctx.proc.pid ? 'PASS' : 'FAIL', ctx.proc.pid ? '' : '应用进程不在（崩溃/未启动）');

  const uid = ctx.uid;
  const listen = (port) =>
    ctx.net.rows.find((r) => r.loopback && r.port === port && r.state === '0A') ?? null;

  const c2 = check({
    id: 'R2',
    segment: 'run',
    title: '桥端口 4517 在监听（UID 归属应用）',
    criterion:
      '`/proc/net/tcp` 里 127.0.0.1:4517 状态为 LISTEN(0A)，且 socket UID == 应用进程 UID → PASS；没在监听 → FAIL；监听但 UID 不是应用 → FAIL（被别的进程占用）。',
  });
  c2.evidence.push('proc-net-tcp.txt', 'proc.txt');
  const bridgeSock = listen(BRIDGE_PORT);
  detail(c2, bridgeSock ? `127.0.0.1:${BRIDGE_PORT} LISTEN uid=${bridgeSock.uid}（应用 uid=${uid ?? '?'}）` : `127.0.0.1:${BRIDGE_PORT} 没有 LISTEN`);
  if (!bridgeSock) setVerdict(c2, 'FAIL', '桥端口没在监听');
  else if (uid != null && bridgeSock.uid !== uid) setVerdict(c2, 'FAIL', `端口被 uid=${bridgeSock.uid} 占用，不是应用（uid=${uid}）`);
  else setVerdict(c2, 'PASS');

  const c3 = check({
    id: 'R3',
    segment: 'run',
    title: '反向系统桥端口在监听（4518–4521 自选口）',
    criterion:
      'HostBridge 从 4518 起自选端口（4518 可能被别的功能占）：4518–4521 内至少一个 127.0.0.1 LISTEN，且 UID == 应用进程 UID → PASS；一个都没有 → FAIL。',
  });
  c3.evidence.push('proc-net-tcp.txt', 'proc.txt');
  const hostSocks = HOSTBRIDGE_PORTS.map(listen).filter(Boolean);
  const hostSock = hostSocks.find((s) => uid == null || s.uid === uid) ?? null;
  detail(c3, hostSocks.length ? hostSocks.map((s) => `127.0.0.1:${s.port}(uid=${s.uid})`).join(' · ') : '4518–4521 没有 LISTEN');
  if (!hostSock) setVerdict(c3, 'FAIL', '反向系统桥一个端口都没在监听');
  else if (uid != null && hostSock.uid !== uid) setVerdict(c3, 'FAIL', `端口被 uid=${hostSock.uid} 占用`);
  else setVerdict(c3, 'PASS');

  const c4 = check({
    id: 'R4',
    segment: 'run',
    title: 'bridge-status 与真实进程一致',
    criterion:
      '`bridge-status.json`：state=="running"、error==null、port==4517、pid==当前进程 pid、node 主版本 == v24 → PASS；任一不一致 → FAIL；文件缺失/不可解析 → UNVERIFIED。',
  });
  c4.evidence.push('bridge-status.json');
  const bs = ctx.bridge.json;
  if (!bs) {
    detail(c4, 'bridge-status.json 读不到或不可解析');
    setVerdict(c4, 'UNVERIFIED', 'bridge-status.json 缺失');
  } else {
    const nodeMajor = /^v(\d+)\./.exec(String(bs.node ?? ''))?.[1];
    detail(
      c4,
      `state=${bs.state} profile=${bs.profile} port=${bs.port} pid=${bs.pid}（当前 ${ctx.proc.pid ?? '?'}）node=${bs.node} error=${JSON.stringify(bs.error)}`,
    );
    const problems = [];
    if (bs.state !== 'running') problems.push(`state=${bs.state}`);
    if (bs.error != null) problems.push(`error=${JSON.stringify(bs.error)}`);
    if (Number(bs.port) !== BRIDGE_PORT) problems.push(`port=${bs.port}`);
    if (ctx.proc.pid && Number(bs.pid) !== ctx.proc.pid) problems.push(`pid=${bs.pid}≠${ctx.proc.pid}`);
    if (nodeMajor !== '24') problems.push(`node=${bs.node}`);
    setVerdict(c4, problems.length ? 'FAIL' : 'PASS', problems.join('; '));
  }

  const c5 = check({
    id: 'R5',
    segment: 'run',
    title: '日志无致命错误（本次启动）',
    criterion:
      '取 `bridge.log` 本次启动段（最后一个 ` boot: ` 标记起）：出现 FATAL ERROR / Segmentation fault / MODULE_NOT_FOUND / Cannot find module → FAIL；`boot: ohos runtime mounted` 之后出现 unhandled rejection / uncaught exception → FAIL；mounted 之前已知良性的 `WebAssembly is not defined`（undici lazy，启动约 4ms 后自愈）只记不判失败；没有 boot 标记 → UNVERIFIED。',
  });
  c5.evidence.push('bridge.log');
  if (!ctx.log.ok) {
    setVerdict(c5, 'UNVERIFIED', 'bridge.log 拉不下来');
  } else if (!ctx.log.hasBootMarker) {
    setVerdict(c5, 'UNVERIFIED', '日志里没有 boot 标记，无法切片');
  } else {
    const HARD = /FATAL ERROR|Segmentation fault|MODULE_NOT_FOUND|Cannot find module|ERR_MODULE_NOT_FOUND|node::Start.*(fail|error)/i;
    const SOFT = /unhandled rejection|uncaught exception/i;
    const hardHits = ctx.log.bootSlice.filter((l) => HARD.test(l));
    const softHits = ctx.log.postMount.filter((l) => SOFT.test(l));
    const benign = ctx.log.bootSlice.filter((l) => SOFT.test(l) && /WebAssembly is not defined/.test(l));
    detail(c5, `boot 段 ${ctx.log.bootSlice.length} 行；mounted 之后 ${ctx.log.postMount.length} 行；硬致命 ${hardHits.length} 条；mounted 后 unhandled ${softHits.length} 条`);
    if (benign.length) detail(c5, `已知良性（mounted 前）unhandled rejection ${benign.length} 条：WebAssembly is not defined（undici lazy）`);
    for (const l of [...hardHits, ...softHits].slice(0, 5)) detail(c5, `  ${l.slice(0, 200)}`);
    if (hardHits.length || softHits.length) {
      setVerdict(c5, 'FAIL', `硬致命 ${hardHits.length} 条 / mounted 后 unhandled ${softHits.length} 条`);
    } else {
      setVerdict(c5, 'PASS', benign.length ? `仅 ${benign.length} 条已知良性 WebAssembly rejection（mounted 前）` : '');
    }
  }

  const c6 = check({
    id: 'R6',
    segment: 'run',
    title: '运行时自检事件（boot-report）',
    criterion:
      '本次启动的 `bridge.log` 里有 `[boot-report] tools(N)` 且 N ≥ 30（dsh 0.2.2-rc.5 应 39/41）→ PASS；有行但 N<30 → FAIL（profile 没挂全）；没有该行 → UNVERIFIED（启动还没走到自检）。',
  });
  c6.evidence.push('bridge.log');
  const toolsMatch = ctx.log.ok
    ? [...ctx.log.bootSlice.join('\n').matchAll(/\[boot-report\] tools\((\d+)\)/g)].pop()
    : null;
  const toolsCount = toolsMatch ? Number(toolsMatch[1]) : null;
  const webLine = ctx.log.ok ? ctx.log.bootSlice.find((l) => /\[boot-report\] web:/.test(l)) : '';
  detail(c6, toolsCount != null ? `tools(${toolsCount})${webLine ? ` · ${webLine.replace(/^\[[^\]]+\]\s*/, '').slice(0, 120)}` : ''}` : '没有 boot-report tools 行');
  if (toolsCount == null) setVerdict(c6, 'UNVERIFIED', '没有 boot-report 行');
  else if (toolsCount < MIN_TOOLS) setVerdict(c6, 'FAIL', `tools(${toolsCount}) < ${MIN_TOOLS}`);
  else setVerdict(c6, 'PASS');

  // 2026-12-04 07:2x 加 R9：**结论回流可机器验收**（`memory/findings/`，B4）。
  //
  // 背景：`docs/END-TO-END-CHAIN.md` 的 B4 —— 环 5「结论回流」和环 6「记忆合并」
  // 在鸿上一直没有写端。现在 `FindingsLog.ets` 补上了：
  //   `settlePersist`（每轮汇合点）+ 本地门卫提前 return 分支 → 都写 `f-*.json` + 重算 `_summary.md`。
  //
  // 判据：
  //   - `f-*.json` ≥ 1 且 `_summary.md` 存在 → **PASS**（结论真的落地了）
  //   - 目录不存在/为空 → **UNVERIFIED**（还没跑过一轮，不是失败）
  //   - 有 `f-*.json` 但**没有** `_summary.md` → **FAIL**（写端断在合并那一步）
  const c9 = check({
    id: 'R9',
    segment: 'run',
    title: '结论回流落地（memory/findings）',
    criterion:
      '`dsh-home/memory/findings/f-*.json` ≥ 1 且 `_summary.md` 存在 → PASS；目录空 → UNVERIFIED（还没跑过一轮）；有 f-*.json 无 _summary.md → FAIL（写端断在合并那一步）。',
  });
  c9.evidence.push('memory/findings/');
  const findingsDir = `${DSH_HOME}/memory/findings`;
  // 2026-12-04 07:3x 修：这个文件已有 `sh()` 封装（`:16`，用 `SERIAL` 不是 `DEVICE`），
  // 我一开始直接 spawnSync(HDC,['-t',DEVICE,...]) —— DEVICE 这个常量根本不存在，会 ReferenceError。
  // 2026-12-04 13:5x 修：**`run()` 返回的是 `{code, out, err, error}`，没有 `stdout`**（见 `:110-118`）。
  // 我写 `.stdout` → 永远是 `undefined` → 永远读不到文件 → **R9 从加上的那天起就一直是坏的**，
  // 而且表现是 UNVERIFIED（看起来像「还没跑过」），不是 FAIL —— **这是最容易被忽略的一类假绿。**
  const findingNames = String(sh(`ls -1 ${findingsDir} 2>/dev/null`).out ?? '')
    .split('\n')
    .map((l) => l.trim())
    .filter(Boolean);
  const findingFiles = findingNames.filter((n) => n.startsWith('f-') && n.endsWith('.json'));
  const hasSummary = findingNames.includes('_summary.md');
  detail(c9, `f-*.json ${findingFiles.length} 个；_summary.md ${hasSummary ? '在' : '不在'}`);
  if (findingFiles.length === 0) {
    setVerdict(c9, 'UNVERIFIED', '还没有结论回流（这个版本上还没跑完一轮对话）');
  } else if (!hasSummary) {
    setVerdict(c9, 'FAIL', `有 ${findingFiles.length} 个结论文件但没生成 _summary.md（写端断在合并）`);
  } else {
    setVerdict(c9, 'PASS', `${findingFiles.length} 条结论已回流并合并`);
  }

  // 2026-12-04 12:0x 加 R11：**本体 DFS 命中台账**（陈景翀 11:28 的「惰性注入 + 可信叶子 + 置信度递增」）。
  //
  // 背景：`@ohos/dsh-ontology` 改成「不预注入值，只给索引 + 让模型 search」；
  // `search` 命中时写 `<dsh-home>/ontology/hits.jsonl`（append-only），
  // 有效置信度 = base + 命中次数×0.01，命中≥3 且 base≥0.9 → 标「可信叶子」。
  //
  // 判据（**能区分三种「没有」**）：
  //   - `hits.jsonl` ≥ 1 行 → **PASS**（命中台账在工作，惰性注入有反馈）
  //   - 文件不存在 → **UNVERIFIED**（部署后还没 search 过）
  //   - 有行但都是坏 JSON → **FAIL**（写入格式坏了）
  const c11 = check({
    id: 'R11',
    segment: 'run',
    title: '本体 DFS 命中台账（ontology/hits.jsonl）',
    criterion:
      '`dsh-home/ontology/hits.jsonl` ≥ 1 行可解析记录 → PASS（search 命中被记账；**注意：命中不涨置信度**，读过 ≠ 成立）；文件不存在 → UNVERIFIED（还没 search 过）；有行但全不可解析 → FAIL。',
  });
  c11.evidence.push('ontology/hits.jsonl');
  const hitsRaw = String(sh(`cat ${DSH_HOME}/ontology/hits.jsonl 2>/dev/null`).out ?? '').trim();
  const hitsLines = hitsRaw.split('\n').map((l) => l.trim()).filter(Boolean);
  let parsedHits = 0
  const uniqueFacts = new Set()
  for (const line of hitsLines) {
    try {
      const row = JSON.parse(line)
      if (row && typeof row.factId === 'string' && row.factId.length > 0) {
        parsedHits++
        uniqueFacts.add(row.factId)
      }
    } catch {
      // 坏行跳过
    }
  }
  detail(c11, `hits.jsonl ${hitsLines.length} 行 · 可解析 ${parsedHits} · 涉及 ${uniqueFacts.size} 条事实`);
  if (hitsLines.length === 0) {
    setVerdict(c11, 'UNVERIFIED', '还没有命中记录（这个版本上还没 search 过本体）');
  } else if (parsedHits === 0) {
    setVerdict(c11, 'FAIL', `${hitsLines.length} 行全部不可解析（写入格式坏了）`);
  } else {
    // 2026-12-04 20:0x 修：**这行文案在撒谎**。
    // 设计已经改成「hit 不涨置信度（读过 ≠ 成立，只有『被采用且有核销』才涨）」，
    // 但这里还写着「在累积置信度」。R11 判 PASS 是对的，描述是错的。
    setVerdict(c11, 'PASS', `${parsedHits} 次命中 · 涉及 ${uniqueFacts.size} 条事实（命中只记账，**不改置信度**）`);
  }

  // 2026-12-04 11:0x 加 R10：**B4 读端（结论注入下一次对话）C 档验收**。
  //
  // 背景：B4 原本只做了写端——结论写进 `memory/findings/_summary.md` 了，
  // 但下一次对话的模型读不到它，所以「同一件事问第二次仍靠重算」。
  // 读端补上了：payload 插件 `@ohos/dsh-findings-inject` 在 `agent/pre-step` 里把它注入，
  // 每次注入写一行 `memory/findings/injections.jsonl`。
  //
  // 判据（**能区分三种「没有」**）：
  //   - `injections.jsonl` ≥ 1 行 → **PASS**（读端真的生效了）
  //   - 有 `f-*.json` / `_summary.md` 但**没有** injections → **FAIL**（写端工作了、读端没工作）
  //   - 一张 findings 都没有 → **UNVERIFIED**（还没跑过一轮）
  const c10 = check({
    id: 'R10',
    segment: 'run',
    title: 'B4 读端：结论注入下一次对话（injections.jsonl）',
    criterion:
      '`memory/findings/injections.jsonl` ≥ 1 行 → PASS（读端生效）；有 `f-*.json` 或 `_summary.md` 但 injections 为空/不存在 → **FAIL**（写端工作、读端没工作）；一张 findings 都没有 → UNVERIFIED。',
  });
  c10.evidence.push('memory/findings/injections.jsonl');
  // 同上：`.stdout` → `.out`
  const injRaw = String(sh(`cat ${findingsDir}/injections.jsonl 2>/dev/null`).out ?? '').trim();
  const injLines = injRaw.split('\n').map((l) => l.trim()).filter(Boolean);
  detail(c10, `injections.jsonl ${injLines.length} 行；f-*.json ${findingFiles.length} 个；_summary.md ${hasSummary ? '在' : '不在'}`);
  if (injLines.length > 0) {
    // 抽最后一条的时戳，便于人看「最近一次注入是什么时候」
    let lastAt = ''
    try {
      lastAt = String(JSON.parse(injLines[injLines.length - 1]).at ?? '')
    } catch {
      lastAt = '(解析失败)'
    }
    setVerdict(c10, 'PASS', `${injLines.length} 次注入，最近 ${lastAt}`);
  } else if (findingFiles.length > 0 || hasSummary) {
    setVerdict(c10, 'FAIL', `有结论（f-*.json ${findingFiles.length} / _summary.md ${hasSummary ? '在' : '不在'}）但零注入——读端没工作`);
  } else {
    setVerdict(c10, 'UNVERIFIED', '还没有任何 findings（在这个版本上还没跑完一轮对话）');
  }


  // 2026-12-04 04:2x 加 R8：**链路完整性可机器验收**（`diag/chain.jsonl`）。
  //
  // 陈景翀要的是「端到端自动化方案闭环」——闭环的前提是**每一环都能被观测**。
  // `Index.ets` 的 `recordChain` 每次请求按顺序写：
  //   route → prompt-start → prompt-done | prompt-failed
  //
  // 判据（**核心是抓「卡住的链路」**）：
  //   - 没有 chain.jsonl → UNVERIFIED（从没发过消息，不是好事也不是坏事）
  //   - 有记录，且**每个 prompt-start 后面都有 done 或 failed** → PASS（链路都走完了）
  //   - 有 prompt-start 但**没有配对的 done/failed** → FAIL（**链路卡死在中间**，这是真 bug）
  //   - 只有 route 没有 prompt-* → UNVERIFIED（只走到本地门卫/被拦，没进 prompt）
  const c8 = check({
    id: 'R8',
    segment: 'run',
    title: '链路完整性（diag/chain.jsonl）',
    criterion:
      '`diag/chain.jsonl` 里每个 `prompt-start` 后面都必须有配对的 `prompt-done` 或 `prompt-failed` → PASS；有 `prompt-start` 无配对 → **FAIL（卡死在中间）**；文件不存在或只有 `route` → UNVERIFIED。',
  });
  c8.evidence.push('chain.jsonl');
  const chain = ctx.diag?.chain ?? [];
  detail(c8, `链路记录 ${chain.length} 条`);
  if (chain.length === 0) {
    setVerdict(c8, 'UNVERIFIED', '还没有链路记录（从没在这个版本上发过消息）');
  } else {
    // 按顺序配对：每个 prompt-start 找它后面第一个 done/failed
    let starts = 0;
    let paired = 0;
    let pending = null;
    for (const row of chain) {
      const stage = String(row.stage ?? '');
      if (stage === 'prompt-start') {
        if (pending !== null) detail(c8, `⚠ 上一个 prompt-start 未收敛：${pending}`);
        starts++;
        pending = String(row.at ?? '');
      } else if (stage === 'prompt-done' || stage === 'prompt-failed') {
        if (pending !== null) {
          paired++;
          pending = null;
        }
      }
    }
    detail(c8, `prompt-start ${starts} 次，已配对 ${paired} 次${pending ? '，1 个悬空' : ''}`);
    // 2026-12-04 05:4x（B1 修复后）：链路现在还有 `scene-collected` / `widget-pushed` 两种阶段。
    // 没有 prompt-start 但有采集/卡片阶段 → 仍然是 UNVERIFIED（没发过消息），但要报清「有哪些阶段」，
    // 否则读者会以为「链路完全没记录」。
    if (starts === 0) {
      // 2026-12-04 05:5x 修：`chain` 是**数组**（原始行），不是 analyzeChain 的对象——
      // 原来写 `chain.stages` 直接 TypeError 崩掉整个验收闸。这里自己数阶段。
      const stageCounts = {}
      for (const row of chain) {
        const st = String(row.stage ?? 'unknown')
        stageCounts[st] = (stageCounts[st] ?? 0) + 1
      }
      const seen = Object.entries(stageCounts).map(([k, v]) => `${k}×${v}`).sort().join(' / ')
      setVerdict(c8, 'UNVERIFIED', `只有非 prompt 阶段（${seen}；共 ${chain.length} 条），没进过 prompt`);
    } else if (pending !== null) {
      setVerdict(c8, 'FAIL', `有 prompt-start 没有配对的 done/failed（卡死在中间）`);
    } else {
      setVerdict(c8, 'PASS', `${starts}/${starts} 条 prompt 链路都收敛了`);
    }
  }

  // 2026-12-04 03:2x 加 R7：**prompt 失败可机器验收**。
  // 背景：`session/prompt` 失败原来只变成一条聊天消息（UI 可见、日志不可见），
  // 只能人看截图。现在 `Index.ets` 的 `recordPromptError` 写 `dsh-home/diag/prompt-errors.jsonl`。
  //
  // 判据（**注意方向**）：
  //   - 文件不存在 / 0 条 → PASS（没失败过 = 好）
  //   - 有记录但**全是已知良性**（`tools[0].name` 在 `tools(40)` 之后不该再出现）→ 看内容
  //   - 有**未知**错误 → FAIL（有真失败没被处理）
  //
  // **但要防止「文件不存在 = PASS」变成假绿**：如果应用从来没发过消息，文件也不存在。
  // 所以细分：
  //   - 有 `card-metrics` 的 push 记录 且 无 prompt-errors → PASS（应用在跑、没失败）
  //   - 有 prompt-errors 且最近一条是 `tools[0].name` 且当前 `tools(N)` 已含 calendar_today → UNVERIFIED（旧问题，已修但没复测）
  //   - 有 prompt-errors 且是别的错误 → FAIL
  const c7 = check({
    id: 'R7',
    segment: 'run',
    title: 'prompt 失败可机器验收（diag/prompt-errors.jsonl）',
    criterion:
      '`diag/prompt-errors.jsonl` 不存在或为空 → PASS（没失败过）；有记录且含 `tools[0].name` → UNVERIFIED（已知旧问题，已修 `calendar_today` 但需真机复测）；有其它错误 → FAIL。**注意：「文件不存在」本身不算证据，必须同时有卡片 push 记录证明应用在跑。**',
  });
  c7.evidence.push('prompt-errors.jsonl');
  const promptErrs = ctx.diag?.promptErrors ?? [];
  const cardPushesR7 = (ctx.widget.metrics ?? []).filter((m) => m.event === 'push');
  detail(c7, `prompt 失败记录 ${promptErrs.length} 条；卡片 push ${cardPushesR7.length} 条（应用在跑的证据）`);
  if (promptErrs.length === 0) {
    if (cardPushesR7.length === 0) {
      setVerdict(c7, 'UNVERIFIED', '没有 prompt 失败记录，但也没有卡片 push——「没失败」可能只是「没用过」');
    } else {
      setVerdict(c7, 'PASS', '没有 prompt 失败记录（应用有活动记录）');
    }
  } else {
    const last = promptErrs[promptErrs.length - 1];
    detail(c7, `最近一条：${String(last.message ?? '').slice(0, 100)}`);
    const knownOldIssue = promptErrs.every((e) => String(e.message ?? '').includes("tools[0].name"));
    if (knownOldIssue) {
      setVerdict(c7, 'UNVERIFIED', '只有已知旧问题（tools[0].name），已修 calendar_today 但需真机复测');
    } else {
      setVerdict(c7, 'FAIL', `有 ${promptErrs.length} 条 prompt 失败记录（含非已知问题）`);
    }
  }

}

// ---------------------------------------------------------------- 段 C：能感知

async function checkPerceive() {
  hdr('## 能感知（perceive）');

  const c1 = check({
    id: 'P1',
    segment: 'perceive',
    title: '服务卡片快照有内容',
    criterion:
      '`widget/state.json` 可解析，status ∈ {idle,running}，summary 非空字符串，updatedAt 是数字时间戳 → PASS；文件缺失 → UNVERIFIED；存在但结构坏 → FAIL。',
  });
  c1.evidence.push('widget-state.json');
  const ws = ctx.widget.state;
  if (!ws) {
    detail(c1, 'widget/state.json 不存在或不可解析');
    setVerdict(c1, 'UNVERIFIED', '卡片快照不存在（卡片还没渲染过？）');
  } else {
    const ok = ['idle', 'running'].includes(ws.status) && typeof ws.summary === 'string' && ws.summary.trim().length > 0 && Number.isFinite(Number(ws.updatedAt));
    detail(
      c1,
      `status=${ws.status} summary=${String(ws.summary ?? '').slice(0, 40)}… updatedAt=${ws.updatedAt}${Number.isFinite(Number(ws.updatedAt)) ? `（${new Date(Number(ws.updatedAt)).toISOString()}）` : ''} memoryCount=${ws.memoryCount}`,
    );
    setVerdict(c1, ok ? 'PASS' : 'FAIL', ok ? '' : '卡片快照字段不完整');
  }

  const c2 = check({
    id: 'P2',
    segment: 'perceive',
    title: '卡片已注册到 Form Kit',
    criterion: '`widget/forms.json` 是数组且长度 ≥1（至少一个 formId 被登记）→ PASS；缺失 → UNVERIFIED；不是数组/空数组 → FAIL。',
  });
  c2.evidence.push('widget-forms.json');
  const forms = ctx.widget.forms;
  if (forms == null) {
    detail(c2, 'widget/forms.json 不存在或不可解析');
    setVerdict(c2, 'UNVERIFIED', 'forms.json 缺失');
  } else {
    detail(c2, `formIds=${JSON.stringify(forms).slice(0, 120)}`);
    setVerdict(c2, Array.isArray(forms) && forms.length > 0 ? 'PASS' : 'FAIL', Array.isArray(forms) && forms.length > 0 ? '' : '没有登记任何卡片');
  }

  const c3 = check({
    id: 'P3',
    segment: 'perceive',
    title: '用户从卡片打开过应用（机器记录）',
    criterion:
      '`widget/card-metrics.jsonl` 里存在 `event=="open"` 且 `source=="widget"` 的记录 → PASS（用户确实从桌面卡片点进来过）；没有该记录 → UNVERIFIED（不是失败：可能还没人点）；文件缺失 → UNVERIFIED。',
  });
  c3.evidence.push('card-metrics.jsonl');
  const widgetOpens = ctx.widget.metrics.filter((m) => m.event === 'open' && m.source === 'widget');
  const lastOpen = widgetOpens[widgetOpens.length - 1];
  detail(c3, widgetOpens.length ? `${widgetOpens.length} 次，最近 ${new Date(Number(lastOpen.ts)).toISOString()}` : '没有 source=widget 的 open 记录');
  setVerdict(c3, widgetOpens.length ? 'PASS' : 'UNVERIFIED', widgetOpens.length ? '' : '卡片点开记录为空');

  const c4 = check({
    id: 'P4',
    segment: 'perceive',
    title: '界面在且可交互（UI 树机器证据）',
    criterion:
      '`ui-layout.json` 根节点 bundleName==com.qtepp.harmonygo 且有 abilityName，树里同时存在输入组件（TextArea 或 TextInput，空输入框也算，按组件类型判不按文本判）与 text=="发送" 的 Button → PASS；应用不在前台（拉起后仍不是）→ UNVERIFIED；在前台但缺输入框/发送键 → FAIL。',
  });
  c4.evidence.push('ui-layout.json', 'ui-foreground.txt');
  const layout = ctx.ui.layout;
  if (!ctx.ui.ok || !layout) {
    detail(c4, 'dumpLayout 失败或不可解析');
    setVerdict(c4, 'UNVERIFIED', '拿不到 UI 树');
  } else if (!ctx.ui.isForeground) {
    detail(c4, `前台 bundle=${ctx.ui.foreground || '(未知)'}，不是应用`);
    setVerdict(c4, 'UNVERIFIED', '应用不在前台，界面证据只能拿到别的窗口');
  } else {
    const texts = layoutTexts(layout);
    const { hasInput, hasSend } = hasInputAndSend(layout);
    const textCount = texts.filter((t) => !/^(TextArea|TextInput)$/i.test(t.type) && t.text.trim()).length;
    detail(
      c4,
      `ability=${ctx.ui.root?.attributes?.abilityName ?? '?'} · 文本节点 ${textCount} · 输入框=${hasInput ? '在' : '缺'} · 发送键=${hasSend ? '在' : '缺'}${ctx.ui.broughtToFront ? '（本次用 aa start 拉到前台）' : ''}`,
    );
    setVerdict(c4, hasInput && hasSend ? 'PASS' : 'FAIL', hasInput && hasSend ? '' : '前台界面缺输入框或发送键');
  }

  const c5 = check({
    id: 'P5',
    segment: 'perceive',
    title: '用户可见的状态变化有机器证据',
    criterion:
      'UI 树文本里至少出现一个产品状态标记（`本轮新带入` / `本轮移除了硬约束` / `上下文` / `有失败` / `溯源`）→ PASS；应用不在前台 → UNVERIFIED；在前台但没有任何标记 → UNVERIFIED（可能停在会话列表/空对话页，不能算通过也不能判坏）。',
  });
  c5.evidence.push('ui-layout.json');
  c5.evidence.push('card-metrics.jsonl');
  // 2026-12-04 02:4x 改：原来只认「应用内本体面板的标记」，但面板默认折叠 →
  // 应用在前台也会 UNVERIFIED。**「用户可见的状态变化」不止聊天页，卡片也是用户可见的**。
  //
  // 双路判据（任一路成立即 PASS）：
  //   路 A（应用内）：UI 树里出现本体面板标记（本轮新带入 / 上下文 / 溯源 …）
  //   路 B（桌面卡片）：`card-metrics.jsonl` 里 `event=="push"` ≥ 2 条。
  //     按 `WidgetState.publish` 的注释：「一行 push = 卡片真的拿到过一次新内容」——
  //     **两次以上 push = 用户可见的卡片内容至少变过一次**，这是机器证据，不是人看。
  const cardPushes = (ctx.widget.metrics ?? []).filter((m) => m.event === 'push');
  const pathB = cardPushes.length >= 2;
  detail(c5, `卡片 push 事件 ${cardPushes.length} 条（≥2 说明内容变过）`);

  if (!ctx.ui.ok || !ctx.ui.layout || !ctx.ui.isForeground) {
    detail(c5, '没有前台应用 UI 树');
    setVerdict(c5, pathB ? 'PASS' : 'UNVERIFIED',
      pathB ? `路 B 成立：卡片 push ${cardPushes.length} 次（应用不在前台，但卡片是用户可见面）` : '应用不在前台且无卡片变化记录');
  } else {
    const markers = ['本轮新带入', '本轮移除了硬约束', '上下文', '有失败', '溯源'];
    const texts = layoutTexts(ctx.ui.layout).map((t) => t.text);
    const hit = markers.filter((m) => texts.some((t) => t.includes(m)));
    detail(c5, hit.length ? `应用内命中标记：${hit.join(' / ')}` : `应用内未命中标记（${markers.join('/')}），文本节点 ${texts.length} 个`);
    if (hit.length > 0) {
      setVerdict(c5, 'PASS', `路 A 成立：应用内标记 ${hit.join('/')}`)
    } else if (pathB) {
      setVerdict(c5, 'PASS', `路 B 成立：卡片 push ${cardPushes.length} 次（内容变过）`)
    } else {
      setVerdict(c5, 'UNVERIFIED', '应用内无标记，且卡片没有变化记录')
    }
  }

  const c6 = check({
    id: 'P6',
    segment: 'perceive',
    title: '对话已落盘（sessions 有会话日志）',
    criterion:
      '`dsh-home/sessions/**/session.v4.jsonl.zstd` 至少 1 个 → PASS（对话历史真实存在）；0 个 → UNVERIFIED（还没聊过）；find 失败 → UNVERIFIED。',
  });
  c6.evidence.push('sessions.txt');
  detail(c6, `session.v4.jsonl.zstd ${ctx.sessions.count ?? '?'} 个`);
  setVerdict(c6, ctx.sessions.ok && ctx.sessions.count > 0 ? 'PASS' : 'UNVERIFIED', ctx.sessions.ok && ctx.sessions.count > 0 ? '' : '没有会话日志');

  // 2026-12-04 02:3x 加 P7：**卡片渲染 = 数据层**（机器判定，不是人看截图）。
  // 之前这一步只能靠人看截图——那就不是端到端自动化。
  // 现在调 `real-device-verify.mjs`：读 state.json → 触发刷新 → 截图 → OCR → 语义比对。
  // 无设备/OCR 失败 → UNVERIFIED（不假装通过）；有设备且比对通过 → PASS；比对失败 → FAIL。
  const c7 = check({
    id: 'P7',
    segment: 'perceive',
    title: '卡片渲染与数据层一致（OCR 机器比对）',
    criterion:
      '`real-device-verify.mjs` exit 0（state.json 的 summary 前 3 段语义块全部出现在卡片截图的 OCR 文本里）→ PASS；exit 1（有不一致/OCR 失败）→ FAIL；无设备（`hdc list targets` 空）→ UNVERIFIED。',
  });
  c7.evidence.push('real-device-verify（截图 + OCR）');
  const p7 = spawnSync(process.execPath, ['scripts/real-device-verify.mjs', '--json'], {
    cwd: ROOT,
    encoding: 'utf8',
    // 2026-12-04 09:2x：**从 180s 提到 420s**。
    // `real-device-verify` 加了「页感知」（Home 3 次 × 翻 3 页 = 最多 9 次截图+OCR），
    // 单次 OCR 约 10-15s，最坏路径 ≈ 3-4 分钟 —— 180s 会在「卡片确实难找」时超时，
    // 而超时的表现是 P7 FAIL，**和「卡片真的不对」长得一样**。宁可等，不要假红。
    timeout: 420_000,
  });
  try {
    if (p7.status === 3 || /no device|not online|不在线|读不到/.test(String(p7.stderr ?? ''))) {
      setVerdict(c7, 'UNVERIFIED', '无设备或设备离线');
      throw new Error('__skip__');
    }
    const r = JSON.parse(String(p7.stdout ?? '{}'));
    for (const line of (r.tokens ?? [])) detail(c7, `语义块命中：${line}`);
    if (Array.isArray(r.missing) && r.missing.length > 0) detail(c7, `缺失：${JSON.stringify(r.missing)}`);
    setVerdict(c7, r.ok === true ? 'PASS' : 'FAIL', r.ok === true ? '' : '卡片文字与 state.json 不一致');
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    if (msg !== '__skip__') {
      // 有设备但比对失败 → FAIL（不能把「设备在但显示错」也算成未验证）
      setVerdict(c7, 'FAIL', `real-device-verify 失败：${msg.slice(0, 120)}`);
    }
  }

  // 手点项：默认 UNVERIFIED，绝不默认通过
  const m1 = check({
    id: 'M1',
    segment: 'perceive',
    manual: true,
    title: '一轮真实对话（手点）',
    criterion:
      '人在对话页发一条消息，看到回复完整出现（流式结束、无「发送失败」）→ 人判 PASS；脚本无法代替，默认 UNVERIFIED（`--interactive` 时才询问 p/f/u，默认 u）。',
  });
  await askManual(m1, '发一条消息，回复完整出现、无发送失败 → p；没做 → u');
  const m2 = check({
    id: 'M2',
    segment: 'perceive',
    manual: true,
    title: '从桌面服务卡片点开进入对话（手点）',
    criterion:
      '回到桌面点 HarmonyGo 服务卡片，能进入应用并落在对话页 → 人判 PASS；默认 UNVERIFIED。P3 是「历史上有过」的机器记录，不能替代这一次。',
  });
  await askManual(m2, '桌面卡片点开能进对话页 → p；没做 → u');
}

// ---------------------------------------------------------------- 交互

let rl = null;

async function askManual(c, passWhen) {
  if (!INTERACTIVE) {
    setVerdict(c, 'UNVERIFIED', '非交互模式：手点步骤未执行');
    return;
  }
  const answer = (
    await rl.question(`  ${c.id} ${c.title}\n    判定：${passWhen}\n    结果 [p=通过 / f=失败 / u=未验证，默认 u] `)
  )
    .trim()
    .toLowerCase();
  if (answer === 'p') setVerdict(c, 'PASS', '人工判定通过');
  else if (answer === 'f') setVerdict(c, 'FAIL', '人工判定失败');
  else setVerdict(c, 'UNVERIFIED', '人工判定未验证');
}

// ---------------------------------------------------------------- 报告

function coverage() {
  const pass = CHECKS.filter((c) => c.verdict === 'PASS').length;
  const fail = CHECKS.filter((c) => c.verdict === 'FAIL').length;
  const unverified = CHECKS.filter((c) => c.verdict === 'UNVERIFIED').length;
  const total = CHECKS.length;
  const ratio = total ? pass / total : 0;
  return { pass, fail, unverified, total, ratio, meetsThreshold: ratio >= MIN_COVERAGE, threshold: MIN_COVERAGE };
}

function decideExitCode(cov, devicePresent) {
  if (!devicePresent) return 3;
  if (cov.fail > 0) return 1;
  if (!cov.meetsThreshold) return 2;
  return 0;
}

function segmentStats(segment) {
  const rows = CHECKS.filter((c) => c.segment === segment);
  const pass = rows.filter((c) => c.verdict === 'PASS').length;
  const fail = rows.filter((c) => c.verdict === 'FAIL').length;
  const unverified = rows.filter((c) => c.verdict === 'UNVERIFIED').length;
  return { pass, fail, unverified, total: rows.length, passRate: rows.length ? pass / rows.length : 0 };
}

const EXIT_MEANING = {
  0: 'PASS：没有 FAIL，且 coverage ≥ 阈值',
  1: '红：至少一条 FAIL（FAIL 优先于覆盖率）',
  2: '覆盖不足：没有 FAIL，但 coverage < 阈值，不许算绿',
  3: '无设备：打印 SKIP: no device，未做真机验收',
};

function writeReport(cov, code, startedAt) {
  const segLines = [];
  for (const [segment, label] of SEGMENTS) {
    const rows = CHECKS.filter((c) => c.segment === segment);
    const s = segmentStats(segment);
    segLines.push(
      '',
      `### ${label}（${segment}） — ${s.pass}/${s.total} PASS（${(s.passRate * 100).toFixed(1)}%）${s.unverified ? `，UNVERIFIED ${s.unverified}` : ''}${s.fail ? `，FAIL ${s.fail}` : ''}`,
      '',
      '| ID | 检查 | 判定 | 判据 | 证据 |',
      '|---|---|---|---|---|',
      ...rows.map(
        (c) =>
          `| ${c.id} | ${c.title}${c.manual ? '（手点）' : ''} | **${c.verdict}** | ${c.criterion.replace(/\|/g, '\\|')} | ${c.evidence.join(', ') || '—'} |`,
      ),
    );
  }

  const detailLines = [];
  for (const [segment, label] of SEGMENTS) {
    detailLines.push('', `### 明细 · ${label}（${segment}）`, '');
    for (const c of CHECKS.filter((x) => x.segment === segment)) {
      detailLines.push(`#### ${c.id} ${c.title} — ${c.verdict}`, '', `判据：${c.criterion}`, '');
      if (c.note) detailLines.push(`备注：${c.note}`, '');
      if (c.evidence.length) detailLines.push(`证据：${c.evidence.join(', ')}`, '');
      if (c.detail.length) detailLines.push(...c.detail.map((d) => `- ${d}`), '');
    }
  }

  const lines = [
    `# HarmonyGo 端到端验收 · ${new Date().toISOString()}`,
    '',
    `- 设备：${ctx.info.model || '未知'}（${ctx.info.devicetype || '?'}）· ${ctx.info.os || '?'} · API ${ctx.info.api || '?'}`,
    `- 应用：${BUNDLE} ${ctx.app.versionName || '?'}（${ctx.app.versionCode || '?'}）· installed=${ctx.app.installed}`,
    `- 设备序列号：不写入（只用于 hdc -t）`,
    `- 命令：node scripts/e2e-acceptance.mjs${INTERACTIVE ? ' --interactive' : '（默认非交互）'}`,
    `- 证据目录：${OUT_DIR}`,
    `- 开始时间：${startedAt.toISOString()}`,
    '',
    '## 结论',
    '',
    `- PASS ${cov.pass} / FAIL ${cov.fail} / UNVERIFIED ${cov.unverified} / 共 ${cov.total}`,
    `- **coverage = ${cov.pass}/${cov.total} = ${(cov.ratio * 100).toFixed(1)}%**（阈值 ${(MIN_COVERAGE * 100).toFixed(0)}%：UNVERIFIED 计入分母，不算通过）`,
    `- 退出码 **${code}** — ${EXIT_MEANING[code]}`,
    '',
    '## 分段结果',
    ...segLines,
    '',
    '## 判据与证据明细',
    ...detailLines,
    '',
    '## 采集异常',
    '',
    ctx.errors.length ? ctx.errors.map((e) => `- [${e.stage}] ${e.message}`).join('\n') : '- 无',
    '',
    '## 原始命令日志',
    '',
    '```',
    ...LOG,
    '```',
    '',
  ];
  fs.writeFileSync(path.join(OUT_DIR, 'report.md'), lines.join('\n'), 'utf8');
}

function writeResult(cov, code, startedAt) {
  const result = {
    tool: 'e2e-acceptance',
    schemaVersion: 1,
    generatedAt: new Date().toISOString(),
    startedAt: startedAt.toISOString(),
    interactive: INTERACTIVE,
    command: `node scripts/e2e-acceptance.mjs${INTERACTIVE ? ' --interactive' : ''}`,
    evidenceDir: OUT_DIR,
    serialRecorded: false,
    device: {
      model: ctx.info.model,
      devicetype: ctx.info.devicetype,
      os: ctx.info.os,
      api: ctx.info.api,
    },
    app: {
      bundle: BUNDLE,
      installed: ctx.app.installed,
      versionName: ctx.app.versionName,
      versionCode: ctx.app.versionCode,
      apiTargetVersion: ctx.app.apiTargetVersion,
    },
    repoExpectation: ctx.repo,
    exitCode: code,
    exitMeaning: EXIT_MEANING[code],
    coverage: {
      pass: cov.pass,
      fail: cov.fail,
      unverified: cov.unverified,
      total: cov.total,
      ratio: Number(cov.ratio.toFixed(4)),
      ratioPercent: Number((cov.ratio * 100).toFixed(1)),
      threshold: cov.threshold,
      meetsThreshold: cov.meetsThreshold,
      formula: 'pass / (pass + fail + unverified)',
    },
    // 扁平字段：调用方不必解析 coverage 对象（`String(r.coverage)` 会得到 "[object Object]"）。
    coveragePct: Number((cov.ratio * 100).toFixed(1)),
    minCoverage: Number((MIN_COVERAGE * 100).toFixed(0)),
    segments: Object.fromEntries(
      SEGMENTS.map(([segment, label]) => [
        segment,
        {
          label,
          ...(() => {
            const s = segmentStats(segment);
            return { pass: s.pass, fail: s.fail, unverified: s.unverified, total: s.total, passRatePercent: Number((s.passRate * 100).toFixed(1)) };
          })(),
        },
      ]),
    ),
    checks: CHECKS.map((c) => ({
      id: c.id,
      segment: c.segment,
      segmentLabel: SEGMENT_LABEL[c.segment],
      title: c.title,
      manual: c.manual,
      verdict: c.verdict,
      criterion: c.criterion,
      note: c.note,
      evidence: c.evidence,
      detail: c.detail,
    })),
    collectionErrors: ctx.errors,
  };
  fs.writeFileSync(path.join(OUT_DIR, 'result.json'), JSON.stringify(result, null, 2), 'utf8');
}

function printSummary(cov, code) {
  hdr('## 结果');
  for (const [segment, label] of SEGMENTS) {
    const s = segmentStats(segment);
    say(`  ${label}（${segment}）：PASS ${s.pass} / FAIL ${s.fail} / UNVERIFIED ${s.unverified} / 共 ${s.total}（${(s.passRate * 100).toFixed(1)}%）`);
  }
  say('');
  say(`  coverage = ${cov.pass}/${cov.total} = ${(cov.ratio * 100).toFixed(1)}%（阈值 ${(MIN_COVERAGE * 100).toFixed(0)}%；UNVERIFIED 计入分母）`);
  say(`  退出码 ${code} — ${EXIT_MEANING[code]}`);
}

// ---------------------------------------------------------------- 主流程

async function main() {
  if (HELP) {
    console.log(`用法：node scripts/e2e-acceptance.mjs [--no-interactive（默认）] [--interactive] [--out <dir>] [--serial <sn>] [--min-coverage 60]
端到端验收闸：装得上（安装/版本/API/files/dsh-home）· 跑得通（进程/端口/bridge-status/日志/boot-report）· 能感知（卡片/界面/状态标记/会话落盘）。
默认非交互：手点项记 UNVERIFIED 并计入 coverage 分母；无设备打印 SKIP: no device 并 exit 3。
退出码：0 PASS 且 coverage≥阈值；1 有 FAIL；2 coverage<阈值；3 无设备。详见 docs/ACCEPTANCE-RUNBOOK.md。`);
    return 0;
  }

  const startedAt = new Date();
  const detected = detectDevice();
  if (detected.devices.length === 0) {
    say('SKIP: no device');
    say(`（${detected.reason || 'hdc list targets 为空'}；接上设备后重跑：node scripts/e2e-acceptance.mjs）`);
    say(`口径与退出码：docs/ACCEPTANCE-RUNBOOK.md`);
    return 3;
  }

  const requested = opt('--serial');
  SERIAL = requested && detected.devices.includes(requested) ? requested : detected.devices[0];
  if (requested && !detected.devices.includes(requested)) {
    say(`! --serial 指定的设备不在 hdc list targets 里，使用默认设备（${detected.devices.length} 台在线）`);
  }

  const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
  OUT_DIR = path.resolve(opt('--out') ?? path.join(os.homedir(), 'Downloads', 'harmony-acceptance', stamp));
  fs.mkdirSync(OUT_DIR, { recursive: true });

  hdr('== HarmonyGo 端到端验收（e2e-acceptance）==');
  say(`证据目录：${OUT_DIR}`);

  rl = INTERACTIVE ? readline.createInterface({ input: process.stdin, output: process.stdout }) : null;
  try {
    await collectStage('device', collectDevice);
    say(`设备：${ctx.info.model || '未知'}（${ctx.info.devicetype || '?'}）· API ${ctx.info.api || '?'} · 应用 ${ctx.app.versionName || '?'}（${ctx.app.versionCode || '?'}）`);
    const ready = await ensureReady();
    if (!ready) say('  ! 60s 内应用未就绪：后续「跑得通」项会按真实状态判 FAIL（不假装就绪）');
    await collectStage('files', collectFiles);
    await collectStage('process', collectProcess);
    await collectStage('network', collectNetwork);
    await collectStage('bridge', collectBridge);
    await collectStage('log', collectLog);
    await collectStage('widget', collectWidget);
    await collectStage('sessions', collectSessions);
    await collectStage('ui', collectUi);
    await revalidateRuntime();

    checkInstall();
    checkRun();
    await checkPerceive();
  } finally {
    rl?.close();
  }

  const cov = coverage();
  const code = decideExitCode(cov, true);
  writeReport(cov, code, startedAt);
  writeResult(cov, code, startedAt);
  printSummary(cov, code);
  say(`  报告：${path.join(OUT_DIR, 'report.md')}`);
  say(`  结果：${path.join(OUT_DIR, 'result.json')}`);
  return code;
}

main().then(
  (code) => process.exit(code),
  (error) => {
    console.error(`e2e-acceptance.mjs 崩溃：${error?.stack ?? error}`);
    process.exit(1);
  },
);
