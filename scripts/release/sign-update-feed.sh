#!/usr/bin/env bash
set -euo pipefail
key="${1:?usage: $0 <ed25519 private key .pem> <feed .json>}"
feed="${2:?feed .json}"
openssl pkeyutl -sign -rawin -inkey "$key" -in "$feed" -out "$feed.sig"
openssl pkey -in "$key" -pubout -out "$feed.pub.pem"
openssl pkeyutl -verify -rawin -pubin -inkey "$feed.pub.pem" -in "$feed" -sigfile "$feed.sig" >/dev/null
rm -f "$feed.pub.pem"
[ "$(wc -c < "$feed.sig")" -eq 64 ] || { echo "$feed.sig is not a 64-byte Ed25519 signature" >&2; exit 1; }
