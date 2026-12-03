#!/usr/bin/env bash
#
# 一键把 HarmonyGo 装到真机：检查设备 → 登录 → 签名 → 构建 → 安装启动。
#
# 用法：
#   bash scripts/deploy.sh                 # 自动选第一台设备
#   bash scripts/deploy.sh <serial>        # 指定设备序列号
#   bash scripts/deploy.sh --check-payload # 只查载荷新鲜度（不连设备、不构建），exit 1 = 旧载荷
#
# 前置：手机已开「开发者选项 → USB 调试」，USB 已连接并授权。
#
# **载荷新鲜度闸（2026-12-03 加）**：本脚本会拒绝装配「旧的 rawfile/dsh-payload.zip」。
# 要验新底座/新插件，请走 `bash scripts/hong-deploy-test.sh <serial>`（重打 → 部署 → 自动还原）。

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# 开源口径：仓库内 build-profile.json5 不带签名。本脚本注入签名构建后自动还原，
# 崩溃/中断由 trap 兜底，避免签名材料残留在已入库文件里。
STRIPPED_BAK="/tmp/harmony-go-build-profile.stripped.json5"
INJECTED_SIGNING=0
restore_profile() {
  if [ "$INJECTED_SIGNING" = "1" ] && [ -f "$STRIPPED_BAK" ]; then
    mv "$STRIPPED_BAK" build-profile.json5
    echo "已还原无签名的 build-profile.json5（签名保留在 build-profile.signing.json5）"
  fi
}
trap restore_profile EXIT

DEVICE="${1:-}"
CHECK_ONLY=0
if [ "$DEVICE" = "--check-payload" ]; then
  # 只查载荷、不碰设备/不构建：给「验新代码前先自检」用，也给 CI/证据复跑用。
  CHECK_ONLY=1
  DEVICE="${2:-}"
fi

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

# ---- 0. 载荷新鲜度闸 ---------------------------------------------------------
# 为什么有它（2026-12-03 21:1x · 同一事故今天第二次复发）：
#   `entry/src/main/resources/rawfile/dsh-payload.zip` 是**发布产物**，不是源码。
#   要验新底座（受限视图 / observe / 采样 / calendar_today）时由 `hong-deploy-test.sh`
#   重打一次、退出时无条件还原；于是**任何人直接跑本脚本**，构建出的 HAP 里嵌的都是
#   11-28 的旧载荷 → 设备运行时退回旧版。真机 boot-report 实测（本机时间）：
#     19:02 `tools(40)` → 19:21 刷回 `tools(39)` → 20:02 重部署回 40 → 20:21 又刷回 39
#     → 20:45/20:51/20:58 三次 boot 全是 39 → 21:02 才被另一条线重打 payload 恢复 40。
#   旧运行时形状：`dsh-ontology/index.js` 38285 B、`runSampling` 0 命中（新版 45100 B / 2 命中）、
#   `dsh-tool-system` 里 `calendar_today` 0 命中；**20:21–21:02 这 41 分钟里在屏上跑的所有验收都在旧运行时上**。
# 判据：装配是 `cpSync(host/profile-ohos/profiles → staging)` 原样拷贝，所以 zip 里的
#   `@ohos` 插件树应与 `host/` 源码**逐字节一致**；只跳过装配会主动剥掉的
#   `.map/.ts/.cts/.mts/.pdb`（assemble-payload 的 stripNonRuntimeFiles），避免误报。
# 边界：只读本地 zip 与源码；不联网、不写仓库、不碰设备。
HONG_ZIP="${HONG_PAYLOAD_ZIP:-$ROOT/entry/src/main/resources/rawfile/dsh-payload.zip}"
HONG_SRC="$ROOT/host/profile-ohos/profiles/ohos/node_modules/@ohos"
PAYLOAD_FATAL=""

payload_gate() {
  PAYLOAD_TOTAL=0
  PAYLOAD_DIFFER=0
  PAYLOAD_MISSING=0
  PAYLOAD_REPORT=""
  if [ ! -f "$HONG_ZIP" ]; then
    PAYLOAD_FATAL="找不到载荷 zip：$HONG_ZIP"
    return 1
  fi
  local tmpd
  tmpd="$(mktemp -d)"
  unzip -q -o "$HONG_ZIP" 'profile-ohos/profiles/ohos/node_modules/@ohos/*' -d "$tmpd" 2>/dev/null || true
  local zsrc="$tmpd/profile-ohos/profiles/ohos/node_modules/@ohos"
  if [ ! -d "$zsrc" ]; then
    rm -rf "$tmpd"
    PAYLOAD_FATAL="zip 里没有 @ohos 插件树（这不是一份完整载荷）"
    return 1
  fi
  local f rel
  while IFS= read -r -d '' f; do
    rel="${f#"$HONG_SRC"/}"
    case "$rel" in
      *.map|*.ts|*.cts|*.mts|*.pdb) continue ;;
    esac
    PAYLOAD_TOTAL=$((PAYLOAD_TOTAL + 1))
    if [ ! -f "$zsrc/$rel" ]; then
      PAYLOAD_MISSING=$((PAYLOAD_MISSING + 1))
      if [ "$PAYLOAD_MISSING" -le 5 ]; then PAYLOAD_REPORT="${PAYLOAD_REPORT}      缺：${rel}"$'\n'; fi
    elif ! cmp -s "$f" "$zsrc/$rel"; then
      PAYLOAD_DIFFER=$((PAYLOAD_DIFFER + 1))
      if [ "$PAYLOAD_DIFFER" -le 5 ]; then PAYLOAD_REPORT="${PAYLOAD_REPORT}      异：${rel}"$'\n'; fi
    fi
  done < <(find "$HONG_SRC" -type f -print0)
  rm -rf "$tmpd"
  if [ "$PAYLOAD_DIFFER" -eq 0 ] && [ "$PAYLOAD_MISSING" -eq 0 ]; then
    return 0
  fi
  return 1
}

if payload_gate; then
  say "载荷新鲜：${PAYLOAD_TOTAL} 个插件文件与 host/ 源码逐字节一致"
  if [ "$CHECK_ONLY" = "1" ]; then exit 0; fi
else
  printf '    payload：共 %s 个插件文件 · 与源码不同 %s · zip 里缺 %s\n' \
    "$PAYLOAD_TOTAL" "$PAYLOAD_DIFFER" "$PAYLOAD_MISSING"
  if [ -n "$PAYLOAD_FATAL" ]; then printf '    %s\n' "$PAYLOAD_FATAL"; fi
  if [ -n "$PAYLOAD_REPORT" ]; then printf '%s' "$PAYLOAD_REPORT"; fi
  if [ "${HONG_ALLOW_STALE_PAYLOAD:-0}" = "1" ] && [ "$CHECK_ONLY" != "1" ]; then
    warn "载荷是旧的，但 HONG_ALLOW_STALE_PAYLOAD=1 → 放行（设备会退回旧运行时，只用于复现问题）"
  else
    die "载荷是旧的，装上去会让设备退回旧运行时（今天 19:21 / 20:21 已各发生一次：tools(40) → tools(39)）。
  正确姿势：bash scripts/hong-deploy-test.sh ${DEVICE:-<serial>}    # 重打 payload → 部署 → 自动还原
  只想先查：bash scripts/deploy.sh --check-payload"
  fi
fi

# CLI 解析优先级：显式 DEVECO_CLI > 仓库钉死路径 > PATH。
# 本机装过多份 devecocli（homebrew / DevEco Code 自带 / managed node），PATH 顺序会漂，
# 所以钉死一份到 .deveco-cli-path（gitignored，本机专用）。
PINNED_CLI_FILE="$ROOT/.deveco-cli-path"
resolve_deveco_cli() {
  # 所有诊断输出走 stderr：本函数在 $(...) 里执行，stdout 只留最终路径。
  if [ -n "${DEVECO_CLI:-}" ]; then
    if [ -x "$DEVECO_CLI" ] || command -v "$DEVECO_CLI" >/dev/null 2>&1; then
      echo "$DEVECO_CLI"
    else
      die "DEVECO_CLI 指向的 devecocli 不存在：$DEVECO_CLI"
    fi
    return
  fi
  if [ -f "$PINNED_CLI_FILE" ]; then
    local pinned; pinned="$(head -1 "$PINNED_CLI_FILE" | tr -d '[:space:]')"
    if [ -n "$pinned" ] && [ -x "$pinned" ]; then echo "$pinned"; return; fi
    warn "钉死的 devecocli 不可用（${pinned:-空文件}），回落到 PATH 查找" >&2
  fi
  echo "devecocli"
}
DEVECO_CLI="$(resolve_deveco_cli)"

# 1. 工具检查
command -v "$DEVECO_CLI" >/dev/null 2>&1 || die "找不到 devecocli。先装：
  npm install -g @deveco/deveco-cli@latest
或把一份装的绝对路径写进 .deveco-cli-path（gitignored）：
  echo /path/to/devecocli > .deveco-cli-path"
say "CLI：$DEVECO_CLI ($("$DEVECO_CLI" --version 2>/dev/null | head -1))"

# 2. 设备检查
say "检查已连接设备…"
DEVICES="$("$DEVECO_CLI" device list 2>&1 || true)"
echo "$DEVICES" | sed 's/^/    /'
if echo "$DEVICES" | grep -qi "No active devices"; then
  die "没有可用设备。请确认：
  1) 手机已开 设置 → 系统 → 开发者选项 → USB 调试
  2) USB 线已连接，手机弹窗点了「允许」
  3) 再跑一次 hdc list targets 能看到序列号
也可以用模拟器：devecocli emulator start <name>"
fi

if [ -z "$DEVICE" ]; then
  # 设备名含空格（如 "HUAWEI Mate 90 Pro Max 典藏版"），列位置不可靠：
  # 只认「同一行里既有序列号形态、又有 device 字样」的数据行，表头/提示行一律跳过。
  DEVICE="$(echo "$DEVICES" \
    | grep -vE '^(Name[[:space:]]|-)' \
    | awk '{
        for (i = 1; i <= NF; i++) {
          if ($i ~ /^[0-9A-Za-z]{8,}$/ && ($i ~ /[0-9]/) && ($(i+1) == "device")) {
            print $i; exit
          }
        }
      }')"
  [ -n "$DEVICE" ] || die "无法从设备列表解析序列号，请手动传入：bash scripts/deploy.sh <serial>"
fi
say "目标设备：$DEVICE"

# 3. 登录（签名必需，华为账号）
# 坑：auth status 未登录时退出码仍是 0，且输出 "Not logged in" 本身就含 "logged in" 子串，
# 所以必须先排除 "Not logged in" 再匹配，否则登录分支永远不触发（已实测）。
AUTH_STATUS="$("$DEVECO_CLI" auth status 2>&1 || true)"
if echo "$AUTH_STATUS" | grep -qiE '\bnot logged in\b' \
   || ! echo "$AUTH_STATUS" | grep -qiE '\blogged in\b'; then
  say "尚未登录，开始登录（会打开浏览器或给出设备码）…"
  "$DEVECO_CLI" auth login || die "登录失败。签名需要有效华为账号：devecocli auth status 查状态，devecocli auth team 查团队。"
  AUTH_STATUS="$("$DEVECO_CLI" auth status 2>&1 || true)"
  echo "$AUTH_STATUS" | grep -qiE '\bnot logged in\b' && die "登录后仍未生效，请手动执行 devecocli auth login"
fi
say "账号状态：$(echo "$AUTH_STATUS" | head -1)"

# 4. 签名材料（仅在缺失时检出/生成；构建后由 trap 还原开源口径）
if grep -qE 'signingConfigs:[[:space:]]*\[[[:space:]]*\]' build-profile.json5; then
  if [ -f build-profile.signing.json5 ]; then
    say "检出本地签名备份 → build-profile.json5"
    cp build-profile.json5 "$STRIPPED_BAK"
    cp build-profile.signing.json5 build-profile.json5
    INJECTED_SIGNING=1
  else
    say "生成签名材料（首次需要，会写入 build-profile.json5）…"
    cp build-profile.json5 "$STRIPPED_BAK"
    "$DEVECO_CLI" signature generate || die "签名生成失败。
常见原因：
  · bundleName 在 AppGallery Connect 已被占用 → 改 AppScope/app.json5 的 bundleName 为更独特的名字
  · 账号未实名 / 团队权限不足 → devecocli auth team
  · 设备 UDID 未注册 → 确认手机已连接后再生成"
    cp build-profile.json5 build-profile.signing.json5
    INJECTED_SIGNING=1
  fi
else
  say "已有签名配置，跳过生成（要重建加 --force：devecocli signature generate --force）"
fi

# 5. 构建
say "构建 HAP…（含 ~225MB 载荷，首次较慢）"
# Pyodide assets live in gitignored rawfile; stage them from the vendored
# tarball before every build so a fresh checkout still gets the Python tool.
# Missing assets must not block the rest of the app, hence the warning.
node scripts/stage-pyodide.mjs || warn "Pyodide staging failed; python_run will be unavailable"

"$DEVECO_CLI" build

# 6. 安装并启动
say "安装并启动…"
"$DEVECO_CLI" run --device "$DEVICE" --skip-build

# 7. 重启进程（install 只换磁盘上的 HAP，正在跑的进程还是旧二进制）
# 实测：devecocli run 依次打 "BUILD SUCCESSFUL" / "Installing artifacts…" /
# "Application '...': start ability successfully"，但旧进程存活，要手动
# aa force-stop + aa start 才跑到新二进制——所以这里自动做，并对比 PID。
# 本段变量一律写 ${VAR}：macOS 自带 bash 3.2 在 UTF-8 locale 下会把紧贴的
# 多字节字符算进变量名（实测 $X，→ "X?: unbound variable"），失败路径被自己吞掉。
BUNDLE="com.qtepp.harmonygo"
ABILITY="EntryAbility"
if [ -z "${HDC:-}" ] || [ ! -x "${HDC:-}" ]; then
  HDC=""
  for candidate in \
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc" \
    "$(command -v hdc 2>/dev/null || true)"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then HDC="$candidate"; break; fi
  done
  [ -n "$HDC" ] || die "找不到 hdc，无法重启 App（新 HAP 不会生效）。
手动重启：
  hdc -t $DEVICE shell \"aa force-stop $BUNDLE\"
  hdc -t $DEVICE shell \"aa start -b $BUNDLE -a $ABILITY\"
或用 HDC=/path/to/hdc 重跑本脚本。"
fi

hdc_shell() { "$HDC" -t "$DEVICE" shell "$@" 2>/dev/null | tr -d '\r'; }

# pidof 在进程不存在时退出码非 0，旧 PID 允许为空（App 可能本来就没在跑）。
OLD_PID="$(hdc_shell "pidof $BUNDLE" || true)"
say "重启 App（旧 PID：${OLD_PID:-无进程}）…"

# 坑：aa force-stop 失败时退出码仍可能是 0（实测 bundle 不存在 → 输出
# "error: failed to force stop process. Error Code:10104002" 但 exit=0），
# 所以必须同时看退出码和输出文本，否则又是一次「看起来绿了实际没生效」。
FS_OUT=""; FS_RC=0
FS_OUT="$("$HDC" -t "$DEVICE" shell "aa force-stop $BUNDLE" 2>&1 | tr -d '\r')" || FS_RC=$?
printf '    %s\n' "$FS_OUT"
if [ "$FS_RC" -ne 0 ] || printf '%s' "$FS_OUT" | grep -qiE 'error|failed|fail\b'; then
  die "无法重启：aa force-stop 失败（exit=${FS_RC}，输出见上）。进程没杀，装上的新 HAP 不会生效。
手动重启：
  $HDC -t $DEVICE shell \"aa force-stop $BUNDLE\"
  $HDC -t $DEVICE shell \"aa start -b $BUNDLE -a $ABILITY\""
fi
sleep 1

START_OUT=""; START_RC=0
START_OUT="$("$HDC" -t "$DEVICE" shell "aa start -b $BUNDLE -a $ABILITY" 2>&1 | tr -d '\r')" || START_RC=$?
printf '    %s\n' "$START_OUT"
case "$START_OUT" in
  *successfully*) ;;
  *) die "无法重启：aa start 失败（exit=${START_RC}，输出见上）。App 当前是停的。

手动启动：$HDC -t $DEVICE shell \"aa start -b $BUNDLE -a $ABILITY\"" ;;
esac
sleep 3

NEW_PID="$(hdc_shell "pidof $BUNDLE" || true)"
if [ -z "$NEW_PID" ]; then
  die "无法重启：aa start 报成功但拿不到 $BUNDLE 的 PID（启动即退出/崩溃？）。
看日志：$HDC -t $DEVICE shell \"hilog | grep $BUNDLE\"
或者：devecocli log"
fi
if [ "$NEW_PID" = "$OLD_PID" ]; then
  die "进程没换：OLD_PID=$OLD_PID → NEW_PID=${NEW_PID}（force-stop 报成功但 PID 未变），新 HAP 大概率未生效。"
fi
echo "进程已重启：OLD_PID=${OLD_PID:-无} → NEW_PID=$NEW_PID"

say "完成。若界面停在「等待 Node 主循环就绪」：
  devecocli log            # 看应用日志
  应用内 设置 → 诊断      # 看 stage / node.log / 崩溃记录
首次启动要解包 225MB 载荷，约 60–90 秒，之后冷启约 3 秒。"
