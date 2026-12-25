#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=${ZAFE_HARNESS_DIR:-$HOME/.cache/zafe-harness}
export ZAFE_RELAY=http://127.0.0.1:8787
BIN=${CARGO_TARGET_DIR:-$ROOT/target}/debug
ZAFE="$BIN/zafe"
member() { local who=$1; shift; "$ZAFE" --home "$WORK/$who" "$@"; }
others() { cat "$WORK/others"; }

build() {
  [[ -n "${ZAFE_E2E_SKIP_BUILD:-}" ]] || cargo build -q -p zafe-cli -p zafe-relay
}

relay_up() {
  ZAFE_RELAY_NAMES=127.0.0.1:8787,localhost:8787,10.0.2.2:8787 ZAFE_RELAY_LISTEN=127.0.0.1:8787 ZAFE_RELAY_DB="$WORK/relay.sqlite" \
    nohup "$BIN/zafe-relay" >> "$WORK/relay.log" 2>&1 &
  echo $! > "$WORK/relay.pid"
  for _ in $(seq 50); do (exec 3<>/dev/tcp/127.0.0.1/8787) 2>/dev/null && break; sleep 0.2; done
  adb reverse tcp:8787 tcp:8787
}

case "${1:-}" in
  start)
    mkdir -p "$WORK"
    build
    relay_up
    T=${ZAFE_THRESHOLD:-2} N=${ZAFE_MEMBERS:-3}
    echo C D E F G H I J K | tr ' ' '\n' | head -n $((N - 2)) > "$WORK/others"
    member B init >/dev/null
    for who in $(others); do member "$who" init >/dev/null; done
    member B vault create --name "${ZAFE_VAULT_NAME:-Grants}" --threshold "$T" --members "$N" ${ZAFE_LIMIT:+--limit "$ZAFE_LIMIT"} | tee "$WORK/invite"
    ;;
  join-c|join-all) for who in $(others); do member "$who" vault join "$(cat "$WORK/invite")"; done ;;
  seal) member B vault seal; member B vault members ;;
  words)
    pids=()
    for who in B $(others); do
      member "$who" vault members --wait > "$WORK/m$who" 2>&1 & pids+=($!)
    done
    for pid in "${pids[@]}"; do wait "$pid" || { cat "$WORK/m"*; exit 1; }; done
    sed -n '/^safety words: /p' "$WORK/mB"
    ;;
  resume)
    build
    relay_up
    echo "resumed (state in $WORK)"
    ;;
  cli) who=$2; shift 2; member "$who" "$@" ;;
  each) shift; for who in B $(others); do echo "== $who"; member "$who" "$@"; done ;;
  stop)
    [[ -f "$WORK/relay.pid" ]] && kill "$(cat "$WORK/relay.pid")" 2>/dev/null || true
    rm -rf "$WORK"
    ;;
  *) echo "usage: $0 start|join-all|seal|words|resume|cli WHO ...|each ...|stop"; exit 1 ;;
esac
