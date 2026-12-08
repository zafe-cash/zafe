#!/usr/bin/env bash
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
network="${1:?usage: $0 main|test|regtest <Release products dir> <out dir>}"
products="$(cd "${2:?products dir}" && pwd)"
out="$(mkdir -p "${3:?out dir}" && cd "$3" && pwd)"
version="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$app/pubspec.yaml")"
version="${ZAFE_DESKTOP_VERSION:-$version}"
case "$network" in
  main) name="Zafe"; pkg=zafe ;;
  test) name="Zafe Testnet"; pkg=zafe-testnet ;;
  regtest) name="Zafe Regtest"; pkg=zafe-regtest ;;
  *) echo "unknown network $network" >&2; exit 2 ;;
esac
arch="$(uname -m)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$products/$name.app" "$stage/$name.app"
ln -s /Applications "$stage/Applications"
dmg="$out/$pkg-$version-macos-$arch.dmg"
hdiutil create -volname "$name" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
(cd "$out" && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
ls -1 "$out"
