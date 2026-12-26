# Releasing the Android app

Two apps come out of this repository. They never mix: each has its own branch, tags, package, signing key and
store listing, and the tag alone decides which one is built.

| | New app (this branch) | Old app |
|---|---|---|
| Branch | `main` | `old-vaults` |
| Package | `cash.zafe.app`, `cash.zafe.app.testnet` | `xyz.zafe.zafe`, `xyz.zafe.zafe.testnet` |
| Name | Zafe, Zafe Testnet (turquoise icon) | Zafe, Zafe Testnet |
| Versions | 2.0.0 and up (the workflows refuse lower) | 0.1.x |
| Testnet tag | `app-v2.0.0` | `v0.1.x` |
| Mainnet tag | `app-mainnet-v2.0.0` | `mainnet-v0.1.x` |
| GitHub environment | `app-release` | `android-release` |
| Certificates for links | variable `ZAFE_APP_CERT_SHA256` | variable `ZAFE_ANDROID_CERT_SHA256` |
| Testnet server | `infra/relay/bonsai/name.txt` | variable `ZAFE_RELAY_URL` |

GitHub runs the workflow file of the tagged commit. A `v*` tag on `main` builds nothing, and so does an
`app-v*` tag on `old-vaults`.

`release.yml` builds the testnet APK and `release-mainnet.yml` the mainnet beta. The mainnet one refuses to
build unless the app's server is the one in `infra/relay/bonsai/name.txt` and answers with this commit's
version (`scripts/check_server_name.py`). The release notes say "beta, not audited"; the external audit is
still open (`docs/tracker.md`, M2). A sideloaded APK carries our upload-key signature and a Play install is
re-signed by Play, so Play can't update a sideloaded install (uninstall first).

## Only the owner can do

Done on 2026-12-27: steps 1 to 4, except `PLAY_SERVICE_ACCOUNT_JSON`. The rest is open. In this order:

1. **Key.** Make a new upload key, and keep it and its password in a password manager:
   `keytool -genkeypair -v -keystore zafe2-upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000`.
2. **Firebase** (project `zafe-18c4d`): add the Android apps `cash.zafe.app` and `cash.zafe.app.testnet`, then
   download the new `google-services.json`. Without it the app checks in the background and gets no pushes.
3. **GitHub.** Make the environment `app-release`, allowed tags `app-v*` and `app-mainnet-v*`. Secrets:
   `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`,
   `GOOGLE_SERVICES_JSON`, `PLAY_SERVICE_ACCOUNT_JSON` (the same account as the old app). Then check that
   `android-release` allows only `v*` and `mainnet-v*`. `ZAFE_LINK_HOST` and `ZAFE_TESTNET_LINK_HOST` stay.
4. **Certificate.** Set the repository variable `ZAFE_APP_CERT_SHA256` to the upload key's SHA-256
   (`keytool -list -v -keystore zafe2-upload.jks`). Don't touch `ZAFE_ANDROID_CERT_SHA256`.
5. **Play Console.** Create the app "Zafe" with its own listing and answers. Upload the first bundle to
   internal testing by hand: the API can't make a new app's first release. A package name can never be changed.
6. **Play access.** Give both service accounts access to the new app: the uploader only to testing tracks, the
   other to production. In the GitHub environment `play-production` allow the branch `old-vaults` next to
   `main`: each app is promoted from its own branch.
7. **Certificate again.** Add Play's own SHA-256 (App integrity) after the upload key, separated by a comma,
   and run the Site workflow. Until then links open the browser on Play installs.
8. **Site.** When Play shows the new app to everyone, set the variable `ZAFE_PLAY_LIVE` to `1` and run the Site
   workflow. Until then the site has no Play buttons for it.
9. **DNS.** Nothing for links: both apps use `zafe.cash` and `testnet.zafe.cash`. The new server needs its two
   records ([two-servers.md](two-servers.md), step 5).
10. **Old listing.** Once the new app is out, say in the old app's store text that new vaults are made in
   the new app. Don't unpublish it: people need it to move their money.

## Each release

```bash
git tag app-v<version> && git push origin app-v<version>                  # testnet build first
git tag app-mainnet-v<version> && git push origin app-mainnet-v<version>  # same commit, after the dry run
```

**Run the app flows first.** `python3 scripts/app-flows.py` (emulator + regtest harness,
about 6 minutes) must pass on the release commit.

**Testnet first.** Testnet is the staging step for mainnet: tag the commit `app-v<version>`,
install the testnet APK, run the dry run (create, receive, propose, sign, send, restore),
and only then tag `app-mainnet-v<version>` on the **same commit**. For the restore step, save the
backup file, or wipe and paste within 60 s of **Copy as text**: Zafe clears a copied
secret after 60 s (`kSecretClipboardLifetime`). Tap **I saved it** once it is pasted. And in a 2-of-2 a lost seat can't be
repaired. A CLI member can be the co-signer (`zafe vault join` takes the raw
`zafe-invite-v…` text, not the link). `release-mainnet.yml`
refuses a commit that has no `app-v*` tag. The testnet app installs next to the mainnet one
as "Zafe Testnet" (`cash.zafe.app.testnet`) and shows amounts in TAZ. Its release notes
tell testers they need testnet coins and link [Fauzec](https://fauzec.com/) (1 TAZ per
address every 24 h, a Turnstile check; paid an Ironwood vault on 2026-10-27). The Valar
faucet has paid nobody since 2026-10-23
([valar-testnet-faucet#5](https://github.com/valargroup/valar-testnet-faucet/issues/5)). Each
open proposal locks a whole note, so a test with two proposals at once needs two payouts.

**Invite page per host.** `testnet.zafe.cash/invite` serves `invite-testnet.html` (a TESTNET badge, "test coins
that have no value", the testnet download) and `zafe.cash/invite` the mainnet page: one deployment, the Worker
picks the page by host (`infra/site/worker/index.js`, `TESTNET_HOST` in `wrangler.jsonc`). `/join` is the old
app's link and says so.

**Site links.** `/download` links Google Play, the newest `app-mainnet-v*` APK, the newest
`app-v*` testnet build, the old app and the iPhone waitlist. `site.yml` looks the releases up with
`gh release list` at build time, and both release workflows start `site.yml` after
publishing (`actions: write`).

## Google Play

How the old app was set up; the new one follows the same path. App `xyz.zafe.zafe` in the organization account "Zafe". The first
bundle (0.1.16, version code 2018) was uploaded by hand to internal testing, which also
enrolled Play App Signing (the API can't create a new app's first release). Since then
every `mainnet-v*` tag also builds an App Bundle (version code 3000 + run number) and
`release-mainnet.yml` uploads it to the **internal** track with a Play publisher service
account (Play Developer API on; key only in the `android-release` secret
`PLAY_SERVICE_ACCOUNT_JSON`). In Play Console that account may only release to testing tracks:
**production is always a manual promotion** of a tested internal build. Release builds
ship arm64 native libraries only (`build.gradle.kts`), so Play offers the app to arm64
phones only. Play re-signs installs with its own key:
`48:8C:C7:3B:92:D0:A4:7F:96:89:F9:4C:DE:96:CA:E4:38:8E:C1:B8:90:E3:DB:07:92:49:5C:AE:58:32:8B:BC`
(App integrity → App signing). The site's `assetlinks.json` is built from the repo variable
`ZAFE_ANDROID_CERT_SHA256` (comma-separated: upload key, then Play's key), and a Play install
reports `zafe.cash: verified` (checked 2026-10-16, `adb shell pm get-app-links xyz.zafe.zafe`).
First production release 0.1.16 (2018) sent for review 2026-10-16 with managed publishing
on, all countries. Play Console answers (listing, Data safety, financial features: crypto
wallet + "non-custodial software wallet" confirmed per country, no licences; advertising ID:
No) are recorded in the private GTM repo, `content/play-listing/listing.md`. A new app's first
release can't use a staged rollout; later releases can.

## Release class: optional or essential

Every mainnet version has `docs/releases/<version>.md`: `class: optional` (Play in-app
update priority 2) or `class: essential` (priority 5), then the notes. Format and when to
use each class: [`releases/README.md`](releases/README.md). `release-mainnet.yml` refuses
a tag without it, uploads to internal with that priority and the notes as "What's new",
and puts the notes at the top of the GitHub release.

Production: run **Promote to Google Play production** (`play-promote.yml`, inputs: version,
rollout percent; essential must be 100). It waits for approval in the `play-production`
environment, then `scripts/play_promote.py` assigns the internal release named `<version>` to
production with the class's priority and notes. Its key belongs to a second service account,
the only one with production rights in Play Console; the uploader can reach testing tracks
only. The Console can't set the priority, so promote with the workflow, not by hand.
Managed publishing is off (since 2026-11-10: it made every release wait on a manual
**Publish**), so a release goes live as soon as Google approves it.

## Locally

`app/android/key.properties` (gitignored) with `storeFile`, `storePassword`, `keyAlias`,
`keyPassword` makes `flutter build apk --release` sign with that key; without it release
builds use the debug key (fine for testing, but such an APK can't update a real one).
Always pass `--build-number=1` locally: a signed local build with a code above CI's
(4100 + run number) makes every later release a downgrade on that phone, and the only way
out is uninstalling, which deletes its vaults (happened 2026-10-16 and 2026-10-27).

```bash
cd app && flutter build apk --release --split-per-abi --target-platform android-arm64 \
  --dart-define=ZAFE_NETWORK=test --dart-define=ZAFE_RELAY_URL=https://<relay> \
  --dart-define=ZAFE_LINK_HOST=<site host> --build-number=1   # link host: required for releases
```
