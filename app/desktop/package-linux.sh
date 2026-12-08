#!/usr/bin/env bash
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
network="${1:?usage: $0 main|test|regtest <bundle dir> <out dir>}"
bundle="$(cd "${2:?bundle dir}" && pwd)"
out="$(mkdir -p "${3:?out dir}" && cd "$3" && pwd)"
version="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$app/pubspec.yaml")"
version="${ZAFE_DESKTOP_VERSION:-$version}"
case "$network" in
  main) id=cash.zafe.Zafe; name="Zafe"; pkg=zafe; scheme=zafe ;;
  test) id=cash.zafe.Zafe.Testnet; name="Zafe Testnet"; pkg=zafe-testnet; scheme=zafe-testnet ;;
  regtest) id=cash.zafe.Zafe.Regtest; name="Zafe Regtest"; pkg=zafe-regtest; scheme=zafe-regtest ;;
  *) echo "unknown network $network" >&2; exit 2 ;;
esac
if [ ! -x "$bundle/zafe-tpm-setup" ]; then
  echo "zafe-tpm-setup is missing from $bundle: build it with cargo build --release -p zafe-tpm --bin zafe-tpm-setup" >&2
  exit 1
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

desktop_entry() {
  cat <<ENTRY
[Desktop Entry]
Type=Application
Name=$name
Comment=Shielded multisig for Zcash
Exec=$1 %u
Icon=$id
MimeType=x-scheme-handler/$scheme;
Terminal=false
Categories=Finance;Office;
StartupWMClass=$id
ENTRY
}

deb="$work/deb"
mkdir -p "$deb/DEBIAN" "$deb/opt/$pkg" "$deb/usr/bin" "$deb/usr/share/applications" \
  "$deb/usr/share/icons/hicolor/256x256/apps" "$deb/usr/lib/udev/rules.d" "$deb/usr/lib/$pkg"
cp -a "$bundle/." "$deb/opt/$pkg/"
mv "$deb/opt/$pkg/zafe-tpm-setup" "$deb/usr/lib/$pkg/zafe-tpm-setup"
chmod 0755 "$deb/usr/lib/$pkg" "$deb/usr/lib/$pkg/zafe-tpm-setup"
ln -s "/opt/$pkg/zafe" "$deb/usr/bin/$pkg"
desktop_entry "/opt/$pkg/zafe" > "$deb/usr/share/applications/$id.desktop"
cp "$app/linux/runner/resources/app_icon.png" "$deb/usr/share/icons/hicolor/256x256/apps/$id.png"
cat > "$deb/usr/lib/udev/rules.d/70-$pkg-tpm.rules" <<'RULE'
SUBSYSTEM=="tpmrm", KERNEL=="tpmrm[0-9]*", TAG+="uaccess"
RULE
for script in postinst postrm; do
  cat > "$deb/DEBIAN/$script" <<'SCRIPT'
#!/bin/sh
set -e
if command -v udevadm >/dev/null 2>&1; then
  udevadm control --reload-rules || true
  udevadm trigger --subsystem-match=tpmrm --action=change || true
fi
exit 0
SCRIPT
  chmod 0755 "$deb/DEBIAN/$script"
done
if [ -n "${ZAFE_APT_KEYRING:-}" ] && [ "$network" != regtest ]; then
  mkdir -p "$deb/usr/share/keyrings" "$deb/etc/apt/sources.list.d"
  install -m 0644 "$ZAFE_APT_KEYRING" "$deb/usr/share/keyrings/$pkg-archive-keyring.gpg"
  cat > "$deb/etc/apt/sources.list.d/$pkg.sources" <<SOURCES
Types: deb
URIs: https://zafe.cash/desktop/$network/apt/
Suites: ./
Signed-By: /usr/share/keyrings/$pkg-archive-keyring.gpg
SOURCES
  echo "/etc/apt/sources.list.d/$pkg.sources" > "$deb/DEBIAN/conffiles"
fi
cat > "$deb/DEBIAN/control" <<CONTROL
Package: $pkg
Version: $version
Architecture: amd64
Maintainer: Zafe contributors <support@zafe.cash>
Homepage: https://zafe.cash
Depends: libgtk-3-0t64 | libgtk-3-0, libsecret-1-0, libayatana-appindicator3-1, libepoxy0, libgstreamer1.0-0, libgstreamer-plugins-base1.0-0, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good
Recommends: gstreamer1.0-pipewire | gstreamer1.0-pulseaudio | gstreamer1.0-alsa
Description: $name, a shielded multisig for Zcash
 Members of a vault hold one key share each; payments go out when enough
 members approve.
CONTROL
dpkg-deb --root-owner-group --build "$deb" "$out/$pkg-$version-amd64.deb" >/dev/null

if [ "${ZAFE_SKIP_APPIMAGE:-}" = 1 ]; then
  (cd "$out" && sha256sum "$pkg-$version-amd64.deb" > "$pkg-$version-linux.sha256")
  ls -1 "$out"
  exit 0
fi

appdir="$work/AppDir"
mkdir -p "$appdir/usr/bin"
cp -a "$bundle/." "$appdir/usr/bin/"
rm -f "$appdir/usr/bin/zafe-tpm-setup"
desktop_entry zafe > "$appdir/$id.desktop"
cp "$app/linux/runner/resources/app_icon.png" "$appdir/$id.png"
cat > "$appdir/AppRun" <<'RUN'
#!/bin/sh
here="$(dirname "$(readlink -f "$0")")"
exec "$here/usr/bin/zafe" "$@"
RUN
chmod +x "$appdir/AppRun"
tool="${APPIMAGETOOL:-$work/appimagetool}"
if [ ! -x "$tool" ]; then
  curl -fsSL -o "$tool" https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
  chmod +x "$tool"
fi
ARCH=x86_64 "$tool" --appimage-extract-and-run --no-appstream "$appdir" "$out/$pkg-$version-x86_64.AppImage" >/dev/null 2>&1
(cd "$out" && sha256sum "$pkg-$version-amd64.deb" "$pkg-$version-x86_64.AppImage" > "$pkg-$version-linux.sha256")
ls -1 "$out"
