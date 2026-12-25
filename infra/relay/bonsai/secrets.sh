#!/bin/bash
set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }

line() {
    case $2 in *"'"* | *$'\n'*) fail "$1 contains a quote or a newline" ;; esac
    printf "%s='%s'\n" "$1" "$2"
}

case ${1:-} in
server)
    [ -z "${FCM:-}" ] || line ZAFE_FCM_SERVICE_ACCOUNT_JSON "$(jq -ce . <<<"$FCM")"
    [ -z "${CREATE_TOKEN:-}" ] || line ZAFE_RELAY_CREATE_TOKEN "$CREATE_TOKEN"
    ;;
litestream)
    for name in ACCESS_KEY_ID SECRET_ACCESS_KEY BUCKET ENDPOINT REGION; do
        name=LITESTREAM_$name
        [ -n "${!name:-}" ] || fail "missing setting BONSAI_$name (docs/two-servers.md)"
        line "$name" "${!name}"
    done
    ;;
*) fail "usage: secrets.sh <server|litestream>" ;;
esac
