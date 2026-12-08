# Signing the desktop builds: Windows and Linux

Status 2026-12-08: **research only, nothing built.** Covers the Windows installer (Inno Setup,
per-machine, with the elevated helper `zafe-tpm-setup.exe`) and the Linux `.deb` and AppImage
that `.github/workflows/desktop-build.yml` makes today. macOS (Developer ID, notarization) is out
of scope. The decision it feeds is in [desktop.md](../desktop.md) "Decisions" (Publisher).
Every source is listed at the end with the date it was read; "unverified" marks what I could not
confirm from a primary source.

**Decided 2026-12-08 (user):** SignPath Foundation for Windows (free). No preview release:
apply after the desktop release; the "Code signing policy" page and the SignPath line on the
download page go live with that release. The application answers are drafted (form fields
read 2026-12-08: project name, repository, homepage, download and privacy URLs, tagline,
category, description, reputation, maintainer type, build system, contact). Mainnet may stay on
SignPath or move to an own OV certificate (about 209 EUR a year) later. Microsoft Store (MSIX)
was spiked 2026-12-08 ([msix-store.md](msix-store.md)): a wallet needs a Company Store
account; the spike recommends the Store only later, without the TPM step (not decided).

## 1. Summary

- **Nothing you can buy removes the SmartScreen warning on day one.** Since 2024 OV, EV and
  Microsoft's Artifact Signing all build reputation the same way. The one exception is an MSIX
  that the Microsoft Store re-signs, but a wallet needs a Company Store account and the
  TPM helper doesn't fit the Store ([msix-store.md](msix-store.md)).
- **Signing still pays off at once, in three places:** the UAC prompt (the installer and the
  helper both elevate) turns from yellow "unknown publisher" to grey "verified publisher";
  Smart App Control on Windows 11 lets a validly signed binary run; and SmartScreen names the
  publisher and starts building reputation for that certificate.
- **Artifact Signing is out for us.** Individuals must be in the USA or Canada. Organizations
  must be in one of 12 regions, and India isn't one of them. So it stays out for an Indian
  company too, unless the company is incorporated in a listed country.
- **Testnet now (individual): apply to SignPath Foundation (free).** The certificate names
  "SignPath Foundation" as the publisher, not you, and it signs only builds from GitHub-hosted
  runners. Its terms require an existing release, a "Code signing policy" page and some
  verifiable reputation, so ship one unsigned testnet release first. Don't buy a personal
  certificate for testnet: reputation belongs to a certificate, and it resets when mainnet
  moves to the company's certificate anyway.
- **Mainnet (company): an OV certificate whose key lives in a CA's cloud HSM**, signed from a
  release workflow behind a protected environment. Expect about 210 € a year (Certum, cloud),
  or 310 to 900 US$ a year (SSL.com OV plus eSigner, depending on how many files you sign).
- **Linux: no signature removes a warning for a downloaded `.deb`.** Ubuntu's App Center shows
  "Potentially unsafe" for every local `.deb`, and `apt install ./x.deb` checks nothing. A signed
  apt repository is what gives `apt` real trust and updates. For the AppImage, publish signed
  checksums and GitHub artifact attestations; nothing checks the embedded AppImage signature
  by default.

## 2. Windows: what users see and what removes it

There are two different prompts, and signing affects them differently.

| Prompt | When | Unsigned | Signed, new certificate | What clears it |
| --- | --- | --- | --- | --- |
| SmartScreen ("Windows protected your PC") | first run of a downloaded file | "Windows protected your PC"; the user must choose "Run anyway" (behind "More info", per vendor pages) | still warned as "unrecognized" until reputation builds, but "verified publisher name is displayed" | reputation (file hash, or the certificate across releases), or Store distribution |
| UAC elevation prompt | the installer (`PrivilegesRequired=admin`), and the helper when the app elevates it (`ShellExecuteExW` "runas" in `crates/zafe-tpm/src/elevate.rs`) | yellow background, publisher not verified | grey background, "Publisher verified (signed)" | a valid signature from a trusted CA: immediate, no reputation needed |
| Smart App Control (Windows 11, when on) | every binary as it loads | blocked unless the cloud service knows it | allowed: "If the app has a valid signature, Smart App Control will let it run" | a valid signature, on every exe and DLL that loads |

Facts behind the table:

- **Reputation works per file hash and per certificate.** Microsoft: "Even when signed, a newly
  created binary could still show a SmartScreen warning until its hash or publisher certificate
  accumulates sufficient evidence of positive reputation." It "can take several weeks and
  hundreds of clean installs." There is "no need (or mechanism) to manually submit a file" for
  consumers. Signing the next releases with the same certificate lets them inherit trust.
- **EV no longer helps with SmartScreen.** "EV certificates no longer bypass SmartScreen ...
  Paying a premium for EV solely to avoid SmartScreen warnings is no longer justified." The
  code signing options page dates the change to 2024.
- **Changing certificates resets reputation.** Eric Lawrence (who worked on SmartScreen): "every
  certificate must build reputation individually"; sign everything with one certificate, keep it
  as long as possible, and keep the same Subject fields at renewal. A May 2026 Q&A report says
  reputation didn't carry over to a renewed EV certificate (one developer's report).
- **The exact SmartScreen wording for a signed but unknown file** ("Publisher: <name>" in the
  More info view, versus "Unknown publisher" for unsigned) comes from vendor pages and an old
  Microsoft blog, not current Microsoft docs. Microsoft's current page says only that the
  publisher name is displayed. Treat the exact strings as unverified.
- **Smart App Control** supports RSA and ECC signatures (the Learn page updated 2026-09-28; other
  Microsoft text seen only in search results said ECC wasn't supported). Microsoft's test guide says to test "all of your app's
  install and uninstall binaries", because it "evaluates binaries as it loads them". Test with
  the audit policy without ISG, which allows only properly signed files.

### Artifact Signing (formerly Trusted Signing)

- Generally available since January 2026, renamed from Trusted Signing.
- **Eligibility** (quickstart, updated 2026-11-20): Public Trust certificates go to
  "organizations in the United States, Canada, the European Union, the United Kingdom,
  Australia, New Zealand, Japan, South Korea, Singapore, Switzerland, Norway, and Israel.
  Individual developers must be located in the United States or Canada." The Windows
  code-signing-options page (2026-11-10) still lists only the USA, Canada, the EU and the UK
  for organizations. Neither includes India.
- **Unverified:** a three-year verifiable history for organizations (an April 2025 preview
  update, repeated in Q&A answers; not in the current FAQ), and a pause on individual
  onboarding (an AI-generated Q&A answer, March 2026). Ask Azure support before relying on
  either.
- Cost: "Starts at $9.99/month" (Basic, 5,000 signatures a month; Premium 100,000). A paid Azure
  subscription is required, and identity checks take "1 to 30 business days". Certificates last
  72 hours and renew daily, so the signature must be timestamped. It issues no EV certificates.
  GitHub Action: `Azure/artifact-signing-action`.
- **SmartScreen:** "does not provide instant SmartScreen trust", the same as OV.

### Microsoft Store

An MSIX submitted to the Store is re-signed by Microsoft, and "Users will never see a
SmartScreen warning for a Store-installed app". Registration is free for both account types
(account page, 2026-10-29). An EXE or MSI submitted to the Store must still be signed by us.
**Checked 2026-12-08 ([msix-store.md](msix-store.md)); the spike recommends not for now.** Store Policies 7.20
require a Company account for a crypto wallet (10.2.6, 10.8.3), the Store refuses apps that
need elevation unless `allowElevation` is approved under strict criteria, and the current
app can't sign inside a package (its folder check refuses the package ACL; traced from the
code, not run).

## 3. Options for an individual in India today

| Option | Publisher shown | Cost / year | Identity check | Setup time | Key in CI (GitHub Actions) | Fit |
| --- | --- | --- | --- | --- | --- | --- |
| **SignPath Foundation** (free OSS program) | "SignPath Foundation" | free | none of you; the project is reviewed | unknown (review at their discretion) | yes: GitHub-hosted runners only, manual approval per release | best for testnet if accepted |
| **Certum Open Source Code Signing**, cloud (SimplySign) | "Open Source Developer" + your legal name | 49 € listed for cloud (25 € code for your own card, 69 € card + reader set) | ID (automatic, notary or photo), a utility bill, a public project page | 1-5 days (Certum's standard issue time) | unofficial: a long-lived TOTP seed in `ssign` (0.1.x, not affiliated with Certum) | fallback; personal name is public; revoked if "used to sign software distributed commercially" |
| **SSL.com IV** + eSigner cloud | your legal name | 129 US$ certificate + 180 US$ eSigner (tier 1: 20 signings a month) | government ID | fast once the ID is validated (per SSL.com) | yes: official action, TOTP secret | works, but buys reputation for a certificate that mainnet won't use |
| Artifact Signing | n/a | 9.99 US$/month | n/a | 1-30 business days (if eligible) | yes | **not eligible** (India) |
| Microsoft Store (MSIX) | Microsoft re-signs | free | Company account (wallets, Policy 10.2.6) | Store certification per release | n/a | spike recommends later, company stage, memory anchor only ([msix-store.md](msix-store.md)) |
| DigiCert | | KeyLocker is end of sale; Software Trust Manager from about 1,000 US$ a year | | not checked | yes | too expensive for this stage |
| eMudhra (Indian CA in Microsoft's root program) | your name | no public price found | | not checked | unknown | worth a quote only for the company stage |
| Azure Key Vault (Premium or Managed HSM) | whoever the CA's OV certificate names | Key Vault cost plus the certificate; SSL.com charges an attestation fee (seen only in a search summary); no price found | the CA's, for the certificate | the CA's | yes, through AzureSignTool (no GitHub Actions guide found) | a key store, not a certificate source; Standard tier is not accepted |

Since June 2023 every code signing key must live in an HSM or hardware token, so a `.pfx` in a
GitHub secret is no longer possible: CI needs a cloud HSM (eSigner, SimplySign, Key Vault
Premium) or a service like SignPath or Artifact Signing. Since 1 March 2026 certificates last
at most 460 days (CA/Browser Forum ballot CSC-31); CAs issue 458 or 459 days, and a multi-year
purchase means free reissues.

### SignPath Foundation: what it asks of Zafe

From `signpath.org/terms` (read raw):

- **License:** "OSI-approved Open Source license without commercial dual-licensing for all
  components." Zafe is MIT OR Apache-2.0. **No proprietary code** ("System Libraries" allowed).
- **"Released: The project must already be released in the form that should be signed."** The
  desktop app isn't shipped yet, so publish one unsigned testnet release (with checksums) first.
- **Reputation:** "For executable programs ... we require a certain verifiable reputation." The
  public repo, the site and the Android app on Play are the evidence. Acceptance is at their
  discretion: "We're under no obligation to accept your project."
- **Publisher:** "The code signing certificate is issued to SignPath Foundation. This means that
  SignPath Foundation is the publisher of the OSS project." Users see that name in UAC and
  SmartScreen, not Zafe.
- **Only our own binaries:** "The team must only sign software artifacts built from their own
  source code." Upstream binaries "e.g. DLL files" may ship unsigned inside a signed installer.
  So `flutter_windows.dll` and the plugin DLLs built from upstream sources likely stay unsigned
  (my reading; ask SignPath). Smart App Control checks every DLL it loads, so test an install
  with it on.
- **Build origin:** "Binary artifacts must be built from source code in a verifiable way" and
  "Every release needs manual approval for signing." For OSS projects all jobs before the
  signing request must run on GitHub-hosted runners; the artifact must be a GitHub workflow
  artifact (`actions/upload-artifact` v4+). Reproducible builds are **not** required.
- **Metadata:** "Set all product name attributes to your project's name" and the same version
  in each build. `zafe.exe` has a version resource (`app/windows/runner/Runner.rc`);
  `zafe-tpm-setup.exe` and the Rust DLL have none today, so they need one.
- **Team and policy page:** MFA on GitHub and SignPath for everyone; authors, reviewers and
  approvers named; a page titled "Code signing policy" on the site, with "Free code signing
  provided by SignPath.io, certificate by SignPath Foundation", the roles and a privacy line.
- **User privacy:** software that sends user data "to systems not specified by the user" must
  describe it in a privacy policy shown during install and offer a way to turn it off. Zafe's
  default relay and lightwalletd servers may count; ask before applying.
- **System changes:** "Software must not modify the user's system configuration without proper
  warnings." The installer already asks before the TPM step.
- **Precedent:** Feather Wallet (Monero) and Bitcoin Safe are listed on `signpath.org/projects`.
- GitHub Action: `signpath/github-action-submit-signing-request@v3` (tags up to v3.2,
  2026-12-04). SignPath unpacks ZIPs and MSI for nested signing, but Inno Setup isn't one of its
  listed formats, so signing takes several passes (section 4).
- Not found: how SmartScreen rates the shared SignPath Foundation certificate. Don't promise
  testers that the warning disappears.

## 4. What to sign

Sign every PE file we build, then the installer, with SHA-256 and an RFC 3161 timestamp.

- **`zafe-*-setup.exe`** (the installer): SmartScreen checks this file, and it raises the UAC
  prompt at install.
- **`zafe.exe`** and **`rust_lib_zafe.dll`**: our code, loaded under Smart App Control.
- **`zafe-tpm-setup.exe`**: it elevates on its own (`elevate.rs`), so it has its own UAC prompt;
  unsigned, that prompt is yellow even inside a signed install.
- **The uninstaller (`unins000.exe`)**: Inno says "When the uninstaller has a valid digital
  signature, users will not see an 'unknown publisher' warning when launching it."
- **Plugin DLLs and `flutter_windows.dll`**: sign them with our own certificate (stage b). Under
  SignPath they likely stay unsigned (above). About 18 files per network per release in total
  (an estimate from `windows/flutter/generated_plugins.cmake`); this decides the eSigner tier.

**Timestamp everything.** "Without a time stamp, the signature becomes invalid when the signing
certificate expires, and Windows will treat the binary as unsigned." It matters more now:
certificates last 460 days at most (72 hours with Artifact Signing).

**Inno Setup.** `SignTool` signs "Setup", "Uninstall and any temporary self-copies used by
Setup", and source files marked `sign`/`signonce` in `[Files]`. Define the tool on the ISCC
command line (`/S` or `--signtool`). Signing Setup yourself after compiling leaves those
self-copies unsigned, and security software (for example Defender's ASR rule "Block executable
files from running unless they meet a prevalence, age, or trusted list criterion") can then
block Setup; "If you can't use a Sign Tool, at least set SignedUninstaller to yes." With
`SignedUninstaller=yes` and no SignTool, Inno writes a copy of the uninstaller to
`SignedUninstallerDir`, you sign it with any tool, and later compiles embed that signature. A new
copy is needed after an Inno upgrade or a change to `SetupIconFile`, `WizardStyle` or
`VersionInfo`. **Unverified:** whether a changing `AppVersion` forces a new copy, and what
`ISCC /Q` does in CI when the copy is still unsigned (the help says it prompts).

So the order is:

- **With our own certificate (stage b):** sign the PE files with `signtool` before ISCC, then
  run ISCC with a SignTool that signs the setup and uninstaller during the compile. One job.
- **With SignPath (stage a):** three passes, each a GitHub artifact with a manual approval: (1)
  a ZIP of `zafe.exe`, `rust_lib_zafe.dll`, `zafe-tpm-setup.exe` and the uninstaller copy
  produced by a first ISCC run; (2) ISCC again with the signed files and the signed uninstaller
  in `SignedUninstallerDir`; (3) the setup `.exe`. Pass 3 signs Setup after compilation, the
  case Inno warns about: test that an install under Defender ASR and Smart App Control still
  runs.

`AppPublisher=Zafe contributors` in the `.iss` is only text in Apps & features. It doesn't have
to match the signer, but it should.

## 5. Linux

| How the user installs | What they see today (unsigned) | Does a package signature change it? |
| --- | --- | --- |
| Ubuntu App Center, opening a downloaded `.deb` | always: "Potentially unsafe. This package is provided by a third party. Installing packages from outside the App Center can increase the risk to your system and personal data. Ensure you trust the source before proceeding.", then a confirm dialog | no: `local_deb_page.dart` shows the banner for every local `.deb` and checks no signature (App Center source, 2026-12-07) |
| `sudo apt install ./zafe.deb` | no warning; `apt-get -s install` of an unsigned local deb on Ubuntu 24.04 lists it as `local-deb` and installs | no: apt checks Release files of repositories, not single packages (`apt-secure(8)`: "apt-secure does not review signatures at a package level") |
| GNOME Software | not verified: current GNOME Software may not open local `.deb` files at all (a 2026 guide for Ubuntu 26.04 says so) | unknown |
| AppImage (`chmod +x`, run) | no prompt from the format; the file manager may ask to make it executable | no: the embedded signature is shown by `--appimage-signature` (which "does not validate"), and only the separate `validate` tool checks it |

What each kind of signing buys:

- **`dpkg-sig` / `debsigs` (a signature inside the `.deb`): nothing by default.** Ubuntu's
  `/etc/dpkg/dpkg.cfg` ships `no-debsig` ("since the distribution is not using embedded
  signatures, debsig-verify would reject all packages"). Checking one needs `debsig-verify`,
  an imported key and an XML policy per vendor. `dpkg-sig` was removed from Debian on
  2023-09-26. SignPath lists `debsigs-sign` among its formats, but that doesn't change the above.
- **A signed apt repository: real trust, and updates.** APT checks the signed Release file of
  every repository and refuses unsigned ones by default. The Debian way to ship the key: a
  binary keyring in `/usr/share/keyrings` (installed by a keyring package) or
  `/etc/apt/keyrings`, a `.sources` entry with `Signed-By:` pointing to that file, never
  `apt-key` or `trusted.gpg.d`. The first install still means trusting a key fetched over
  HTTPS, and anything installed from the repository after that is checked. It needs a host
  (for example `apt.zafe.cash` as static files) and a repository key that CI can use; keep it
  in a protected environment.
- **AppImage signature (`appimagetool --sign`, `--sign-key`, `APPIMAGETOOL_SIGN_PASSPHRASE`):**
  cheap to add, but nothing checks it unless the user runs `validate` or AppImageUpdate.
- **Detached signed checksums plus GitHub artifact attestations: verifiable, not automatic.**
  `actions/attest@v4` (permissions `id-token: write`, `attestations: write`) records which
  workflow, commit and repository built each file, in Sigstore's public log for public repos;
  users run `gh attestation verify <file> -R zafe-cash/zafe`. GitHub: attestations "are not
  a guarantee that an artifact is secure". It's free and works for the `.exe` too.
- **Snap Store / Flathub: the stores sign and users trust the store**, but both fight Zafe's
  design. The snap `tpm` interface grants `/dev/tpmrm*` but has `deny-auto-connection: true`
  (the user runs `snap connect`, or the store grants it after review). My reading, not checked:
  a strictly confined snap can't ship our udev rule or run `pkexec`. Flathub builds "entirely from source" with no network access during the build, which means vendoring every Flutter, Dart and Cargo dependency, and
  "Static permissions must be kept to an absolute minimum" (my reading: the TPM would need a
  device permission; not checked). Both
  could be a later project; neither is the minimum.

**Minimum that removes a visible warning or gives a verifiable install:** no package signature
removes the App Center banner. So: (now) a signed `SHA256SUMS` plus attestations for the
`.deb` and the AppImage; (mainnet) a signed apt repository with a `zafe-archive-keyring`
package, with the `.deb` download page pointing people to it. The `.deb` itself can stay
unsigned.

## 6. Recommended path

### (a) Now: individual, testnet

1. Release one **unsigned** testnet build on GitHub Releases with `SHA256SUMS` and artifact
   attestations (free; `attestations: write`, `id-token: write`). That makes the project
   "released", as SignPath requires, and gives testers something they can verify.
2. Add the **Code signing policy** page to the site (roles, the attribution line, the privacy
   line), plus version resources for `zafe-tpm-setup.exe` and `rust_lib_zafe.dll`.
3. **Apply to SignPath Foundation.** Settle the privacy-policy question (default servers), the
   upstream DLLs and Inno's own uninstaller and setup stub with them before applying. Time to acceptance: unknown (sqlitebrowser
   waited a few weeks in 2024, for the GitHub beta).
4. If accepted: a release workflow signs our PE files, the uninstaller and the setup in three
   passes, with manual approval in SignPath. Then test on Windows 11 with Smart App Control in
   evaluation mode plus the audit policy (event IDs 3076/3077), and with Defender ASR.
5. If rejected: stay unsigned for testnet. Use Certum's Open Source cloud certificate (49 €)
   only if testers can't get past the prompts. It shows your legal name as publisher, its CI
   path is an unofficial tool holding a long-lived TOTP seed, and Certum revokes it when it is used to sign
   software distributed commercially, so it doesn't carry over to mainnet.

**Cost: 0 per year** (SignPath). Fallback: about 49 € per year (Certum OSS).

### (b) After the company exists: mainnet

1. Choose the publisher name once: a certificate builds reputation by itself. Options: the
   company's OV certificate, or staying with SignPath Foundation, which keeps its reputation
   but shows a third party's name on a wallet. Recommended: the company's own.
2. **Artifact Signing only if the company is incorporated in a listed country** (then 9.99 US$
   a month, about 120 US$ a year; check the three-year-history question first). An Indian
   company isn't eligible.
3. Otherwise an **OV certificate in a CA's cloud HSM:**
   - **Certum Standard Code Signing in the cloud:** from 209 € a year, 5,000 signatures a month,
     organization data in the certificate. CI goes through SimplySign with a TOTP seed (no
     official action found).
   - **SSL.com OV + eSigner:** 129 US$ a year plus eSigner at 180 US$ a year (tier 1, 20
     signings a month; enough only if you sign our own five files on few releases) or 765 US$
     a year (tier 2, 100 a month; needed to sign all about 18 files per network per release).
     Official GitHub Action. Total **about 310 to 900 US$ a year**.
   - Not checked: whether either CA validates an Indian private limited company quickly, and
     what documents it asks for.
4. Linux: a signed apt repository with a keyring package (host cost only), and the AppImage
   with signed checksums and attestations.
5. Renew with the **same Subject fields** so that reputation carries over.

### CI changes, in outline (`desktop-build.yml`)

- Keep `desktop-build.yml` as the unsigned push build (it has `cancel-in-progress: true`; a
  signing run must never be cancelled halfway).
- Add `desktop-release.yml`: on a tag (`desktop-v*`) or `workflow_dispatch`; each signing job
  in an environment such as `release-signing` with required reviewers; GitHub-hosted runners
  only (SignPath requires it); permissions `contents: write` (release), `id-token: write`,
  `attestations: write`, `actions: read`.
- **Windows job (stage a, SignPath):** build as now → copy `zafe.exe`, `rust_lib_zafe.dll`,
  `zafe-tpm-setup.exe` into `to-sign/` → ISCC run 1 with `SignedUninstaller=yes` and
  `SignedUninstallerDir=to-sign` to get the uninstaller copy → `actions/upload-artifact` →
  `signpath/github-action-submit-signing-request@v3` (waits for approval, downloads the
  signed files; raise `wait-for-completion-timeout-in-seconds` from its 600 s default, since a
  manual approval takes longer) → put them back in the release dir → ISCC run 2 → upload the setup → sign it
  with SignPath → `actions/attest@v4` → release.
- **Windows job (stage b, own certificate):** install the CA's signing client (eSigner
  CodeSignTool, or SimplySign Desktop) → `signtool sign /fd SHA256 /tr <CA TSA> /td SHA256` on
  every PE file → ISCC with `/S<name>=<the same command> $f` and `SignTool=<name>` in the
  `.iss` (setup and uninstaller signed during the compile) → `signtool verify /pa /v` on
  everything → attest → release.
- **`package-windows.sh`:** take an optional sign-tool name and add `SignTool=` /
  `SignedUninstaller=` / `SignedUninstallerDir=` when it's given; `[Files]` can use
  `Flags: sign` for our own PE files in stage b.
- **Linux job:** `package-linux.sh` as now → `SHA256SUMS` signed with the release key (or
  only attested) → `actions/attest@v4` on `.deb`, AppImage and the sums; later, a step that
  publishes the `.deb` into the apt repository and signs `InRelease`.
- Checksums: today each package's `.sha256` is written before signing. In the release workflow,
  compute them after the last signature.

## 7. What I couldn't verify

- The exact current SmartScreen wording for a signed but unknown file, and how SmartScreen
  rates the SignPath Foundation certificate.
- Artifact Signing's three-year history rule and the pause on individual onboarding; the two
  Microsoft pages disagree on the organization country list (four regions versus twelve).
- Whether Certum and SSL.com issue to individuals and companies in India without extra steps;
  Certum's cloud price (the shop listed 49 € on one page and 69 € for the card set; a search
  snippet said 69 € for cloud).
- Whether `ISCC /Q` fails or prompts when `SignedUninstaller=yes` has no signed copy yet, and
  whether a new `AppVersion` forces a new uninstaller copy.
- Whether SignPath accepts unsigned upstream DLLs in a wallet installer, and whether it lets us
  sign Inno Setup's own uninstaller and setup stub (not built from our source); and whether it reads
  Zafe's default servers as data sent to "systems not specified by the user".
- Whether Smart App Control blocks the unsigned Flutter engine and plugin DLLs on a clean
  Windows 11 (needs a test VM).
- Whether an MSIX could carry the TPM helper (needed for the Store route).
- GNOME Software's current behaviour with a local `.deb`.
- eMudhra's code signing prices.

## Sources (all read 2026-12-08)

Windows and Microsoft:
- SmartScreen reputation for Windows app developers (updated 2026-08-17):
  https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation
- Code signing options for Windows app developers (updated 2026-11-10):
  https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options
- Quickstart: Set up Artifact Signing (updated 2026-11-20):
  https://learn.microsoft.com/en-us/azure/artifact-signing/quickstart
- Artifact Signing FAQ (updated 2026-11-20): https://learn.microsoft.com/en-us/azure/artifact-signing/faq
- Artifact Signing pricing (tiers and quotas; prices didn't render):
  https://azure.microsoft.com/en-us/pricing/details/artifact-signing/
- Simplifying Code Signing for Windows Apps: Artifact Signing (GA), 2026-01-12:
  https://techcommunity.microsoft.com/blog/microsoft-security-blog/-/4482789
- Q&A, individual validation and countries (2026-03-06, AI answer):
  https://learn.microsoft.com/en-us/answers/questions/5810735/cant-create-a-new-trusted-signing-individual-ident
- Q&A, three-year history (community answers):
  https://learn.microsoft.com/en-us/answers/questions/2263040/trusted-signing-identity-validation-not-available
- Q&A, reputation after EV renewal (May 2026):
  https://learn.microsoft.com/en-us/answers/questions/5900208/smartscreen-reputation-reset-following-ev-certific
- How User Account Control works (updated 2026-10-08):
  https://learn.microsoft.com/en-us/windows/security/application-security/application-control/user-account-control/how-it-works
- What is Smart App Control (FAQ): https://support.microsoft.com/en-us/topic/what-is-smart-app-control-285ea03d-fa88-4d56-882e-6698afdb7003
- Sign your app for Smart App Control compliance (updated 2026-09-28):
  https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/code-signing-for-smart-app-control
- Test App Signatures with Smart App Control (updated 2026-09-21):
  https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/test-your-app-with-smart-app-control
- Time Stamping Authenticode Signatures (updated 2026-07-17):
  https://learn.microsoft.com/en-us/windows/win32/seccrypto/time-stamping-authenticode-signatures
- Eric Lawrence, Best Practices for SmartScreen AppRep (2024-11-15, updated 2026-09-24):
  https://textslashplain.com/2024/11/15/best-practices-for-smartscreen-apprep/
- Free developer registration for individual developers on Microsoft Store (2025-09-10):
  https://blogs.windows.com/windowsdeveloper/2025/09/10/free-developer-registration-for-individual-developers-on-microsoft-store/
- `Azure/artifact-signing-action` (last push 2026-12-02): https://github.com/Azure/artifact-signing-action

CA/Browser Forum and CAs:
- Ballot CSC-31, maximum validity reduction (adopted 2025-11-17, effective 2026-03-01):
  https://cabforum.org/2025/11/17/ballot-csc-31-maximum-validity-reduction
- Certum Open Source Code Signing on SimplySign: https://shop.certum.eu/open-source-code-signing-on-simplysign.html
- Certum Open Source Code Signing, code (own card): https://shop.certum.eu/open-source-code-signing-code.html
- Certum Open Source Code Signing, set: https://shop.certum.eu/open-source-code-signing.html
- Certum code signing offer (1 year, issue 1-5 days): https://www.certum.eu/en/cert_offer_code_signing/
- Certum required documents: https://support.certum.eu/en/code-signing-required-documents/
- Certum Standard Code Signing in the Cloud: https://shop.certum.eu/standard-code-signing-in-the-cloud.html
- `ssign` 0.1.12 (2026-12-03), unofficial SimplySign signer: https://docs.rs/crate/ssign/latest
- SSL.com IV Code Signing: https://ssl.com/products/software-integrity/code-signing/iv/
- SSL.com code signing products: https://www.ssl.com/certificates/code-signing/
- SSL.com eSigner pricing for code signing (updated 2026-03-25):
  https://www.ssl.com/guide/esigner-pricing-for-code-signing/
- SSL.com eSigner with GitHub Actions:
  https://www.ssl.com/how-to/cloud-code-signing-integration-with-github-actions/
- DigiCert KeyLocker licensing and end of sale:
  https://docs.digicert.com/en/digicert-keylocker/overview/licensing.html and
  https://www.digicert.com/content/dam/digicert/pdfs/digicert-keylocker-to-stm-comparison.pdf
- Entrust, cloud HSM requirements (Key Vault Premium, not Standard):
  https://www.entrust.com/knowledgebase/ssl/code-signing-private-key-protection-requirements-for-cloud-hsm-providers
- eMudhra code signing CP/CPS (no prices): https://repository.emsign.com/cps/codesigning/Code-Signing-CP-CPS-v1.02.pdf

SignPath:
- Conditions (read raw): https://signpath.org/terms
- About: https://signpath.org/about
- Projects list (Feather Wallet, Bitcoin Safe): https://signpath.org/projects
- GitHub trusted build system: https://docs.signpath.io/trusted-build-systems/github
- Artifact configuration (formats, nested and deep signing): https://docs.signpath.io/artifact-configuration/reference
- Action tags (v3.2, last push 2026-12-04): https://github.com/signpath/github-action-submit-signing-request
- sqlitebrowser's onboarding report (2024-11-08):
  https://sqlitebrowser.org/blog/signing-windows-executables-our-journey-with-signpath

Inno Setup:
- SignTool: https://jrsoftware.org/ishelp/topic_setup_signtool.htm
- SignedUninstaller: https://jrsoftware.org/ishelp/topic_setup_signeduninstaller.htm
- SignedUninstallerDir: https://jrsoftware.org/ishelp/topic_setup_signeduninstallerdir.htm
- .issig signatures (don't remove the warning): https://jrsoftware.org/ishelp/topic_issig.htm

Linux:
- Ubuntu App Center source, `app_en.arb` and `local_deb_page.dart` (commit d17beae, 2026-12-07):
  https://github.com/ubuntu/app-center/blob/main/packages/app_center/lib/deb/local_deb_page.dart
- Ubuntu Discourse, App Center warning thread (2025-01-03):
  https://discourse.ubuntu.com/t/warning-when-installing-debian-packages-in-app-centre/52446
- OMG! Ubuntu, deb installer in App Center (2024-06-17):
  https://www.omgubuntu.co.uk/2024/06/deb-installer-in-ubuntu-app-center-coming-soon
- `apt-secure(8)`, `dpkg(1)` and `/etc/dpkg/dpkg.cfg` on Ubuntu 24.04.4 (dpkg 1.22.6), and
  `apt-get -s install ./x.deb` run locally
- `dpkg-sig` removed from Debian 2023-09-26: https://tracker.debian.org/pkg/dpkg-sig
- `debsig-verify(1)`: https://manpages.debian.org/debsig-verify
- Debian wiki, third-party repositories (2025-11-02): https://wiki.debian.org/DebianRepository/UseThirdParty
- AppImage signatures: https://docs.appimage.org/packaging-guide/optional/signatures.html
- appimagetool README (`--sign`, `--sign-key`): https://github.com/AppImage/appimagetool
- snapd `tpm` interface source: https://github.com/canonical/snapd/blob/master/interfaces/builtin/tpm.go
- Flathub requirements: https://docs.flathub.org/docs/for-app-authors/requirements
- LinuxConfig, Ubuntu 26.04 and local `.deb` files: https://linuxconfig.org/ubuntu-26-04-no-app-deb-files

GitHub:
- Use artifact attestations:
  https://docs.github.com/en/actions/how-tos/secure-your-work/use-artifact-attestations/use-artifact-attestations
- Artifact attestations concepts: https://docs.github.com/en/actions/concepts/security/artifact-attestations
