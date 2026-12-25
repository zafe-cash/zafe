#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
raw="$root/app/android/app/src/main/res/raw"
for wav in "$root"/scripts/sounds/wav/pay_*.wav; do
  name="$(basename "$wav" .wav)"
  ffmpeg -v error -y -i "$wav" -c:a libvorbis -q:a 5 -map_metadata -1 "$raw/$name.ogg"
done
ls -l "$raw"/pay_*.ogg
