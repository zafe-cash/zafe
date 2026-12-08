#!/usr/bin/env bash
set -euo pipefail
out="${1:?usage: $0 <new folder for the key, on an offline machine>}"
if [ -e "$out" ]; then
  echo "$out exists: pick a new folder, never overwrite a key" >&2
  exit 1
fi
command -v openssl >/dev/null || { echo "needs openssl 3" >&2; exit 1; }
umask 077
mkdir -p "$out"
openssl genpkey -algorithm ed25519 -out "$out/zafe-update-key.pem"
openssl pkey -in "$out/zafe-update-key.pem" -pubout -out "$out/zafe-update-key.pub.pem"
raw="$(openssl pkey -in "$out/zafe-update-key.pem" -pubout -outform DER | tail -c 32 | od -An -v -tx1 | tr -s ' \n' ' ')"
array="$(for b in $raw; do printf '0x%s, ' "$b"; done | sed 's/, $//')"
cat <<MSG

Wrote $out/zafe-update-key.pem (private) and $out/zafe-update-key.pub.pem.

1. Compile the public key into the app, in crates/zafe-core/src/update.rs:

   pub const FEED_KEYS: &[[u8; 32]] = &[[$array]];

2. Create ZAFE_UPDATE_SIGNING_KEY as a secret of the desktop-release ENVIRONMENT, never a
   repository secret (create the environment first, with required reviewers and only
   desktop-* tags allowed), holding all of zafe-update-key.pem, BEGIN and END lines included:

   gh secret set ZAFE_UPDATE_SIGNING_KEY --env desktop-release < $out/zafe-update-key.pem

3. Keep zafe-update-key.pem offline (two copies, e.g. two encrypted USB sticks), then delete it
   from this machine. It signs only update feeds; losing it means a new key in a new app release.
MSG
