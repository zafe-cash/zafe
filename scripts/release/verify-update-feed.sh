#!/usr/bin/env bash
set -euo pipefail
feed="${1:?usage: $0 <latest.json> <latest.json.sig> [update.rs with FEED_KEYS]}"
sig="${2:?signature}"
here="$(cd "$(dirname "$0")" && pwd)"
source_rs="${3:-$here/../../crates/zafe-core/src/update.rs}"
[ "$(wc -c < "$sig")" -eq 64 ] || { echo "$sig is not a 64-byte Ed25519 signature" >&2; exit 1; }
keys="$(python3 - "$source_rs" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"pub const FEED_KEYS: &\[\[u8; 32\]\] = &\[(.*?)\];", text, re.S)
if not m:
    sys.exit("no FEED_KEYS in " + sys.argv[1])
for key in re.findall(r"\[([^\[\]]*)\]", m.group(1)):
    raw = bytes(int(b, 16) for b in re.findall(r"0x([0-9a-fA-F]{2})", key))
    if len(raw) != 32:
        sys.exit("a FEED_KEYS entry is not 32 bytes")
    print(raw.hex())
PY
)"
[ -n "$keys" ] || { echo "FEED_KEYS is empty: no feed can be trusted" >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
for key in $keys; do
  printf '302a300506032b6570032100%s' "$key" | xxd -r -p > "$work/key.der"
  openssl pkey -pubin -inform DER -in "$work/key.der" -out "$work/key.pem" 2>/dev/null
  if openssl pkeyutl -verify -rawin -pubin -inkey "$work/key.pem" -in "$feed" -sigfile "$sig" >/dev/null 2>&1; then
    exit 0
  fi
done
echo "$feed: the signature matches no key in FEED_KEYS" >&2
exit 1
