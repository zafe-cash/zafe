#!/usr/bin/env bash
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
network="${1:?usage: $0 main|test|regtest <release dir> <out dir>}"
winpath() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }
release="$(winpath "${2:?release dir}")"
mkdir -p "${3:?out dir}"
out="$(winpath "$3")"
version="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$app/pubspec.yaml")"
version="${ZAFE_DESKTOP_VERSION:-$version}"
case "$network" in
  main) name="Zafe"; pkg=zafe; scheme=zafe; id=cash.zafe.Zafe; guid=208D9363-BB4D-57BD-BD81-2D7A62ED7ACE ;;
  test) name="Zafe Testnet"; pkg=zafe-testnet; scheme=zafe-testnet; id=cash.zafe.Zafe.Testnet; guid=4EEBE751-3CC3-51F5-B629-AEC10B72EFD4 ;;
  regtest) name="Zafe Regtest"; pkg=zafe-regtest; scheme=zafe-regtest; id=cash.zafe.Zafe.Regtest; guid=49757631-EF83-509A-B40A-B378EE3EDB00 ;;
  *) echo "unknown network $network" >&2; exit 2 ;;
esac
helper=zafe-tpm-setup.exe
if [ ! -f "${2}/$helper" ]; then
  echo "$helper is missing from ${2}: build it with cargo build --release -p zafe-tpm --bin zafe-tpm-setup" >&2
  exit 1
fi
icon="$(winpath "$app/windows/runner/resources")/app_icon.ico"
iss="$(mktemp --suffix=.iss)"
cat > "$iss" <<ISS
#define ZafeAppId "$id"
#define ZafeHelper "$helper"
#define ZafeName "$name"
[Setup]
AppId={{$guid}
AppName=$name
AppVersion=$version
AppPublisher=Zafe contributors
AppPublisherURL=https://zafe.cash
AppSupportURL=https://zafe.cash/support
DefaultDirName={localappdata}\\Programs\\$name
DefaultGroupName=$name
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=$out
OutputBaseFilename=$pkg-$version-windows-x64-setup
SetupIconFile=$icon
UninstallDisplayIcon={app}\\zafe.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Files]
Source: "$release\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\\$name"; Filename: "{app}\\zafe.exe"
Name: "{autodesktop}\\$name"; Filename: "{app}\\zafe.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Registry]
Root: HKCU; Subkey: "Software\\Classes\\$scheme"; ValueType: string; ValueName: ""; ValueData: "URL:$name"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\\Classes\\$scheme"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\\Classes\\$scheme\\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\\zafe.exe,0"
Root: HKCU; Subkey: "Software\\Classes\\$scheme\\shell\\open\\command"; ValueType: string; ValueName: ""; ValueData: """{app}\\zafe.exe"" ""%1"""

[Run]
Filename: "{app}\\zafe.exe"; Description: "Open $name"; Flags: nowait postinstall skipifsilent
ISS
cat >> "$iss" <<'ISS'

[Code]
function StateDir: String;
begin
  Result := ExpandConstant('{localappdata}\Zafe\{#ZafeAppId}');
end;

function AskedKey: String;
begin
  Result := 'Software\Zafe\{#ZafeAppId}';
end;

procedure RunHelper(const Mode: String);
var
  Code: Integer;
begin
  if not ShellExec('runas', ExpandConstant('{app}\{#ZafeHelper}'),
      Mode + ' --dir "' + StateDir + '"', '', SW_HIDE, ewWaitUntilTerminated, Code) then
    Log('{#ZafeHelper} ' + Mode + ' did not run: ' + SysErrorMessage(Code))
  else if Code <> 0 then
    Log('{#ZafeHelper} ' + Mode + ' failed with exit code ' + IntToStr(Code));
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Asked: Cardinal;
begin
  if (CurStep <> ssPostInstall) or WizardSilent then
    Exit;
  if FileExists(StateDir + '\anchor.bin') then
    Exit;
  if RegQueryDWordValue(HKCU, AskedKey, 'TpmSetupAsked', Asked) and (Asked = 1) then
    Exit;
  ForceDirectories(StateDir);
  RegWriteDWordValue(HKCU, AskedKey, 'TpmSetupAsked', 1);
  if MsgBox('Keep one-tap approvals after a restart?' + #13#10#13#10 +
      '{#ZafeName} can keep its signing state in this computer''s security chip (TPM). ' +
      'Windows asks for administrator rights once. You can do this later in Settings.',
      mbConfirmation, MB_YESNO) = IDYES then
    RunHelper('define');
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep <> usUninstall then
    Exit;
  if FileExists(StateDir + '\anchor.bin') then
    RunHelper('undefine');
  RegDeleteKeyIncludingSubkeys(HKCU, AskedKey);
end;
ISS
iscc="${ISCC:-iscc}"
if ! command -v "$iscc" >/dev/null; then
  iscc="/c/Program Files (x86)/Inno Setup 6/ISCC.exe"
fi
"$iscc" //Q "$iss"
rm -f "$iss"
(cd "$3" && sha256sum "$pkg-$version-windows-x64-setup.exe" > "$pkg-$version-windows-x64-setup.exe.sha256")
ls -1 "$3"
