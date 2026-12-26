copy_vc_runtime() {
  local vswhere vs crt
  vswhere="/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe"
  vs="$(cygpath "$("$vswhere" -latest -property installationPath | tr -d '\r')")"
  crt="$(ls -d "$vs"/VC/Redist/MSVC/*/x64/Microsoft.VC14*.CRT 2>/dev/null | sort -V | tail -1)"
  if [ -z "$crt" ]; then
    echo "no Visual C++ runtime under $vs" >&2
    return 1
  fi
  cp "$crt"/msvcp140.dll "$crt"/vcruntime140.dll "$crt"/vcruntime140_1.dll "$1"/
}
