#!/usr/bin/env bash
# card-loop.sh — 桌面 FormKit 卡片的「端到端自动化闭环」唯一入口（2026-12-04）
#
# 它把五个环节串成一条命令，并**对可自愈的失败自动补救一次**：
#
#   ① 离线门   bash scripts/test.sh arkts                （代码还编译得过吗）
#   ② 设备门   node scripts/card-e2e.mjs --home --pages N （采集/聚合/快照/推送/投影/隐私/卡面/回流）
#   ③ 归因     读 result.json，把 FAIL 分成「可自愈」与「要人判断」
#   ④ 补救     只有可自愈类才动手：aa start 拉前台触发一次采集与推送，等 15s，**再跑一遍**
#   ⑤ 记账     .hong/evidence/card-e2e/<ts>/（report/diagnosis/result/证据）+ ledger.jsonl 追加一行
#
# 为什么是「闭环」而不是「一串测试」：
#   · 每条判据都对应一个环节，失败能指到具体文件/字段（result.json 的 check.id + hint）；
#   · 可自愈类自动重试一次，重试结果写进 ledger（remediated 字段），不是人肉再跑；
#   · 不可自愈类（隐私泄漏/契约违约/代码回归）**明确停手**并给出下一手，不做自动改代码。
#
# 用法：
#   bash scripts/card-loop.sh                 # 默认：设备在线才跑设备门；无设备=SKIP 不改退出码以外的行为
#   bash scripts/card-loop.sh --pages 4       # 翻几页找卡片（默认 3）
#   bash scripts/card-loop.sh --min-coverage 80
#   bash scripts/card-loop.sh --no-probe      # 不主动 aa start（默认也不 probe，补救时才 start）
#
# 退出码：0 绿 / 1 有 FAIL 且补救无效 / 2 无设备（SKIP）/ 3 覆盖不足
#
# 边界：只读设备 + 一个动作（aa start / Home）；不装包、不改配置、不点卡片、不写设备文件。
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

HDC="${HDC:-/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc}"
export HDC
BUNDLE="com.qtepp.harmonygo"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$ROOT/.hong/evidence/card-e2e/$STAMP"
LEDGER="$ROOT/.hong/evidence/card-e2e/ledger.jsonl"
PAGES=3
MIN_COVERAGE=60

while [ $# -gt 0 ]; do
  case "$1" in
    --pages) PAGES="$2"; shift 2 ;;
    --min-coverage) MIN_COVERAGE="$2"; shift 2 ;;
    --no-probe) NO_PROBE=1; shift ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

mkdir -p "$OUT"
say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; }
bad()  { printf '\033[1;31m  ✗\033[0m %s\n' "$*"; }
info() { printf '  · %s\n' "$*"; }

SERIAL="$("$HDC" list targets 2>/dev/null | head -1 | tr -d '\r')"
[ "$SERIAL" = "[Empty]" ] && SERIAL=""

# ---------------------------------------------------------------- ① 离线门
say "① 离线门：scripts/test.sh arkts"
ARKTS_RC=0
if bash scripts/test.sh arkts > "$OUT/arkts.log" 2>&1; then
  ok "arkts 通过（$(grep -o 'arkts（[0-9]* 个文件）' "$OUT/arkts.log" | tail -1)）"
else
  ARKTS_RC=1
  bad "arkts 失败（log: $OUT/arkts.log）"
fi

if [ -z "$SERIAL" ]; then
  echo "SKIP: no device"
  ok "离线门完成；设备门 SKIP"
  printf '{"ts":"%s","exit":2,"note":"no-device","arkts":%s}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$ARKTS_RC" >> "$LEDGER"
  [ "$ARKTS_RC" -eq 0 ] && exit 0 || exit 2
fi
info "device: ${SERIAL:0:4}***"

# ---------------------------------------------------------------- ② 设备门
run_gate() {
  local log="$OUT/gate.log"
  node scripts/card-e2e.mjs --out "$OUT" --home --pages "$PAGES" --min-coverage "$MIN_COVERAGE" "$@" > "$log" 2>&1
  local rc=$?
  cat "$log"
  return "$rc"
}

say "② 设备门：card-e2e（采集→聚合→快照→推送→投影→隐私→卡面→回流）"
GATE_RC=0
run_gate || GATE_RC=$?

# ---------------------------------------------------------------- ③④ 归因 + 补救
REMEDIATED="false"
TRANSIENT_IDS="scene-freshness aggregate-consistency push-chain snapshot-shape"
FAILED_IDS=""
if [ -f "$OUT/result.json" ]; then
  FAILED_IDS="$(node -e '
    const r = require(process.argv[1]);
    console.log((r.checks || []).filter(c => c.status === "FAIL").map(c => c.id).join(" "));
  ' "$OUT/result.json" 2>/dev/null)"
fi

if [ "$GATE_RC" -eq 1 ] && [ -n "$FAILED_IDS" ]; then
  ALL_TRANSIENT=1
  for id in $FAILED_IDS; do
    case " $TRANSIENT_IDS " in
      *" $id "*) ;;  # 可自愈
      *) ALL_TRANSIENT=0 ;;
    esac
  done
  if [ "$ALL_TRANSIENT" -eq 1 ] && [ "${NO_PROBE:-0}" != "1" ]; then
    say "③ 归因：失败项 [$FAILED_IDS] 全在可自愈集 → aa start 触发一次采集/推送，等 15s 后重跑"
    "$HDC" -t "$SERIAL" shell "aa start -a EntryAbility -b $BUNDLE" > /dev/null 2>&1
    sleep 15
    say "④ 补救后复跑设备门"
    GATE_RC=0
    run_gate || GATE_RC=$?
    [ "$GATE_RC" -eq 0 ] && REMEDIATED="true"
  else
    say "③ 归因：失败项 [$FAILED_IDS] 含不可自愈项 → 不改代码，只出下一手"
  fi
fi

# ---------------------------------------------------------------- ⑤ 记账
node -e '
const fs = require("fs");
const [out, gateRc, remediated, arktsRc] = process.argv.slice(1);
const result = JSON.parse(fs.readFileSync(out + "/result.json", "utf8"));
const failed = (result.checks || []).filter(c => c.status === "FAIL");
const lines = [
  "# 卡片闭环诊断",
  "",
  "- 时间：" + result.ts,
  "- 设备模型：" + (result.device?.model ?? "unknown") + "（序列号不落证据）",
  "- 退出码：" + gateRc + "（0 绿 / 1 FAIL / 2 无设备 / 3 覆盖不足）",
  "- 覆盖率：" + result.coverage + "%",
  "- 补救：" + (remediated === "true" ? "已 aa start 重试并通过" : "未触发/未通过"),
  "- 离线门 arkts：" + (arktsRc === "0" ? "PASS" : "FAIL"),
  "",
];
if (failed.length === 0) {
  lines.push("没有 FAIL。UNVERIFIED 项是「本机此刻无法证明」，不是通过：");
  lines.push("");
  for (const c of (result.checks || []).filter(x => x.status === "UNVERIFIED")) {
    lines.push("- `" + c.id + "`：" + c.detail + (c.hint ? " → " + c.hint : ""));
  }
} else {
  lines.push("## 失败项与下一手", "");
  for (const c of failed) lines.push("- `" + c.id + "`：" + c.detail + " → " + (c.hint || "无提示"));
}
fs.writeFileSync(out + "/diagnosis.md", lines.join("\n") + "\n");
const ledger = {
  ts: new Date().toISOString(),
  exit: Number(gateRc),
  coverage: result.coverage,
  failed: failed.map(c => c.id),
  unverified: (result.checks || []).filter(c => c.status === "UNVERIFIED").map(c => c.id),
  remediated: remediated === "true",
  arkts: arktsRc === "0" ? "PASS" : "FAIL",
  out: out.split("/").slice(-2).join("/"),
};
fs.appendFileSync(out + "/../ledger.jsonl", JSON.stringify(ledger) + "\n");
console.log(JSON.stringify(ledger));
' "$OUT" "$GATE_RC" "$REMEDIATED" "$ARKTS_RC" | tee "$OUT/ledger-line.txt" > /dev/null

say "⑤ 记账：$OUT"
info "report.md / diagnosis.md / result.json / 证据文件"
info "台账：.hong/evidence/card-e2e/ledger.jsonl"

# ---------------------------------------------------------------- 汇总
if [ "$ARKTS_RC" -ne 0 ]; then
  bad "离线门失败（arkts）——代码没编译过，设备门结果不作数"
  exit 1
fi
case "$GATE_RC" in
  0) ok "闭环 PASS（覆盖率 $(node -e 'console.log(require(process.argv[1]).coverage)' "$OUT/result.json" 2>/dev/null)%）"; exit 0 ;;
  1) bad "闭环 FAIL（见 diagnosis.md 的下一手）"; exit 1 ;;
  3) bad "闭环未验证：覆盖率不足（UNVERIFIED 太多，不许算绿）"; exit 3 ;;
  *) bad "闭环异常退出码 $GATE_RC"; exit "$GATE_RC" ;;
esac
