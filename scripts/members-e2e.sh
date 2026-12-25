#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/zafe-members.XXXXXX")
RELAY_PORT=${ZAFE_E2E_RELAY_PORT:-48801}
BIN=${CARGO_TARGET_DIR:-$ROOT/target}/debug
export THS=${THS:-$HOME/.cache/zafe-ths-nu8/ths}
export THS_RUNTIME_DIR=${THS_RUNTIME_DIR:-$HOME/.cache/zafe-ths-nu8-runtime}
export ZAFE_REGTEST_NAME=${ZAFE_REGTEST_NAME:-zafe-members} ZAFE_REGTEST_PORT_OFFSET=${ZAFE_REGTEST_PORT_OFFSET:-30700}
export ZAFE_RELAY="http://127.0.0.1:$RELAY_PORT"
export ZAFE_SERVER="http://127.0.0.1:$((9067 + ZAFE_REGTEST_PORT_OFFSET))"
PASS="correct horse battery staple orbit lantern violet echo marble quiet river north"

if [[ -z "${ZAFE_E2E_SKIP_BUILD:-}" ]]; then
  (cd "$ROOT" && cargo build -q -p zafe-relay && cargo build -q -p zafe-cli --features test-delay)
fi

cleanup() {
  [[ -n "${SHOW_PID:-}" ]] && kill "$SHOW_PID" 2>/dev/null || true
  if [[ -n "${RELAY_PID:-}" ]]; then
    kill "$RELAY_PID" 2>/dev/null || true
    wait "$RELAY_PID" 2>/dev/null || true
  fi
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
change() { member "$1" members list | awk -v id="$2" '$1 == id' | sed 's/.*approvals [0-9]* //'; }
expect() { [[ "$2" == "$3" ]] || fail "$1: got '$2', want '$3'"; echo "$1: $2"; }
refused() { if "$@" >"$WORK/out" 2>"$WORK/refused"; then cat "$WORK/out"; fail "this should be refused: $*"; fi; tail -1 "$WORK/refused"; }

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
for who in A B C D; do member "$who" init >"$WORK/id-$who"; done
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
for who in A B C; do member "$who" backup --passphrase "$PASS" >"$WORK/backup-$who"; done
OLD=$(member A address)
for _ in 1 2 3; do fund "$OLD" 5; done
mine 1
expect "the vault holds" "$(member C balance | field total)" 15.00000000

step "A links a computer; it reads the same vault"
link A PC
expect "the computer's address" "$(member PC link address)" "$OLD"
expect "the computer's balance" "$(member PC link balance)" "$(member A balance)"

step "C alone cancels a payment that two approved and that waits"
STOPPED=$(member A pay tmAMWUnnjjpM7TDb81PykSxGJpThsw453ND 2 | field payment)
member B approve "$STOPPED"
[[ "$(status C "$STOPPED")" == "waits until "* ]] || fail "the payment does not wait: $(status C "$STOPPED")"
member C cancel "$STOPPED"
mine 1
expect "B sees" "$(status B "$STOPPED")" "cancelled at $(tip)"
expect "the computer sees" "$(member PC link payments | awk -v id="$STOPPED" '$1 == id' | sed 's/.*approvals [0-9]* //')" "cancelled at $(tip)"

step "A proposes: C leaves, one person joins, still 2 approvals"
C_KEY=$(field identity <"$WORK/id-C")
D_KEY=$(field identity <"$WORK/id-D")
A_KEY=$(field identity <"$WORK/id-A")
B_KEY=$(field identity <"$WORK/id-B")
member A members propose --remove "$C_KEY" --add 1 --threshold 2 | tee "$WORK/proposed"
CHANGE=$(field change <"$WORK/proposed")
JOIN=$(field invite <"$WORK/proposed")
refused member B members approve "$CHANGE"

step "D joins by invite and everyone compares safety words"
member D members join "$JOIN"
for _ in 1 2 3 4; do
  member D members joining >/dev/null
  for who in A B; do member "$who" members list >/dev/null; done
done
member D members joining | tee "$WORK/d-words"
for who in A B; do
  KEY=$(field identity <"$WORK/id-$who")
  THEIRS=$(member "$who" members list | sed -n "s/^joiner $D_KEY .* words: //p")
  MINE=$(sed -n "s/^[a-z]* $KEY words: //p" "$WORK/d-words")
  expect "D's words with $who" "$MINE" "$THEIRS"
  [[ "$(wc -w <<<"$MINE")" -eq 6 ]] || fail "not six words with $who: $MINE"
  refused member "$who" members confirm "$CHANGE" "$D_KEY" --words "one two three four"
  member "$who" members confirm "$CHANGE" "$D_KEY" --words "$THEIRS"
done
WORDS_A=$(sed -n "s/^proposer $A_KEY words: //p" "$WORK/d-words")
member A members list
member A members list >/dev/null

step "nobody approves before the new members are ready"
refused member A members approve "$CHANGE"
member D members joining --words "$WORDS_A"
member D backup --passphrase "$PASS" >"$WORK/backup-D"
member D members joined
member A members list
for who in A B; do
  member "$who" members save "$CHANGE"
  member "$who" backup --passphrase "$PASS" >"$WORK/backup-$who-2"
  member "$who" members ready "$CHANGE"
done
refused member C members save "$CHANGE"

step "C declines the change; the others see it before they approve, and it stops nothing"
member C members decline "$CHANGE"
for who in A B; do
  expect "$who sees who declined" "$(member "$who" members list | sed -n 's/^declined by \([0-9a-f]*\) at .*/\1/p')" "$C_KEY"
done
expect "the computer sees who declined" "$(member PC link changes | sed -n 's/^declined by \([0-9a-f]*\) at .*/\1/p')" "$C_KEY"
expect "the change stays" "$(change B "$CHANGE")" "open"

step "two approvals sign the move; with a policy it waits"
member A members approve "$CHANGE"
expect "A can't take the approval back by declining" "$(member A members decline "$CHANGE")" "not declined: your approval was logged before and stands"
expect "after one approval" "$(change B "$CHANGE")" "open"
member B members approve "$CHANGE" | tee "$WORK/approved"
MOVES_AT=$(change C "$CHANGE" | sed 's/moves at //')
echo "now $(tip), moves at $MOVES_AT"
[[ "$MOVES_AT" -gt "$(tip)" ]] || fail "the move does not wait"
MOVE=$(member C payments | awk '$2 == "move" {print $1}' | head -1)

step "the member who leaves can't stop it alone, and the vault pays nobody meanwhile"
refused member C cancel "$MOVE"
refused member C members take-back "$CHANGE"
refused member C pay tmAMWUnnjjpM7TDb81PykSxGJpThsw453ND 0.1
member B sync
member B send-too-early "$MOVE" | tee "$WORK/early"
grep -q "refused" "$WORK/early" || fail "the node took the move before its height"
mine_to $((MOVES_AT - 1))
member B send-too-early "$MOVE" | tee "$WORK/early"
grep -q "refused" "$WORK/early" || fail "the node took the move one block early"

step "at its height any member sends it; A, B and D have the vault, C has left"
mine 1
member C sync
mine 1
expect "C sees" "$(change C "$CHANGE")" "done"
expect "A waits until the move is 30 blocks deep" "$(member A members follow)" "nothing to follow"
mine 30
member A members follow
member B members follow
refused member C members follow
NEW=$(member D address)
[[ "$NEW" != "$OLD" ]] || fail "the address did not change"
for who in A B; do expect "$who's address" "$(member "$who" address)" "$NEW"; done
TOTAL=$(member D balance | field total)
case "$TOTAL" in 14.99*) echo "D's total: $TOTAL" ;; *) fail "D's total is $TOTAL" ;; esac
refused member C pay tmAMWUnnjjpM7TDb81PykSxGJpThsw453ND 0.1

step "the computer follows its phone to the new vault"
member PC link follow
expect "the computer's address" "$(member PC link address)" "$NEW"
expect "the computer's balance" "$(member PC link balance)" "$(member A balance)"

step "a late payment to the old address is moved by A and B"
fund "$OLD" 2
mine 1
member A members late
member B members late
mine 1
case "$(member D balance | field total)" in 16.99*) echo "D sees the late coin" ;; *) fail "the late coin did not arrive: $(member D balance | field total)" ;; esac

step "the new members pay: A proposes, D approves"
PAID=$(member A pay tmAMWUnnjjpM7TDb81PykSxGJpThsw453ND 0.4 | field payment)
member D approve "$PAID"
mine 1
expect "B sees" "$(status B "$PAID")" "mined at $(tip)"
expect "the computer sees" "$(member PC link payments | awk -v id="$PAID" '$1 == id' | sed 's/.*approvals [0-9]* //')" "mined at $(tip)"

step "A restores the backup made before approving and still has the new vault"
rm -rf "$WORK/A"
member A2 restore --passphrase "$PASS" "$(cat "$WORK/backup-A-2")"
member A2 members follow
expect "A's address after restoring" "$(member A2 address)" "$NEW"
echo
echo "ok"
