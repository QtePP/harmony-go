#!/usr/bin/env bash
# Run the HarmonyGo privacy state-machine suite under TLC and verify the
# expected outcome of every configuration.
#
#   safe-*  configurations must pass (no invariant violated)
#   hunt-*  configurations must fail, and must fail on the named invariant
#
# Usage:  bash docs/tla/run-tlc.sh
# Env:    JAVA       java binary (default: DevEco Studio's JBR, then PATH)
#         TLA2TOOLS_JAR  tla2tools.jar (default: <repo>/.build/tla/tla2tools.jar)
#
# The jar is a build artifact and is not committed; fetch it with
#   mkdir -p .build/tla && curl -L -o .build/tla/tla2tools.jar \
#     https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar

set -uo pipefail
cd "$(dirname "$0")" || exit 1

JAR="${TLA2TOOLS_JAR:-../../.build/tla/tla2tools.jar}"
JAVA="${JAVA:-}"
if [ -z "$JAVA" ]; then
  if [ -x "/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java" ]; then
    JAVA=/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java
  else
    JAVA=java
  fi
fi

if [ ! -f "$JAR" ]; then
  echo "missing $JAR (see the header for the download command)" >&2
  exit 2
fi
mkdir -p results

FAILED=0

# run <name> <module.tla> <config.cfg> <pass|fail> [invariant]
run() {
  local name="$1" module="$2" cfg="$3" expect="$4" inv="${5:-}"
  local log="results/${name}.log"
  "$JAVA" -Xmx3g -cp "$JAR" tlc2.TLC -workers 1 -config "$cfg" -deadlock "$module" >"$log" 2>&1
  local states
  states="$(grep -oE '[0-9]+ states generated' "$log" | tail -1 || true)"
  if [ "$expect" = "pass" ]; then
    if grep -q '^Error:' "$log"; then
      echo "FAIL $name (expected pass): $(grep -m1 '^Error:' "$log")"
      FAILED=1
    else
      echo "ok   $name  pass  ${states}"
    fi
  else
    if grep -q "Invariant ${inv} is violated" "$log"; then
      echo "ok   $name  hunt  ${inv} violated  ${states}"
    else
      echo "FAIL $name (expected ${inv} violation): $(grep -m1 '^Error:' "$log" || echo 'no error')"
      FAILED=1
    fi
  fi
}

# --- PrivacyGate: approval + sandbox + read fence ---------------------------
run privacy-gate-safe       PrivacyGate.tla    PrivacyGate-safe.cfg          pass
run privacy-gate-secret     PrivacyGate.tla    PrivacyGate-hunt-secret.cfg   fail SecretNeedsApproval
run privacy-gate-hang       PrivacyGate.tla    PrivacyGate-hunt-hang.cfg     fail NoHangPastDeadline

# --- VaultLifecycle: API key vs git token -----------------------------------
run vault-safe              VaultLifecycle.tla Vault-safe.cfg                pass
run vault-clear-env         VaultLifecycle.tla Vault-hunt-env.cfg            fail ClearRevokesKey
run vault-clear-bundled     VaultLifecycle.tla Vault-hunt-bundled.cfg        fail ClearRevokesKey

# --- MemoryLifecycle: ontology facts and injection --------------------------
run memory-safe             MemoryLifecycle.tla Memory-safe.cfg              pass
run memory-import           MemoryLifecycle.tla Memory-hunt-import.cfg       fail NoUnconfirmedInjection

# --- SyncIngress: LAN/星闪 receiver -----------------------------------------
run sync-safe               SyncIngress.tla    Sync-safe.cfg                 pass
run sync-two-sessions       SyncIngress.tla    Sync-hunt-session.cfg         fail SingleSession
run sync-sessions-early     SyncIngress.tla    Sync-hunt-sessions.cfg        fail SessionsOnlyAfterFiles

echo
if [ "$FAILED" -eq 0 ]; then
  echo "all 11 configurations behaved as specified"
else
  echo "at least one configuration diverged from its expected outcome"
fi
exit "$FAILED"
