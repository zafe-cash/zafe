#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/zafe-bridge.XXXXXX")
RELAY_PORT=${ZAFE_E2E_RELAY_PORT:-48798}
BIN=${CARGO_TARGET_DIR:-$ROOT/target}/debug
export THS=${THS:-$HOME/.cache/zafe-ths-nu8/ths}
export THS_RUNTIME_DIR=${THS_RUNTIME_DIR:-$HOME/.cache/zafe-ths-nu8-runtime}
export ZAFE_REGTEST_NAME=${ZAFE_REGTEST_NAME:-zafe-bridge} ZAFE_REGTEST_PORT_OFFSET=${ZAFE_REGTEST_PORT_OFFSET:-30600}
export ZAFE_RELAY="http://127.0.0.1:$RELAY_PORT"
export ZAFE_SERVER="http://127.0.0.1:$((9067 + ZAFE_REGTEST_PORT_OFFSET))"

if [[ -z "${ZAFE_E2E_SKIP_BUILD:-}" ]]; then
  (cd "$ROOT" && cargo build -q -p zafe-relay && cargo test -q -p rust_lib_zafe --test bridge_e2e --no-run)
fi

cleanup() {
  if [[ -n "${RELAY_PID:-}" ]]; then
    kill "$RELAY_PID" 2>/dev/null || true
    wait "$RELAY_PID" 2>/dev/null || true
  fi
  "$ROOT/infra/regtest/down.sh" || true
  rm -rf "$WORK"
}
trap cleanup EXIT

"$ROOT/infra/regtest/up.sh" >/dev/null
ZAFE_RELAY_NAMES="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_LISTEN="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_DB="$WORK/relay.sqlite" "$BIN/zafe-relay" >"$WORK/relay.log" 2>&1 &
RELAY_PID=$!
curl -sf --retry 50 --retry-delay 1 --retry-connrefused "$ZAFE_RELAY/health" >/dev/null
cd "$ROOT"
cargo test -p rust_lib_zafe --test bridge_e2e -- --ignored --nocapture --test-threads=1
