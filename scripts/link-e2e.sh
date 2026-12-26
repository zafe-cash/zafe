#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/zafe-link.XXXXXX")
RELAY_PORT=${ZAFE_E2E_RELAY_PORT:-48807}
BIN=${CARGO_TARGET_DIR:-$ROOT/target}/debug
export THS=${THS:-$HOME/.cache/zafe-ths-nu8/ths}
export THS_RUNTIME_DIR=${THS_RUNTIME_DIR:-$HOME/.cache/zafe-ths-nu8-runtime}
export ZAFE_REGTEST_NAME=${ZAFE_REGTEST_NAME:-zafe-link} ZAFE_REGTEST_PORT_OFFSET=${ZAFE_REGTEST_PORT_OFFSET:-30400}
export ZAFE_RELAY="http://127.0.0.1:$RELAY_PORT"
export ZAFE_SERVER="http://127.0.0.1:$((9067 + ZAFE_REGTEST_PORT_OFFSET))"
PASS="correct horse battery staple orbit lantern violet echo marble quiet river north"
PAYEE=tmAMWUnnjjpM7TDb81PykSxGJpThsw453ND

if [[ -z "${ZAFE_E2E_SKIP_BUILD:-}" ]]; then
  (cd "$ROOT" && cargo build -q -p zafe-relay && cargo build -q -p zafe-cli --features test-delay)
fi

cleanup() {
  for pid in "${SHOW_PID:-}" "${RELAY_PID:-}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  "$ROOT/infra/regtest/down.sh" || true
  rm -rf "$WORK"
}
trap cleanup EXIT

step() { printf '\n== %s\n' "$*"; }
fail() { echo "FAILED: $*" >&2; exit 1; }
member() { local who=$1; shift; "$BIN/zafe" --home "$WORK/$who" "$@"; }
field() { sed -n "s/^$1 //p" | head -1; }
ths() { "$THS" --name "$ZAFE_REGTEST_NAME" "$@"; }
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
  for _ in $(seq 10); do
    ths faucet "$1" --amount "$2" >/dev/null 2>"$WORK/faucet" && return 0
    grep -q "is pending" "$WORK/faucet" || break
  done
  cat "$WORK/faucet" >&2
  fail "the faucet did not pay $1"
}
mine_to() { local now; now=$(tip); [[ "$1" -gt "$now" ]] && mine $(($1 - now)); return 0; }
expect() { [[ "$2" == "$3" ]] || fail "$1: got '$2', want '$3'"; echo "$1: $2"; }
refused() { if "$@" >"$WORK/out" 2>"$WORK/refused"; then cat "$WORK/out"; fail "this should be refused: $*"; fi; tail -1 "$WORK/refused"; }
status() { sed -n "s/^$1 .*approvals [0-9]* //p"; }
wait_for() {
  for _ in $(seq 240); do
    line=$(sed -n "s/^$1//p" "$2")
    [[ -n "$line" ]] && { echo "$line"; return 0; }
    kill -0 "$SHOW_PID" 2>/dev/null || { cat "$2" >&2; exit 1; }
    sleep 0.5
  done
  echo "timed out waiting for '$1'" >&2; exit 1
}
link() {
  local phone=$1 computer=$2
  member "$computer" link show >"$WORK/show" 2>&1 &
  SHOW_PID=$!
  CODE=$(wait_for "link code: " "$WORK/show")
  PHONE_WORDS=$(member "$phone" link grant "$CODE" | sed -n 's/^words: //p')
  COMPUTER_WORDS=$(wait_for "words: " "$WORK/show")
  wait "$SHOW_PID"
  expect "words on $phone and $computer" "$COMPUTER_WORDS" "$PHONE_WORDS"
  member "$computer" link accept --words "$PHONE_WORDS" >"$WORK/accept" 2>&1 &
  SHOW_PID=$!
  member "$phone" link confirm "$CODE" --words "$COMPUTER_WORDS"
  wait "$SHOW_PID"
  SHOW_PID=
  cat "$WORK/accept"
}

step "regtest with NU8, and a relay"
"$ROOT/infra/regtest/up.sh" >/dev/null
ZAFE_RELAY_NAMES="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_LISTEN="127.0.0.1:$RELAY_PORT" ZAFE_RELAY_DB="$WORK/relay.sqlite" "$BIN/zafe-relay" >"$WORK/relay.log" 2>&1 &
RELAY_PID=$!
for _ in $(seq 50); do
  (exec 3<>"/dev/tcp/127.0.0.1/$RELAY_PORT") 2>/dev/null && break
  sleep 0.2
done

step "A, B and C make a 2-of-3 vault with a limit of 1 ZEC in 7 days"
for who in A B C; do member "$who" init >"$WORK/id-$who"; done
INVITE=$(member A vault create --name Grants --threshold 2 --members 3 --limit 1 --period 7 --delay 1)
member B vault join "$INVITE"
member C vault join "$INVITE"
member A vault seal
pids=()
for who in A B C; do member "$who" vault members --wait >"$WORK/words-$who" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done
WORDS=$(sed -n 's/^safety words: //p' "$WORK/words-A")
pids=()
for who in A B C; do member "$who" vault finish --words "$WORDS" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done

step "A's phone links a computer, C's phone another; neither shows an address before its phone backed up"
link A PC
link C CPC
[[ -z "$(member A link pending)" ]] || fail "the phone kept a pending link after sending"
refused member PC link address
for who in A B C; do member "$who" backup --passphrase "$PASS" >"$WORK/backup-$who"; done
OLD=$(member A address)
expect "the computer's own address" "$(member PC link address)" "$OLD"

step "the computer reads the money itself"
fund "$OLD" 5
fund "$OLD" 5
mine 1
expect "the computer's balance" "$(member PC link balance)" "$(member A balance)"

step "it drafts a payment; its phone proposes it, B approves, the computer sees it mined"
member PC link draft "$PAYEE" 0.4
expect "A's phone has" "$(member A link drafts)" "draft zcash:$PAYEE?amount=0.40000000"
expect "C's phone has" "$(member C link drafts)" ""
PAID=$(member A pay "$PAYEE" 0.4 | field payment)
expect "the computer sees" "$(member PC link payments | status "$PAID")" "open"
member B approve "$PAID"
mine 1
expect "the computer sees" "$(member PC link payments | status "$PAID")" "mined at $(tip)"

step "over the limit the payment waits; the computer shows it and sends nothing"
WAITS=$(member A pay "$PAYEE" 2 | field payment)
member B approve "$WAITS"
SENDS_AT=$(member PC link payments | status "$WAITS" | sed 's/waits until //')
mine_to "$SENDS_AT"
member PC link payments >/dev/null
mine 1
expect "still not sent" "$(member PC link payments | status "$WAITS")" "approved"
member B sync
mine 1
expect "the computer sees" "$(member PC link payments | status "$WAITS")" "mined at $(tip)"

step "the computer's home holds a view and no member's vault"
[[ -s "$WORK/A/vault.bin" && -s "$WORK/PC/view.bin" && ! -e "$WORK/PC/vault.bin" ]] || fail "the computer holds a member's vault"

step "C is removed; the change waits, and both computers watch it"
C_KEY=$(field identity <"$WORK/id-C")
CHANGE=$(member A members propose --remove "$C_KEY" --threshold 2 | field change)
member A members list >/dev/null
for who in A B; do
  member "$who" members save "$CHANGE"
  member "$who" backup --passphrase "$PASS" >"$WORK/backup-$who-2"
  member "$who" members ready "$CHANGE"
done
member A members approve "$CHANGE"
member B members approve "$CHANGE"
MOVES_AT=$(member PC link changes | status "$CHANGE" | sed 's/moves at //')
refused member PC link follow
mine_to "$MOVES_AT"
member B sync
mine 1
expect "the computer sees the change" "$(member PC link changes | status "$CHANGE")" "done"

step "the old address and drafts stop at once; following waits for the phone and 30 blocks"
refused member PC link address
refused member PC link draft "$PAYEE" 0.1
mine 30
refused member PC link balance
refused member PC link follow
refused member CPC link balance
grep -q "no longer a member" "$WORK/refused" || fail "C's computer isn't told its phone left"
member A members follow | tee "$WORK/followed"
grep -q "told 1 linked computer" "$WORK/followed" || fail "A's phone told nobody"
member B members follow
member PC link follow
NEW=$(member A address)
[[ "$NEW" != "$OLD" ]] || fail "the address did not change"
expect "the computer's address" "$(member PC link address)" "$NEW"
expect "the computer's balance" "$(member PC link balance)" "$(member A balance)"
refused member CPC link follow

step "drafts reach the phone in the new vault"
member PC link draft "$PAYEE" 0.2
expect "A's phone has" "$(member A link drafts)" "draft zcash:$PAYEE?amount=0.20000000"

step "A unlinks the computer; it reads nothing more"
READER=$(member A link list | awk '{print $1}')
member A link revoke "$READER"
refused member PC link balance
grep -q "unlinked" "$WORK/refused" || fail "the computer isn't told it was unlinked"
member A link list | grep "(unlinked)" >/dev/null
echo
echo "ok"
