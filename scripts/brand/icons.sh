#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
python3 "$here/brand.py"
[[ -f ~/android/env.sh ]] && source ~/android/env.sh
cd "$root/app"
flutter test tool/brand/render_test.dart --reporter compact
if command -v convert >/dev/null; then
  for f in ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png; do
    convert "$f" -background '#004A46' -alpha remove -alpha off "$f"
  done
else
  echo "warning: ImageMagick not found; iOS icons keep an (opaque) alpha channel" >&2
fi
if command -v convert >/dev/null; then
  d=build/brand_desktop
  convert $d/icon_16.png $d/icon_24.png $d/icon_32.png $d/icon_48.png $d/icon_64.png \
    $d/icon_128.png $d/icon_256.png windows/runner/resources/app_icon.ico
  convert $d/icon_16.png $d/icon_24.png $d/icon_32.png $d/icon_48.png $d/icon_64.png \
    assets/tray/tray_icon.ico
  convert $d/icon_dot_16.png $d/icon_dot_24.png $d/icon_dot_32.png $d/icon_dot_48.png \
    $d/icon_dot_64.png assets/tray/tray_icon_dot.ico
else
  echo "warning: ImageMagick not found; Windows icons not written" >&2
fi
echo "Preview: $root/app/build/brand_preview/brand_sheet.png"
