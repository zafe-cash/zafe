#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/zafe-link.XXXXXX")
RELAY_PORT=${ZAFE_LINK_RELAY_PORT:-48807}
export ZAFE_REGTEST_NAME=zafe-link ZAFE_REGTEST_PORT_OFFSET=30400
export ZAFE_RELAY="http://127.0.0.1:$RELAY_PORT" ZAFE_LIGHTWALLETD="http://127.0.0.1:$((9067 + ZAFE_REGTEST_PORT_OFFSET))"

cargo build -q -p zafe-cli -p zafe-relay
cargo build -q -p zafe-core --example vault_address
ZAFE="$ROOT/target/debug/zafe"

cleanup() {
  [[ -n "${SHOW_PID:-}" ]] && kill "$SHOW_PID" 2>/dev/null || true
  [[ -n "${RELAY_PID:-}" ]] && kill "$RELAY_PID" 2>/dev/null || true
  "$ROOT/infra/regtest/down.sh" || true
  rm -rf "$WORK"
}
trap cleanup EXIT

step() { printf '\n== %s\n' "$*"; }
member() { local who=$1; shift; "$ZAFE" --home "$WORK/$who" "$@"; }
mine() { "${THS:-ths}" --name "$ZAFE_REGTEST_NAME" mine "$1" >/dev/null; }
height() { member "$1" "${@:2}" 2>/dev/null | awk '{print $2}'; }
wait_lwd() {
  for _ in $(seq 120); do
    h=$(height A sync) || true
    [[ "${h:-0}" -ge "$1" ]] && return 0
    sleep 1
  done
  echo "lightwalletd did not reach height $1" >&2; exit 1
}
wait_for() {
  for _ in $(seq 120); do
    line=$(sed -n "s/^$1//p" "$2")
    [[ -n "$line" ]] && { echo "$line"; return 0; }
    kill -0 "$SHOW_PID" 2>/dev/null || { cat "$2" >&2; exit 1; }
    sleep 0.5
  done
  echo "timed out waiting for '$1'" >&2; exit 1
}

step "relay"
ZAFE_RELAY_LISTEN="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_DB="$WORK/relay.sqlite" "$ROOT/target/debug/zafe-relay" &
RELAY_PID=$!
for _ in $(seq 50); do
  (exec 3<>"/dev/tcp/127.0.0.1/$RELAY_PORT") 2>/dev/null && break
  sleep 0.2
done

step "A and B make a 2-of-2 vault"
for who in A B; do member "$who" init; done
INVITE=$(member A vault create --name Grants --threshold 2 --members 2)
member B vault join "$INVITE"
member A vault seal
pids=()
for who in A B; do member "$who" vault members --wait > "$WORK/m$who" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done
SN=$(sed -n 's/^safety words: //p' "$WORK/mA")
[[ -n "$SN" && "$SN" == "$(sed -n 's/^safety words: //p' "$WORK/mB")" ]] || { echo "safety words differ" >&2; exit 1; }
member A vault keygen --safety-number "$SN" --birthday 2 > "$WORK/kA" &
KA=$!
member B vault keygen --safety-number "$SN" > "$WORK/kB" &
KB=$!
wait "$KA" "$KB"
ADDR=$(member A vault show | sed -n 's/^address //p')

step "the computer (D) shows a code; A's phone grants it; both sides confirm the words"
member D link show > "$WORK/show" 2>&1 &
SHOW_PID=$!
CODE=$(wait_for "link code: " "$WORK/show")
PHONE_WORDS=$(member A link grant "$CODE" | sed -n 's/^words: //p')
COMPUTER_WORDS=$(wait_for "words: " "$WORK/show")
wait "$SHOW_PID"
echo "phone: $PHONE_WORDS  computer: $COMPUTER_WORDS"
[[ -n "$PHONE_WORDS" && "$PHONE_WORDS" == "$COMPUTER_WORDS" ]] || { echo "link words differ" >&2; exit 1; }
member D link accept --words "$PHONE_WORDS" > "$WORK/accept" 2>&1 &
SHOW_PID=$!
member A link confirm "$CODE" --words "$COMPUTER_WORDS"
[[ -z "$(member A link pending)" ]] || { echo "the phone kept a pending link after sending" >&2; exit 1; }
wait "$SHOW_PID"
SHOW_PID=
cat "$WORK/accept"
member A link list
member D link view | tee "$WORK/view"
[[ "$(sed -n 's/^address //p' "$WORK/view")" == "$ADDR" ]] || { echo "the computer shows another address" >&2; exit 1; }

step "regtest chain (ths); the faucet funds the vault"
"$ROOT/infra/regtest/up.sh"
"$ROOT/infra/regtest/fund.sh" "$ADDR" 2
TIP=$(curl -sf -X POST -H 'content-type: application/json' \
  --data '{"jsonrpc":"2.0","id":1,"method":"getblockcount","params":[]}' \
  "http://127.0.0.1:$((18232 + ZAFE_REGTEST_PORT_OFFSET))" | sed 's/.*"result":\([0-9]*\).*/\1/')
wait_lwd "$TIP"
A_BALANCE=$(member A sync | awk '{print $8}')
D_SYNC=$(member D link sync)
echo "A: total $A_BALANCE  D: $D_SYNC"
[[ "$(echo "$D_SYNC" | awk '{print $8}')" == "$A_BALANCE" ]] || { echo "the computer sees another balance" >&2; exit 1; }
[[ "$(echo "$D_SYNC" | awk '{print $10}')" == "true" ]] || { echo "the computer's wallet isn't view-only" >&2; exit 1; }

step "D drafts a payment as ZIP 321 text; A proposes it, A and B approve, A sends"
RECIPIENT=$("$ROOT/target/debug/examples/vault_address" | sed -n 's/^ua=//p')
URI=$(member D link draft --to "$RECIPIENT" --amount 100000000 --memo "From the computer")
echo "$URI"
PROPOSAL=$(member A propose --uri "$URI" | awk '{print $2}')
member D link view | grep -q "^$PROPOSAL Open" || { echo "the computer doesn't see the proposal" >&2; exit 1; }
member A approve "$PROPOSAL"
member B approve "$PROPOSAL"
member A send "$PROPOSAL"
mine 2
sleep 3
member D link view | tee "$WORK/view"
grep -q "^$PROPOSAL Broadcast" "$WORK/view" || { echo "the computer doesn't see the payment sent" >&2; exit 1; }

step "A unlinks the computer; D is told so and reads nothing more"
READER=$(member A link list | awk '{print $1}')
member A link revoke "$READER"
if member D link view > "$WORK/unlinked" 2>&1; then
  echo "an unlinked computer still reads the vault" >&2; exit 1
fi
grep -q "unlinked" "$WORK/unlinked" || { cat "$WORK/unlinked" >&2; exit 1; }
member A link list | grep -q "(unlinked)"
echo
echo "link end-to-end: OK"
