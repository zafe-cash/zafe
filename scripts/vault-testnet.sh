#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
PAYEE=${1:?usage: vault-testnet.sh <testnet address that gets the payments>}
WORK=${ZAFE_TESTNET_HOME:-$HOME/.cache/zafe-vault-testnet/$(date +%Y%m%d-%H%M%S)}
RELAY_PORT=${ZAFE_E2E_RELAY_PORT:-48798}
BIN=${CARGO_TARGET_DIR:-$ROOT/target}/debug
export ZAFE_RELAY="http://127.0.0.1:$RELAY_PORT"
export ZAFE_SERVER=${ZAFE_SERVER:-https://testnet.zec.rocks:443}
PASS="correct horse battery staple orbit lantern violet echo marble quiet river north"

if [[ -z "${ZAFE_E2E_SKIP_BUILD:-}" ]]; then
  (cd "$ROOT" && cargo build -q -p zafe-relay && cargo build -q -p zafe-cli --features test-delay)
fi
umask 077
mkdir -p "$WORK"
ZAFE_RELAY_NAMES="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_LISTEN="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_DB="$WORK/relay.sqlite" "$BIN/zafe-relay" >"$WORK/relay.log" 2>&1 &
RELAY_PID=$!
trap 'kill "$RELAY_PID" 2>/dev/null || true' EXIT
sleep 1

step() { printf '\n== %s %s\n' "$(date +%T)" "$*"; }
fail() { echo "FAILED: $*" >&2; exit 1; }
member() {
  local who=$1; shift
  for _ in 1 2 3; do
    "$BIN/zafe" --home "$WORK/$who" "$@" 2>"$WORK/error" && return 0
    grep -qiE "unavailable|timed out|transport|deadline" "$WORK/error" || break
    sleep 5
  done
  cat "$WORK/error" >&2
  return 1
}
field() { sed -n "s/^$1 //p" | head -1; }
tip() { member A history | field tip; }
status() { member "$1" payments | awk -v id="$2" '$1 == id' | sed 's/.*approvals [0-9]* //'; }
wait_mined() {
  for _ in $(seq 120); do
    if status "$1" "$2" | grep -qE "^(mined|cancelled)"; then status "$1" "$2"; return 0; fi
    member "$1" sync >/dev/null
    sleep 15
  done
  fail "$2 was not mined"
}
wait_height() { while [[ "$(tip)" -lt "$1" ]]; do sleep 5; done; }

step "create a 2-of-3 vault on testnet: limit 0.002 TAZ in 7 days, else a delay"
for who in A B C; do member "$who" init; done
INVITE=$(member A vault create --name Testnet --threshold 2 --members 3 --network test --limit 0.002)
member B vault join "$INVITE"
member C vault join "$INVITE"
member A vault seal
pids=()
for who in A B C; do "$BIN/zafe" --home "$WORK/$who" vault members --wait >"$WORK/words-$who" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done
WORDS=$(sed -n 's/^safety words: //p' "$WORK/words-A")
for who in B C; do [[ "$(sed -n 's/^safety words: //p' "$WORK/words-$who")" == "$WORDS" ]] || fail "the words differ"; done
pids=()
for who in A B C; do "$BIN/zafe" --home "$WORK/$who" vault finish --words "$WORDS" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done
for who in A B C; do member "$who" backup --passphrase "$PASS" >"$WORK/backup-$who"; done
ADDRESS=$(member A address)
echo "$ADDRESS" >"$WORK/address"
echo "address $ADDRESS"

step "waiting for at least 0.015 TAZ"
while member C balance | field total | awk '{exit !($1 < 0.015)}'; do sleep 15; done
member C history

step "pay at once"
NOW_ID=$(member A pay "$PAYEE" 0.001 | field payment)
member B approve "$NOW_ID"
wait_mined C "$NOW_ID"

step "pay over the limit"
LATER_ID=$(member A pay "$PAYEE" 0.004 | field payment)
member B approve "$LATER_ID"
SENDS_AT=$(status C "$LATER_ID" | sed 's/waits until //')
echo "tip $(tip), sends at $SENDS_AT"
member C sync
member C send-too-early "$LATER_ID" | tee "$WORK/early"
grep -q "refused" "$WORK/early" || fail "the node took a payment before its height"
wait_height "$SENDS_AT"
member C send-kept
wait_mined A "$LATER_ID"

step "cancel a waiting payment"
CANCELLED_ID=$(member A pay "$PAYEE" 0.005 | field payment)
member B approve "$CANCELLED_ID"
status A "$CANCELLED_ID"
member C cancel "$CANCELLED_ID"
wait_mined B "$CANCELLED_ID"

step "B restores a backup in a new home and approves"
mv "$WORK/B" "$WORK/B-lost"
member B2 restore --passphrase "$PASS" "$(cat "$WORK/backup-B")"
RESTORED_ID=$(member A pay "$PAYEE" 0.0005 | field payment)
member B2 approve "$RESTORED_ID"
wait_mined C "$RESTORED_ID"

step "done"
member A payments
member A history
member A balance
