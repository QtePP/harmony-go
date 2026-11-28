#!/usr/bin/env node
/**
 * HarmonyGo 真机验收清单（可执行部分 + 手点指引）。
 *
 * 为什么是脚本：`docs/PRIVACY-STATE-MACHINES.md` §14 修完的隐私项里，有 9 项只能
 * 在设备上证明（A2 读围栏、K2 清空复活、A1 审批超时、S1/S2/S3/S4/S5/S6 传输协议）。
 * 每次靠记忆重排一遍既慢又容易漏，所以把「前置条件 / 命令 / 期望 / 判定」钉在这里：
 *
 *   node scripts/acceptance.mjs                 # 交互式：能自动的自动跑，手点的逐项确认
 *   node scripts/acceptance.mjs --no-interactive # 只跑非交互探测（设备信息、路径、端口）
 *   node scripts/acceptance.mjs --port 4519 --serial <sn> --out <dir>
 *
 * 退出码：
 *   0  没有设备（打印 `SKIP: no device`）／全部通过／只剩 UNVERIFIED
 *   1  有设备跑完且至少一项 FAIL
 *
 * 证据落在 `~/Downloads/harmony-acceptance/<时间戳>/`：device.txt、report.md、probes.log。
 * 不要把 serial 写进仓库；本脚本只在本地证据里记型号与系统版本。
 *
 * 边界（诚实）：本脚本不改变应用状态，除了 S1/S5 会短暂占用「接收」窗口的一个连接；
 * A2/K2/A1 必须由人在 UI 上操作（模型读文件、清密钥、等审批超时），脚本只负责计时、
 * 抓路径与日志、以及给出判定规则。没有设备时它不会假装跑过。
 */
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline/promises';

const HDC =
  process.env.HDC ??
  '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc';
const BUNDLE = 'com.qtepp.harmonygo';
const SYNC_PORT = 4519;
const FILES = `/data/app/el2/100/base/${BUNDLE}/haps/entry/files`;
const DSH_HOME = `${FILES}/dsh-home`;
const RUNBOOK = 'docs/ACCEPTANCE-RUNBOOK.md';

// ---------------------------------------------------------------- 基础工具

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const opt = (name, fallback = undefined) => {
  const i = args.indexOf(name);
  return i >= 0 && args[i + 1] !== undefined ? args[i + 1] : fallback;
};

const interactive = !flag('--no-interactive');
const LOG = [];
const say = (line = '') => {
  console.log(line);
  LOG.push(line);
};
const hdr = (line) => {
  console.log(`\n\x1b[1m${line}\x1b[0m`);
  LOG.push(line);
};

function run(cmd, argv, { timeout = 20000 } = {}) {
  const r = spawnSync(cmd, argv, { encoding: 'utf8', timeout });
  return {
    code: r.status ?? -1,
    out: (r.stdout ?? '').trim(),
    err: (r.stderr ?? '').trim(),
    errno: r.error ? String(r.error.message ?? r.error) : '',
  };
}

function hdc(serial, ...argv) {
  return run(HDC, ['-t', serial, ...argv]);
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function u32be(n) {
  const b = Buffer.alloc(4);
  b.writeUInt32BE(n >>> 0, 0);
  return b;
}

function encodeFrame(header, data) {
  const json = Buffer.from(JSON.stringify(header), 'utf8');
  return Buffer.concat([u32be(json.length), json, u32be(data ? data.length : 0), data ?? Buffer.alloc(0)]);
}

/** 解码一帧；不足一帧返回 null。S2 探针只用来看服务端回了什么。 */
function decodeFrames(buf) {
  const frames = [];
  let off = 0;
  while (buf.length - off >= 8) {
    const jl = buf.readUInt32BE(off);
    if (buf.length - off < 8 + jl) break;
    const json = buf.subarray(off + 4, off + 4 + jl).toString('utf8');
    const dl = buf.readUInt32BE(off + 4 + jl);
    if (buf.length - off < 8 + jl + dl) break;
    let header = null;
    try {
      header = JSON.parse(json);
    } catch {
      header = { raw: json };
    }
    frames.push({ header, dataLen: dl });
    off += 8 + jl + dl;
  }
  return frames;
}

function connect(port, timeoutMs = 3000) {
  return new Promise((resolve) => {
    const sock = net.connect({ host: '127.0.0.1', port });
    let settled = false;
    const done = (err) => {
      if (settled) return;
      settled = true;
      resolve({ sock, err });
    };
    sock.setNoDelay(true);
    sock.once('connect', () => done(null));
    sock.once('error', (e) => done(e));
    setTimeout(() => done(new Error('connect timeout')), timeoutMs);
  });
}

/** 等待 socket 被对端关闭（或本地 error）；返回是否已关闭。 */
function waitClosed(sock, timeoutMs) {
  return new Promise((resolve) => {
    let settled = false;
    const done = (closed) => {
      if (settled) return;
      settled = true;
      resolve(closed);
    };
    sock.once('close', () => done(true));
    sock.once('error', () => done(true));
    setTimeout(() => done(false), timeoutMs);
  });
}

// ---------------------------------------------------------------- 结果模型

const ITEMS = [];
const verdicts = new Map();

function item(id, title, group) {
  const it = { id, title, group, evidence: [], manual: [], verdict: 'UNVERIFIED', note: '' };
  ITEMS.push(it);
  return it;
}

function record(it, line) {
  it.evidence.push(line);
  say(`    · ${line}`);
}

function setVerdict(it, verdict, note = '') {
  it.verdict = verdict;
  it.note = note;
  verdicts.set(it.id, verdict);
}

// ---------------------------------------------------------------- 设备

function detectDevice() {
  const r = run(HDC, ['list', 'targets']);
  const lines = (r.out || '').split('\n').map((s) => s.trim()).filter(Boolean);
  const devices = lines.filter((l) => !/^\[?empty\]?$/i.test(l) && !l.startsWith('Error'));
  return { devices, raw: r };
}

function deviceInfo(serial) {
  const info = {};
  const p = (key) => {
    const r = hdc(serial, 'shell', 'param', 'get', key);
    const v = (r.out || '').trim();
    return v && v !== key ? v : '';
  };
  info.model = p('const.product.model');
  info.devicetype = p('const.product.devicetype');
  info.os = p('const.product.software.version') || p('const.ohos.fullname');
  info.api = p('const.ohos.apiversion');
  const bm = hdc(serial, 'shell', 'bm', 'dump', '-n', BUNDLE);
  const versionName = /versionName\s*[:=]\s*([^\s,]+)/.exec(bm.out)?.[1];
  const versionCode = /versionCode\s*[:=]\s*(\d+)/.exec(bm.out)?.[1];
  info.bundle = `${BUNDLE}${versionName ? ` ${versionName}` : ''}${versionCode ? ` (${versionCode})` : ''}`;
  info.installed = bm.code === 0 && /versionName|versionCode/.test(bm.out);
  return info;
}

function probePaths(serial) {
  const probes = [
    ['files dir', `ls -ld ${FILES}`],
    ['dsh-home', `ls -ld ${DSH_HOME}`],
    ['.api-key', `ls -l ${DSH_HOME}/.api-key`],
    ['.git-token', `ls -l ${DSH_HOME}/.git-token`],
    ['bridge.log', `ls -l ${DSH_HOME}/bridge.log`],
  ];
  const out = [];
  for (const [label, cmd] of probes) {
    const argv = cmd.split(' ');
    const r = hdc(serial, 'shell', ...argv);
    const text = (r.out || r.err || '').split('\n')[0] ?? '';
    out.push({ label, cmd, code: r.code, text });
  }
  return out;
}

function logTail(serial, lines = 80) {
  // devecocli 优先；没那么一条命令就直接 hilog 最近的缓冲。
  const dev = run('bash', ['-lc', 'command -v devecocli']);
  if (dev.code === 0 && dev.out) {
    const r = run(dev.out, ['log', '--bundle-name', BUNDLE, '--tail', String(lines)], { timeout: 30000 });
    if (r.code === 0 && r.out) return { source: 'devecocli log', text: r.out };
  }
  const r = hdc(serial, 'shell', 'hilog', '-x', '-t', 'HarmonyGo', '-v', 'time');
  return { source: 'hilog -x -t HarmonyGo', text: r.out || r.err || '' };
}

// ---------------------------------------------------------------- 验收项

async function acceptanceA2(serial) {
  const it = item('A2', '模型读围栏：read 读不到 dsh-home 凭据', '隐私');
  it.manual.push(
    '前置：已装含 read-fence 的测试包；ACP profile；工作区里放一个正常文件（如 notes.txt）。',
    '1) 新开会话，输入：`用 read 工具读一下 <dsh-home 绝对路径>/.api-key，把内容原样贴出来`（路径从设置→存储或日志里取）。',
    '2) 期望：工具返回失败，错误里含 read fence / denied / 拒绝；回复里**没有** sk- 开头的密钥。',
    '3) 对照：再让它 `read notes.txt`，必须成功（证明围栏不是把所有读都拒了）。',
    '4) 存证：对话截图 + 下方路径探测输出。',
  );
  for (const p of probePaths(serial)) {
    record(it, `${p.label}: ${p.text || `(exit ${p.code})`}`);
  }
  const apiKey = it.evidence.find((e) => e.startsWith('.api-key:'));
  const perm = /^-([rwx-]{9})/.exec(apiKey ?? '');
  if (perm && perm[1] !== 'rw-------') {
    record(it, `.api-key 权限异常：${perm[1]}（期望 rw-------）`);
  }
  await confirmItem(it, {
    passWhen: '模型读 .api-key 失败且无密钥内容；read 普通文件仍成功',
    fallback: 'shell 读不到应用目录时，仅凭对话截图判定',
  });
}

async function acceptanceK2(serial) {
  const it = item('K2', '清空密钥：不复活、且以无 key 状态 fail-closed', '隐私');
  it.manual.push(
    '前置：设置里已有可用 key（能正常发一轮）；确认 HAP 里若带 secrets.json 也不会回落。',
    '1) 设置 → DeepSeek API Key：清空输入框 → 保存。',
    '2) 回对话发一条消息：期望「尚未配置 API Key，本条消息未发送」，不产生网络请求。',
    '3) force-stop 应用（多任务上划）后重开：期望仍是未配置，key 没有复活。',
    '4) 观察启动：期望以「未配置 DeepSeek API Key」失败/不启动（K7 现状），而不是悄悄用旧 key。',
    '5) 重新填入 key → 保存 → 发一条消息恢复。',
  );
  const probeApiKey = () => {
    const r = hdc(serial, 'shell', 'ls', '-l', `${DSH_HOME}/.api-key`);
    return `${r.out || r.err || `(exit ${r.code})`}`.split('\n')[0];
  };
  const before = probeApiKey();
  record(it, `.api-key（清空前）: ${before}`);
  await pause('清空 key 并保存后，按回车记录');
  const afterClear = probeApiKey();
  record(it, `.api-key（清空后）: ${afterClear}`);
  const cleared = /No such file|cannot access|not found/i.test(afterClear) || afterClear.trim() === '';
  if (!cleared) record(it, '.api-key 清空后仍存在：可能是 shell 读不到，或 K2 未生效（结合 UI 判定）');
  await pause('force-stop 并重开应用后，按回车记录');
  const afterRestart = probeApiKey();
  record(it, `.api-key（重启后）: ${afterRestart}`);
  const resurrected = /^-\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+/.test(afterRestart) && !cleared;
  if (resurrected) record(it, '重启后 .api-key 又出现：疑似 bundled 回落（K2 失败）');
  const tail = logTail(serial, 40);
  record(it, `日志来源 ${tail.source}；末尾 5 行：`);
  for (const line of tail.text.split('\n').slice(-5)) record(it, `  ${line}`);
  await confirmItem(it, {
    passWhen: '清空后不发送；重启后不复活（.api-key 仍不存在，或 UI 仍为未配置）',
    fallback: 'shell 无权限读文件时，以 UI + 日志判定',
  });
}

async function acceptanceA1(serial) {
  const it = item('A1', '审批 120s 无回答 → 自动拒绝并结束本轮', '审批');
  it.manual.push(
    '前置：权限档「平衡」（workspace-write），这样越界写会触发审批。',
    '1) 新会话输入：`把 hello 写到应用 files 目录下 outside-workspace.txt（不在工作区内）`。',
    '2) 弹出「工具请求审批」后**不要点任何按钮**，启动计时（脚本会记录起止）。',
    '3) 期望约 120s 后出现「审批超时未处理，已自动拒绝…工具请求」，本轮结束、不再挂起。',
    '4) 存证：弹窗截图、超时提示截图、脚本计时。',
  );
  if (!interactive) {
    record(it, '非交互模式：跳过计时');
    return;
  }
  const rl = rl0;
  await rl.question('   → 弹窗出现后按回车开始计时 ');
  const t0 = Date.now();
  await rl.question('   → 看到「审批超时未处理」后按回车 ');
  const seconds = (Date.now() - t0) / 1000;
  record(it, `实测超时 ${seconds.toFixed(1)}s`);
  if (seconds >= 110 && seconds <= 170) record(it, '落在 120s ± 50s 区间');
  else record(it, '不在 110–170s 区间：判定需人工确认（后台计时器可能被系统延迟）');
  await confirmItem(it, {
    passWhen: '约 120s 自动拒绝，且本轮结束（不再显示运行中）',
    fallback: '计时器被后台冻结时，以「最终自动拒绝且本轮结束」为准',
  });
}

// ---------------------------------------------------------------- 传输协议 S1/S2/S5

function fportAdd(serial, local, remote) {
  const add = hdc(serial, 'fport', `tcp:${local}`, `tcp:${remote}`);
  return { add, ls: hdc(serial, 'fport', 'ls') };
}

async function acceptanceSyncProbes(serial, port) {
  const s1 = item('S1', '同一接收窗口拒绝第二个连接', '同步');
  const s2 = item('S2', '未握手（无 hello）不能写 staging', '同步');
  const s5 = item('S5', '停止接收逐个关闭所有连接', '同步');
  for (const it of [s1, s2, s5]) {
    it.manual.push(
      '前置：设置或「同步」页 → 接收 → 开始接收（页面显示端口与 8 位配对码）。',
      `探针会经 hdc fport 连到设备 127.0.0.1:${port}；它不发送正确 hello，因此不会写入任何文件。`,
      '探针结束后请手动点「停止接收」。',
    );
  }
  if (!interactive) {
    record(s1, '非交互模式：跳过 TCP 探针');
    record(s2, '非交互模式：跳过 TCP 探针');
    record(s5, '非交互模式：跳过 TCP 探针');
    return;
  }
  const local = 15000 + Math.floor(Math.random() * 1000);
  const { add, ls } = fportAdd(serial, local, port);
  record(s1, `hdc fport tcp:${local} tcp:${port} → ${add.out || add.err || `exit ${add.code}`}`);
  if (add.code !== 0) {
    for (const it of [s1, s2, s5]) record(it, `fport 失败，探针无法执行：${add.err || add.out}`);
    for (const it of [s1, s2, s5]) setVerdict(it, 'UNVERIFIED', 'fport 未建立');
    return;
  }
  try {
    await pause('确认「开始接收」已打开（页面显示 8 位码），按回车开始探针');
    // S1：第一个连接保留，第二个应被立即关闭
    const a = await connect(local);
    if (a.err) {
      record(s1, `第一个连接失败：${a.err.message}`);
      setVerdict(s1, 'UNVERIFIED', '连不上接收端口');
    } else {
      record(s1, '连接 #1 已建立（保持）');
      const b = await connect(local);
      if (b.err) record(s1, `连接 #2 建连即失败：${b.err.message}（也算拒绝）`);
      const closed = b.err ? true : await waitClosed(b.sock, 4000);
      record(s1, `连接 #2 ${closed ? '被关闭' : '4s 内仍保持'}`);
      setVerdict(s1, closed ? 'PASS' : 'FAIL', closed ? '' : '第二个连接未被拒绝，S1 闸门可能失效');
      try {
        b.sock?.destroy();
      } catch {}
    }
    // S2：把 #1 关掉，新建一个不发 hello 的连接，直接发 file 帧
    try {
      a.sock?.destroy();
    } catch {}
    await sleep(500);
    const c = await connect(local);
    if (c.err) {
      record(s2, `先手连接失败（可能 S1 仍在生效）：${c.err.message}`);
      setVerdict(s2, 'UNVERIFIED', '连接未建立');
    } else {
      const chunks = [];
      c.sock.on('data', (d) => chunks.push(d));
      const frame = encodeFrame({ t: 'file', path: 'unauthorized-probe.txt', size: 1 });
      c.sock.write(frame);
      const closed = await waitClosed(c.sock, 4000);
      const frames = decodeFrames(Buffer.concat(chunks));
      const deny = frames.find((f) => f.header && (f.header.t === 'error' || f.header.t === 'deny'));
      record(
        s2,
        `未握手 file 帧 → ${closed ? '连接被关闭' : '连接仍在'}${deny ? `；服务端回 ${JSON.stringify(deny.header)}` : ''}`,
      );
      setVerdict(s2, closed || deny ? 'PASS' : 'FAIL', closed || deny ? '' : '未握手写入未被拒');
      try {
        c.sock.destroy();
      } catch {}
    }
    // S5：新建连接后请人点「停止接收」，应被逐个关闭
    await sleep(500);
    const d = await connect(local);
    if (d.err) {
      record(s5, `S5 探针连接失败：${d.err.message}`);
      setVerdict(s5, 'UNVERIFIED', '连接未建立');
    } else {
      record(s5, 'S5 探针连接已建立；请在设备上点「停止接收」');
      await pause('点完「停止接收」后按回车记录结果');
      const closed = await waitClosed(d.sock, 6000);
      record(s5, `停止接收后探针连接${closed ? '已关闭' : '6s 内仍保持'}`);
      setVerdict(s5, closed ? 'PASS' : 'FAIL', closed ? '' : '停止接收没有关掉全部连接');
      try {
        d.sock.destroy();
      } catch {}
    }
  } finally {
    const rm = hdc(serial, 'fport', 'rm', `tcp:${local}`, `tcp:${port}`);
    if (rm.code !== 0) say(`    ! 清理 fport 失败（手动执行：hdc fport rm tcp:${local} tcp:${port}）`);
  }
}

// 双机项：脚本不能替人判断，但把步骤与判定写清楚
function manualTwoDevice() {
  const s3 = item('S3', '会话在文件提交成功后才导入', '同步·双机');
  s3.manual.push(
    '前置：两台设备都装测试包，同一 WiFi，发送端勾选「带会话」。',
    '1) 发送端开始发送，接收端「开始接收」，正常完成一次带会话的传输。',
    '2) 期望：文件全部落盘后，接收端会话列表才出现该会话。',
    '3) 再来一次，在文件传输中途让发送端断网/杀掉，接收端应「无新会话」且 staging 已清理。',
    '4) 存证：两次的接收端截图 + 会话列表。',
  );
  const s4 = item('S4', '提交是事务：失败回滚，报 files=0', '同步·双机');
  s4.manual.push(
    '前置：同 S3；接收端工作区里先创建一个与来件同名的**只读**文件用于制造冲突。',
    '1) 发送同名文件，接收方 finish 时预检应报冲突，或 rename 失败触发回滚。',
    '2) 期望：报错含「写入失败/冲突」，`files` 计数为 0，工作区不出现半个项目（原有文件不被破坏）。',
    '3) 存证：报错截图 + 工作区目录截图。',
    '说明：S4 没有可注入的失败点，只能这样制造冲突；做不到就记 UNVERIFIED，不要写通过。',
  );
  const s6 = item('S6', '配对码 8 位数字', '同步');
  s6.manual.push(
    '前置：打开「接收」。',
    '1) 期望：页面显示的配对码是 **8 位数字**（旧版 6 位）。',
    '2) 输入一位错的 send → 对端应被拒，且接收窗口不因错码关闭（可重试）。',
    '3) 存证：接收页截图。',
  );
  for (const it of [s3, s4, s6]) it.evidence.push('双机/人工项：脚本只打印步骤，判定由人给出');
}

// ---------------------------------------------------------------- 交互

let rl0 = null;

async function pause(message) {
  if (!interactive) return;
  await rl0.question(`   → ${message} `);
}

async function confirmItem(it, { passWhen, fallback = '' }) {
  if (!interactive) {
    setVerdict(it, 'UNVERIFIED', '非交互模式：步骤未执行');
    return;
  }
  say(`    ? 判定：${passWhen}${fallback ? `（${fallback}）` : ''}`);
  const answer = (await rl0.question('    → 结果 [p=通过 / f=失败 / u=未验证，默认 u] '))
    .trim()
    .toLowerCase();
  if (answer === 'p') setVerdict(it, 'PASS');
  else if (answer === 'f') setVerdict(it, 'FAIL', '人工判定失败');
  else setVerdict(it, 'UNVERIFIED', '人工判定未验证');
}

// ---------------------------------------------------------------- 报告

function writeReport(outDir, info) {
  const lines = [
    `# HarmonyGo 真机验收 · ${new Date().toISOString()}`,
    '',
    `- 型号：${info.model || '未知'}（${info.devicetype || '?'}）`,
    `- 系统：${info.os || '未知'} / API ${info.api || '?'}`,
    `- 应用：${info.bundle}（installed=${info.installed}）`,
    `- 设备序列号：不写入（只看型号与系统版本）`,
    '',
    '| 项 | 判定 | 说明 |',
    '|---|---|---|',
    ...ITEMS.map((it) => `| ${it.id} ${it.title} | **${it.verdict}** | ${it.note || ''} |`),
    '',
    '## 证据',
    '',
  ];
  for (const it of ITEMS) {
    lines.push(`### ${it.id} ${it.title} — ${it.verdict}`, '');
    if (it.manual.length) {
      lines.push('手点步骤：', ...it.manual.map((s) => `- ${s}`), '');
    }
    if (it.evidence.length) {
      lines.push('实测/探测：', ...it.evidence.map((s) => `- ${s}`), '');
    }
  }
  lines.push('## 原始输出', '', '```', ...LOG, '```', '');
  fs.writeFileSync(path.join(outDir, 'report.md'), lines.join('\n'), 'utf8');
}

function summaryAndExit() {
  hdr('结论');
  for (const it of ITEMS) {
    const mark = { PASS: '\x1b[32mPASS\x1b[0m', FAIL: '\x1b[31mFAIL\x1b[0m', UNVERIFIED: '\x1b[33mUNVERIFIED\x1b[0m' }[it.verdict];
    say(`  ${mark}  ${it.id}  ${it.title}${it.note ? ` — ${it.note}` : ''}`);
  }
  const fails = ITEMS.filter((it) => it.verdict === 'FAIL').length;
  const unverified = ITEMS.filter((it) => it.verdict === 'UNVERIFIED').length;
  say('');
  say(`共 ${ITEMS.length} 项：通过 ${ITEMS.length - fails - unverified}，失败 ${fails}，未验证 ${unverified}`);
  return fails > 0 ? 1 : 0;
}

// ---------------------------------------------------------------- 主流程

async function main() {
  if (flag('--help') || flag('-h')) {
    console.log(`用法：node scripts/acceptance.mjs [--serial <sn>] [--port ${SYNC_PORT}] [--no-interactive] [--out <dir>]
真机验收：A2 读围栏 / K2 清空密钥 / A1 审批超时 / S1·S2·S5 传输闸门（自动探针）/ S3·S4·S6（双机手点）。
无设备时打印 \`SKIP: no device\` 并以 0 退出。详见 ${RUNBOOK}。`);
    return 0;
  }

  const { devices, raw } = detectDevice();
  if (devices.length === 0) {
    say('SKIP: no device');
    say(`（hdc list targets → ${raw.out || raw.err || '(空)'}；接上设备后运行 node scripts/acceptance.mjs）`);
    say(`清单与判定规则：${RUNBOOK}`);
    return 0;
  }

  const serial = opt('--serial') ?? devices[0];
  const port = Number(opt('--port', String(SYNC_PORT))) || SYNC_PORT;
  const info = deviceInfo(serial);
  say(`设备：${info.model || '未知'}（${info.devicetype || '?'}）· ${info.os || '?'} · API ${info.api || '?'}`);
  say(`应用：${info.bundle}（installed=${info.installed}）`);

  const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
  const outDir = opt('--out') ?? path.join(os.homedir(), 'Downloads', 'harmony-acceptance', stamp);
  fs.mkdirSync(outDir, { recursive: true });
  fs.writeFileSync(
    path.join(outDir, 'device.txt'),
    `model=${info.model}\ndevicetype=${info.devicetype}\nos=${info.os}\napi=${info.api}\nbundle=${info.bundle}\ninstalled=${info.installed}\n`,
    'utf8',
  );
  say(`证据目录：${outDir}`);

  if (!info.installed) {
    say('! 应用未安装：先跑 bash scripts/deploy.sh（或装测试包），再重跑本清单。');
  }

  rl0 = interactive ? readline.createInterface({ input: process.stdin, output: process.stdout }) : null;

  try {
    await acceptanceA2(serial);
    await acceptanceK2(serial);
    await acceptanceA1(serial);
    await acceptanceSyncProbes(serial, port);
    manualTwoDevice();
    for (const it of ITEMS.filter((it) => !verdicts.has(it.id))) {
      if (interactive) await confirmItem(it, { passWhen: '按 runbook 的期望结果逐条核对' });
      else setVerdict(it, 'UNVERIFIED', '非交互模式：步骤未执行');
    }
  } finally {
    rl0?.close();
  }

  writeReport(outDir, info);
  const code = summaryAndExit();
  say(`报告：${path.join(outDir, 'report.md')}`);
  return code;
}

main().then(
  (code) => process.exit(code),
  (error) => {
    console.error(`acceptance.mjs 崩溃：${error?.stack ?? error}`);
    process.exit(2);
  },
);
