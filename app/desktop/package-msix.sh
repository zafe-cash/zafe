#!/usr/bin/env bash
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
network="${1:?usage: $0 main|test|regtest <release dir> <out dir>}"
winpath() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }
release="${2:?release dir}"
out="${3:?out dir}"
mkdir -p "$out"
version="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$app/pubspec.yaml")"
version="${ZAFE_DESKTOP_VERSION:-$version}"
case "$version" in
  *.*.*) ;;
  *) echo "version $version is not major.minor.patch" >&2; exit 2 ;;
esac
case "$network" in
  main) name="Zafe"; pkg=zafe; scheme=cash.zafe.app; id=cash.zafe.Zafe ;;
  test) name="Zafe Testnet"; pkg=zafe-testnet; scheme=cash.zafe.app.testnet; id=cash.zafe.Zafe.Testnet ;;
  regtest) name="Zafe Regtest"; pkg=zafe-regtest; scheme=cash.zafe.app.regtest; id=cash.zafe.Zafe.Regtest ;;
  *) echo "unknown network $network" >&2; exit 2 ;;
esac
publisher="${ZAFE_MSIX_PUBLISHER:-CN=Zafe Test}"
publisher_name="${ZAFE_MSIX_PUBLISHER_NAME:-Zafe contributors}"
for file in zafe.exe zafe-install-update.exe; do
  if [ ! -f "$release/$file" ]; then
    echo "$file is missing from $release" >&2
    exit 1
  fi
done

kits="/c/Program Files (x86)/Windows Kits/10/bin"
sdk_tool() {
  local found
  found="$(ls -d "$kits"/10.*/x64/"$1" 2>/dev/null | sort -V | tail -1)"
  if [ -z "$found" ]; then
    echo "$1 not found under $kits" >&2
    exit 1
  fi
  printf '%s\n' "$found"
}
makeappx="$(sdk_tool makeappx.exe)"
signtool="$(sdk_tool signtool.exe)"

work="$(mktemp -d)"
layout="$work/layout"
mkdir -p "$layout/Assets"
cp -R "$release"/. "$layout"/

vswhere="/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe"
vs="$(cygpath "$("$vswhere" -latest -property installationPath | tr -d '\r')")"
crt="$(ls -d "$vs"/VC/Redist/MSVC/*/x64/Microsoft.VC14*.CRT 2>/dev/null | sort -V | tail -1)"
if [ -z "$crt" ]; then
  echo "no Visual C++ runtime under $vs" >&2
  exit 1
fi
cp "$crt"/msvcp140.dll "$crt"/vcruntime140.dll "$crt"/vcruntime140_1.dll "$layout"/

icon="$(winpath "$app/windows/runner/resources")\\app_icon.ico"
assets="$(winpath "$layout/Assets")"
for size in 44 50 150; do
  powershell.exe -NoProfile -NonInteractive -Command "
    Add-Type -AssemblyName System.Drawing
    \$src = [System.Drawing.Icon]::new('$icon', 256, 256).ToBitmap()
    \$dst = [System.Drawing.Bitmap]::new($size, $size)
    \$g = [System.Drawing.Graphics]::FromImage(\$dst)
    \$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    \$g.DrawImage(\$src, 0, 0, $size, $size)
    \$dst.Save('$assets\\logo-$size.png', [System.Drawing.Imaging.ImageFormat]::Png)
  "
done

cat > "$layout/AppxManifest.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<Package
  xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
  xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
  xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
  IgnorableNamespaces="uap rescap">
  <Identity Name="$id" Publisher="$publisher" Version="$version.0" ProcessorArchitecture="x64" />
  <Properties>
    <DisplayName>$name</DisplayName>
    <PublisherDisplayName>$publisher_name</PublisherDisplayName>
    <Logo>Assets\\logo-50.png</Logo>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.17763.0" MaxVersionTested="10.0.26100.0" />
  </Dependencies>
  <Resources>
    <Resource Language="en-us" />
  </Resources>
  <Applications>
    <Application Id="Zafe" Executable="zafe.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="$name" Description="$name" BackgroundColor="transparent"
        Square150x150Logo="Assets\\logo-150.png" Square44x44Logo="Assets\\logo-44.png" />
      <Extensions>
        <uap:Extension Category="windows.protocol">
          <uap:Protocol Name="$scheme">
            <uap:DisplayName>$name</uap:DisplayName>
          </uap:Protocol>
        </uap:Extension>
      </Extensions>
    </Application>
  </Applications>
  <Capabilities>
    <Capability Name="internetClient" />
    <rescap:Capability Name="runFullTrust" />
  </Capabilities>
</Package>
XML

msix="$out/$pkg-$version-windows-x64.msix"
MSYS2_ARG_CONV_EXCL="*" "$makeappx" pack /o /d "$(winpath "$layout")" /p "$(winpath "$out")\\$(basename "$msix")"

if [ "${ZAFE_MSIX_TEST_SIGN:-0}" = 1 ]; then
  pass="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  pfx="$(winpath "$work")\\test-signing.pfx"
  cer="$(winpath "$out")\\$pkg-$version-test-signing.cer"
  powershell.exe -NoProfile -NonInteractive -Command "
    \$cert = New-SelfSignedCertificate -Type Custom -KeyUsage DigitalSignature \`
      -CertStoreLocation Cert:\\CurrentUser\\My -Subject '$publisher' -FriendlyName 'Zafe MSIX test' \`
      -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}') -NotAfter (Get-Date).AddDays(30)
    \$pw = ConvertTo-SecureString -String '$pass' -Force -AsPlainText
    Export-PfxCertificate -Cert \$cert -FilePath '$pfx' -Password \$pw | Out-Null
    Export-Certificate -Cert \$cert -FilePath '$cer' | Out-Null
    Remove-Item -Path ('Cert:\\CurrentUser\\My\\' + \$cert.Thumbprint)
  "
  MSYS2_ARG_CONV_EXCL="*" "$signtool" sign /fd SHA256 /f "$pfx" /p "$pass" "$(winpath "$out")\\$(basename "$msix")"
fi
rm -rf "$work"
(cd "$out" && sha256sum "$(basename "$msix")" > "$(basename "$msix").sha256")
ls -1 "$out"
