# Releasing desktop

Status 2026-12-27: built, never run. `.github/workflows/desktop-release.yml` builds Windows,
Linux and macOS for one network, signs what it has keys for, and leaves a **draft** GitHub
release. Nothing goes out until a human publishes the draft. Phone releases are separate
(`v*`, `mainnet-v*` in [../releasing.md](../releasing.md)); the desktop tags never match them.

## The owner's steps, in order

Everything here needs the owner; the rest is ready.

1. **Try the files first.** With this file's workflow on `main` (older ones made a draft release
   even in a dry run), run the dry run and download the three `release-*` files from it:
   `gh workflow run desktop-release.yml --ref main -f network=testnet -f version=0.1.0 -f dry_run=true`.
   It only builds: no key, no approval, nothing public but the run itself.
2. **Install on Windows.** Open the setup. SmartScreen says "Windows protected your PC": More
   info, Run anyway. Windows then asks for an admin; the publisher is unknown because the setup
   isn't signed. On a PC that ran an earlier test build, first uninstall Zafe Testnet and
   rename `%LOCALAPPDATA%\Zafe\cash.zafe.Zafe.Testnet`: the new app uses the same folder.
3. **Install on a Mac** (Apple silicon only). Open the `.dmg`, drag Zafe to Applications, open it.
   macOS blocks it once: System Settings, Privacy & Security, Open Anyway. Set a password, close
   Zafe, open it again: the password must open it.
4. **On each: create or join a test vault, back it up to a file, close, open, restore that file.**
5. **Make the two keys** ([below](#one-time-keys)): the update key on an offline computer, and
   the apt key. Commit the `FEED_KEYS` line and `app/desktop/zafe-archive-keyring.asc` before the
   first release: an app built without the line can never update itself.
6. **Create the `desktop-release` environment** on GitHub with yourself as reviewer, limited to
   `desktop-*` tags, then add the two secrets ([below](#secrets-and-variables-to-create)).
7. **Turn the site workflow back on** (`gh workflow enable site.yml`). It is off since 2026-12-26;
   while it is off a published release reaches GitHub, but not the update check or apt.
8. **Testnet release:** tag `desktop-v0.1.0`, approve, look at the draft, publish.
9. **Mainnet release:** `server.zafe.cash` must be live; then tag `desktop-mainnet-v0.1.0` on the
   same commit, approve, publish together with the Android app.

Later, not for the first release: SignPath (removes the unknown publisher on Windows) and an
Apple Developer ID (removes the block on a Mac, allows Touch ID and self-updates there).

## Order

1. Run the phone app flows and the desktop checks on the release commit (as for phones).
2. Optional: `docs/releases/desktop-<version>.md` with `class: essential` (the feed marks it
   critical: apps open the update dialog) and `minimum: 1.2.3` (older apps must update).
   Without the file: optional, minimum 0.0.0.
3. Tag testnet: `git tag desktop-v<version> && git push origin desktop-v<version>`. Or run
   the workflow by hand (network, version): the tag is made when the draft is published. A
   tag run fails unless the update key, the apt key, the committed apt public key and
   `FEED_KEYS` are all there; only a dispatch with **dry run** goes on without them,
   and it stops after the builds (files on the run for 7 days, no release).
4. Approve the `desktop-release` environment, and each SignPath request when SignPath is on
   (three per release: our files, then the setup).
5. Review the draft: the files, `SHA256SUMS`, `latest.json`. Install it on a clean machine.
6. Publish. `desktop-published.yml` runs the site workflow on `main`, which copies the
   newest published feed and apt repository to `zafe.cash/desktop/<main|test>/`. Installed
   apps see the update within six hours.
7. Mainnet: tag `desktop-mainnet-v<version>` on the **same commit**; the workflow refuses a
   commit without a `desktop-v*` tag and needs `server.zafe.cash` live with this commit's server API
   (`scripts/check_server_name.py --release main`).

## What a release holds

| File | Made by |
| --- | --- |
| `<pkg>-<v>-windows-x64-setup.exe` | Inno Setup; signed by SignPath when configured |
| `<pkg>-<v>-amd64.deb`, `<pkg>-<v>-x86_64.AppImage` | `package-linux.sh`; the .deb carries the apt source and the committed public keyring (`app/desktop/zafe-archive-keyring.asc`); the build job never sees a private key |
| `<pkg>-<v>-macos-arm64.dmg` | `package-macos.sh`, ad-hoc signed, not notarized |
| `latest.json`, `latest.json.sig` | `make-update-feed.py` + `sign-update-feed.sh` (update key), checked by `verify-update-feed.sh` against `FEED_KEYS` |
| `apt-<net>.tar.gz` | `make-apt-repo.sh` (apt key, checked against the committed public key): `InRelease`, `Release(.gpg)`, `Packages(.gz)`, keyring, redirect line |

**Expiry.** The feed carries a signed `expires` and `InRelease` a `Valid-Until`, both release
+ 90 days (`VALID_DAYS`). Past it, Settings shows "Couldn't check for updates since <day>" (they
still work), and `apt update` refuses the repository. Release, or re-run the workflow for the
same version, at least every 90 days.
| `SHA256SUMS` | over every file above, after the last signature |

Every file gets a GitHub build attestation (`gh attestation verify <file> -R zafe-cash/zafe`).

## Secrets and variables to create

**First create the `desktop-release` environment** (Settings, Environments), before any
secret: required reviewers, and deployment branches and tags limited to `desktop-*` tags (a
dry run doesn't use it). Every secret below is an **environment secret**, never
a repository secret: a repository secret reaches any workflow on any branch.

| Name | Kind | What | Without it |
| --- | --- | --- | --- |
| `ZAFE_UPDATE_SIGNING_KEY` | secret | the update key's private PEM (below) | tag runs fail |
| `ZAFE_APT_SIGNING_KEY` | secret | an armored GPG private key, no passphrase, used only for the apt repository; its public key is committed as `app/desktop/zafe-archive-keyring.asc` | tag runs fail |
| `SIGNPATH_API_TOKEN` | secret | SignPath CI user token | (needed only with the variable below) |
| `SIGNPATH_ORGANIZATION_ID` | variable | turns the three SignPath passes on | unsigned installer, with a notice |
| `SIGNPATH_PROJECT_SLUG` | variable | e.g. `zafe` | |
| `SIGNPATH_SIGNING_POLICY_SLUG` | variable | `release-signing` (or `test-signing` first) | |
| `SIGNPATH_FILES_CONFIGURATION_SLUG` | variable | artifact configuration for a ZIP of `zafe.exe`, `rust_lib_zafe.dll`, `zafe-install-update.exe` and `uninst-*.e32` (all PE files: list `*.e32` as a PE file) | |
| `SIGNPATH_SETUP_CONFIGURATION_SLUG` | variable | artifact configuration for a ZIP holding the setup `.exe` | |

Repository variables already set: `ZAFE_TESTNET_LINK_HOST`, `ZAFE_LINK_HOST`. The server comes
from `infra/relay/bonsai/name.txt`, not from a variable.

## One-time keys

**Update key** (Ed25519, signs only feeds), on an offline machine:

```bash
scripts/release/make-update-key.sh /media/usb/zafe-update-key
```

It prints the `FEED_KEYS` line for `crates/zafe-update/src/lib.rs` (commit it; an app
built before that line has updates off) and the `gh secret set ZAFE_UPDATE_SIGNING_KEY`
command. Keep two offline copies. To rotate: add the new key to `FEED_KEYS`, release, wait
until users have it, then sign with the new key and drop the old one.

**Apt key** (GPG); commit the exported public key:

```bash
export GNUPGHOME="$(mktemp -d)"
gpg --batch --passphrase '' --quick-gen-key "Zafe apt repository <support@zafe.cash>" ed25519 sign 5y
gpg --armor --export-secret-keys | gh secret set ZAFE_APT_SIGNING_KEY --env desktop-release
gpg --armor --export > app/desktop/zafe-archive-keyring.asc
```

**SignPath**: after the first unsigned testnet release (their terms need a released
project), apply with the answers drafted in [signing.md](signing.md); create the two
artifact configurations and the policy, then set the variables above. Until then the
workflow skips signing with a notice.

## Hosting

- **Update feed:** `https://zafe.cash/desktop/<main|test>/latest.json` (+ `.sig`), copied
  by the site build from the newest *published* desktop release (`--exclude-drafts`). It needs
  no new infrastructure: the site already deploys from CI and serves static files. GitHub's
  `releases/latest/download/` was rejected: it names one release for the whole repository,
  and phone and desktop, testnet and mainnet releases all live there. The host isn't
  trusted: the app checks the signature, the network, the sequence and each file's sha256.
- **Apt repository:** flat repository at `https://zafe.cash/desktop/<net>/apt/`. Cloudflare
  static assets allow 25 MiB per file, too small for the .deb, so the site serves only the
  signed metadata and a `_redirects` line sends `/desktop/<net>/apt/<file>.deb` to the
  release asset on GitHub; apt follows the redirect and checks the sha256 in `Packages`.
- **Installers:** GitHub release assets.

Users who installed the `.deb` get updates through apt with nothing to set up (the package
installs `/etc/apt/sources.list.d/<pkg>.sources` and its keyring). Others:

```bash
sudo curl -fsSLo /usr/share/keyrings/zafe-testnet-archive-keyring.gpg \
  https://zafe.cash/desktop/test/apt/zafe-archive-keyring.gpg
printf 'Types: deb\nURIs: https://zafe.cash/desktop/test/apt/\nSuites: ./\nSigned-By: /usr/share/keyrings/zafe-testnet-archive-keyring.gpg\n' \
  | sudo tee /etc/apt/sources.list.d/zafe-testnet.sources
sudo apt update && sudo apt install zafe-testnet
```

## In the app (`services/desktop_update.dart`, bridge `api/update.rs`, core `update.rs`)

- **In the background** (`UpdateOps`, `DesktopUpdateNotifier`): checks on start and every six
  hours, locked or not, only in builds with `ZAFE_VERSION`, through the Tor route when Tor is
  on; then downloads and verifies without asking. A one-minute tick compares the wall clock
  with the last try, so a sleeping laptop checks when it wakes and a clock set back checks at
  once. A failure is tried again after 1, 5, 15 and 60 minutes; a full disk after six hours. A
  metered connection waits (unknown counts as not metered), except for a required update or a
  click in Settings. A feed past its expiry stages nothing.
- **Applied only by a click**: **Relaunch to update** in the sidebar, in Settings, or in the
  dialog for a required update (below `minimum`, `critical`, or the server's `UpdateRequired`;
  once per version, when it is ready). Zafe never restarts itself: after a restart it waits at
  the password and can't warn a signer about a payment. For the same reason the line doesn't
  show while locked: anyone at the keyboard could stop the checks.
- **When it is safe** (`relaunch_guard.dart`, one rule for all three): not while sending,
  proposing, approving, cancelling, changing signers or the limit, moving server, setting up a
  vault, saving a backup, linking a computer, or with a payment typed in. The line then dims
  and says what it waits for, so nothing typed is ever lost.
- **Downloads** (`zafe_core::update::stage`): a `.part` file, resumed by 2 MiB chunks and
  hashed whole at the end. It is opened without following links, must be a plain file of this
  user with one name, and is locked, so a second Zafe never writes it. 256 MiB of disk stay
  free. Older downloads are removed when a newer one starts or no update is offered.
- **Windows:** the setup waits in `<data folder>\updates\<sha256>\`. The click fetches and
  checks the feed again: a newer version replaces the staged one first, no answer applies
  nothing. It writes that feed and its signature beside the setup, checks the sha256 again,
  and starts the **installed**
  `zafe-install-update install-update --source --feed --signature` elevated (only from a trusted
  Program Files folder). Zafe waits for it and quits only if it succeeded; a refused prompt
  brings the line back. The helper takes only plain local drive paths (no
  UNC or device paths, no streams), opens them without following reparse points, creates
  `{app}\update\<random>` with a protected DACL (Administrators and SYSTEM, no inheritance),
  copies the three files there with an exclusive share mode, and checks them there: the feed
  verifies against `FEED_KEYS`, is for the installed network and names a version above the
  installed one (both from `{app}\zafe-release.txt`, which the setup writes), hasn't expired,
  and its `windows-x64` sha256 equals the copy's. It then copies itself there and runs
  `run-update`, which takes no arguments. It waits for Zafe to close (and opens the old Zafe
  again if the setup fails), derives its folder from its own path, refuses anything but `<Program Files>\<app>\update\<16 hex>`, checks the feed again, and runs the
  setup with an empty environment except the system variables (asked from Windows, `setup_environment`) and `TMP`/`TEMP` in an
  admin-only `tmp` (`/SILENT /SP- /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS`). After a
  clean exit it deletes the setup (retried, reported if it stays) and opens `zafe.exe` with the
  desktop shell's token, only if that token is unelevated and belongs to the session user;
  otherwise it says "Open Zafe again". Zafe never runs elevated. `trusted_folder` refuses
  write, append, delete, WRITE_DAC and WRITE_OWNER for Users, Authenticated Users, Everyone,
  Interactive, OWNER RIGHTS, the folder's owner and the current user (unless they are
  Administrators, SYSTEM or TrustedInstaller). The setup upgrades in place (no uninstaller, so
  no TPM undefine) and skips the TPM step (silent, asked flag, or an anchor record). Inno
  Setup 6.7.1 is downloaded from its GitHub release and checked by sha256 in CI.
  **To do once SignPath signs:** the helper also pins the setup's Authenticode signer.
- **AppImage:** the part sits beside the file (`.<name>.update-<sha256>.part`) and is renamed
  over it at once: the running Zafe keeps the old file open through its mount, so it goes on
  reading the old one. The click checks the sha256 of the file again, waits for Zafe to end
  and starts it. The file counts as ours only if this program runs from its mount (`$APPDIR`),
  since a program started from another AppImage inherits `$APPIMAGE`. In a folder this user
  can't write, Settings says so and links the release.
- **.deb:** apt installs; Zafe never downloads. The package's `postinst` writes
  `/opt/<pkg>/zafe-release.txt` as the last step, and Zafe reads it every minute: another
  version than the running one shows the line, and the click starts `/opt/<pkg>/zafe`. With a
  newer version in the feed that apt hasn't installed, Settings says "Update with your system
  updater" (without the apt source: the release page).
- **Opening the new version on Linux** (`openAfter`): a small shell waits for the old Zafe to
  end, then starts the new one (started earlier, it would hand over to the old one and quit).
  It reads `/proc/<pid>/stat`, never `/proc/<pid>/exe`: Zafe is undumpable, so its `exe`
  can't be read and looks already gone.
- **macOS:** Settings links the release page. Sparkle is not integrated: the build is
  ad-hoc signed and was never run here, Sparkle's docs recommend Developer ID signing, and
  whether it works with ad-hoc builds is unverified. Add it with notarization.

## Run on Linux, 2026-12-25

With a feed signed by a throwaway key, in a container under Xvfb: the AppImage and the .deb,
0.4.0 to 0.5.0, clicking the real line. Both opened at the password, then on the same vault.
The old AppImage's mount stayed readable, file for file, after the rename. A lower sequence, a
tampered feed, an older version, a corrupt download and a read-only folder changed nothing.

## Seen on 2026-12-27 (CI files of ce8063f2, testnet server)

- **Linux:** the .deb installs with apt on a clean Debian 13; password, a 2-of-2 vault with a CLI
  member, the same address on both, restart. The AppImage opens, takes a password and reopens.
  Two bugs found there and fixed after that build: no file dialog opened (backup, restore, CSV, QR
  image), and the .deb didn't ask for `libgles2`, without which Zafe doesn't start.
  With the dialog fix built into the same install, a backup saved to a file restored in a fresh profile.
- **Windows:** the setup's files, name, version and server are right. It lacked the Visual C++
  runtime, so Zafe wouldn't have started on a PC without it: added after that build. Not run.
- **macOS:** the .dmg builds; its name, version and server are right. Not opened on a Mac. It has no
  keychain entitlement (secrets moved to the password store after that build) and carried Xcode's
  `get-task-allow`, which lets a debugger attach: turned off in `Release.xcconfig`, to be checked
  in the next build (`codesign -d --entitlements - "/Applications/Zafe Testnet.app"`).

## Not run yet

- The workflow itself (no push). Windows: `install-update` / `run-update`, the unelevated
  reopen, the anchor check and the version resources were compiled (mingw), not run. Test on
  Windows 11, also with over-the-shoulder UAC (a standard user, an admin's password): install
  0.x, publish 0.y to a test feed, click **Relaunch to update**; check the setup ran from
  `{app}\update\`, the TPM anchor survives (`anchors\` unchanged) and Zafe reopens as the
  standard user, not elevated.
- SignPath passes (needs acceptance), and Smart App Control with the unsigned Flutter DLLs.
