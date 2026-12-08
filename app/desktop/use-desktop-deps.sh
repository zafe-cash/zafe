#!/usr/bin/env bash
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
case "${1:-on}" in
  on)
    cp "$app/desktop/pubspec_overrides.desktop.yaml" "$app/pubspec_overrides.yaml"
    echo "Desktop dependencies on: Firebase replaced by stubs" ;;
  off)
    rm -f "$app/pubspec_overrides.yaml"
    echo "Desktop dependencies off" ;;
  *) echo "usage: $0 [on|off]" >&2; exit 2 ;;
esac
