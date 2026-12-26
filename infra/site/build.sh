#!/usr/bin/env bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
out="$here/dist"
packages=(cash.zafe.app cash.zafe.app.testnet)
old_packages=(xyz.zafe.zafe xyz.zafe.zafe.testnet)
repo="https://github.com/zafe-cash/zafe"
download="${ZAFE_DOWNLOAD_URL:-}"
testnet="${ZAFE_TESTNET_URL:-}"
old_app="${ZAFE_OLD_APP_URL:-}"
source_url="${ZAFE_SOURCE_URL:-$repo}"

die() { echo "error: $*" >&2; exit 1; }

plain_https() {
  [[ "$1" =~ ^https://[A-Za-z0-9._~:/?#@!\$\&\(\)*+,\;=%-]+$ && "$1" != *"'"* ]]
}

[[ -z "$download" ]] || plain_https "$download" || die "ZAFE_DOWNLOAD_URL must be a plain https:// URL"
[[ -z "$testnet" ]] || plain_https "$testnet" || die "ZAFE_TESTNET_URL must be a plain https:// URL"
[[ -z "$old_app" ]] || plain_https "$old_app" || die "ZAFE_OLD_APP_URL must be a plain https:// URL"
plain_https "$source_url" || die "ZAFE_SOURCE_URL must be a plain https:// URL"

read_fingerprints() {
  local -n into="$1"
  local raw f hex
  [[ -n "$2" ]] || return 0
  IFS=',' read -ra raw <<< "$2"
  for f in "${raw[@]}"; do
    hex="$(tr -d ': \t' <<< "$f" | tr 'a-f' 'A-F')"
    [[ "$hex" =~ ^[0-9A-F]{64}$ ]] || die "not a SHA-256 fingerprint: '$f'"
    into+=("$(sed 's/../&:/g; s/:$//' <<< "$hex")")
  done
}

fingerprints=()
old_fingerprints=()
read_fingerprints fingerprints "${ZAFE_APP_CERT_SHA256:-}"
read_fingerprints old_fingerprints "${ZAFE_ANDROID_CERT_SHA256:-}"

app_ids=()
if [[ -n "${ZAFE_IOS_APP_IDS:-}" ]]; then
  IFS=',' read -ra raw <<< "$ZAFE_IOS_APP_IDS"
  for id in "${raw[@]}"; do
    id="$(tr -d ' \t' <<< "$id")"
    [[ "$id" =~ ^[A-Z0-9]{10}\.[A-Za-z0-9.-]+$ ]] || die "not an iOS app ID (<TeamID>.<bundle>): '$id'"
    app_ids+=("$id")
  done
fi

join_quoted() { local IFS=,; local q=(); for v in "$@"; do q+=("\"$v\""); done; echo "${q[*]}"; }

cd "$here"
[[ -d node_modules ]] || npm ci --no-audit --no-fund
ZAFE_DOWNLOAD_URL="$download" ZAFE_TESTNET_URL="$testnet" ZAFE_SOURCE_URL="$source_url" ZAFE_OLD_APP_URL="$old_app" ZAFE_PLAY_LIVE="${ZAFE_PLAY_LIVE:-}" ASTRO_TELEMETRY_DISABLED=1 \
  npx --no-install astro build --silent
touch "$out/.nojekyll"

desktop="${ZAFE_DESKTOP_RELEASES:-}"
if [[ -n "$desktop" ]]; then
  repo_root="$(cd "$here/../.." && pwd)"
  apt_files=(InRelease Release Release.gpg Packages Packages.gz zafe-archive-keyring.gpg redirects)
  for net in main test; do
    src="$desktop/$net"
    [[ -d "$src" ]] || continue
    dst="$out/desktop/$net"
    mkdir -p "$dst"
    [[ -f "$src/latest.json" && -f "$src/latest.json.sig" ]] || die "$src: latest.json and latest.json.sig go together"
    "$repo_root/scripts/release/verify-update-feed.sh" "$src/latest.json" "$src/latest.json.sig" \
      || die "$src/latest.json: not signed by a key in FEED_KEYS"
    python3 - "$src/latest.json" "$net" <<'PY2' || die "$src/latest.json is for another network"
import json, sys
sys.exit(json.load(open(sys.argv[1]))["network"] != sys.argv[2])
PY2
    cp "$src/latest.json" "$src/latest.json.sig" "$dst/"
    [[ -f "$src/apt.tar.gz" ]] || continue
    while read -r mode _ _ _ _ _ name; do
      name="${name#./}"
      [[ "$mode" == d* && -z "$name" ]] && continue
      [[ "$mode" == -* ]] || die "apt.tar.gz: $name is not a regular file"
      printf '%s\n' "${apt_files[@]}" | grep -qxF -- "$name" || die "apt.tar.gz: unexpected $name"
    done < <(tar -tvzf "$src/apt.tar.gz" | awk '{print $1, $2, $3, $4, $5, $6, $NF}')
    unpack="$(mktemp -d)"
    tar -xzf "$src/apt.tar.gz" -C "$unpack" --no-same-owner --no-same-permissions
    [[ -z "$(find "$unpack" -mindepth 1 ! -type f)" ]] || die "apt.tar.gz holds something other than files"
    for f in "$unpack"/* "$unpack"/.[!.]*; do
      [[ -e "$f" ]] || continue
      printf '%s\n' "${apt_files[@]}" | grep -qxF -- "$(basename "$f")" || die "apt.tar.gz: unexpected $(basename "$f")"
    done
    keyring="$(mktemp)"
    gpg --dearmor < "$repo_root/app/desktop/zafe-archive-keyring.asc" > "$keyring" \
      || die "no committed apt key (app/desktop/zafe-archive-keyring.asc)"
    gpgv --keyring "$keyring" "$unpack/InRelease" 2>/dev/null || die "$net apt InRelease is not signed by the committed apt key"
    cmp -s "$keyring" "$unpack/zafe-archive-keyring.gpg" || die "$net apt keyring differs from the committed key"
    mkdir -p "$dst/apt"
    for f in "${apt_files[@]}"; do
      [[ "$f" == redirects ]] || cp "$unpack/$f" "$dst/apt/$f"
    done
    while read -r from to code; do
      [[ "$from" =~ ^/desktop/$net/apt/[a-z0-9.+-]+\.deb$ && "$code" == 302 ]] || die "bad apt redirect: $from"
      [[ "$to" =~ ^https://github\.com/zafe-cash/zafe/releases/download/[A-Za-z0-9._-]+/[a-z0-9.+-]+\.deb$ ]] || die "bad apt redirect target: $to"
      printf '%s %s 302\n' "$from" "$to" >> "$out/_redirects"
    done < "$unpack/redirects"
    rm -rf "$unpack" "$keyring"
  done
fi

shopt -s nullglob
pages=("$out"/*.html "$out"/docs/*.html)
shopt -u nullglob
if grep -l -P '<script(?![^>]*\ssrc=)(?!\s+type="?application/ld\+json"?>)[^>]*>|<style|\s(style|on[a-z]+)=' "${pages[@]}"; then
  die "inline script or style in the pages above (the CSP would block it)"
fi
python3 - "${pages[@]}" <<'PY' || die "invalid JSON-LD"
import json, re, sys
for page in sys.argv[1:]:
    html = open(page, encoding='utf-8').read()
    for block in re.findall(r'<script\s+type="?application/ld\+json"?>(.*?)</script>', html, re.S):
        json.loads(block)
PY

(( ${#fingerprints[@]} )) \
  || echo "warning: no ZAFE_APP_CERT_SHA256, so the app's links won't verify" >&2
(( ${#old_fingerprints[@]} )) \
  || echo "warning: no ZAFE_ANDROID_CERT_SHA256, so the old app's links won't verify" >&2
if (( ${#fingerprints[@]} + ${#old_fingerprints[@]} )); then
  mkdir -p "$out/.well-known"
  python3 - "$out/.well-known/assetlinks.json" \
    "${packages[*]}" "${fingerprints[*]}" "${old_packages[*]}" "${old_fingerprints[*]}" <<'PY'
import json, sys
out, *pairs = sys.argv[1:]
links = [{
    "relation": ["delegate_permission/common.handle_all_urls"],
    "target": {"namespace": "android_app", "package_name": p, "sha256_cert_fingerprints": prints.split()},
} for packages, prints in zip(pairs[::2], pairs[1::2]) if prints for p in packages.split()]
with open(out, "w") as f:
    json.dump(links, f, indent=2)
    f.write("\n")
PY
fi

if (( ${#app_ids[@]} )); then
  mkdir -p "$out/.well-known"
  cat > "$out/.well-known/apple-app-site-association" <<EOF
{
  "applinks": {
    "details": [
      {
        "appIDs": [$(join_quoted "${app_ids[@]}")],
        "components": [
          { "/": "/invite", "comment": "Invite links" },
          { "/": "/invite/", "comment": "Invite links" },
          { "/": "/move-server", "comment": "Server move links" },
          { "/": "/move-server/", "comment": "Server move links" }
        ]
      }
    ]
  }
}
EOF
fi

if command -v python3 > /dev/null; then
  for f in "$out"/.well-known/{assetlinks.json,apple-app-site-association}; do
    [[ -e "$f" ]] || continue
    python3 -m json.tool "$f" > /dev/null || die "invalid JSON: $f"
  done
fi

echo "Built $out"
echo "  Android certificates: ${#fingerprints[@]}, old app: ${#old_fingerprints[@]}"
echo "  iOS app IDs: ${#app_ids[@]}${app_ids[*]:+ (${app_ids[*]})}"
echo "  Download: $download"
