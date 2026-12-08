# Releasing desktop

Status 2026-12-08: built, never run. `.github/workflows/desktop-release.yml` builds Windows,
Linux and macOS for one network, signs what it has keys for, and leaves a **draft** GitHub
release. Nothing goes out until a human publishes the draft. Phone releases are separate
(`v*`, `mainnet-v*` in [../releasing.md](../releasing.md)); the desktop tags never match them.

## Order

1. Run the phone app flows and the desktop checks on the release commit (as for phones).
2. Optional: `docs/releases/desktop-<version>.md` with `class: essential` (the feed marks it
   critical: apps open the update dialog) and `minimum: 1.2.3` (older apps must update).
   Without the file: optional, minimum 0.0.0.
3. Tag testnet: `git tag desktop-v<version> && git push origin desktop-v<version>`. Or run
   the workflow by hand (network, version): the tag is made when the draft is published. A
   tag run fails unless the update key, the apt key, the committed apt public key and
   `FEED_KEYS` are all there; only a dispatch with **dry run** builds unsigned (no feed, no
   apt repository).
4. Approve the `desktop-release` environment, and each SignPath request when SignPath is on
   (three per release: our files, then the setup).
5. Review the draft: the files, `SHA256SUMS`, `latest.json`. Install it on a clean machine.
6. Publish. `desktop-published.yml` runs the site workflow on `main`, which copies the
   newest published feed and apt repository to `zafe.cash/desktop/<main|test>/`. Installed
   apps see the update within six hours.
7. Mainnet: tag `desktop-mainnet-v<version>` on the **same commit**; the workflow refuses a
   commit without a `desktop-v*` tag and needs `relay.zafe.cash/health`.

## What a release holds

| File | Made by |
| --- | --- |
| `<pkg>-<v>-windows-x64-setup.exe` | Inno Setup; signed by SignPath when configured |
| `<pkg>-<v>-amd64.deb`, `<pkg>-<v>-x86_64.AppImage` | `package-linux.sh`; the .deb carries the apt source and the committed public keyring (`app/desktop/zafe-archive-keyring.asc`); the build job never sees a private key |
| `<pkg>-<v>-macos-arm64.dmg` | `package-macos.sh`, ad-hoc signed, not notarized |
| `latest.json`, `latest.json.sig` | `make-update-feed.py` + `sign-update-feed.sh` (update key), checked by `verify-update-feed.sh` against `FEED_KEYS` |
| `apt-<net>.tar.gz` | `make-apt-repo.sh` (apt key, checked against the committed public key): `InRelease`, `Release(.gpg)`, `Packages(.gz)`, keyring, redirect line |

**Expiry.** The feed carries a signed `expires` and `InRelease` a `Valid-Until`, both release
+ 90 days (`VALID_DAYS`). Past it, apps show "Couldn't check for updates, since <day>" (they
still work), and `apt update` refuses the repository. Release, or re-run the workflow for the
same version, at least every 90 days.
| `SHA256SUMS` | over every file above, after the last signature |

Every file gets a GitHub build attestation (`gh attestation verify <file> -R zafe-cash/zafe`).

## Secrets and variables to create

**First create the `desktop-release` environment** (Settings, Environments), before any
secret: required reviewers, and deployment branches and tags limited to `desktop-*` tags (plus
the branch you dispatch dry runs from). Every secret below is an **environment secret**, never
a repository secret: a repository secret reaches any workflow on any branch.

| Name | Kind | What | Without it |
| --- | --- | --- | --- |
| `ZAFE_UPDATE_SIGNING_KEY` | secret | the update key's private PEM (below) | tag runs fail |
| `ZAFE_APT_SIGNING_KEY` | secret | an armored GPG private key, no passphrase, used only for the apt repository; its public key is committed as `app/desktop/zafe-archive-keyring.asc` | tag runs fail |
| `SIGNPATH_API_TOKEN` | secret | SignPath CI user token | (needed only with the variable below) |
| `SIGNPATH_ORGANIZATION_ID` | variable | turns the three SignPath passes on | unsigned installer, with a notice |
| `SIGNPATH_PROJECT_SLUG` | variable | e.g. `zafe` | |
| `SIGNPATH_SIGNING_POLICY_SLUG` | variable | `release-signing` (or `test-signing` first) | |
| `SIGNPATH_FILES_CONFIGURATION_SLUG` | variable | artifact configuration for a ZIP of `zafe.exe`, `rust_lib_zafe.dll`, `zafe-tpm-setup.exe` and `uninst-*.e32` (all PE files: list `*.e32` as a PE file) | |
| `SIGNPATH_SETUP_CONFIGURATION_SLUG` | variable | artifact configuration for a ZIP holding the setup `.exe` | |

Repository variables already used by phone releases: `ZAFE_RELAY_URL`,
`ZAFE_TESTNET_LINK_HOST`, `ZAFE_LINK_HOST`.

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

- Checks on start, every six hours and on unlock, only in builds with `ZAFE_VERSION`, through
  the Tor route when Tor is on. A required update (below `minimum`, `critical`, or the server's
  `UpdateRequired`) opens a dialog once per version; never while a payment is being sent.
- **Windows:** `download_installer` puts the setup and the exact signed feed bytes
  (`latest.json`, `latest.json.sig`) in a fresh folder in `%TEMP%`; if a payment started
  meanwhile, it waits for the send to end. `start_installer` starts the **installed**
  `zafe-tpm-setup install-update --source --feed --signature` elevated (only from a trusted
  Program Files folder), and Zafe quits. The helper takes only plain local drive paths (no
  UNC or device paths, no streams), opens them without following reparse points, creates
  `{app}\update\<random>` with a protected DACL (Administrators and SYSTEM, no inheritance),
  copies the three files there with an exclusive share mode, and checks them there: the feed
  verifies against `FEED_KEYS`, is for the installed network and names a version above the
  installed one (both from `{app}\zafe-release.txt`, which the setup writes), hasn't expired,
  and its `windows-x64` sha256 equals the copy's. It then copies itself there and runs
  `run-update`, which takes no arguments: it derives its folder from its own path, refuses
  anything but `<Program Files>\<app>\update\<16 hex>`, checks the feed again, and runs the
  setup with an empty environment except the system variables and `TMP`/`TEMP` in an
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
- **AppImage:** downloads next to `$APPIMAGE`, checks the sha256, renames over it, offers
  Restart. No zsync: a full download keeps one code path. Not writable: the card says so.
- **.deb:** "Update with your system updater" when the apt source is installed, else the
  release page.
- **macOS:** the card links the release page. Sparkle is not integrated: the build is
  ad-hoc signed and was never run here, Sparkle's docs recommend Developer ID signing, and
  whether it works with ad-hoc builds is unverified. Add it with notarization.

## Not run yet

- The workflow itself (no push). Windows: `install-update` / `run-update`, the unelevated
  reopen, the anchor check and the version resources were compiled (mingw), not run. Test on
  Windows 11, also with over-the-shoulder UAC (a standard user, an admin's password): install
  0.x, publish 0.y to a test feed, Install from the card; check the setup ran from
  `{app}\update\`, the TPM anchor survives (`anchors\` unchanged) and Zafe reopens as the
  standard user, not elevated.
- SignPath passes (needs acceptance), and Smart App Control with the unsigned Flutter DLLs.
