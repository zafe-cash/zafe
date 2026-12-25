#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/zafe-vault.XXXXXX")
RELAY_PORT=${ZAFE_E2E_RELAY_PORT:-48797}
BIN=${CARGO_TARGET_DIR:-$ROOT/target}/debug
export THS=${THS:-$HOME/.cache/zafe-ths-nu8/ths}
export THS_RUNTIME_DIR=${THS_RUNTIME_DIR:-$HOME/.cache/zafe-ths-nu8-runtime}
export ZAFE_REGTEST_NAME=${ZAFE_REGTEST_NAME:-zafe-vault} ZAFE_REGTEST_PORT_OFFSET=${ZAFE_REGTEST_PORT_OFFSET:-30500}
export ZAFE_RELAY="http://127.0.0.1:$RELAY_PORT"
export ZAFE_SERVER="http://127.0.0.1:$((9067 + ZAFE_REGTEST_PORT_OFFSET))"
PASS="correct horse battery staple orbit lantern violet echo marble quiet river north"

if [[ -z "${ZAFE_E2E_SKIP_BUILD:-}" ]]; then
  (cd "$ROOT" && cargo build -q -p zafe-relay && cargo build -q -p zafe-cli --features test-delay)
fi

stop_relay() {
  if [[ -n "${RELAY_PID:-}" ]]; then
    kill "$RELAY_PID" 2>/dev/null || true
    wait "$RELAY_PID" 2>/dev/null || true
    RELAY_PID=
  fi
}
cleanup() {
  stop_relay
  "$ROOT/infra/regtest/down.sh" || true
  rm -rf "$WORK"
}
trap cleanup EXIT

step() { printf '\n== %s\n' "$*"; }
fail() { echo "FAILED: $*" >&2; exit 1; }
member() { local who=$1; shift; "$BIN/zafe" --home "$WORK/$who" "$@"; }
field() { sed -n "s/^$1 //p" | head -1; }
ths() { "$THS" --name "$ZAFE_REGTEST_NAME" "$@"; }
fund() {
  for _ in $(seq 10); do
    ths faucet "$1" --amount "$2" >/dev/null 2>"$WORK/faucet" && return 0
    grep -q "is pending" "$WORK/faucet" || break
  done
  cat "$WORK/faucet" >&2
  fail "the faucet did not pay $1"
}
tip() { member A history | field tip; }
mine() {
  local before; before=$(tip)
  ths mine "$1" >/dev/null
  for _ in $(seq 120); do
    [[ "$(tip)" -ge $((before + $1)) ]] && return 0
    sleep 0.5
  done
  fail "the server did not reach height $((before + $1))"
}
fund() {
  for _ in 1 2 3 4; do ths faucet "$1" --amount "$2" >/dev/null && return 0; done
  fail "the faucet didn't pay $1"
}
mine_to() { local now; now=$(tip); [[ "$1" -gt "$now" ]] && mine $(($1 - now)); return 0; }
status() { member "$1" payments | awk -v id="$2" '$1 == id' | sed 's/.*approvals [0-9]* //'; }
expect() { [[ "$2" == "$3" ]] || fail "$1: got '$2', want '$3'"; echo "$1: $2"; }
start_relay() {
  ZAFE_RELAY_NAMES="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_LISTEN="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_DB="$WORK/relay.sqlite" "$BIN/zafe-relay" >"$WORK/relay.log" 2>&1 &
  RELAY_PID=$!
  for _ in $(seq 50); do
    (exec 3<>"/dev/tcp/127.0.0.1/$RELAY_PORT") 2>/dev/null && return 0
    sleep 0.2
  done
  fail "the relay did not start"
}

step "regtest with NU8, and a relay"
"$ROOT/infra/regtest/up.sh" >/dev/null
start_relay

step "A creates a 2-of-3 vault with a limit of 1 ZEC in 7 days; B and C join"
for who in A B C; do member "$who" init; done
INVITE=$(member A vault create --name Grants --threshold 2 --members 3 --limit 1 --period 7 --delay 1)
member B vault join "$INVITE"
member C vault join "$INVITE"
member A vault seal

step "everyone compares safety words, then finishes"
pids=()
for who in A B C; do member "$who" vault members --wait >"$WORK/words-$who" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done
WORDS=$(sed -n 's/^safety words: //p' "$WORK/words-A")
for who in B C; do expect "$who's words" "$(sed -n 's/^safety words: //p' "$WORK/words-$who")" "$WORDS"; done
pids=()
for who in A B C; do member "$who" vault finish --words "$WORDS" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done

step "the address is shown only after a backup"
if member A address 2>"$WORK/refused"; then fail "the address was shown without a backup"; fi
cat "$WORK/refused"
for who in A B C; do member "$who" backup --passphrase "$PASS" >"$WORK/backup-$who"; done
ADDRESS=$(member A address)
for who in B C; do expect "$who's address" "$(member "$who" address)" "$ADDRESS"; done

step "receive"
for _ in 1 2 3; do fund "$ADDRESS" 5; done
mine 1
expect "C's total" "$(member C balance | field total)" 15.00000000
PAYEE=${ZAFE_E2E_PAYEE:-tmAMWUnnjjpM7TDb81PykSxGJpThsw453ND}

step "pay within the limit: B's approval sends it"
member A pay "$PAYEE" 0.4 | tee "$WORK/pay"
NOW_ID=$(field payment <"$WORK/pay")
member B review "$NOW_ID"
member B approve "$NOW_ID"
mine 1
expect "C sees" "$(status C "$NOW_ID")" "mined at $(tip)"

step "pay over the limit: it waits, and the node refuses it early"
LATER_ID=$(member A pay "$PAYEE" 2 | field payment)
member B approve "$LATER_ID"
SENDS_AT=$(status C "$LATER_ID" | sed 's/waits until //')
echo "now $(tip), sends at $SENDS_AT"
expect "B sends nothing yet" "$(member B sync)" ""
member C sync
member C send-too-early "$LATER_ID" | tee "$WORK/early"
grep -q "refused" "$WORK/early" || fail "the node took a payment before its height"
mine_to $((SENDS_AT - 1))
member C send-too-early "$LATER_ID" | tee "$WORK/early"
grep -q "refused" "$WORK/early" || fail "the node took a payment one block early"

step "C sends it at its height with the relay off"
stop_relay
mine_blocks_offline() { ths mine "$1" >/dev/null; sleep 3; }
mine_blocks_offline 1
member C send-kept | tee "$WORK/kept"
grep -q "^sent $LATER_ID" "$WORK/kept" || fail "C did not send the payment"
mine_blocks_offline 1
start_relay
expect "A sees" "$(status A "$LATER_ID")" "mined at $((SENDS_AT + 1))"

step "one member cancels a waiting payment"
CANCELLED_ID=$(member A pay "$PAYEE" 3 | field payment)
member B approve "$CANCELLED_ID"
STOP_AT=$(status A "$CANCELLED_ID" | sed 's/waits until //')
member C cancel "$CANCELLED_ID"
mine 1
expect "B sees" "$(status B "$CANCELLED_ID")" "cancelled at $(tip)"
mine_to "$STOP_AT"
expect "B sends nothing" "$(member B sync)" ""

step "B loses the phone, restores the backup and approves"
rm -rf "$WORK/B"
member B2 restore --passphrase "$PASS" "$(cat "$WORK/backup-B")"
RESTORED_ID=$(member A pay "$PAYEE" 0.3 | field payment)
member B2 approve "$RESTORED_ID"
mine 1
expect "C sees" "$(status C "$RESTORED_ID")" "mined at $(tip)"

step "two members switch the policy off; it starts after the old delay"
CHANGE=$(member A policy off | field change)
member C policy approve "$CHANGE"
member B2 policy show
OFF_AT=$(($(tip) + 24))
mine_to $((OFF_AT - 1))
member B2 policy show | grep "^policy 1.0" >/dev/null || fail "the policy went off early"
mine 1
expect "B's policy" "$(member B2 policy show | field policy)" "off"

step "all three replay the same payments"
member A payments | tee "$WORK/list-A"
for who in B2 C; do
  [[ "$(member "$who" payments)" == "$(cat "$WORK/list-A")" ]] || fail "$who sees something else"
done
echo
echo "ok"
