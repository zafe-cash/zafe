# Windows through the Microsoft Store (MSIX): spike

Spike, 2026-12-08. The question: can the Windows app ship as an MSIX through the Microsoft
Store, so Microsoft signs it and users never see SmartScreen? Nothing was submitted or
published. Sources are listed at the end, each with the date the page showed.

## Verdict

**Not as the main Windows channel, and not before the company exists.** Keep the direct
(Inno) installer as the main channel and the only one with the TPM counter. The Store can
come later as a second channel, published from the company account. That build would run
on the memory anchor, the same as the AppImage (rollback-parity §6b).

Three things block it today:

1. **Policy: a wallet needs a Company account.** Store Policies 7.20 say crypto wallets "are
   allowed, but must be distributed by a Company account" (10.2.6), and "initiating
   cryptocurrency transactions" or "private keys, or recovery phrases" count as financial
   information, which individual accounts can't require (10.8.3, 10.14). Registration is
   free for both account types, so the cost is the company itself, not a fee.
2. **Elevation: the Store rejects it.** Microsoft's packaging guide says: "apps that
   require elevation for any part of their functionality won't be accepted into the Store."
   The way out is the `allowElevation` restricted capability, which is "subject to approval
   under strict criteria". Our elevation is optional (the app falls back to the memory
   anchor without it), so approval isn't ruled out, but nothing promises it.
3. **Code: the current app can't sign at all inside a package** (traced from the code, not
   run on Windows). See §2.1. A test MSIX of
   the current code would show that refusal. It can't answer the elevation question,
   because the app stops before it reaches `runas`.

What the Store would give us: no SmartScreen prompt, free signing, and updates handled by
the Store.

A smaller step exists: **submit the signed Inno installer to the Store as an EXE.** The
code-signing page says that route gives "No SmartScreen prompts during Store install (UAC may
still appear)". It keeps the per-machine install and its TPM step, but it still needs our
own certificate (SignPath, already decided) and still a Company account. Whether the Store's
elevation rule also applies to EXE submissions is **not verified**.

This is the spike's recommendation. The Company-account rule is a fact; "later" and "memory
anchor only" are for the user to decide. The direct installer still needs a certificate for its UAC prompt and for Smart
App Control ([signing.md](signing.md)).

## 1. Store policy

- **Crypto.** Store Policies 7.20 (published 2026-09-15, effective 2026-10-22), 10.2.6:
  "Apps that enable the mining of cryptocurrency on-device are not allowed. Cryptocurrency
  products that only view public keys (wallet addresses) and associated transaction records
  are allowed. Apps that enable remote management of the mining of cryptocurrency,
  cryptocurrency wallets, and trading platforms are allowed, but must be distributed by a
  Company account." A non-custodial wallet is allowed, but only from a Company account.
- **Financial information** (10.8.3): "Products from individual accounts cannot require
  financial information for primary functionality. Financial information includes ...
  initiating cryptocurrency transactions, ... private keys, or recovery phrases." Zafe
  does all three.
- **Account type** (10.14): a Company account is required "if your product requires
  financial information for primary functionality ... or if a reasonable consumer would
  interpret your application or publisher name to be that of a business entity."
- **Fees.** The account page (updated 2026-10-29) says there are "no registration fees for
  either account type", if you start at `storedeveloper.microsoft.com`. This settles the
  line [signing.md](signing.md) marked unverified. A Company account needs a D-U-N-S number
  or official business documents, plus a work email on the company's domain. Manual review
  takes 2 to 5 business days. An Individual account can't be converted to a Company
  account later.
- **India.** The individual flow is ID plus selfie, with nothing country-specific on the
  page. The page doesn't say which countries are eligible: **not verified** for India.
- **Publisher name shown.** Individual: "publish apps under your own name". Company: "under
  the name of a registered legal business entity". The manifest's `PublisherDisplayName`
  must match the Partner Center account. Whether the name can be changed later is
  **not verified** (sources disagree).
- **Restricted capabilities** need a written justification at submission. Testers decide
  during certification, and the decision usually carries over to updates (capability
  declarations page).
- **Not a problem:** 10.2.4, which bars NT-service dependencies, doesn't apply (we ship
  none). 10.2.7 requires a clean uninstall, which MSIX gives (§2.5).

## 2. Technical fit

### 2.1 The elevated helper

- **Store rule.** "Your application always runs with elevated security privileges ... If
  you plan on publishing your app to the Microsoft Store, apps that require elevation for
  any part of their functionality won't be accepted into the Store" (Prepare to package,
  updated 2025-06-10). `allowElevation` is the restricted capability for "existing desktop
  functionality that depends on auto-elevation, either at launch or during runtime. For
  Microsoft Store submissions, this capability is subject to approval under strict
  criteria" (capability declarations, updated 2026-12-03). A Microsoft Q&A moderator
  (2026-06-01) calls it "heavily restricted" and suggests asking `reportapp@microsoft.com`
  before submitting.
- **Whether `runas` on an in-package exe works without `allowElevation`: not verified.**
  No Microsoft page says either way. Community pages pair `allowElevation` with
  `requireAdministrator`. Ours is a `ShellExecuteExW` `runas` on a second exe, which no
  page covers. Test it on the host with the MSIX from §3 once §2.1's code fix is in.
- **The package folder fails our own trust check.** On the Windows host,
  `C:\Program Files\WindowsApps\Microsoft.WindowsCalculator_11.2607.0.0_x64__8wekyb3d8bbwe`
  reads (as a standard user):

  ```
  O:SY G:SY D:AI(XA;OICI;0x1200a9;;;BU;(WIN://SYSAPPID Contains "Microsoft.WindowsCalculator_8wekyb3d8bbwe"))
    (A;OICI;FR;;;BU)(A;OICI;0x1200a9;;;S-1-15-3-...)(A;OICIID;FA;;;S-1-5-80-956008885-...)
    (A;OICIID;0x1200a9;;;S-1-15-3-1024-...)(A;OICIID;FA;;;SY)(A;CIID;0x1200a9;;;BA)...
  ```

  The owner is SYSTEM, and Users and Administrators get only read and execute (`0x1200a9`,
  `FR`). That is admin-proof enough, but the first entry is `XA`, a callback (conditional)
  allow ACE, type 9. `anchors::trusted_folder` (`crates/zafe-tpm/src/anchors.rs`) refuses
  ACE types 5, 9 and 11 outright, so `install_dir`, `records_dir`, `record_path` and
  `trusted_helper` all fail inside a package. Two Intel packages on the same host
  (`AppUp.ThunderboltControlCenter`, `AppUp.IntelGraphicsExperience`) carry the same `XA`
  entry first, so this isn't Calculator-specific.
- **That failure stops signing, not just the TPM** (traced from the code, not run on
  Windows; no test covers it). `app/rust/src/signing.rs` `chosen()`
  calls `elevate::record_path(..)?` before it selects a store, so the error reaches every
  `stores()` call. The app doesn't fall back to the memory anchor. It has no computer
  store at all, and `state()` reports `unavailable` with the folder error as its reason.
  **The same holds today for any Windows install outside a trusted Program
  Files folder** (an admin's `/DIR=C:\Zafe`, a `flutter run` build). §6b says such an
  install "gets no TPM step", but in fact it gets no signing. This needs fixing before the
  Store question matters: a record path that can't be trusted should select the memory
  anchor (`NotSecured`), never an error.
- **Other package-folder facts.** Even an administrator can't write there (the packaging
  guide says "Writes to files/folders in the app package aren't allowed"), so
  `{app}\anchors` can't exist. The folder name changes with every version
  (`<name>_<version>_x64__<publisher hash>`). Packages can sit on another drive ("package
  volumes", user-selectable under "New apps will save to"), and then the Program Files
  check fails.
- **If we want the TPM in the Store build:** accept type-9 ACEs whose mask holds no write
  right, as long as the folder is under `WindowsApps` and the app is packaged
  (`GetCurrentPackageFullName`). Declare `allowElevation`, justify it at submission, and
  ask Microsoft first. Otherwise the Store build runs on the memory anchor, and Settings
  says why.

### 2.2 Where the anchor record goes

The package folder is read-only, so the Inno layout (`{app}\anchors\<SID>-<app id>.bin`)
can't carry over. **Recommendation: a per-user record in the state directory, written by
the app, never by the elevated helper.** This is the Linux layout (`<root>/anchor.bin`).

- **Tampering is harmless.** §4.3 binds the install id to the counter: the id's last 4
  bytes are the counter handle, both handles are in the store's associated data, and
  reads run under an HMAC session bound to the index Name. An edited record that points
  anywhere else fails the install id or `g == c` check and destroys the store. §6a
  states the same: "an edited `anchor.bin` pointing at a lower counter destroys instead of
  reopening an old image" (the measured part there is the HMAC session and the Name check). A user's own processes can already
  delete the store, and same-user code is outside the threat model (§6e). So the record
  needs integrity only against other users, and `%LOCALAPPDATA%` (or the package's
  `LocalState`) is per-user.
- **What the earlier review was about.** It was not the record's integrity. It was an
  elevated process writing into a folder the user can write (`%ProgramData%`, `icacls /T`
  through a planted junction). The Windows helper has no privilege drop like Linux's
  `PKEXEC_UID`, so it must write nothing on disk:
  1. The app, as the user, picks two free owner-range handles. Reading public areas works
     as a standard user (§6a). Listing handles (`GetCapability`) as a standard user isn't
     recorded there, so check it.
  2. It runs the helper elevated with `define --counter <h> --install-id <h>`.
  3. The helper defines both indices, writes and locks the install id, and touches no file.
  4. The app reads both indices back, checks their attributes and the binding (as
     `signing_store::open_anchor` already does), and writes `anchor.bin` itself.
- **Not HKLM.** The two Microsoft pages contradict each other on HKLM writes from a
  package. One says they are denied, the other says they are allowed where the package
  hive doesn't hold the key. Don't depend on it.
- **No uninstall hook.** MSIX runs no custom action at uninstall, so `undefine-all` never
  runs. The two NV indices stay on the TPM. The record and `anchored.key` go with the
  package data, so the next install defines a new pair. Each reinstall leaks two small
  indices. If that matters: let `define` take the old handles (from a record the user
  keeps) and undefine them first, or document "Remove this computer's TPM entry" as a
  Settings action to run before uninstalling.

### 2.3 Elevation at install time

- MSIX has no custom actions: "Your application installer must be able to run silently"
  (Prepare to package). The Inno `[Code]` question ("Keep one-tap approvals after a
  restart?") can't run at install.
- **Confirmed: the prompt moves to first run.** Settings already offers **Secure this
  computer** (`secure_this_computer`). The Store build would offer it once, from the app,
  only if `allowElevation` is approved. Otherwise it would show the memory-anchor reason,
  as the AppImage does.

### 2.4 TPM access

- **Not verified.** No Microsoft page names a TPM or TBS capability. Full-trust packaged
  apps run at medium integrity outside an AppContainer (capability declarations: "Medium IL
  apps—which are also known as *full trust apps*—don't run in an AppContainer"), so TBS
  should behave as it does for the direct install. One 2018 community report says MSIX
  blocked TPM reads (certificates, virtual smart cards). Microsoft answered only "we will
  look to add it to the backlog", and the report doesn't say whether the app was full trust.
- **Platform Crypto Provider keys** (`anchored.key`'s wrapping key) are files under the
  user's `AppData\Local\Microsoft\Crypto`. If the provider writes them from inside our
  process, the packaged app's writes there are redirected too (§2.5). That's harmless (they
  go with the package), but untested.
- Test both on the host with the §3 MSIX: `tpm_smoke exercise` behaviour from inside the
  package.

### 2.5 App data

The §3 manifest uses `EntryPoint="Windows.FullTrustApplication"`, which the `Application`
element page calls "equivalent to `uap10:RuntimeBehavior`="packagedClassicApp",
`uap10:TrustLevel`="mediumIL"", the Desktop Bridge type. The MSIX page marks its AppData,
registry and uninstall sections "applies only to virtualized apps" without defining
"virtualized apps". That Desktop Bridge apps are virtualized is the usual reading, but
**not verified**: everything below depends on it, and §4 item 6 tests it.

- **Virtualized.** For a packaged desktop app on Windows 10 1903 and later, "New files and
  folders created under" `AppData\Local` (and `Roaming`) "are redirected to a per-user,
  per-package private location", merged back so the app sees its usual path. On open, "the
  OS will open the file from the per-user, per-package location first. If that location
  doesn't exist, then the OS will attempt to open the file from the real AppData location.
  If the file is opened from the real AppData location, then no virtualization for that
  file occurs."
- **Within one install, `ZafePaths` works unchanged.** `%LOCALAPPDATA%\Zafe\<app id>` is
  created in the private store and read back through the merged view.
- **Uninstall deletes everything we keep**: "any redirected writes to AppData ... are
  removed". That covers `secrets.bin` (the sealed store), nonce stores, the anchored store
  and key, log copies (`log_cache`) and the wallet DB. This is the phone's behaviour, not
  the Inno installer's (which leaves user data). It's safe for nonces, since deleting
  only ever loses one. But a user without a backup loses the seat, so the uninstall path
  needs the same "back up first" warning as a phone.
- **A Store install beside a direct install of the same app id splits state.** The Store
  app opens the direct install's existing files in place, but every new file goes to its
  private copy. One `secrets.bin` with a half-shared state directory is the worst outcome.
  The fix: in a package, use the package root explicitly (`ApplicationData.Current.
  LocalFolder`, under `%LOCALAPPDATA%\Packages\<family name>\LocalState`, local and never
  roamed). Detect a package with `GetCurrentPackageFullName`. Allow one channel per
  computer: if the other channel's state directory exists, say so and stop.
- **Opt-out exists but is wrong for us.** `unvirtualizedResources` turns off the
  redirection, but it is "designed for certain types of desktop PC games" and "not
  intended to be used for other scenarios".

### 2.6 Single instance, `zafe://`, tray, autostart

- **Single instance.** `main.cpp` takes the named mutex `Local\<app id>` and focuses
  `FLUTTER_RUNNER_WIN32_WINDOW`, and `instance_lock.dart` locks a file in the state
  directory. Both should work in a full-trust package. The manifest schema has an opt-in
  `uap16:BaseNamedObjectsIsolation="package"`, which suggests named objects aren't
  isolated by default (expected, not verified). The mutex is shared with a direct
  install of the same app id; the file lock isn't (§2.5).
- **Protocol.** Inno writes `HKA\Software\Classes\<scheme>`. In a package that becomes
  `uap:Extension Category="windows.protocol"` with `uap:Protocol Name="zafe-testnet"`
  (already in the §3 manifest). The URI arrives as a command-line argument, which
  `SendAppLinkToInstance`/`app_links` already handle (expected, test it). With both
  channels installed, Windows asks the user which app opens the link.
- **Tray.** `tray_manager` is plain Win32 (`Shell_NotifyIcon`) and needs no manifest
  entry.
- **Autostart.** The app doesn't autostart today. If it does later, the packaged form is
  `desktop:StartupTask` (Windows 10 1607 and later) with `StartupTask.RequestEnableAsync`.
  With `Enabled="true"`, a packaged app can turn it on at first launch without calling
  `RequestEnableAsync`. The `HKCU\...\Run` key isn't available, since
  HKCU writes are redirected.

### 2.7 Updates

- The Store installs updates itself. "All writes are kept during package upgrade, and
  deleted only when the app is removed entirely", so state survives an update. The
  version must be `a.b.c.0` (the script appends `.0`).
- The app has no updater of its own to remove.

## 3. Test build

- **`app/desktop/package-msix.sh <main|test|regtest> <release dir> <out dir>`** (Git Bash
  on Windows). It copies the Flutter release folder (plus `zafe-tpm-setup.exe`) into a
  layout and adds the Visual C++ runtime DLLs app-locally. The Flutter build doesn't bundle
  them, and nothing in the repo copies them for the Inno installer either (found by a
  grep, not by listing a Release folder). If so, a clean machine without the VC++
  redistributable fails, as [the Zcash desktop notes](notes/zcash-desktop.md) warn. It
  draws the three logos from `app_icon.ico` and writes `AppxManifest.xml`: identity =
  app id, `Windows.FullTrustApplication`, `runFullTrust`, `internetClient`, and the
  protocol. Then it runs `makeappx pack`, with `makeappx` and `signtool` taken from the
  newest Windows Kits folder. `ZAFE_MSIX_PUBLISHER` (default `CN=Zafe Test`) must equal
  the Partner Center publisher for a Store upload, which is left unsigned.
  `ZAFE_MSIX_TEST_SIGN=1` makes a throwaway self-signed certificate (30 days), signs with
  it, ships only the public `.cer`, and deletes the key.
- **CI:** job `windows-msix` in `.github/workflows/desktop-build.yml`. It runs only on
  `workflow_dispatch` and doesn't change the other jobs. Its artifact is
  `zafe-testnet-windows-x64-msix` (`.msix`, `.cer`, `.sha256`).
- **Not run.** This spike didn't push, and WSL has no Windows SDK, so neither the script
  nor the job has been run. Expect a first-run fix or two.
- **Installing the test MSIX on the host** (not done here):
  1. In an elevated PowerShell:
     `Import-Certificate -FilePath zafe-testnet-<v>-test-signing.cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople`.
     Microsoft's page says the certificate "must be imported into the Local Machine
     Trusted People certificate store".
  2. Then `Add-AppxPackage .\zafe-testnet-<v>-windows-x64.msix`, or double-click it.
  3. Remove it afterwards with `Get-AppxPackage cash.zafe.Zafe.Testnet | Remove-AppxPackage`,
     and delete the certificate from TrustedPeople.

  This trusts the certificate for every user on the machine.
- **What it should show today:** the app runs, links open it, Settings > **Secure this
  computer** fails on the `XA` entry, and signing fails everywhere (§2.1). After the
  §2.1 fix it shows the memory anchor. Only then does the `runas` test mean anything.

## 4. What must change before a Store build

1. **Fix now, for every channel:** a Windows record path that can't be trusted selects the
   memory anchor instead of failing `chosen()` (§2.1).
2. A company Partner Center account. Reserve the names `Zafe` and `Zafe Testnet`, and set
   the manifest identity and publisher to match.
3. A packaged-mode state root (`LocalState`) and one channel per computer (§2.5).
4. Decide on the TPM: either a memory anchor only in the Store build (simplest, with
   honest Settings copy), or a helper that writes nothing (§2.2), plus `trusted_folder`
   accepting read-only callback ACEs under `WindowsApps`, plus `allowElevation` with
   Microsoft's approval.
5. An uninstall warning in the app and the Store listing: removing the app deletes this
   computer's seat (§2.5).
6. Run the §3 build on the host and test protocol activation, tray, single instance, TBS
   and PCP from inside the package, where `%LOCALAPPDATA%\Zafe\<app id>` actually lands
   (`%LOCALAPPDATA%\Packages\<family name>\LocalCache\Local\...` or the real path), and
   what uninstall removes.

## 5. Not verified

- Whether `ShellExecuteExW` `runas` on an in-package exe works without `allowElevation`.
- TBS and PCP from a full-trust package (§2.4).
- Named-object isolation for full-trust packages (§2.6).
- That a `Windows.FullTrustApplication` package gets AppData redirection and the uninstall
  clean-up (§2.5).
- The `chosen()` failure outside a trusted Program Files folder (§2.1): traced, not run.
- Whether the Inno build really lacks the VC++ runtime DLLs (§3).
- Listing TPM handles as a standard user through TBS (§2.2).
- Whether the Store's elevation rule applies to EXE submissions (Verdict).
- India in the developer sign-up flow, and whether the publisher display name can change.
- The §3 script and CI job (never run).

## Sources

- Microsoft Store Policies 7.20 (published 2026-09-15, effective 2026-10-22), sections
  10.2.4, 10.2.6, 10.2.7, 10.8.3, 10.14:
  https://learn.microsoft.com/en-us/windows/apps/publish/store-policies
- Open a developer account (updated 2026-10-29): https://learn.microsoft.com/en-us/windows/apps/publish/partner-center/open-a-developer-account
- Code signing options (updated 2026-11-10; Store MSIX "users never see a SmartScreen
  warning"; MSI/EXE in the Store must be signed by us):
  https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options
- App capability declarations (updated 2026-12-03; `runFullTrust`, `allowElevation`,
  `unvirtualizedResources`, approval process):
  https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/app-capability-declarations
- Prepare to package a desktop application (updated 2025-06-10; elevation, HKLM, silent
  install): https://learn.microsoft.com/en-us/windows/msix/desktop/desktop-to-uwp-prepare
- Understanding how packaged desktop apps run on Windows (updated 2026-10-12; install
  folder, AppData redirection, uninstall, registry):
  https://learn.microsoft.com/en-us/windows/msix/desktop/desktop-to-uwp-behind-the-scenes
- `Application` element (updated 2026-06-17; `EntryPoint`, `RuntimeBehavior`,
  `BaseNamedObjectsIsolation`):
  https://learn.microsoft.com/en-us/uwp/schemas/appxpackage/uapmanifestschema/element-f-application
- `desktop:StartupTask` (updated 2026-06-17):
  https://learn.microsoft.com/en-us/uwp/schemas/appxpackage/uapmanifestschema/element-desktop-startuptask
- Create a certificate for package signing (updated 2025-06-10):
  https://learn.microsoft.com/en-us/windows/msix/package/create-certificate-package-signing
- Microsoft Q&A, "run msix packaged app as admin" (2026-06-01):
  https://learn.microsoft.com/en-us/answers/questions/5907620/run-msix-packaged-app-as-admin
- Tech Community, "MSIX blocks TPM" (2018-11-02):
  https://techcommunity.microsoft.com/discussions/msix-discussions/msix-blocks-tpm/281776/replies/281936
- Package folder ACLs: read on the Windows host, 2026-12-08, with `Get-Acl` as a standard
  user on the Calculator package and two Intel Store packages.
