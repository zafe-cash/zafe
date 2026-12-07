#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  main|mainnet) name="Zafe"; id="cash.zafe.Zafe"; scheme=zafe ;;
  test|testnet) name="Zafe Testnet"; id="cash.zafe.Zafe.Testnet"; scheme=zafe-testnet ;;
  regtest) name="Zafe Regtest"; id="cash.zafe.Zafe.Regtest"; scheme=zafe-regtest ;;
  *) echo "usage: $0 main|test|regtest" >&2; exit 2 ;;
esac
dir="$(cd "$(dirname "$0")/../macos/Runner/Configs" && pwd)"
printf 'PRODUCT_NAME = %s\nPRODUCT_BUNDLE_IDENTIFIER = %s\nZAFE_URL_SCHEME = %s\n' "$name" "$id" "$scheme" > "$dir/Network.xcconfig"
echo "macOS app: $name ($id)"
