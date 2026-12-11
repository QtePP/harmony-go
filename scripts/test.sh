#!/usr/bin/env bash
#
# One entry point for every check this repo has.
#
# Why this exists: `devecocli` has no `test` command, and the three test paths
# this project needs live in three unrelated places (node --test inside the
# payload tree, hvigor for LocalUnit, `aa test` on the device). Each has its own
# output format and its own trap. Those traps are written down below, next to
# the code that works around them.
#
# Usage:
#   bash scripts/test.sh              # everything
#   bash scripts/test.sh tla          # TLA+ privacy state machines (TLC)
#   bash scripts/test.sh unit         # payload plugins (node --test)
#   bash scripts/test.sh arkts        # ArkTS static check
#   bash scripts/test.sh local        # LocalUnit tests (host-side, hvigor)
#   bash scripts/test.sh device       # 端到端验收闸（装得上/跑得通/能感知；无设备 exit 3）
#   bash scripts/test.sh card         # 卡片端到端闸（采集→聚合→快照→推送→投影→隐私→卡面→回流；无设备 exit 2）
#   bash scripts/test.sh ohosTest     # on-device Hypium tests (ohosTest)
#   bash scripts/test.sh ui "计划"    # AI visual verification (devecocli verify)
#
# Options:
#   --device <serial>   target device (default: first connected)
#   --no-jitless        skip the extra --jitless pass on the payload suites
#   --no-signing        assume build-profile.json5 already carries signing

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# hdc 允许用环境变量覆盖：无设备模拟（HDC=/usr/bin/true）与非标准安装路径都要能跑；
# 子进程（端到端闸 scripts/e2e-acceptance.mjs）读的是同一个 HDC 变量。
HDC="${HDC:-/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc}"
export HDC
DEVECO_HOME=/Applications/DevEco-Studio.app/Contents
export DEVECO_SDK_HOME="$DEVECO_HOME/sdk"
export NODE_HOME="$DEVECO_HOME/tools/node"
export JAVA_HOME="$DEVECO_HOME/jbr/Contents/Home"
HVIGORW="$DEVECO_HOME/tools/hvigor/bin/hvigorw"

PAYLOAD="$ROOT/.build/payload/profile-ohos/profiles/ohos/node_modules/@ohos"

DEVICE_SERIAL=""
RUN_JITLESS=1
NEED_SIGNING=1

# ---------------------------------------------------------------- reporting

FAILED_SUITES=()
PASSED_SUITES=()
SKIPPED_SUITES=()

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; PASSED_SUITES+=("$*"); }
bad()  { printf '\033[1;31m  ✗\033[0m %s\n' "$*"; FAILED_SUITES+=("$*"); }
skip() { printf '\033[1;33m  –\033[0m %s\n' "$*"; SKIPPED_SUITES+=("$*"); }
# 2026-12-01 19:51 加：note() 记「跑过了但不是档通过」的信息（如判决器自检）。
# 为什么需要：summary 原来只统计 ok/bad/skip，于是 visual 的「✓ 自检 4/4」在最终汇总里
# 和「通过 0，跳过 1」混在一起——自检通过 ≠ 比对通过，但读者看不到前者发生过。
# 判据：一个永远 skip 的档，至少要让「它的判据还活着」这件事在 summary 里留痕。
note() { printf '\033[1;36m  ·\033[0m %s\n' "$*"; NOTES+=("$*"); }
NOTES=()

summary() {
  echo
  echo "──────────────────────────────────────────"
  if [ ${#FAILED_SUITES[@]} -eq 0 ]; then
    printf '\033[1;32m全部通过\033[0m'
  else
    printf '\033[1;31m%d 项失败\033[0m' "${#FAILED_SUITES[@]}"
  fi
  printf '（通过 %d' "${#PASSED_SUITES[@]}"
  [ ${#SKIPPED_SUITES[@]} -gt 0 ] && printf '，跳过 %d' "${#SKIPPED_SUITES[@]}"
  printf '）\n'
  if [ ${#FAILED_SUITES[@]} -gt 0 ]; then
    for s in "${FAILED_SUITES[@]}"; do echo "  ✗ $s"; done
  fi
  if [ ${#SKIPPED_SUITES[@]} -gt 0 ]; then
    for s in "${SKIPPED_SUITES[@]}"; do echo "  – $s"; done
  fi
  if [ ${#NOTES[@]} -gt 0 ]; then
    for s in "${NOTES[@]}"; do echo "  · $s"; done
  fi
  echo "──────────────────────────────────────────"
  [ ${#FAILED_SUITES[@]} -eq 0 ] || exit 1
}

# ---------------------------------------------------------------- signing
#
# TRAP: never restore build-profile.json5 from a file backup. An earlier
# attempt copied the *signed* file aside and copied it back, which wrote the
# real store/key passwords into a tracked file. git is the only trustworthy
# baseline for "no signing configured".

restore_signing() {
  if [ "$NEED_SIGNING" = "1" ]; then
    git checkout -- build-profile.json5 2>/dev/null || true
  fi
}

inject_signing() {
  [ "$NEED_SIGNING" = "1" ] || return 0
  local src="build-profile.signing.json5"
  if [ ! -f "$src" ]; then
    return 1
  fi
  python3 - "$src" <<'PY'
import re, sys
sig = open(sys.argv[1]).read()
m = re.search(r'signingConfigs:\s*\[(.*?)\n\s*\],', sig, re.S)
if not m:
    sys.exit("cannot find signingConfigs block in " + sys.argv[1])
p = 'build-profile.json5'
s = open(p).read()
if 'signingConfigs: [],' not in s:
    sys.exit("build-profile.json5 is not in the stripped state; run git checkout first")
open(p, 'w').write(s.replace('signingConfigs: [],', m.group(0)))
PY
}

trap restore_signing EXIT

# ---------------------------------------------------------------- suites

suite_unit() {
  say "payload 插件单测（node --test）"
  if [ ! -d "$PAYLOAD" ]; then
    skip "payload 树不存在，先跑 node scripts/assemble-payload.mjs"
    return
  fi
  local suites="dsh-tool-fs-search-js dsh-ptc-runtime-vm dsh-credentials-live dsh-boot-report dsh-tool-git dsh-tool-user-profile dsh-tool-office dsh-tool-html dsh-tool-python dsh-context-ledger dsh-ontology dsh-trigger-engine"
  for name in $suites; do
    local dir="$PAYLOAD/$name"
    if [ ! -d "$dir/test" ]; then
      skip "${name}（无 test 目录）"
      continue
    fi
    # node --test reports pass/fail properly and exits non-zero, so the exit
    # code is the signal here — unlike hvigor below.
    local out
    out=$( cd "$dir" && node --test test/*.test.mjs 2>&1 )
    if [ $? -eq 0 ]; then
      # node --test prints "ℹ pass N" on newer builds and "# pass N" on older
      # ones; accept either rather than pinning to one formatter.
      local n; n=$(printf '%s\n' "$out" | grep -E '(^ℹ|^#) pass [0-9]+' | grep -oE '[0-9]+' | tail -1)
      ok "$name ${n:+($n 通过)}"
    else
      bad "$name"
      printf '%s\n' "$out" | grep -E '^not ok|^✖|(^ℹ|^#) fail' | head -8
    fi
    if [ "$RUN_JITLESS" = "1" ] && [ "$name" = "dsh-ptc-runtime-vm" ]; then
      # --jitless proves the engine has no WASM path, which is the device's
      # only execution mode. A suite that passes only with JIT is a suite that
      # will fail on the phone.
      local jout
      jout=$( cd "$dir" && node --jitless --test test/*.test.mjs 2>&1 )
      if [ $? -eq 0 ]; then
        ok "$name --jitless"
      else
        bad "$name --jitless"
        printf '%s\n' "$jout" | grep -E '^not ok|^✖' | head -5
      fi
    fi
  done

  # The computer-side sync peer is not part of the payload, but it speaks the
  # device's protocol and it writes files, so it gets the same treatment. Two
  # silent-corruption bugs lived here (files arriving 0 bytes, every file
  # recorded under the last name) — a demo passed while the data was wrong.
  # The model-facing read fence ships as a plain ESM module plus its suite at
  # the payload root; it has no dsh imports, so it runs from the repo copy too.
  if [ -f "$ROOT/host/read-fence.test.mjs" ]; then
    local fout
    fout=$( cd "$ROOT" && node --test host/read-fence.test.mjs 2>&1 )
    if [ $? -eq 0 ]; then
      local fn; fn=$(printf '%s\n' "$fout" | grep -E '(^ℹ|^#) pass [0-9]+' | grep -oE '[0-9]+' | tail -1)
      ok "read-fence ${fn:+($fn 通过)}"
    else
      bad "read-fence"
      printf '%s\n' "$fout" | grep -E '^not ok|^✖|(^ℹ|^#) fail' | head -8
    fi
  fi

  if [ -f "$ROOT/scripts/sync-peer.test.mjs" ]; then
    local pout
    pout=$( cd "$ROOT" && node --test scripts/sync-peer.test.mjs 2>&1 )
    if [ $? -eq 0 ]; then
      local pn; pn=$(printf '%s\n' "$pout" | grep -E '(^ℹ|^#) pass [0-9]+' | grep -oE '[0-9]+' | tail -1)
      ok "sync-peer ${pn:+($pn 通过)}"
    else
      bad "sync-peer"
      printf '%s\n' "$pout" | grep -E '^not ok|^✖|(^ℹ|^#) fail' | head -8
    fi
  fi
}

suite_tla() {
  say "TLA+ 隐私状态机（TLC 穷举）"
  local runner="$ROOT/docs/tla/run-tlc.sh"
  if [ ! -f "$runner" ]; then
    skip "TLA+ 套件不存在（docs/tla/run-tlc.sh）"
    return
  fi
  # jar 是构建产物不进 git；缺了就 skip 而不是 fail —— 本地没拉 jar 不该让
  # 整条检查线变红。CI 会显式装 java + 下载 jar，那里 skip 等于没验。
  local jar="${TLA2TOOLS_JAR:-$ROOT/.build/tla/tla2tools.jar}"
  if [ ! -f "$jar" ]; then
    skip "TLA+ 缺 tla2tools.jar（见 docs/tla/run-tlc.sh 头部下载命令）"
    return
  fi
  local out rc
  out=$(TLA2TOOLS_JAR="$jar" bash "$runner" 2>&1)
  rc=$?
  if [ $rc -eq 0 ]; then
    ok "tla (11 配置符合期望)"
  elif [ $rc -eq 2 ]; then
    skip "tla（缺 java：设 JAVA=… 或装 DevEco 的 JBR）"
  else
    bad "tla"
    printf '%s\n' "$out" | grep -E '^(FAIL|at least one)' | head -8
    printf '%s\n' "$out" | tail -4
  fi
}

suite_arkts() {
  say "ArkTS 静态检查"
  local files
  # 2026-12-04：必须同时收**未跟踪**的 .ets。只查 git ls-files 时，新文件会被静默跳过——
  # 而新文件恰恰是最容易藏 error 的地方（当天 7 个新 .ets 就是这么漏掉的）。
  # 见 docs/GATES.md §3 的 arkts 配方。
  files=$( { git ls-files '*.ets'; git ls-files --others --exclude-standard '*.ets'; } | tr '\n' ' ')
  if [ -z "$files" ]; then
    skip "没有 .ets 文件"
    return
  fi
  local out
  out=$(devecocli check arkts $files 2>&1)
  if printf '%s' "$out" | grep -qE 'No errors found'; then
    ok "arkts（$(printf '%s' "$out" | grep -oE 'in [0-9]+ file' | grep -oE '[0-9]+' | head -1) 个文件）"
  else
    bad "arkts"
    printf '%s\n' "$out" | grep -E 'error:' | head -10
  fi
}

suite_local() {
  say "本地单测 LocalUnit（hvigor test）"
  if [ ! -x "$HVIGORW" ]; then
    skip "找不到 hvigorw"
    return
  fi
  local log; log=$(mktemp)
  "$HVIGORW" --mode module -p module=entry@default -p product=default test \
      --no-daemon > "$log" 2>&1
  local rc=$?
  # TRAP: hvigor exits 0 even when assertions fail — a failing case is only an
  # "ERROR: Error in <case>" line in the log. Verified by planting a failing
  # assertion: exit stayed 0. So the exit code must not be trusted here.
  local fails
  fails=$(grep -cE 'ERROR: Error in ' "$log" 2>/dev/null || true)
  fails=${fails:-0}
  if [ "$rc" -ne 0 ] && [ "$fails" -eq 0 ]; then
    bad "local（构建失败）"
    grep -E 'ERROR' "$log" | grep -v 'ArkTS:WARN' | head -8
  elif [ "$fails" -gt 0 ]; then
    bad "local（$fails 个断言失败）"
    grep -E 'ERROR: Error in ' "$log" | head -10
  else
    local cov=""
    local rep="entry/.test/default/outputs/test/reports/coverageReport.json"
    if [ -f "$rep" ]; then
      cov=$(python3 -c "
import json,sys
try:
    d=json.load(open('$rep'))
    s=d.get('summary') or d
    for k in ('lines','statements'):
        v=s.get(k) if isinstance(s,dict) else None
        if isinstance(v,dict) and 'pct' in v:
            print(f\"{v['pct']:.1f}% 行覆盖\"); break
except Exception:
    pass
" 2>/dev/null)
    fi
    ok "local${cov:+（${cov}）}"
  fi
  rm -f "$log"
}

detect_device() {
  [ -n "$DEVICE_SERIAL" ] && { echo "$DEVICE_SERIAL"; return; }
  local out
  out=$("$HDC" list targets 2>/dev/null | grep -vE '^\s*$|Empty' | head -1 | tr -d '\r')
  echo "$out"
}

bundle_name() {
  grep -oE '"bundleName"[[:space:]]*:[[:space:]]*"[^"]+"' AppScope/app.json5 \
    | grep -oE '"[^"]+"$' | tr -d '"'
}

suite_device() {
  say "设备端 Hypium 测试（ohosTest）"
  local sn; sn=$(detect_device)
  if [ -z "$sn" ]; then
    skip "device（无设备连接）"
    return
  fi
  echo "  设备: $sn"

  if [ ! -f build-profile.signing.json5 ]; then
    skip "device（缺 build-profile.signing.json5，无法构建测试包）"
    return
  fi
  if ! inject_signing; then
    bad "device（注入签名失败）"
    return
  fi

  local log; log=$(mktemp)
  say "  构建 ohosTest HAP…"
  devecocli build --modules entry@ohosTest > "$log" 2>&1
  local rc=$?
  restore_signing
  if [ "$rc" -ne 0 ]; then
    bad "device（ohosTest 构建失败）"
    grep -E 'ERROR|error:' "$log" | head -10
    rm -f "$log"; return
  fi
  rm -f "$log"

  local hap="entry/build/default/outputs/ohosTest/entry-ohosTest-signed.hap"
  local app="entry/build/default/outputs/default/entry-default-signed.hap"
  if [ ! -f "$hap" ]; then
    bad "device（找不到 ${hap}）"
    return
  fi

  # The test module only exists once the test HAP is installed; the app HAP has
  # to be there too or `aa test` has no bundle to attach to.
  if [ -f "$app" ]; then
    "$HDC" -t "$sn" install -r "$app" > /dev/null 2>&1
  fi
  if ! "$HDC" -t "$sn" install -r "$hap" > /dev/null 2>&1; then
    bad "device（测试 HAP 安装失败）"
    return
  fi

  local bundle module
  bundle=$(bundle_name)
  module="entry_test"

  # Installing a 350MB app pack leaves the bundle briefly unavailable; `aa test`
  # right after it intermittently answers "[Fail][E001005] Device not found or
  # connected" instead of a report. Settle, then retry once if the report is
  # missing — a real assertion failure still reports, so this cannot mask one.
  sleep 2
  local out attempt
  for attempt in 1 2 3; do
    out=$("$HDC" -t "$sn" shell "aa test -b $bundle -m $module -s unittest OpenHarmonyTestRunner -s timeout 60000" 2>&1)
    printf '%s' "$out" | grep -q 'OHOS_REPORT_RESULT' && break
    printf '%s' "$out" | grep -q 'E001005' || break
    echo "  设备未就绪，重试 $attempt/3…"
    sleep 3
  done

  local line
  line=$(printf '%s\n' "$out" | grep -E 'OHOS_REPORT_RESULT' | tail -1)
  local code
  code=$(printf '%s\n' "$out" | grep -E 'TestFinished-ResultCode' | tail -1 | grep -oE '\-?[0-9]+')
  if [ -n "$line" ]; then
    local runs fails errs pass
    runs=$(printf '%s' "$line" | grep -oE 'Tests run: [0-9]+' | grep -oE '[0-9]+')
    fails=$(printf '%s' "$line" | grep -oE 'Failure: [0-9]+' | grep -oE '[0-9]+')
    errs=$(printf '%s' "$line" | grep -oE 'Error: [0-9]+' | grep -oE '[0-9]+')
    pass=$(printf '%s' "$line" | grep -oE 'Pass: [0-9]+' | grep -oE '[0-9]+')
    if [ "${fails:-0}" -eq 0 ] && [ "${errs:-0}" -eq 0 ] && [ "${code:-1}" = "0" ]; then
      ok "device（$runs 个用例，$pass 通过）"
    else
      bad "device（运行 ${runs}，失败 ${fails:-?}，错误 ${errs:-?}）"
      printf '%s\n' "$out" | grep -E 'OHOS_REPORT_STATUS: test=' | head -10
    fi
  else
    bad "device（没有拿到测试结果）"
    printf '%s\n' "$out" | tail -8
  fi
}

suite_ui() {
  local plan="${1:-}"
  if [ -z "$plan" ]; then
    skip "ui（需要传入自然语言测试计划）"
    return
  fi
  say "AI 视觉验证（devecocli verify）"
  local sn; sn=$(detect_device)
  if [ -z "$sn" ]; then
    skip "ui（无设备连接）"
    return
  fi
  local out
  out=$(devecocli verify --test-plan "$plan" --bundle-name "$(bundle_name)" --device "$sn" 2>&1)
  if [ $? -eq 0 ]; then
    ok "ui"
    printf '%s\n' "$out" | tail -8
  else
    bad "ui"
    printf '%s\n' "$out" | tail -12
  fi
}

# ---------------------------------------------------------------- 视觉判决
#
# 2026-12-01 18:30 加（陈景翀问「step5 原生视频理解做自动化测试是不是更好」）。
# 结论写在 docs/VISUAL-TEST.md：**视频理解只当发现器，不当判定器**——「模型说好」不可证伪。
# 但视频发现的问题要变成判决，中间需要一个会红的桥：scripts/visual-diff.py。
# 它就是 VISUAL-TEST.md 分工表里「颜色/对齐/间距 → 像素 diff → ✅会红」那一格。
#
# 目录约定（都 gitignore，不进仓库）：
#   .build/visual-baseline/<name>.png   基线（上次验收过的截图）
#   .build/visual-current/<name>.png    当前（本次跑出来的截图）
# 每对同名文件跑一次 visual-diff；任意一对超阈值 → 整档 bad。
# 没有基线时**不假装绿**：skip 并打印怎么攒基线。
suite_visual() {
  say "视觉判决（像素 diff，会红）"

  # 判决器自检（2026-12-01 18:42 加）：**先证明判决还红，再去比基线**。
  # 理由：没基线时这一档只 skip —— 而一个永远 skip 的档，在 summary 里看起来像「没问题」。
  # 自检不依赖设备/基线，纯造图，所以它**永远能跑**。
  # 这和 `entry-parity --selftest` 是同一个思路：判据本身要能被验证。
  if ! python3 scripts/visual-diff.py --selftest >/dev/null 2>&1; then
    bad "visual-diff 自检失败（判决器本身不红）"
    return
  fi
  note "visual-diff 自检 4/4（判决器活着，但比对可能因无基线而 skip）"

  local base_dir=".build/visual-baseline" cur_dir=".build/visual-current"
  if [ ! -d "$base_dir" ] || [ -z "$(ls -A "$base_dir" 2>/dev/null)" ]; then
    skip "visual（还没有基线：先在 .build/visual-baseline/ 放你认过的截图）"
    return
  fi
  if [ ! -d "$cur_dir" ] || [ -z "$(ls -A "$cur_dir" 2>/dev/null)" ]; then
    skip "visual（还没有当前截图：先跑截图步骤到 .build/visual-current/）"
    return
  fi
  local fail=0 total=0
  # 2026-12-03 13:5x 修：只 glob *.png，而 snapshot_display 只写 .jpeg——
  # 于是 total 恒为 0，下面 `fail==0 → ok` 把「0 对」判成「全在阈值内」。
  # 这就是「skip 不是通过」的原文复现：**没有一个配对，却报告通过。**
  for base in "$base_dir"/*.png "$base_dir"/*.jpeg; do
    [ -e "$base" ] || continue
    local name; name=$(basename "$base")
    local cur="$cur_dir/$name"
    total=$((total + 1))
    if [ ! -f "$cur" ]; then
      printf '  ✗ %s：当前截图缺失（可能某个界面没渲染出来）\n' "$name"
      fail=$((fail + 1))
      continue
    fi
    if python3 scripts/visual-diff.py "$base" "$cur" --out ".build/visual-diff-$name"; then
      printf '  ✓ %s\n' "$name"
    else
      printf '  ✗ %s（diff 图 .build/visual-diff-%s）\n' "$name" "$name"
      fail=$((fail + 1))
    fi
  done
  # 2026-12-03 13:5x 修：**「0 对」不是通过**——没有配对意味着「什么都没比」，
  # 把它报成 ok 就是假绿。0 对必须是 SKIP（不挡整轮，但也不给绿）。
  if [ "$total" -eq 0 ]; then
    skip "visual（0 对：baseline 和 current 里没有同名文件，什么都没比）"
    return
  fi
  if [ "$fail" -eq 0 ]; then ok "visual（$total 对全在阈值内）"; else bad "visual（$fail/$total 对超阈值）"; fi
}

# ---------------------------------------------------------------- e2e gate
#
# 单一入口里接上端到端闸 scripts/e2e-acceptance.mjs（段 = 装得上 / 跑得通 / 能感知）。
# 退出码原样透传：0 绿 / 1 有 FAIL / 2 coverage<阈值 / 3 无设备。
# 所以 `bash scripts/test.sh device` 可以被人和 CI 直接当闸用；无设备时它打印
# `SKIP: no device` 并 exit 3，不假装绿。`all` 里也跑一次，但无设备只记 skip，
# 不挡整轮（CI 只调 `unit`，本来也不受影响）。
E2E_EXIT=0

suite_e2e() {
  say "端到端验收闸（装得上 / 跑得通 / 能感知）"
  local log; log=$(mktemp)
  node scripts/e2e-acceptance.mjs > "$log" 2>&1
  E2E_EXIT=$?
  grep -E '证据目录：|SKIP: no device|FAIL |coverage =|退出码' "$log" | sed 's/^/  /'
  rm -f "$log"
  case "$E2E_EXIT" in
    0) ok "e2e（PASS）" ;;
    1) bad "e2e（有 FAIL，见上）" ;;
    2) bad "e2e（coverage 不足，不许算绿）" ;;
    3) skip "e2e（无设备，SKIP: no device）" ;;
    *) bad "e2e（异常退出码 $E2E_EXIT）" ;;
  esac
}

# ---------------------------------------------------------------- card gate
#
# 卡片端到端闸 scripts/card-e2e.mjs：比 e2e 的「能感知」段深一层——它验**一致性**
# （卡面文本↔原始事件、内容↔push 回执、投影↔白名单、summary↔禁用谓词）。
# 退出码：0 绿 / 1 有 FAIL / 2 无设备 / 3 覆盖不足。证据默认落 ~/Downloads（不污染仓库）；
# 要记账/自动补救用 `bash scripts/card-loop.sh`。
CARD_EXIT=0

suite_card() {
  say "卡片端到端闸（采集 / 聚合 / 快照 / 推送 / 投影 / 隐私 / 卡面 / 回流）"
  local log; log=$(mktemp)
  node scripts/card-e2e.mjs --home --pages 3 > "$log" 2>&1
  CARD_EXIT=$?
  grep -E '证据目录：|覆盖：|退出码：|✗ ' "$log" | sed 's/^/  /'
  rm -f "$log"
  case "$CARD_EXIT" in
    0) ok "card（PASS）" ;;
    1) bad "card（有 FAIL，见上）" ;;
    2) skip "card（无设备，SKIP）" ;;
    3) bad "card（覆盖不足，不许算绿）" ;;
    *) bad "card（异常退出码 $CARD_EXIT）" ;;
  esac
}

# ---------------------------------------------------------------- main

TARGETS=()
UI_PLAN=""
while [ $# -gt 0 ]; do
  case "$1" in
    --device) DEVICE_SERIAL="$2"; shift 2 ;;
    --no-jitless) RUN_JITLESS=0; shift ;;
    --no-signing) NEED_SIGNING=0; shift ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)
      # `ui` is the only target that takes an argument; consume the next word
      # as the plan rather than as a second target name.
      if [ "$1" = "ui" ] && [ $# -gt 1 ]; then
        UI_PLAN="$2"; TARGETS+=("ui"); shift 2
      else
        TARGETS+=("$1"); shift
      fi
      ;;
  esac
done

[ ${#TARGETS[@]} -gt 0 ] || TARGETS=(all)

for t in "${TARGETS[@]}"; do
  case "$t" in
    # 2026-12-01 19:47 加 suite_visual：它的自检是**纯造图，不依赖设备/基线**，
    # 所以即使没有真实基线（skip 比对），也能在 all 里证明「判决器还红」。
    # 判据：一个永远被跳过的档，在 summary 里看起来像「没问题」——所以至少让它的自检每次跑。
    all)    suite_unit; suite_tla; suite_arkts; suite_local; suite_device; suite_e2e; suite_card; suite_visual ;;
    unit)   suite_unit ;;
    tla)    suite_tla ;;
    arkts)  suite_arkts ;;
    local)  suite_local ;;
    device|e2e)
      suite_e2e
      # 透传闸的退出码：绿 → 走正常 summary（exit 0）；1/2/3 → 原样返回，不假装通过。
      [ "$E2E_EXIT" -eq 0 ] && { summary; exit 0; }
      exit "$E2E_EXIT"
      ;;
    card)
      suite_card
      [ "$CARD_EXIT" -eq 0 ] && { summary; exit 0; }
      exit "$CARD_EXIT"
      ;;
    ohosTest) suite_device ;;
    ui)     suite_ui "$UI_PLAN" ;;
    visual) suite_visual ;;
    *)      printf 'unknown target: %s\n' "$t" >&2; exit 2 ;;
  esac
done

summary
