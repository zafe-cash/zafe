# App, art and site notes

Detailed notes for the Flutter app, Android, illustrations and the website, moved out of
`AGENTS.md` (which keeps only the rules). Read the part you need before working there; add
new findings here, and a one-line rule to `AGENTS.md` only if breaking it causes a bug.

## Android platform

- **Flutter 3.50.2 (2026-12-07)**: moved from 3.47.7 because the macOS release build died in
  gen_snapshot ("Class with illegal cid, full-aot", `_window_macos.dart` `_Rect`,
  flutter#191575; the Dart VM fix is in Dart 3.14, not in any 3.47.x). 3.50 deprecates the
  framework's `material.dart` and `cupertino.dart` for the hosted `material_ui` 1.12 and
  `cupertino_ui` 1.1, which are copies with their own classes, so every import moved at once.
  The phone size sweep (900 renders) was pixel-identical to 3.47.7 before and after the move.
  `material_ui` 1.12 defaults barrier scrims to `ColorScheme.scrim` at 32 %; every barrier of
  ours sets its colour, so nothing changed.
- **Android build on Flutter 3.47 (2026-10-22)**: AGP 9.1.1, Gradle 9.3.1, Kotlin Gradle plugin 2.4.0, set up
  as Flutter 3.47's own template (`android.newDsl=false`, `android.builtInKotlin=false`: Flutter applies
  `kotlin-android`; the app's Gradle file has `kotlin { compilerOptions }`, no `kotlinOptions`). Built-in
  Kotlin waits for **firebase_core** and **workmanager_android**, which still apply KGP (Flutter warns that a
  future version will refuse them). Optimized resource shrinking is AGP 9's default. Gradle 9 removed
  `Project.exec()`: our cargokit copy (`rust_builder/cargokit/gradle/plugin.gradle`) runs through an injected
  `ExecOperations` (upstream cargokit has no fix). The Rust plugin module (`rust_builder/android/build.gradle`)
  compiles against SDK 36 / min 24 / Java 17: AGP 9 refuses androidx dependencies that need SDK 34+.
  **`shared_preferences_android` is pinned to 2.4.23**: 2.5.x calls its own Kotlin over JNI with no R8 keep
  rules, so a minified release fails every prefs call (`NoSuchMethodError ... SharedPreferencesApiRegistrar`)
  and the app hangs at start; release builds catch this, `flutter test` doesn't. `permission_handler` stays on
  12 (13 needs compileSdk 37; we only call `openAppSettings()`).
- **FCM targets are installation IDs (2026-10-22)**: FCM deprecated registration tokens (v1 `token`: "Use fid
  instead"). The manifest sets `firebase_messaging_installation_id_enabled` (in this mode `getToken()` throws);
  the app listens to `onRegistered` and calls `register()` at start, on a relay change and after a new vault
  (it re-fires with the current FID); it registers `platform: "fcm-fid"` (`PushPlatform::FcmFid`, appended);
  the relay sends it in v1's `fid` field. One target per member: an FID replaces the old token. **A relay
  without `FcmFid` rejects it, so promote the relay before an app that registers FIDs ships.**
- **System bars (2026-10-22)**: `MainActivity` calls `enableEdgeToEdge` (`SystemBarStyle.auto`: both bars
  transparent on Android 10+, the window colour below). **`MaterialApp` calls `SystemChrome.setSystemUIOverlayStyle(
  SystemUiOverlayStyle.dark/.light)` on every build** (flutter `material/app.dart:1012`), and both carry
  `systemNavigationBarColor: 0xFF000000` (`services/system_chrome.dart:316-330`); the engine applies it below
  API 35 (`PlatformPlugin.java:571-578`). That was the black band behind the gesture bar on Android 14 (any
  Flutter app, 0.1.21 too); a one-off `SystemChrome` call from above `MaterialApp` loses to it. So the app's
  style is an `AnnotatedRegion<SystemUiOverlayStyle>` (`app_theme_host.dart`), which `RenderView` sends after
  each frame's build, with a transparent nav colour; test: `android_system_bars_test.dart`. Android 15+ ignores
  bar colours.
- **Testnet is a separate Android app**: `ZAFE_NETWORK=test` builds get
  `applicationId cash.zafe.app.testnet` and the label "Zafe 2 Testnet" (`build.gradle.kts`
  reads the dart-define; the manifest label is `${zafeAppLabel}`), so it installs next to
  the mainnet app and can't update it. Mainnet and regtest/dev builds stay
  `cash.zafe.app` (the harness and `adb` commands use that). The site's
  `assetlinks.json` lists both packages, and the old app's two with their own certificates. `google-services.json` must contain a client
  for whichever package you build, or the Google Services Gradle plugin fails.
## Servers, relays and settings

- **Zcash server list** (2026-10-06, Vizor-style): `core/config/lightwalletd_presets.dart`
  holds the public servers per network (first = the build default; mainnet: Zec Rocks
  global/na/eu/ap/sa, Fastz global/na/eu/ap (Zcash Labs' Ztreamer, mainnet only, added
  2026-11-20), Stardust us/eu, Zcash Explorer; testnet: only testnet.zec.rocks
  answered). Settings > This phone > Zcash server (`/zcash-server`) lists them with a
  latency probe each (`probeLightwalletd`, a `checkLightwalletd` call, through Tor when
  it's on) plus "Custom server". Sync fails over (`serverFailoverProvider`, from
  `VaultNotifier.sync`) to the next listed server on unreachable/timeout/TLS/server-behind,
  at most once per 5 min, never away from a custom URL, and Home shows a "Zcash server
  switched" notice. Background checks don't fail over. Re-probe the list (`grpcurl ... GetLightdInfo`) before adding hosts:
  Stardust eu2/jp and two community servers were dead or had broken TLS.
- **Relay picker** (2026-10-25, `docs/relay-move.md` §4.1): `core/config/relay_presets.dart`
  lists the relays per network (`RelayPreset`: operator + URL; community relays are added
  by PR) and parses typed/pasted/scanned input (`relay.example.org#token` → URL + create
  token). `features/settings/relay_picker.dart` (`showRelayPicker`) checks **only the
  selected relay** (`check_relay`, through Tor when on), never the list: "Needs an update"
  (greyed, `too_old`), "No notifications" (`push` false), a create-token field when the
  relay needs one. A full screen (`/pick-server`, `RelayPickerScreen`; buttons pinned:
  "Use this server" checks a typed address first, so closing the keyboard without Done
  still counts), used by Create > More options > Server and Move. Scan is `/scan-relay`;
  both open with or without a vault. "Run your own server →" opens `kDocsRunAServerUrl`
  (`/docs/run-a-server`; older builds link `/relay`, which redirects there).
- **Per-vault relay** lives in the vault's material (phase 2a); Dart reads it with
  `activeVaultRelayProvider` (`vault_relay_settings`; `usesDefault` = a vault from before
  per-vault relays; Home saves the app-wide value into them once, `pinLegacyRelays`).
  Settings > <vault> > Server opens `/vault-server` (`vault_server_screen.dart`: address,
  run by, status, notifications, create token saved into the material with
  `set_vault_create_token` after an unlock, "Move to another server"). There is no
  app-wide relay row any more.
- **Create token storage**: the creator's token goes into `ZafeSecureStore` with the invite
  (`zafe_vault_<id>_createToken`, `add(createToken:)`), `stepSetup` reads it on **every**
  step (background ones too), and it is deleted once the material (which then holds it) is
  saved. Never in the invite. Cancel setup keeps it in `CreatePrefill` for the retry.
- **Outage** (`docs/relay-move.md` §5): Home reads "Can't reach server" (orange); the
  Status screen shows "Down since" (from `vault_relay_status`, `formatSince`: the date when
  not today). Move is offered there only once `serverDownProvider` has seen the Zcash server
  answer for 30 minutes of the same outage; before that it says "Check your connection".
  The unapproved-spend card and notification add "Based on this phone's
  history from 09:14" when `from_copy_at` is set. A background
  check whose relay read fails still announces those spends before giving up.
- **Seat link**: the co-signer's "Replace lost phone" shows "Vault link for their new
  phone" (Share, Show QR) until the safety words appear; the new phone's "Recover your
  seat" takes it by Paste/Scan (`/scan-seat-link`), keeps it in `ZafeSecureStore` with the
  recovery identity (`zafe_recovery_seat_link`) and passes its relay and label to
  `check_recovery`. Without a link it searches the default relay (older vaults).
- **Relay move** (2026-10-25, reworked 2026-10-27 after research on Matrix room
  upgrades, Mastodon/Bluesky moves, Delta Chat and SimpleX relay changes, Zashi's server
  screen; `docs/relay-move.md` §4.2-4.5): one place, `/vault-server`. "Move to another
  server" → the server list ("Move to", the current one shown as Current, never picked)
  → unlock → the same screen becomes a waiting room like setup's ("Moving Grants to
  relay.dao.org", each member ✓ Moved or **Nudge**, which shares the link with
  `move_share_text`; "Grants switches when m of n have moved."; Cancel move). No share
  sheet by default: the old server delivers the notice. Other members get a **Needs you**
  card ("Move Grants to relay.dao.org", "Alice asked · 1 of 4 moved · your funds don't
  move", Move = unlock + follow on the card, Not now), or "Grants moved to <host>" with
  Move only after a missed switch (`moveRequest`). Home keeps `RelayMoveCard` for the
  mover's own progress and "Two moves found". The Status screen (`/status`, from Home's
  status line) suggests a listed server after 6 h of outage (`suggestedServer`: the first
  preset that answers, asked one by one): "Move Grants to relay2.zafe.cash?" Move / Pick
  another. The follow screen `/vault-server/follow?link=` stays for links (`moveLinks`
  switches to the link's vault first); `/vault-server/link` takes one pasted or scanned, and following while
  your own move is open cancels yours first; "No notifications on this server" for a non-Zafe
  server, "<host> will see your IP address. Tor hides it." for an unlisted one with Tor
  off. **Nothing connects to the new relay
  before Move** (`relay_move_notice` reads the vault's own relay; `relay_move_status`
  reaches the new relay only once this phone moved). After the switch `list_proposals`
  returns `updated_material` (new relay) and the refresh re-registers push. Payment
  screen: "Payments resume when 1 more member moves to <host>." while the relay is down
  and the move is short of m. Activity: "Grants moved to <host>" (`RelayMovedActivity`).
  Renders: `tool/screens/relay_move_render_test.dart` (in the size sweep).
- **Settings and sheets** (2026-10-27, research: Apple HIG Sheets/Modality, Material
  bottom sheets, NN/g "do not stack bottom sheets", Zashi/Signal/Safe/Rainbow settings):
  Settings' first level is Privacy (Use Tor first, Hide amounts), Security (Lock app, an
  `AppMenu` on the row), <vault> (Back up, Viewing key, How it's protected, Server), This
  phone (Zcash server, Notifications), App (Theme, Sounds, Diagnostic report,
  Open-source licenses). Zcash server is a screen (`/zcash-server`; presets with live checks, "Custom
  server" opens a field in place, Test and save), also from Welcome's cog. Diagnostic
  report (`/diagnostics`) and Status (`/status`) are screens too. Confirmations use
  `showAppConfirm` (themed dialog); Manage vaults' ⋯ is an `AppMenu`. `AppMenu` places itself
  (`AppMenuLayout`, on `RawMenuAnchor`): it hangs from the anchor's trailing edge, 4 px below
  (above when there's no room), at most the screen width less 16 px each side, clamped inside
  those margins, and long labels wrap (MenuAnchor pushed menus past the page margin, or off
  the left edge of a small phone at 2x text). Back closes an open menu before it leaves the
  screen (`PopScope`; neither Flutter menu handles Back). Tests: `test/app_menu_test.dart`. Home has pull to refresh (sync now).

## Leaving a setup

- Core writes `setup-may-exist` in the setup's folder just before this device's signature goes out (the creator: just
  before the vault's first log entry). Unreadable counts as written. Before it, leaving deletes the setup. After it, the
  key may count for a vault the others have, so leaving never deletes it. Only **Remove
  from this phone** (or computer) in Manage vaults does, behind the unlock, a warning of what it costs and one last look for the finished vault
  (`deleteSetup`).
- An unfinished setup or join is an ordinary vault: in the switcher, Manage vaults and Home, with what it waits for
  (`SetupWait`). With another vault here, every waiting page has a way back (`wayOutOfWaiting`), and a start opens the
  vault used last, not the unfinished one (`vaultToOpen`).
- `unfinishedSetupsProvider` steps every one that isn't open at start, on resume and every 20 seconds
  (`lookAtWaiting`), so it finishes behind another vault; safety words and a finished vault set the call dot. It never
  confirms words by itself. The background watch only notifies; it never writes keys.
- A member takes the vault once the creator's log holds the vault this device built, whatever another member sent it.
- `signersWithoutVault` (Receive's **Don't pay in yet**) counts a signer as having the vault once their app wrote in the
  log or left a signed note there. A failed check is "couldn't check", never "all here".
- Setup and join pages are keyed by vault id (`setup_of_open_vault.dart`); an answer for another vault is dropped.
- `confirmUnlock` answers no if the open vault changed during the prompt.

## Tor (full notes)

- **Tor ("Use Tor", Settings > Privacy; default off, per device)**: arti embedded through
  `zcash_client_backend`'s `tor` feature (arti-client 0.35, no tor binary; +252 crates,
  ring only, zstd/xz C code builds with the NDK; no pinned crate moved). Size: arm64
  `librust_lib_zafe.so` stripped 24.7 → 34.7 MB (+10 MB; gzip 11.8 → 15.8 MB, i.e.
  about +4 MB to download). Policy in
  `zafe_core::tor`, process-wide, **fail-closed**: `tor::request()` flips the route
  before any bootstrap (and cancels a `CancellationToken` every direct connection holds);
  from then on `tor::route()` returns the Tor client or `Blocked::{Connecting, Failed}`
  (→ `NetFailure::TorConnecting/TorFailed` → `ZafeErrorKind::TorConnecting/TorFailed` →
  `SyncFailureKind::torConnecting/torFailed`), never direct. A request waits up to
  `ROUTE_WAIT` (20 s) for a bootstrap in progress; a failed one answers at once.
  `tor::enable(dir, budget)` is bounded (arti retries forever on a blocked network),
  idempotent (instant when Ready), serialized, abandons when Tor is turned off
  mid-bootstrap, and on failure leaves status `Failed` with the route still Tor. Choke
  points: `wallet::connect` (every lightwalletd use: sync, send, mempool watch,
  `check_server`, `chain_tip`, endpoint checks) and `RelayClient::exchange` (every relay
  request incl. `/v1/wait`, push registration, `/health`). Direct paths: lightwalletd
  uses tonic `connect_with_connector(tor::DirectConnector)` (our TCP, tonic adds TLS;
  I/O wrapped in `DirectIo`, which errors once the token is cancelled, and the
  connector refuses tonic's reconnects); the relay keeps **reqwest** for direct and wraps
  each request in `DirectLease::guard` (dropping the future drops the connection; pooled
  idle connections are never used while Tor is on). Through Tor: lightwalletd via
  `Client::connect_to_lightwalletd` (90 s cap), relay via `Client::http_get/http_post`
  (why not a pooled hyper client over arti: `zcash_client_backend::tor::Client` doesn't
  expose its arti client, and a second arti instance would duplicate it; cost: a new Tor
  stream + TLS handshake per relay request, ~1 s; timeouts get +30 s). Relay and
  lightwalletd use separate isolated circuits. `RelayClient::with_extra_root` is not
  honoured over Tor (bundled roots only). arti refuses local addresses, so regtest
  (127.0.0.1 / 10.0.2.2) can't work with Tor on: it fails closed, as it should. App:
  pref `zafe_use_tor`; `main()` calls `torRequest()` right after `RustLib.init()`
  (before anything can connect), `torLifecycleProvider` (kept alive by `ZafeApp`)
  bootstraps without blocking the UI (180 s) and sets dormant on hide/pause (a request
  wakes arti by itself), retrying a failed Tor on resume. Background checks
  (`vault_watch.dart`) read the pref after `prefs.reload()`, then `ensureTorForBackground`
  (request, then enable within 60 s) and skip the run if Tor isn't connected. State dir:
  `<appSupport>/tor` (`ZafePaths.torDir`; Android backup/transfer already excluded; on
  mobile fs-mistrust is relaxed with `dangerously_trust_everyone`, the sandbox being the
  boundary). FCM push stays direct (Google, content-free). Tests: `tor::tests` (pure
  route decision, `DirectIo` cut, guard), `tests/tor_policy.rs` (own process: nothing
  reaches a server once Tor is requested, waiters wake on failure, a direct long poll
  and a lightwalletd call are cut; ignored live test: cold bootstrap ~14 s, testnet tip
  through Tor ~3.5 s, an HTTPS GET ~1 s), Dart `test/tor_setting_test.dart`; sheet
  preview `flutter test tool/screens/tor_render_test.dart`. Not done: iOS backup
  exclusion of the Tor dir, onion endpoints, per-vault circuit isolation.

## Illustrations

- **Brand decisions and research**: `docs/brand.md` (2026-10-01: Verdigris palette,
  Patina icons, Seam app icon, light vault card in light mode, gold = money). Redo or
  extend them with the project skills `.claude/skills/brand-palette` (palette + icon
  style; `oklch.js derive <hue>` prints tokens and contrast) and
  `.claude/skills/logo-design` (marks; `marks.js proof out.html`). Implemented
  2026-10-01; `app/lib/src/core/theme/primitives.dart` is generated by
  `node scripts/brand/primitives.js` (edit the generator, not the file).
- App art (onboarding and more) is original SVG generated by Python: guide and recipe in
  `docs/illustrations.md`, code in `scripts/illustrations/` (`zafe_art.py` palette/toolkit,
  `scenes.py` scenes, `scene_template.py`). Never derive from Vizor's art.
- Preview (regenerates, renders through flutter_svg to `app/build/illustration_preview/`):
  `scripts/illustrations/preview.sh [scene]`. In-app screenshots (wipes app data):
  `scripts/illustrations/device-shots.sh`.
- flutter_svg ignores/breaks `<pattern>`, `<polyline>`, `<line>`, filters: the toolkit bakes
  texture fills into geometry; always check renders with `preview.sh`, not a browser.
- The art palette in `zafe_art.py` mirrors `core/theme` ("Verdigris": tinted neutrals,
  `brand` keys = members/brand, `#00736C` family in light mode; gold = keys/funds); `sky1`
  must equal `background.window` (#080B0B / #F1F5F5), and `app/tool/illustrations/
  preview_test.dart` hardcodes the window colours too: update all three together (plus
  `app/tool/brand/render_test.dart`, `emblem_render_test.dart` and the launch colours).
- **Animated art** (2026-10-16): a scene the app animates lists its layers in `scenes.py`
  `LAYERS`; `scenes.py <scene>` also writes `assets/illustrations/layers/<scene>_<layer>_<theme>.svg`
  on the scene's canvas (each moving part drawn in its rest place). The widget stacks them, each in
  a `RepaintBoundary`, and only transforms them (no re-rasterizing). First: `KeyShardsArt`
  (`key_shards`, the key screen): the shards drift, then close into the key's outline when keygen
  finishes and the backup prompt follows. They **stop short of touching** (`_gap`): the whole key
  never exists, so the art must not show it whole. Offsets are shared with `SHARD_OFFSETS`. Second:
  `SentArt` (`sent_slot`, layers bg/glow/fore/coin) + `CoinFountain` (2026-10-16, after researching Google
  Wallet's M3 payment animation, CRED's "Paid" check, Apple's motion guidance): **the climax is at the status
  badge**, the one focal point (`MobileTransactionProgressBadge`: the sending circle squeezes, the gold circle grows
  from the centre with a spring, the check draws in, a thin gold wave; a wide filled ripple flooded the screen and a
  teal-to-gold colour fade went through olive). `successEffect` (the fountain) sits behind the badge: coins tumble
  face-on (|cos| squash, small tilt: tilted perspective coins read as leaves), launched low and wide so they fall away
  past the words, not back up into the vault. Coins on trails move with `u` **linear in time**: a quadratic curve
  walked steadily is a true gravity arc, easing made them less physical (and bunched them in the slot). While sending,
  the slot breathes; once sent no coin leaves, those in the air fade within 0.6 s (a phone recording showed them
  drifting on through "Sent!", pulling the eye from the badge) and the light dims. Words change after the
  pop (`AnimatedSwitcher`, halves never overlap), in a block that never shrinks (`_KeepTallest`) so the badge never
  moves. Review whole-screen frames: `flutter test tool/screens/sent_moment_render_test.dart`. Third: `WelcomeArt`
  (`welcome_vault`, 2026-10-16, after several rounds): the still already tells the 3-of-5 story, so **only the hand
  wheel moves**, worked by hand: uneven pushes (20-50 deg over 0.6-1.1 s, a 7% give-back), uneven pauses
  (sometimes two pushes close together), nothing drawn between them. The gold blooms in place now and then (2.3 s:
  0.9 up, 0.8 held, 0.6 down; ~15% brighter, measured; every ~7.5 s), after Vizor's welcome video (chest glow ~2.3 s
  of light every 3.8 s at +21%, measured from `assets/animations/mobile_welcome.mp4`). Tapping the door
  (`WelcomeDoorTap`, a translucent target above the screen's scroll view, which otherwise takes every touch) gives a
  full turn with a haptic tick. Rejected along the way: a 30 deg nudge every 7 s (unnoticed), a looping 3.2 s unlock
  with keys, arc, wheel, bolts, shake and ripple (too much), a band sweeping across the door (loud and fast even at
  4.5 s / 8%). The hero's gradient overlay is `IgnorePointer`. Clamp curve inputs (`(u - a) / b` can exceed 1 by
  rounding; `Curve.transform` asserts).
- Art is also used outside onboarding: the backup prompt and restore banners, the sending
  screen's full-page background (`SentArt`), the Activity empty state.
- **App icon and splash** are generated the same way: `scripts/brand/brand.py` ("Seam":
  deep verdigris #004A46 tile, a block split by a Z-shaped channel into a pale #D9F5F2
  upper piece and a #51DDD2 lower piece, geometry = `marks.js` `seam()`; flat colours
  only, so iOS Tinted/Clear and Android themed icons repaint it cleanly; monochrome and
  notification versions draw both pieces in one colour) writes `app/tool/brand/svg/`, and `scripts/brand/icons.sh` renders them with
  flutter_svg (`app/tool/brand/render_test.dart`) into
  `mipmap-*/ic_launcher{,_foreground,_monochrome}.png` (the adaptive background is the
  colour `@color/zafe_icon_tile`, no bitmap), `drawable{,-night}-*/splash_{icon,mark}.png`
  (the Seam tile, 144 dp, same in both themes), iOS `AppIcon.appiconset` (full-bleed,
  alpha stripped with ImageMagick) and `LaunchImage.imageset` (light + dark). The mark's
  100-unit box maps to the adaptive icon's visible 72 dp; the 56-unit block's corners
  sit 28.5 dp from the centre, inside the 66 dp safe circle. Preview (small sizes down to 24 px, themed icon, both splashes):
  `app/build/brand_preview/brand_sheet.png`. The splash colour is `@color/zafe_window`
  (`values{,-night}/colors.xml`, also the NormalTheme window background) and the iOS
  `LaunchBackground` colour set (+ the storyboard fallback); keep them equal to
  `background.window` (#080B0B / #F1F5F5). Android 12+ splash
  attributes sit in the base `styles.xml` with `tools:targetApi="31"` (no `values-v31`).
  The splash follows the app's theme setting, not just the OS: `AppThemeHost` sends it
  over `xyz.zafe/window_appearance` (`setBrightness`), and on Android 12+ `MainActivity`
  calls `UiModeManager.setApplicationNightMode`, which the OS persists for the next
  launch's splash. Android < 12 and iOS (no handler yet) still follow the OS theme.
  Check resources without a Gradle build: `aapt2 compile --dir res` + `aapt2 link` against
  `platforms/android-36/android.jar`.
- **Small phones and large text** (checked 2026-10-16): `flutter test
  tool/screens/size_sweep_test.dart` renders the newer screens and sheets at 320x568 to
  412x915 and text scales 1.0/1.3/2.0 and fails on any overflow; on the emulator use
  `adb shell wm size 720x1280 && adb shell wm density 320` (360x640 dp) and `adb shell
  settings put system font_scale 2.0` (reset with `wm size reset`, `wm density reset`,
  font_scale 1.0). A debug build records every overflow in `files/diagnostics/crashes.log`
  (`adb shell run-as cash.zafe.app cat ...`), which also covers capture-protected screens.
  Rules learned: `AppButton` labels shrink to fit a bounded width; `MobileListRow` puts the
  value under the label at text scale >= 1.5 (or when the row is too narrow); sheets with prose use `constrainBody: true`
  and a scrolling body; full-screen layouts with spacers use LayoutBuilder +
  SingleChildScrollView + ConstrainedBox(minHeight) + IntrinsicHeight (Welcome).
- **Large screens, foldables, landscape** (2026-10-22): phones stay portrait, nothing else does.
  *Orientation*: no `screenOrientation` in the manifest (Android 16 ignores it at sw600 with targetSdk 36 anyway;
  on Android 14 it letterboxed the app on an unfolded Fold); iOS Info.plist lists landscape for iPhone too (a
  foldable iPhone's inner screen must rotate) and all four on iPad, no `UIRequiresFullScreen` (deprecated in
  iPadOS 26; resizable apps must take every window). `core/platform/orientation_policy.dart` asks for portrait
  unless max(display, window) shortest side >= 600 dp, again on every `didChangeMetrics` (Android keeps the
  activity through folds: `configChanges`). Android's `Display` is `computeMaximumWindowMetrics`, refreshed on each
  configuration change (`FlutterView.onConfigurationChanged` → `ViewUtils.calculateMaximumDisplayMetrics`); iOS reads
  `UIScreen.mainScreen.nativeBounds` once at start (`FlutterEngine.mm updateDisplays`), hence the window in the max.
  `DisplayFeature.bounds` are logical pixels (the engine divides, `hooks.dart _decodeDisplayFeatures`).
  *Layout*: every router page is wrapped in `AppColumn` (`core/layout/app_column.dart`, via `page()` in `app.dart`,
  the vault shell, the lock screen): at most `kMaxContentWidth` (560) wide, centred, on the start side of a hinge or a
  half-opened fold (`DisplayFeatureSubScreen`'s rule, so sheets open over it), clipped like a screen edge, with
  `MediaQuery` rewritten to the column (size, insets, features). Same widget tree at every size (resizing keeps
  state); a phone gets the window unchanged. Sheets cap at 560 (`constraints` on both sheet routes). Welcome lays out
  wide windows itself: art beside the content when width >= 600 and >= 1.2 x height, else art on top **scrolling
  with** the content (a fixed art under scrolling content put buttons on the picture). `OnboardingHero.sizeIn`
  caps art at 0.66 of the window height (never binding on phones), and art narrower than the window fades at its
  sides (`SideFade`). `isLargeWindow` (view shortest side >= 600) centres Welcome and the key screen's content
  instead of pinning it to the bottom. Short windows: `ZafeScreen`'s CTA scrolls with the body below 360 dp
  (measured without the keyboard, so phones keep it above the keyboard; a `GlobalKey` keeps a busy button's
  state), `MobileModalScaffold` bodies and the plain sheets scroll, the progress/Sent screen scrolls (clip off for
  the coins), `MobileListRow` stacks when the label leaves the value < 40 px, the scanner puts the camera beside its
  controls (short + wide) or scrolls (small), its frame is 70% of the shorter side, Receive's QR shrinks below 324.
  Checks: `flutter test tool/screens/size_sweep_test.dart` (phones, flip/fold cover, tablet both ways, split halves,
  fold inner both ways, a foldable iPhone's outer/inner sizes, landscape, a Surface Duo hinge, book and tabletop
  folds; fails on overflow, a button that can't be scrolled into view, a button on the hero art, text across a
  hinge) and `test/large_screens_test.dart`. Emulator: a `pixel_fold` AVD from the API 34 image (`avdmanager create
  avd -d pixel_fold`) has real fold states: `adb emu fold` / `unfold`, `adb shell cmd device_state state 1`
  (half-opened, reports the fold to Flutter). Its folded screen captures black with `screencap`; use `adb emu
  screenrecord screenshot <dir>` (always the 2208x1840 frame: rescale to the display's aspect). Two displays: pass
  `screencap -d <id>` (`dumpsys SurfaceFlinger --display-id`). A phone-size `wm size` on it letterboxes instead of
  rotating (the device ignores orientation requests). The IME inset animates in steps (636 → 841 px): wait before
  judging what the keyboard covers.
- **QR codes** (`core/widgets/scan_qr.dart`): dark on white in both themes, with 4 quiet modules (`kQrQuietZone`)
  inside the drawing. Many scanners never try the inverted form. The corner squares stay square: `rqrr` doesn't find
  round ones. `test/scan_qr_test.dart` samples every module; `qr.rs` decodes the rendered page.
- **Background checks share the app's main thread**: Flutter runs every engine's Dart on Android's main thread, so
  WorkManager's engine start blocks it. Profile build on the emulator, 2026-12-26: 37-170 ms a start, 400-630 ms with
  the CPU full; a freeze needs 5 s. The "isn't responding" seen there was a debug build. `mergeAfterLaunch` in the
  manifest gave no clear gain, so it's not set.
- **Screen previews without a device**: `flutter test tool/screens/home_render_test.dart`
  (vault card, Home buttons, notice card, activity rows, tab bar → `home_{dark,light}.png`)
  and `flutter test tool/screens/proposal_render_test.dart`
  (from `app/`) pumps the proposal body, payment card and signer rows with fake data (fonts
  loaded with `FontLoader`, `proposalReviewProvider` overridden) and writes
  `app/build/screen_preview/*_{dark,light}.png`. Widgets that call Rust (`vault.summary`,
  `myKeyHex`) can't be pumped, so keep screen bodies in public widgets that take plain data
  (`features/proposals/proposal_parts.dart`). To capture a sheet, wrap the whole
  `MaterialApp` in the `RepaintBoundary` and apply `AppTheme` through its `builder`
  (`welcome_render_test.dart`). Widget tests use the Ahem font, which is wider than DM
  Sans: a 390 pt view overflows button labels, so use a wider view there.

## M1 app: built on Vizor (chainapsis/vizor-wallet, Apache-2.0), with Zafe's own look

Vizor is the reference for **architecture and components**, but the user asked (2026-09-30)
that Zafe **not look like a copy**. Zafe's visual identity, keep it when resyncing:
- **Palette ("Verdigris", chosen 2026-10-01, `docs/brand.md`)**: neutrals tinted ~1%
  toward hue 188 (`Primitives`), **verdigris** brand (`BrandPrimitives`: #51DDD2 dark,
  #00736C light), primary buttons #51DDD2 with a #001B19 label (dark) and #00736C with a
  white label (light). **Zcash gold = value**: received money, "+x TAZ", the ticker,
  success (`GoldPrimitives`, #F3BA3C / #835A00; never green: teal and green are too
  close; the one green is the sync status "Synced", which is not money). Warnings orange
  (`OrangePrimitives`, #FFAE81 / #A55115; also every sync failure), errors rose
  (`RosePrimitives`, #E96CAD / #A82571). Window #080B0B / #F1F5F5. The vault and payment
  cards use `colors.vaultCard` (`AppVaultCardColors`): since 2026-10-27 the plain card
  surface, no dial or border (the user's pick over the dial, a glow and tinted cards).
  Earlier: "Signal" lime + charcoal (2026-09-30), jade + slate.
  **Token names follow the three colour jobs** (renamed 2026-10-01): value =
  `text.value`, `icon.value`, `background.valueAlpha` (were `positiveStrong`/`success`,
  `utilitySuccessAlpha`); errors = `*.destructive*` (the `utility` prefix is gone:
  `background.destructiveSubtle/Strong/Alpha/AlphaSubtle`, `border.destructive/
  destructiveSubtle`); `background.darkCard` / `text.darkCard` (were `homeCard`: the
  dark card, not the vault card); `sync.{text,glow}` (green), `{textError,glowError}`
  (orange), `{torText,torGlow}` (purple). Unused gold
  leftovers (`utilitySuccessSubtle/Strong`, `border.utilitySuccess/utilityPositiveStrong`,
  `text.success`, `sync.textSyncing/lightSuccess/lightError`) were deleted.
  Material widgets use `core/theme/material_theme.dart` (was `legacy_material_theme`,
  Vizor's gray/green scheme): its `ColorScheme` and text selection come from `AppColors`,
  body font DM Sans.
- **Type**: Space Grotesk (amounts, titles), DM Sans (text), JetBrains Mono (codes); six
  sizes, 14 minimum, tabular amounts. Rules and research: docs/brand.md "Type".
- **Shapes**: rounded-rectangle buttons (`zafeButtonRadius`: 14 / 10 / 8), card radius 20,
  rounded-square avatars; activity icon tiles are circles (Patina).
- **Icons ("Patina two-tone", docs/brand.md §4)**: **every** `AppIcons` name renders
  Phosphor (MIT) SVGs from `assets/icons/patina/<name>{,_active}.svg` (generated by
  `scripts/brand/patina_icons.py`, which also keeps the licence in
  `assets/icons/licenses/`): black = outline in the icon colour (thickened to 1.7 px),
  magenta = closed shapes at 38% (`PatinaColorMapper`): the brand accent, or the icon's
  own colour when that is a semantic one (warning, error, value; `patina:` overrides);
  `AppIcon(active: true)` = the solid fill (current tab, a payment that needs your
  vote). Line icons (x, check, carets, plus, minus, arrows) use Phosphor's regular
  weight, no fill (`LINE_ONLY`). Exceptions: `AppIcons.marks` (the Zcash currency
  glyph, `assets/icons/zcash_currency.svg`, tinted) and the code-drawn `loader`. Add an
  icon to the script's `MAP` and to `AppIcons` together; unused icons are deleted, not
  kept. Contact sheet: `flutter test tool/screens/icons_render_test.dart` →
  `build/screen_preview/icons_{dark,light}.png`.
- **Signature pieces**: Home's vault card (`BalanceCard`: a grey Zcash mark and "Vault
  balance", the amount, signer dots for the approval rule); the same plain card for
  payments (`PaymentCard` in `core/widgets/mobile/zafe_detail.dart`, proposal page and
  send review); signers as `SignerRow`s with key-derived rounded-square
  `SignerTile`s (hue + mirrored 5x5 pattern from the key; "You" outlined in the brand accent) and
  `ApprovalDots` for votes; pushed pages use a boxed back button with a left-aligned 22 px
  title. Icon: Seam on a deep verdigris tile (`scripts/brand/`).
- **No Vizor references in code** (the user asked); attribution stays in `app/NOTICE`
  and the licenses page.
- Mobile only: Vizor's desktop token set and the `ZAFE_FORM_FACTOR` flag were removed
  (2026-11-16); no build shipped desktop.

What still follows Vizor:
Flutter (pinned **3.50.2** via fvm since 2026-12-07, was 3.47.7 from 2026-10-22 and 3.41.6 before) + `flutter_rust_bridge` **2.11.1** + Rust core; Riverpod
+ go_router; `flutter_secure_storage`; design tokens (mobile set only); sentence-case copy; Rust API surface
limited to primitives/flat structs (complex types stay behind it); bootstrap snapshot before
the first frame; broadcast-before-store for PCZT sends. Zafe's vault account is exactly
Vizor's Keystone account shape (UFVK-only, external signer), with FROST instead of a device.
Keep attribution/NOTICE for anything copied from Vizor.

Upstream is **github.com/chainapsis/vizor-wallet** (not the stale `valargroup` mirror the
first study used). Detailed reference (tokens, components, screens, bridge setup):
`docs/vizor-reference.md` (§11: resync notes). `lib/src/core` was resynced to upstream
`4bff2e7`; check upstream for newer work and resync file by file, re-applying Zafe edits
(AppButton semantics, `xyz.zafe/*` channels, no Vizor background PNG in the progress screen).
Upstream features to borrow later: address book. (Tor is done: "Tor (full notes)" above.)
Learned while studying it:
- **Copy** architecture, tokens, component specs, screen structures, and the Keystone
  signing UX (it starts proving in the background while the external signer works — do the
  same while FROST round 2 runs). Keep Apache-2.0 attribution + a modification notice.
- **Do not copy** Vizor's knight/castle illustrations and profile pictures (brand identity, no
  documented origin), the Vizor name/wordmark, `com.keplr.vizor` bundle IDs or
  `com.zcash.wallet/*` channel names.
- **Fonts** are OFL 1.1 static instances from Google Fonts (`fonts.googleapis.com/css2`
  without a browser UA returns TTF URLs); bundle each family's OFL text in
  `assets/fonts/licenses/` and register it in `main.dart`.
- **Improve on Vizor**: encrypt the wallet DB (SQLCipher, spec §14), typed errors across the
  bridge instead of substring matching.
- FRB: mark cheap calls `#[flutter_rust_bridge::frb(sync)]` (otherwise Dart gets a Future).
  `flutter_rust_bridge_codegen generate` works without `cargo-expand` (it only warns).
  The bridge crate `app/rust` (`rust_lib_zafe`) is a workspace member so it shares pins.
- App layout: `lib/src/core/` is copied Vizor code (keep in sync with NOTICE); Zafe code is
  `lib/src/{providers,features}`, `lib/src/app.dart` (GoRouter + redirect on vault state),
  `lib/main.dart` (RustLib.init → `VaultBootstrap.load()` → ProviderScope override).
  Secrets (identity, invite, key material) live in `flutter_secure_storage` via
  `core/storage/zafe_secure_store.dart`. **Its calls can get no reply** on Android when
  a background engine (WorkManager/FCM check) uses the storage at the same time: every
  call goes through `_PatientStorage` (10 s timeout, one retry); never call the plugin
  directly. The **network** is compile-time (`ZAFE_NETWORK`,
  default regtest, `core/config/network_config.dart`). Relay/lightwalletd **defaults**
  come from the build: presets per network (`regtest`: local http; `test`: zec.rocks TLS
  lightwalletd and the placeholder relay `https://relay.zafe.invalid`, so testnet builds
  pass `ZAFE_RELAY_URL`; `main`: `relay.zafe.cash` and `zec.rocks`), overridden by the
  dart-defines `ZAFE_RELAY_URL` / `ZAFE_LIGHTWALLETD_URL`. Dart const expressions can't
  read fields of const objects, hence the parallel consts. **At runtime** the user can
  change the Zcash server (Settings > This phone > Zcash server,
  `features/settings/zcash_server_screen.dart`); a new vault's server is picked in
  Create. `core/config/endpoints.dart` (`ZafeEndpoints`, `checkEndpointUrl`: https
  required except localhost/127.0.0.1/10.0.2.2 on regtest; path/query refused; typed
  ports kept, since Dart's `Uri` drops a default `:443`) stores them in prefs keyed per
  network (`zafe_relay_url_<net>`, `zafe_lightwalletd_url_<net>`; saving the default
  removes the key). The screens test a URL before saving it (bridge `api/endpoints.rs`:
  `check_relay` = `GET /health` must answer `ok`, then `GET /v1/info` (push, create
  token, API version; none = too old); `check_lightwalletd` =
  `GetLightdInfo`, network must match). **Never use `kZafeRelayUrl`/`kZafeLightwalletdUrl`
  directly**: UI code reads `ref.read(endpointsProvider)` (from the bootstrap),
  background checks use `ZafeEndpoints.fromPrefs(prefs)` after `prefs.reload()` (prefs
  cache per isolate). A change of a vault's relay re-registers the push token
  (`reregisterPush`). Each vault's relay lives in its material ("Per-vault relay" above).
- **Site download links**: `site.yml` looks up the newest `mainnet-v*` and `v*` tags
  (`gh release list`) and sets `ZAFE_DOWNLOAD_URL` / `ZAFE_TESTNET_URL` to those release
  pages (testnet APKs are pre-releases, so `/releases/latest` would 404).
- **Bridge errors are typed**: API functions return `Result<T, ZafeError>` (`api/error.rs`,
  `kind` + `message`); Dart maps `ZafeErrorKind` to copy in `core/errors/zafe_error_copy.dart`.
  FRB treats a `type Result<T> = ...` alias as **anyhow** — always write
  `Result<T, ZafeError>` in public signatures or the typed error silently disappears.
- FRB `StreamSink<T>` gives Dart a `Stream` (used for send progress). A streaming
  function's returned `Err` never reaches the Dart listener (unhandled exception), and
  `sink.add_error(ZafeError)` arrives as an undecodable `AnyhowException`: report failures
  as a normal event (`SendStage::Failed` + `error: Option<ZafeError>`). The generated Dart
  `ZafeError` has no useful `toString`; log with `describeError`. Keep a plain-callback
  twin marked `#[frb(ignore)]` (`send_with_progress`) so Rust tests can drive it.
- **New in-vault routes must be added to the `inVault` list in `app.dart`'s redirect**,
  or opening them bounces to `/home` with no error (hit with `/scan-recipient`).
- **Vault tabs** (2026-09-30): `/home`, `/activity`, `/signers`, `/settings` are the
  branches of a `StatefulShellRoute.indexedStack` (`features/home/vault_shell.dart`,
  Vizor's floating `AppMobileTabBar`, `NoTransitionPage`); switch with `context.go`,
  never `push` (pushing a tab root stacks a second copy). Every other in-vault route is
  top-level, so `push` covers the tab bar. Tab screens keep ~112 px bottom padding for
  the floating bar and use `MobileTopNav.back` without `onBack`. Home stays mounted
  while another tab shows (indexed stack), so its 15 s poll keeps running.
- **Vault emblem** (`features/vaults/vault_emblem.dart`): Home's avatar and the
  switcher show one of 8 drawn motifs (dial, keyhole, peaks, waves, coins, gem, sun,
  orbit) on a dark tile in one of 6 Verdigris/gold/bronze palettes, both picked by an
  FNV-1a hash of the vault id (keep the palette count and order), so every
  member sees the same picture. Preview: `flutter test tool/screens/emblem_render_test.dart`
  → `app/build/screen_preview/vault_emblems.png`.
- **Cached balance** for the switcher lives in secure storage (`ZafeSecureStore.balance`,
  `zafe_vault_<id>_balance`, removed with the vault), not in `summary.json`; writing the
  summary drops the plain-text balance older builds stored there.
- **Vault name** is the creator's (signed in the descriptor); a member can rename it
  on this device only (`core/storage/vault_name.dart`, `<vaultDir>/vault_name.txt`,
  `vaultNamesProvider`, `activeVaultNameProvider`). Show `activeVaultNameProvider`,
  not `summary.name`; background checks use `VaultName.display`. Not in backups yet.
- **Android app category**: the manifest's `android:appCategory` has no finance value
  (game/audio/video/image/social/news/maps/productivity/accessibility only), so launchers
  that group apps (Nothing) file a sideloaded APK under "Other"; a Play Store listing's
  category is most likely what puts it under Finance (unverified).
- Flows: `/send` (recipient → amount → review → "Propose payment"), `/received/:txid`
  (money received), `/proposal/:id`
  (independent check on this device, votes, approve/reject, "Collect signatures & send"),
  `/proposal/:id/send` (Vizor's transaction progress screen; the send lives in
  `ProposalsNotifier`, so leaving the screen doesn't stop it), `/activity` (all payments).
  A member who hasn't voted gets the request view (Approve/Decline) while the payment is
  open, or approved but not complete (2026-11-14: more approvals help when an approver can't
  sign any more). **Approve again** also shows when another signer approved interactively
  and no one-tap group can complete (`needs_reapproval`, `one_tap_blocked`). Cancelled or
  rejected payments that may be signed (`maybe_signed`) and can still mine
  (`still_sendable`, from the last sync's `ChainView`) offer **Make it unsendable**; the
  cancel confirm says the next payment spends their funds. Declining after this phone's
  signature is out fails with "Your signature is already out" (`AlreadySigned`), nothing
  logged. A new payment spends a note of each signed cancelled, declined or dropped one
  (an extra action each, in the fee shown at review). A signed cancelled or declined
  payment whose transaction mined anyway shows as **Sent anyway** ("It was signed before it
  was cancelled"), from the last sync's spends (`spend_watch::sent_anyway`).
  Home polls every 15 s (60 s while the live watch is connected: `services/live_vault_watch.dart`,
  `docs/tracker.md` "Live activity"):
  proposals refresh + answering signing requests, then wallet sync.
  Wallet DB access is serialized by `wallet_lock()` in the bridge.
- **Received payments** (`wallet::VaultWallet::received_payments`, bridge
  `api/received.rs` `list_received`, `providers/received_provider.dart`): `WalletDb`
  doesn't expose its connection, so it opens a second **read-only** rusqlite connection
  (path kept on `VaultWallet`) and queries the `v_received_outputs` /
  `v_received_output_spends` views: non-change outputs of transactions that spend no
  vault note, `tx_index = 0` = coinbase, block time from `blocks`. Must run under
  `wallet_lock()`. The provider reloads whenever the active vault's `Balance` changes
  (every sync bumps the height). Activity rows are `ActivityItem`s
  (`features/proposals/activity_feed.dart`, `mergeActivity`): pending receipts first,
  then by time. Notification payload
  `vaultId:rx:<txid>` opens `/received/<txid>`.
- **Pending receipts: the mempool watch** (`zafe_core::mempool::watch`, bridge
  `api/mempool.rs`, app `providers/mempool_watch_{policy,provider}.dart`). Block sync
  never sees unmined transactions, so while the app is in the foreground the watch reads
  lightwalletd's `GetMempoolStream` (whole mempool, never a txid lookup), parses each tx
  at tip + 1, trial-decrypts it with the vault UFVK **without touching the DB**, and only
  for vault transactions calls `store` on a blocking thread, which takes `wallet_lock()`,
  opens the wallet with its key (`VaultWallet::open`, encrypted path) and runs
  `store_mempool_tx` (`decrypt_and_store_transaction`, mined height `None`). The lock is
  never held while waiting on the stream. lightwalletd closes the stream at every block:
  reconnect after 1 s; real errors back off 1, 2, 4 ... 30 s (reset once a stream
  delivers). Handled txids are remembered (bounded) since each reconnect resends the
  mempool; a failed store is not, so it is retried after the next block. Lifecycle: one
  watch per process. `begin_mempool_watch()` (sync) returns an id and makes older ids
  stale; `watch_mempool(id, ...)` spawns on the bridge runtime, returns at once and runs
  while its id is current (cancel polled every 100 ms, also mid-connect/read/sleep);
  `stop_mempool_watch()` (sync) bumps the id. The app takes the id **before** its awaits,
  so a stop during setup can't be lost. Events: `Connected`, `Stored { txid }` (the app
  reloads `receivedProvider`), `StoreFailed`, `Disconnected { retry_in_secs }`, `Failed`
  (setup error; the stream then closes). `MempoolWatchController` keeps one watch matching
  `mempoolWatchTarget(foreground, activeId, synced = balance != null, lightwalletdUrl)`
  and restarts one that ended by itself after 10 s; `ZafeApp` keeps the provider alive.
  Foreground = `resumed`/`inactive`/unknown. Background checks don't watch (they sync).
  `ReceivedNotifier.refresh` now queues one more read if called while loading.
  **The balance counts it too**: `get_wallet_summary` already includes unmined receipts (no
  mined height = pending spendability), but only once a sync recomputes it, and with no new
  block the poll skips the sync: a `Stored` event marks the wallet dirty and syncs (2026-10-22).
  Don't add unmined receipts on top of the summary: tried in 0.1.20, it counted them twice.
- `VaultWallet::create` does all network calls **before** creating the DB file; the bridge
  also deletes a DB with no account (`VaultWallet::exists`). Previously the first sync with
  lightwalletd down left an empty DB that failed forever ("expected one account, found 0").
- Vizor's `AppButton` used an onTapUp-only detector (no semantics tap action); Zafe wraps
  it in `MergeSemantics(Semantics(button, enabled, onTap, Focus(...)))`. `Focus` must stay
  **inside** the merge (outside, it adds an unlabeled focusable node and the label reads
  as a separate node); `test/app_button_semantics_test.dart` guards it. Use
  `expand: true` inside `Expanded` rows.
- **Seat moves / share repair** (spec §10.1, §10.4.2; `zafe_core::repair`): a signer who
  lost their phone and has no backup gets their seat moved to a new phone. Membership is
  now **dynamic**: `VaultState.descriptor` is the *current* membership (seat moves applied),
  not the signed original; `node::load_log` checks the `Created` entry against its own
  descriptor and every later entry against the membership as of that entry (so the
  creator can be replaced). Anything membership-related must use the replayed state
  (`members_by_pk(state)`, `frost_id_of(&state.descriptor, ..)`), never
  `material.descriptor` (which the app refreshes from `ProposalList.updated_material`, and
  `load_state` only compares on group key + UFVK). Flow: new phone shows a recovery code
  (`RecoveryRequest`); each approving co-signer runs the **safety words** check with it
  (below), then logs `ReplaceApproval` (from event version 12 the signature is over
  `relay::SeatMoveApproval` with the seat's round, reused for the relay); at t the move is
  **pending** (2026-11-13): the old key keeps the seat, the old phone gets a push and a
  **Keep my seat** card (Needs you; also asked before any `confirmUnlock` action while
  pending, `checkSeat`), and each helper waits 72 h from its own first sighting before
  `RepairHelped`; the seat switches on the last helper's (votes/shares/groups/name re-keyed;
  interactive approvals voided; pool + backup attestation dropped). The relay adds the new
  key as pending on `/v1/mailbox/replace-labelled` with t signatures (t recorded by the
  creator via `/v1/mailbox/threshold`, called by `node::create_vault`; 0 = can't move) and
  swaps keys on t `/v1/seat/finish` signatures; Signers shows `PendingSeatCard` (countdown by
  this phone's clock, `ProposalList.pending_seat_moves`); second-round approvers see
  `seat_keeps` ("the old phone said it still has this seat on <date>"). Bridge tests set the
  wait with `rust_lib_zafe::testing::set_seat_move_wait`;
  `repair::help_repairs` (run by the bridge's `list_proposals`, CLI `zafe seat repair`)
  does the first t approvers' RTS rounds (own deltas saved in `<state>/repair/<index>.delta`
  before sending, `.done` after the sigma); `repair::try_recover` (bridge `check_recovery`,
  CLI `zafe recover --wait`) finds the vault via `/v1/mailboxes`, reads the log with a
  helper's log key, requires every helper's sigma with identical vault data, and checks
  the verifying share, group key and UFVK. `load_state` boxes `load_log` (an unboxed future
  overflowed rustc's query depth in `send_with_progress`). App: Welcome → "I'm already
  in a vault" → "No, ask my co-signers" (`/recover`; "Yes, restore it" opens `/restore`, pending identity in secure storage
  `zafe_recovery_identity`; once done the member must confirm the vault address's last 8
  characters with a co-signer (`VaultCheckBody`), because the new phone can't know which
  vault to expect and a dishonest relay could present one of its own; then
  `addRestoredVault` and `/backup-prompt`); Signers tab →
  "Replace a lost phone" (`/replace-signer`, extra `(oldKey, code)` for a pending move) and
  `SeatMoveCard`s. Tests: `crates/zafe-core/tests/repair.rs` (creator replaced, same share,
  signs with a co-signer), `tests/vault.rs` replay rules, `app/rust/tests/repair_bridge.rs`
  (bridge calls, no Docker). Preview: `flutter test tool/screens/repair_render_test.dart`.
  Stalled repairs: `Replacement { helpers, attempt, done }`; any non-helper member can
  `repair::retry_repair` (bridge `retry_repair`, CLI `zafe seat retry`, Signers tab
  `RepairCard` "Help instead of X") to start attempt + 1 with itself in a helper's place;
  helper state files are `<index>-<attempt>.{delta,done}`; the new phone logs `RepairDone`
  from the bridge's `list_proposals` (CLI `zafe recover`), and `ProposalList.repairs` lists
  unfinished ones. QR: `/scan-recovery` (`ScanRecoveryScreen`) from the Replace screen.
  Notifications: pending moves are announced once (`mv:<old>:<new>` keys + `mv:*` marker in
  `seen.json`; not to the old key or members who approved; tap opens Signers), and
  background checks save `updatedMaterial`. Live-tested on the emulator
  2026-10-01 both ways (app as helper, app as the new phone) with CLI members
  (`zafe recover`, `zafe seat words|approve|repair`). Tips: `/recover` is a SecureScreen
  (screenshots are black: read it with `agent-device snapshot`); the code is not shown as
  text, so "Copy code", then paste it into Join's field to read it.
- **Seat recovery safety words** (2026-10-15, audit M2; replaced an 8-digit code of the new
  keys, which a swapped recovery code could match in seconds; one check per co-signer since
  2026-11-13, security review rule 1): announce, commit, challenge, reveal through the relay
  (`POST /v1/seat-check/put|read`, `RecoveryPut { subject, cosigner, kind, value }` signed;
  the old `/v1/recovery/*` routes are gone, `RELAY_DB` 5 remade `recovery_values` keyed per
  (subject, co-signer, kind); first value per slot stays, no cap per new phone, a
  co-signer's announce and challenge take a `creates_per_ip` token, the new phone's commit
  and reveal need that co-signer's announce; pruned after 7 days; the relay stores the
  canonical signed bytes, clients verify signer and role). The new phone
  (`repair::recovery_checks`, run by the bridge's `check_recovery` poll) commits to a secret
  per announced co-signer (signature over its key), reveals it to that co-signer once it
  challenged, and lists the words per co-signer key (`RecoveryProgress.checks`, until done).
  Before revealing to a co-signer it pins that co-signer's commitment and challenge
  (`ZafePaths.recoveryDir`, one sealed file per (identity, co-signer), deleted on save,
  reject and Start over); words are only over the pin, a row whose challenge changes is
  dropped. The person taps **Words match** on a row; the keys are kept in `ZafeSecureStore`
  (`readRecoveryConfirmed`, dropped with the identity and on Start over) and passed as
  `check_recovery(confirmed)`: `try_recover` takes a vault only through one of them. A
  co-signer (`repair::new_phone_words`, bridge `new_phone_words`, polled by the Replace
  screen) announces, challenges with a value derived from a signature over (subject,
  commitment), refuses a commitment that changed after it challenged, checks the reveal and
  returns 4 words (`sas::recovery_words`). `approve_replacement` takes the confirmed words
  and recomputes them (reading them and the log at once). The new phone's `/recover` screen
  checks every 2 s: co-signers wait on it. Every secret is signature-derived (nothing
  stored). Every approver does its own check, also when approving from the log's pending
  move. CLI: `zafe seat words <code>` then `zafe seat approve <old> <code> --words "..."`;
  `zafe recover --confirm <co-signer key>` prints the words as they arrive. An older relay
  answers 404 → "the relay doesn't support safe seat recovery yet".
- **Repair restarts** (2026-11-13, event version 11): "Help instead of …" logs a
  `RepairRetry` that only counts once every helper it names logged the same list; the other
  helpers see "X offers to help instead of Y" with **Agree** on the Signers card
  (`RepairInfo.restarts`, bridge `retry_repair(stalled, taker)`, CLI `zafe seat retry
  <move> <stalled> [--taker <key>]`).
- **Backup health** (spec §12.2): `VaultEvent::BackupVerified { epoch, at }` (only for the
  current descriptor epoch; latest per member in `VaultState.backups`), written by
  `node::attest_backup` (once per epoch; bridge `attest_backup`, CLI `zafe backup`).
  `export_vault_backup` decrypts the backup it just made before returning it. The app
  sets the local `summary.json` `backedUp` only once the file was shared (share result
  not `dismissed`; `unavailable` counts) or the text copied, and `ProposalsNotifier`
  attests whenever `backedUp` is set but the log's `ProposalList.backed_up` lacks this
  member (covers exports, restores and devices backed up before attestations; once per
  vault per session). Signers tab: `BackupHealthCard` + `BackupLabel` per row (preview
  in `tool/screens/protection_render_test.dart`).
- **Signer names** (`core/storage/member_names.dart`, `names.json` per vault) travel as
  `Vec<SignerName>` (`api/names.rs`) to `export_vault_backup` / `export_history_csv`
  and back from `import_vault_backup`. Background checks read `names.json` themselves
  (`MemberNames.read`, no providers in that isolate) and pass `names:` in `VaultFacts`.
- **Shared names**: each member can also name *themselves* in the log
  (`VaultEvent::Name`, `node::set_name`, bridge `set_my_name`; only the author, trimmed,
  ≤ 32 chars, no control chars, empty clears). `ProposalList.shared_names` carries them,
  minus any that could pass for someone else (`plain_name`: only letters, digits, single
  spaces and `- ' ’ &`, not "You", no duplicates; the "Your name" fields take only those,
  `MemberNames.ownName`). `signerNamesProvider` is a `SignerNames` (labels and claims
  apart): this phone's label wins and shows alone; a claim always shows with the short
  key (`memberLabel`, "Bob (97c9ce...123e)"), and one that folds equal to another key's
  label is dropped. Text holding a member label is never cut (`RequestCard` who/by), so
  the key stays in view; `SignerRow` shows the name alone with the key under it (security
  review 2026-11, N1). Tiles stay key-derived. "Your name" is the
  sheet behind your own row on the Signers tab; the CLI has `zafe name`.
- **Name in setup** (2026-10-16): Create and Join take "Your name" (`core/storage/my_name.dart`, last one
  in prefs `zafe_last_my_name` prefills); it can't be published before the vault exists (a `Name` is a log
  entry), so it waits in `<vaultDir>/my_name_pending.txt` and `ProposalsNotifier._publishPendingName` sends it
  on the first refresh with material, unless a shared name for this member exists already.
- **CSV recipients import** (`features/send/recipients_csv.dart`): pure parser with the
  bridge validators injected (`checkAddress` for `kZafeNetwork`, `parseZec`,
  `memoLength`), so it's unit-tested without Rust. All-or-nothing.
- **Viewing key** (`/viewing-key`, in `inVault`, SecureScreen): bridge
  `vault_viewing_key(material)` derives the UFVK and refuses if it differs from the
  descriptor's `ufvk` (`Verification`).
- Pushed-page titles are 22 px (`AppTypography.heading`) and left-aligned (room for ~20
  characters); keep them short.
- **An icon leading a row of text** goes in `core/widgets/line_icon.dart` `LineIcon(size:, line: <first line's
  style>)`: it centres the icon on the first line (scaled with text size). A bare `AppIcon` in a
  `CrossAxisAlignment.start` row sits low next to a card title (2026-10-22, all ten cards moved).
- **Copy and layout rules (user, 2026-10-16)**: minimal text: delete lines that restate the screen,
  show exact values (bridge `estimate_fee`, never "at least"), explanations only in help sheets.
  Check UI on a 360x640 phone at 1.0 and 2.0x text (`adb shell wm size 720x1280; wm density 320;
  settings put system font_scale 2.0`, reset after) and run `flutter test
  tool/screens/size_sweep_test.dart` (fails on any overflow); test proposer **and** approver flows.
  No dead ends: "Sent!" returns Home by itself (`kSentHoldTime`), reject/cancel/non-final approve
  go back; Tx IDs open ZecBlock (`core/config/block_explorer.dart`).
- **Actions and feedback (2026-10-16, polish pass)**: a tap that takes a moment or can fail
  uses `core/widgets/action_button.dart` `ActionButton` (spinner inside, optional
  `busyLabel`, `doneLabel` check, shake + inline error via `zafeErrorMessage`; throw
  `ActionCancelled` to back out silently, `UserFacingError` for app-made messages). **There
  are no toasts** (the widget was deleted 2026-10-16): the screen change or the button is the
  feedback; `CopyButton`/`TxIdRow` turn their icon into a check. Events not caused by a tap (a
  payment link expired, sync moved server, a history export failed) go to `appNoticesProvider`,
  shown as dismissible cards by `AppNoticeCards` on Home, Welcome and Activity. Unlock failures
  are shown by the system prompt itself. Switches use
  `AppSwitch` (with `busy`), small exclusive choices `AppSegmented` (icons). Buttons press
  to 96% (`AppButton`). Payments that need your vote open as a request
  (`PaymentRequestView`, Approve/Decline pinned; the request stays on screen through
  "Approved" while it leaves: `_holdRequest`). Auto-send is always on (the toggle is gone;
  `SendPrefill` has no `autoSend`). Confirmations (`showAppConfirm`) only for what can't be
  undone (remove vault, cancel payment, abandon setup); Tor is a row switch, theme inline,
  backup "Later" just leaves.
- **The proposer approves when proposing** (2026-10-16, user's call after the testnet dry run, as Safe does):
  `send_screen._propose` runs bridge `propose_and_approve` under one unlock ("Propose and approve this payment"):
  `node::propose_loaded` then `node::approve_after_propose` with the log state the proposal left (2026-10-17, one
  log read fewer), returning the proposal list so the page opens at once; a failed approval comes back as
  `approve_error` and leaves the payment open for this member's approval (the request page then says "You proposed
  sending"). Proposing reads lightwalletd's tip and branch in one `GetLightdInfo` (`tip_on_current_branch`)
  alongside the log, before the wallet lock (`propose_inner`). Before, the proposer's own payment came back as a request with Approve/Decline. The CLI still
  proposes and approves separately.
- **Needs you** (Home, 2026-10-16, `features/home/needs_you.dart`): payments where `needsMyAction`
  (`proposal_status.dart`; the same rule counts notifications), seat moves this member can approve
  and relay moves to follow (`moveRequest`), as `RequestCard`s (amount first with a gold ticker, then
  who and the message; a tonal full-width button naming the decision: "Approve or decline" opens the
  request, never approves from Home since the card lacks the address; "Send now" sends after the
  unlock; "Compare safety words" for seat moves). The cards sit above every notice except "Money left
  without approval", and requests they show leave Recent activity. They live in an
  `AnimatedKeyedColumn` (cards grow in and collapse out, 250 ms); from 3 requests they stack
  (`_FanStack`: the first card in full, two edges under it, "N waiting"); tapping the top card or the
  edges fans them out (300 ms), leaving for a payment folds it back. Decline is optimistic
  (`declinesProvider`: the card leaves on the tap, a failure brings it back with the reason). Test:
  `test/needs_you_stack_test.dart`. Nothing else (no badge, no "waiting for others" group): the user
  wants attention asked for only when the member must act. Tip: phone screenshots are scaled to
  900 px wide; multiply by the stated factor before `adb shell input tap`.
- **Privacy mode is app-wide** (`privacyModeProvider`, persisted in prefs, read in the
  bootstrap): every amount goes through `amountWithTicker(text, hide:)`. Vizor's
  `hideAmountIfPrivacyMode` only appends the unit to the *mask*, so passing a bare amount
  drops the ticker when visible. Payment rows use a 3-star mask (Vizor's activity rows).
- **Sounds** ([sounds.md](sounds.md)): six moments rendered from ruido's glass theme (approve,
  ready, sent, received, failed, warning), silent everywhere else (user decision 2026-12-26: few
  of them). `PaymentFeedback.play(moment, sound:)` → `xyz.zafe/payment_feedback`; the haptic taps
  in `MainActivity` and `PaymentFeedback.taps` keep the sound's tempo. Setting "Sounds"
  (`paymentSoundsProvider`, `zafe_payment_sounds`, default on) mutes the sound only. iOS: no
  handler (haptics only); needs CAF/M4A copies.
- **Balance card + dollars** (2026-10-06, after Vizor): one total (pending included; what
  can't be spent yet adds one "0.001 ZEC confirming" line, and pending payments show as
  "Pending" in activity rows) and a dollar line
  `fiatText` from `zecPriceProvider`. **Mainnet builds only** (`kShowsFiat`: test coins
  have no value; Vizor does the same), so testnet/regtest never fetch a price. The price
  comes from Rust (`zafe_core::price::zec_usd`, bridge `api/price.rs`) so it follows the Tor
  policy: Tor on → `zcash_client_backend` cryptex (several exchanges, Gemini trusted, own
  isolated circuit `Purpose::Price`); off → one CoinGecko request (needs a User-Agent:
  403 without). Refresh 3 min in the foreground, last price cached 1 h in prefs
  (`zafe_zec_usd_v1`). Live tests: `price::tests::live_direct_price` and the Tor live test.
- **In-app updates** (`services/app_update.dart`, `in_app_update` 5.0.0): Android Play
  installs only; checks at launch/unlock/resume (6 h apart).
  Priority comes from the release's class (`docs/releases/<version>.md`: essential = 5,
  optional = 2; set by `release-mainnet.yml` and `play-promote.yml`, never by hand: the Console
  can't set it). Priority ≥ 4 = immediate full-screen update,
  except while a payment is sending; otherwise a background download, then a Home
  "Update ready" card whose Restart is refused mid-send. Debug/sideloaded installs get a
  Play error and nothing shows. Can only be tested end to end with a Play install
  (internal app sharing or an internal testing track).
- **Secret screens** block capture: wrap a route's page in `SecureScreen`
  (`core/platform/secure_screen.dart`, counted) → `xyz.zafe/secure_screen` `setSecure`
  in `MainActivity.kt` (`FLAG_SECURE`; screenshots and recordings come out black). The
  list (`app.dart`): `/join`, `/setup` (invite, safety words), `/export`, `/restore`
  (backup), `/recover`, `/scan-recovery` (recovery code), `/replace-signer` (the seat
  move's safety words), `/scan-invite` (the camera shows an invite), `/viewing-key`. Not
  secret, so capture stays on: balances, payments, receive addresses, seat and move links
  (relay + mailbox only). `xyz.zafe/haptics` and `modal_corners` have no
  Android handler (Dart swallows `MissingPluginException`). Check with `adb shell dumpsys window windows | grep SECURE`.
- **Settings** (`/settings` tab; groups in "Settings and sheets" above; font licences and
  `NOTICE` registered in `main.dart` for the licenses page). Other vaults live in **Manage
  vaults** (`/vaults`, `features/vaults/manage_vaults_screen.dart`, opened from the vault sheet
  `showVaultSwitcher`); each vault's ⋯ is an `AppMenu` (`vault_actions.dart` `VaultActionsMenu`):
  Rename, Back up, Viewing key, Remove (switching to that vault first where needed).
  "How it's protected" is only in Settings under the vault's name (`/vault-protection`, `VaultProtectionBody` takes plain data;
  preview `flutter test tool/screens/protection_render_test.dart`): the approval rule, full
  view access, what losing too many keys means, and the post-quantum caveat (spec §2.3).
- **Sync failures** (`core/errors/sync_failure.dart`, pure, `test/sync_failure_test.dart`):
  `homeSyncFailure(syncError:, relayError:)` combines the last wallet sync error
  (`VaultState.syncError`, kept while the next attempt runs so the label doesn't flicker)
  and the last vault refresh error (`ProposalsState.error`) into a `SyncFailureKind`
  (both unreachable = offline). Home's top-nav status shows `statusLabel`; tapping it
  (`MobileTopNav.onSyncTap`) opens the Status screen (`/status`,
  `features/home/sync_status_screen.dart`; the error detail goes to the diagnostic report,
  not the screen). Last sync time
  is `VaultState.syncedAt` / `summary.json` `syncedAt` (also written by background
  checks). Classification is typed end to end: `zafe_core::net::NetFailure` reads error
  **types** (rustls error inside `io::Error::get_ref`, `io::ErrorKind::TimedOut`,
  `tonic::TimeoutExpired`/`Cancelled`, reqwest `is_timeout`, non-transport gRPC codes =
  `Server`) into `WalletError::Remote { failure }` / `RelayClientError::Transport
  { failure }`; `wallet::check_server` (run by `sync_vault`) turns `GetLightdInfo` into
  `WrongNetwork` (mainnet vs not only: test networks report names inconsistently) or
  `ServerBehind` (tip + 3 < wallet's known chain tip). Creating and joining a
  vault ask no Zcash server, so a dead one first shows on Home: `SyncFailure.needsAnotherZcashServer` names
  it and offers another, on phone and computer (`test/zcash_server_down_test.dart`). The bridge maps them to
  `ZafeErrorKind::{Network, Tls, NetworkTimeout, ServerBehind, WrongNetwork,
  WalletDatabase}` plus `ZafeError.endpoint` (`Relay`/`Lightwalletd`/`None`). The relay
  client now has a 10 s connect / 60 s request timeout (it had none).
- **Sync status animation** (2026-10-12): the shimmer + breathing glow in `MobileTopNav` is Vizor's
  widget, but it ran an `AnimationController` (a frame per vsync, ~120/s on a 120 Hz phone) for the
  whole sync. Profiled with `flutter run --profile`/`flutter attach` + the VM-service timeline on a
  Nothing phone: every frame costs ~5 ms of raster time (Impeller re-encodes the whole screen), so a
  continuous animation held the raster thread at 70-78% of a core. Bisecting the Home scene (vault
  card, tab-bar backdrop blur, scroll fade) showed **no single widget is the cost**: with all three
  hidden a frame still cost 3.3 ms, and the shimmer/glow added only ~1 ms. So the fix is the frame
  rate, not the widget: a `Timer` steps the sweep and glow every 60 ms (~16/s,
  `_SyncStatusMotion.frameInterval`), no ticker, so the engine draws ~16 frames/s: raster ~15% of a
  core (measured), no cap needed. Any new indeterminate animation should do the same (or be short):
  Impeller has no partial repaint, so anything that animates redraws the whole screen. Tests:
  `test/mobile_top_nav_motion_test.dart` (no frame scheduled between ticks). **First-sync stall**
  (separate cause): see the wallet-key note under "Wallet DB is encrypted"; the steps before the Rust
  call time out in 45 s and a slow/stuck sync is recorded in the report as `slow-sync` / `sync` entries.
- **Sync status**: Home's status line reads "First sync..." while a vault's first sync on
  this device runs (`VaultState.firstSync`: no saved sync time), "Syncing...", then
  "Synced" (green); a failure that isn't transient shows its label in orange. The Status screen's title says
  "First sync" / "Syncing" / "Vault in sync". While "Use Tor" is on, the status line and
  its glow are Tor's purple (`AppSyncColors.torText/torGlow`), unless Tor failed (orange). Settings'
  version comes from `--dart-define=ZAFE_VERSION` (both release workflows pass it).
- **Secure storage plugin** (2026-10-12): `flutter_secure_storage` 11.2.0 (was 10.3.4; we have used the 10.x
  default ciphers since the first commit, so no data used the algorithms v11 dropped). Why: 10.x probed
  for old `EncryptedSharedPreferences` data on its first call in every engine (the "migrated" flag is only
  set after a real migration), which threw "decryption failed" at each start (logged by the plugin, then it
  fell back to the normal path), once per engine (app + background), on the one handler thread every storage
  call queues behind; v11 removed that backend. Upgrade needed `file_picker` 13.1.0 and `share_plus` 13.3.1
  (the plugin's Windows part needs `win32` ^6; a `win32` override breaks `flutter test`, which compiles
  `file_picker`'s Windows code on the host). `file_picker` 13: `FilePicker.pickFile()` +
  `PlatformFile.readAsBytes()` replace `pickFiles(withData: true)`. **Verified on a phone**: an app on
  10.3.4 holding a vault was updated in place (same signing key) to 11.2.0: same vault, address and signer
  key, zero `FlutterSecureStorage` errors, then a new vault (write path, keygen, first sync) worked. Repeat
  that in-place test whenever the plugin changes: it guards the key shares.
- **Deleting a key** (2026-12-26): stages are unfinished, may exist (this device signed), finished, unsaved (the
  vault is made but its material couldn't be saved) and linked. A person told about one stage deletes only that
  stage or an earlier one. Deleting a signed setup looks at the server once more (20 s); with no answer nothing
  is deleted and a second question offers **Delete anyway**. A join with confirmed words counts as unfinished:
  the vault can't move money to its new address until the joiner reports a saved backup (`join::join_ready`).
  Android's plugin defaults to `resetOnError: true`, which deletes the value (or all of them) when a read
  fails; it is off, so a failed read at launch shows "Can't open your saved keys" instead: open again,
  restart, and reinstall only with a backup of every vault.
- **A missing key replaces nothing** (2026-12-26): `flutter_secure_storage` is a patched copy of 11.2.0 in
  `app/third_party`. Android's Keystore answers "no such key" when it failed to look
  (`AndroidKeyStoreSpi.getKeyMetadata`), and the plugin then made a new pair over the old one, whatever
  `resetOnError` said ([#1298](https://github.com/juliansteenbakker/flutter_secure_storage/issues/1298)). The
  patch (`StoredKeyGuard`, called in `KeyCipherImplementationRSAOAEP` and `StorageCipherImplementationGCM`): a
  private key that anything is stored with stays, whatever the certificate says (with nothing stored, a pair
  without a certificate is made again: it can't wrap); with no private key, a new pair or storage key is
  made only while nothing is stored, else the read fails and the next one asks again. The algorithm markers
  don't count as stored: the plugin writes them before the first key, so a first launch cut short would
  never open. `scripts/keystore-test.sh` (CI) runs the plugin's own Java on a plain JVM against a fake
  Keystore (`app/keystore_test`); give it the path of an unpatched copy to see it fail.
  **Verified on the emulator** (API 35, debug builds, 0afd4e55 over 358cffca): updated in place, the vault, its
  address, every stored entry and the key pair stayed the same. With one stored value damaged, or
  the Android key deleted, three launches showed "Can't open your saved keys", changed no entry and made no
  new pair; the build before the patch made a new pair there and deleted every vault entry. Values written
  by plugin 10.3.4 (a test app) read the same after an update to the patched one. To delete the key without
  root: `run-as` the debug app and call `KeyStore.deleteEntry` through `app_process`.
- **Strong unlock on Android** (2026-10-15, user's decision): `local_auth` always offers
  weak (class 2) biometrics such as camera face unlock, so Android uses
  `StrongDeviceAuthenticator` (`xyz.zafe/device_auth` in `MainActivity`): `BiometricPrompt`
  with `BIOMETRIC_STRONG | DEVICE_CREDENTIAL` on Android 11+, the `KeyguardManager` PIN
  screen alone below (the two can't be combined there). Error names are local_auth's, so
  `DeviceAuth.outcomeForError` maps both; iOS keeps `LocalDeviceAuthenticator`
  (`platformAuthenticator()`). Same activity: `filterTouchesWhenObscured` on the decor
  view (overlay tapjacking), and `xyz.zafe/clipboard`: `copySecret` (invite link, viewing
  key, backup text) flags the clip sensitive and clears it after 60 s if unchanged.
  `clearShareCache` deletes `<cache>/share_plus` at launch (share_plus keeps the last
  shared file, e.g. a backup, until the next share). Memos and payment-link labels go
  through the bridge's `visible_text` (hidden/bidi characters shown as U+FFFD); "Proposed
  by" and notifications add the short key after a member's name. Release workflows now
  fail without `ZAFE_LINK_HOST` (`cash.zafe.app://` can be claimed by any app).
- **Unlock gate** (spec §14; `core/security/device_auth.dart` pure logic behind a
  `DeviceAuthenticator`, `core/security/unlock_gate.dart` `confirmUnlock(context, ref,
  reason:)`, `providers/device_lock_provider.dart`): approving, Send now / Collect
  signatures & send / Try again, proposing, exporting a backup and removing a vault call
  `if (!await confirmUnlock(...)) return;` before acting (or throw `ActionCancelled` from an
  `ActionButton` action). Rejecting doesn't. **Always required** (2026-10-16: the "Require
  unlock to approve" setting was removed; the prompt's reason text is the confirmation,
  e.g. "Approve this payment. It can't be undone."). Biometrics **or** device credential. No screen lock
  (e.g. the emulator) → the action goes ahead, with a permanent note in Settings; unknown errors fail closed. Background checks (push,
  WorkManager) answer signing requests and finish auto-sends **without** a prompt: they only
  act on approvals the owner already gave with an unlock. `local_auth` 3.x needs
  `MainActivity : FlutterFragmentActivity` (else `uiUnavailable` → every gated action is
  blocked), `USE_BIOMETRIC`, and iOS `NSFaceIDUsageDescription`.
- **App lock** (spec §14; `core/security/app_lock.dart` pure rules,
  `app_lock_gate.dart` `AppLockGate` = `MaterialApp.builder`, so the lock screen covers
  routes and sheets while the screen underneath stays mounted with input, focus
  and semantics excluded). Locks at launch when a vault exists and on resume after the
  "Lock app" delay (`zafe_app_lock`: off / immediately / 1 min default / 5 min, read in
  the bootstrap; weakening it needs an unlock). `appLockedProvider` holds the state.
  Gotcha: the device-credential prompt is another activity, so the app goes `hidden`
  behind it; `DeviceAuth.prompting` marks that so unlocking (or a `confirmUnlock`)
  doesn't lock the app again, and a cancelled prompt waits for a tap instead of
  re-prompting. No screen lock on the phone → the app unlocks (Settings warns). It is
  separate from the per-action unlock (`confirmUnlock`). Background engines are
  unaffected. **Recent apps**: `MainActivity` calls `setRecentsScreenshotEnabled(false)`
  (Android 13+; screenshots in the app still work) and below 13 sets `FLAG_SECURE` only
  between `onPause` and `onResume` (never clearing one a `SecureScreen` asked for:
  `secureRequested`). That flag doesn't hide the **live** tile Android 13+ shows for the
  running app, so `AppLockGate` also draws `PrivacyCover` whenever the lifecycle isn't
  `resumed` (never for our unlock prompt) and, when it only lost focus (`inactive`), only
  if another activity is on top (`privacyCoverFor`; `onTopResumedActivityChanged` on
  `xyz.zafe/privacy`, Android 10+). The switcher puts the launcher on top; the
  **screenshot** overlay and the notification shade take focus but leave Zafe on top
  (checked with `dumpsys activity`, API 35). Covering on focus alone put the lock tile on
  screen right after every screenshot (Flutter maps resumed + no focus to `inactive`,
  `LifecycleChannel.java`), as if capture were blocked. Rejected: Android 14's
  `registerScreenCaptureCallback` reports the capture 1.1-1.4 s after the focus loss and
  makes the system show "Zafe detected this screenshot.". The switcher's live tile keeps
  the activity `RESUMED`, so `onPause` can't tell either. Android 9 and older: cover on
  any focus loss. iOS:
  `SceneDelegate` adds a launch-screen cover on `sceneWillResignActive` (untested: iOS
  has never been built). Verified on the emulator 2026-10-04: blank recents card,
  cover gone on return. Emulator test: the
  AVD has no screen lock (the lock then opens at once); `adb shell locksettings set-pin
  1234`, unlock with `adb shell input text 1234` + `KEYCODE_ENTER`, and `locksettings
  clear --old 1234` afterwards. The PIN prompt is a secure window (black screenshots;
  read it with `agent-device snapshot`); one Back cancels it, a second leaves the app.
  Verified 2026-10-04: launch lock, cancel without re-prompt, "Immediately" without a
  relock loop, weakening asks for the PIN.
- **Payment links** (`zcash:`, ZIP 321; "Pay with Zcash" on a site or another app):
  Android intent filter + iOS `CFBundleURLSchemes`; `services/invite_links.dart` reads
  `app_links`' **string** stream (a payment link reaches Rust exactly as delivered) into
  `paymentLinks` (`features/send/payment_link.dart`, latest wins). `app.dart`'s
  `openPaymentLink` waits while locked, during keygen and on `/backup-prompt`, drops a
  link older than `kPaymentLinkTtl` (10 min, Vizor's rule: an old link must not turn
  into a payment on some later unlock) or with no ready vault (a notice), then pushes
  `/payment-request` (exempt from the vault redirect: it picks its own vault).
  `PaymentRequestScreen`: "Check who sent this" warning, full address, the link's
  `label`/`message` shown as "(not verified)" (bridge `ScannedPayment.label/message`),
  "Pay from" showing only the chosen vault, with "Change" (a sheet of every vault) when
  there are several (the user asked not to list them all on the page), the approval rule, a funds check
  (`checkFunds`: amount + `minimumFeeZat` = 1,000 × max(2, recipients), the ZIP 2009 marginal fee against the
  vault's spendable balance when synced this session, else its saved total, which can
  only prove a shortfall; a vault that's short is marked "short by X", can't be picked,
  and the default moves to one that can pay; nothing is built, so the real fee can be
  higher), and Continue
  only after "I know who sent this..." is ticked; Continue switches vault and opens
  `/send` prefilled (`SendPrefill.fromLink`: review step, or amount when the link has
  none). Proposing still takes `confirmUnlock` and t approvals. Test:
  `adb shell "am start -a android.intent.action.VIEW -d 'zcash:<ua>?amount=1&label=Shop'"`.
  Preview: `flutter test tool/screens/payment_request_render_test.dart`. Verified on the
  emulator 2026-10-04: cold start through the lock, warm link, Continue → Review
  ("PAYMENT REQUEST"). Full e2e 2026-10-04: two vaults made with CLI members (B1/C1,
  B2/C2 + the app; 15 and 5 ZEC), link for 2 ZEC, picked the non-active vault, proposed,
  app + C2 approved, interactive send (C2 `respond`), recipient +2, payer −2.0001 (fee
  10,000 zats = the shown minimum). Backing out to the launcher ends the activity, so a link still
  waiting behind the lock is gone when the app is reopened from the launcher.
- **Backups** (spec §12.2; `zafe_core::backup`, bridge `api/backup.rs`, app `features/backup/`):
  `ZAFEBAK` v3 = header (Argon2id params, salt, nonce; authenticated as AEAD data) +
  XChaCha20-Poly1305 of {identity seeds, material (with the vault's relay), invite,
  signer names, log copy}; **never nonces** (nor the wallet DB key: a restore gets a new
  key and resyncs). v1 (no names) and v2 (no log copy) still restore. Restore writes the names to `names.json` (cleaned with `MemberNames.clean`,
  non-hex keys dropped) before the vault becomes active. Import checks
  the identity is a vault member and refuses KDF params below 64 MiB / 3 passes (or absurdly
  high). Text form `zafe-backup-v1:` + base64url. Passphrase: since 2026-10-16 the app
  always generates it (12 BIP-39 words, 128 bits; `ExportScreen`, words shown once, "Copy words" through
  `copySecret`) and the member types 3 random words back before export (the old "Suggest" filled both fields,
  so nothing checked the words were saved). Restore takes the words or an old typed passphrase. A typed one passes
  `backup::check_passphrase`: 12 list words with at least 10 different ones and not in list order, or `zxcvbn` 4 with
  and without its spaces; the computer's password uses the same check when it is chosen (never to open a store), trying the input exactly, then trimmed/lowercased/single-spaced. The app prompts right after key generation
  (`/backup-prompt`) and shows a Home reminder **once the vault holds money** until `summary.json` has `backedUp` (an empty
  vault leaves it to the Signers tab's backup card, which has "Back up now" while this phone has none; 2026-10-22)
  (set by export, and by restoring). CLI: `zafe backup --passphrase …` prints the text form.
  Testing tip: this emulator has no shell clipboard; paste into a field (e.g. Settings
  search) and read it with `agent-device get text @ref` (snapshots truncate long values).
- **Multiple vaults**: `ZafeSecureStore` keeps each vault's identity, invite and material
  under `zafe_vault_<vaultId>_*`, listed in `zafe_vaults`; the active vault id is in prefs
  (`zafe_active_vault`). Each vault gets a **fresh member identity** (the relay can't link
  memberships). Per-vault files live in `ZafePaths.vaultDir(id)`: `signing/` (pass
  `await paths.stateDir(id)` to Rust), `told.json`, `summary.json` (switcher's balance and
  pending count, written by the app and background checks). Wallet DBs stay
  `vault-<id>.sqlite` in the support dir. `VaultState` exposes the **active** vault
  through the old getters (`identity`, `material`, `hasVault`...); `ProposalsNotifier`
  rebuilds when `activeId` changes. The pre-multi-vault layout is migrated in
  `VaultBootstrap.load()`. Notification payloads are `vaultId:item`; a tap switches
  vaults first. The switcher opens from the vault name on home.
- **Notifications** (`lib/src/notifications/`): the relay pushes every other member on
  each log append (content-free; FCM data message, high priority, one collapse key). A push,
  the 15-minute WorkManager task, or a one-off check a minute after the app is backgrounded
  all run `checkVaultAndNotify()`. The first read of a vault syncs it, and a sync sends every
  payment that is due, so nothing may run before it or stop it. `planNotices()`
  (`notices.dart`, pure) turns what was read into post, quiet replace and remove, against
  `told.json` in the vault's folder: every step of every item already told or seen
  (`ToldStore`, a file lock shared by app and background). The app records what it shows
  only while in view **and unlocked** (`seen.dart`); on unlock it records what is already
  loaded. A phone posts `Notice.locked`, never `full`: `flutter_local_notifications` has no
  public version, and Android shows a private one in full where the owner allows it.
  When the history can't be read, the check tells money that left (`NoticeKind.left`), never whether it was
  approved: spends the saved copy doesn't know, or the chain alone (`moneyOutOnChain`) without a copy; a check that can read it records the same
  txids quietly (`spentTxids`), so only new ones are told. `FailedChecks` (`failed_checks.json` in the
  vault's folder) counts days of failed checks while something answered; after 3, `NoticeKind.unchecked`. A balance
  proves nothing (it loads from the copy): the open app resets the count only after the log itself was
  read, in view (`ProposalsNotifier`).
  Table and reasons: `ui3/DESIGN.md` 5.8. A tap goes through `routeOfNotice`.
  A signer change's room is a mailbox of its own: signers register for its pushes from the
  background check (`registerChangeRooms`), the newcomer from the join screen, and both
  register again after the vault switches.
  One check at a time (`notifications/check_lock.dart`, files shared across isolates): a check
  that finds one running leaves `check.again` and the running one repeats (at most 4 runs).
  Before 2026-10-22 it was dropped: a proposal pushed seconds after another vault's activity
  got no notification or switcher dot until the 15-minute task (seen in the 0.1.18 dry run).
  Same rule in the app: never drop a request because work is running. Wallet sync goes through
  `core/async/coalesced_run.dart` (`CoalescedRun`: calls meanwhile = one more run, forced if any
  asked); proposals use `refreshSoon` (queues) or `refreshFresh` (waits, then runs) after a change
  of this device (Tor, server, backup, a finished send), never the plain `refresh()`, which returns
  while one is running.
- **Notification icon**: `res/drawable/ic_notification.xml`, a vector of the icon's Seam mark
  written by `scripts/brand/brand.py` (`write_notification_icon`); Android uses only
  its alpha, so a full-colour launcher icon shows as a filled square. Used by
  `flutter_local_notifications` (init + `icon:`, tinted `#00736C`, also `@color/zafe_notification`) and as FCM's
  `default_notification_icon`. `res/raw/keep.xml` keeps it through release resource
  shrinking (Dart refers to it by name only).
- **FCM is opt-in per build**: drop the Firebase project's `google-services.json` into
  `app/android/app/` (gitignored) and the Gradle plugin applies itself; without it the app
  builds and relies on background checks. Relay: `ZAFE_FCM_SERVICE_ACCOUNT=<key.json>`
  (never commit it). APNs isn't implemented yet (iOS).
- **Firebase project `zafe-18c4d`** has only the old app so far; `cash.zafe.app` and `cash.zafe.app.testnet`
  have to be added ([releasing.md](releasing.md#only-the-owner-can-do)). Old Android apps `xyz.zafe.zafe`
  (`1:303423821426:android:deff491a8e80f394ea14eb`) and the testnet app
  `xyz.zafe.zafe.testnet` (`1:303423821426:android:8a429ba817be26f5ea14eb`, added
  2026-10-06); one `google-services.json` lists both. Regenerate the app config with
  `npx -y firebase-tools@latest apps:sdkconfig ANDROID <app id> --project zafe-18c4d --out
  app/android/app/google-services.json`. The relay key (the project's Firebase Admin SDK service
  account) lives at `~/.config/zafe/fcm-service-account.json` (0600, outside the repo); it was created
  through the IAM API with the Firebase CLI login token (the CLI has no command for it).
  The CLI login in a non-interactive shell is two steps: `login --no-localhost`, then
  `login <code>`.
- **FCM on the emulator is slow** (~2 min from send to delivery on `google_apis`), so
  don't conclude "not delivered" too early: check `adb logcat | grep FLTFireMsg`. The
  relay logs `push: sent` at debug level (`RUST_LOG=zafe_relay=debug`).
- **Invites** (`features/onboarding/invite_link.dart`, pure and unit-tested): raw form
  `zafe-invite-v5:<hex postcard>` (URL-safe and under 400 chars, asserted in
  `node::tests`), link
  form `cash.zafe.app://invite?invite=<raw>` (testnet `cash.zafe.app.testnet`), or `https://<ZAFE_LINK_HOST>/invite#<raw>` when the build
  has the dart-define (invite in the **fragment**, so the landing site's server never sees
  it; only that exact host, port 443, no query). Both forms are always accepted; the https
  one only for the configured host. **Never default `ZAFE_LINK_HOST` to a domain we don't
  control**: that site's page script could read every invite. The setup QR and "Share link" carry the link; Join
  accepts either (typed, pasted inside a message, or scanned on `/scan-invite`). **An
  invite is a bearer credential until membership is locked**: its `join_token` lets anyone
  take an empty seat until it expires or setup locks (it can't spend or see funds; the
  member list and the safety words catch an intruder). Copy says to share it only with
  co-signers over a trusted channel. Links never join by themselves: they open Join
  prefilled, and the safety words follow.
- **One open Zafe**: `MainActivity` is `singleTask`. With `singleTop`, a link tapped inside a
  chat app (a `URLSpan` starts it without `NEW_TASK`) opened a second `MainActivity` in the
  chat's task: two Flutter engines in one process, each with its own idea of the vault
  (seen on the emulator, 2026-12-26; `adb am start` always adds `NEW_TASK`, so it never
  shows this). Pinned by `test/android_manifest_test.dart`.
- **An unlock always answers** (`MainActivity.unlock`): `BiometricPrompt.authenticate` returns with no
  callback once the activity's state is saved (screen off while Zafe starts), which left **Unlock** dead
  until a restart. That case answers `systemCanceled`, and `AppLockGate` asks once Zafe is in front.
- **Emulator, second user**: `am switch-user` from an unlocked user 0 crashes Android ("Keyguard is not
  shown in 20000 ms"). Turn the screen off and on first (`input keyevent 223`, then `224`).
- **Clearing the clipboard**: Android lets only the focused app read or clear it, so a copy
  made just before leaving Zafe is cleared when Zafe is next in front
  (`MainActivity.clearWhenFocused`), and the countdown says so.
- **Deep links**: `app_links` 7.2.2, with Flutter's own deep
  linking **off** (`flutter_deeplinking_enabled` meta-data / `FlutterDeepLinkingEnabled`),
  otherwise go_router receives the link itself. **App Links**: a second, `autoVerify`
  intent filter for `https://<host>/invite`; Gradle decodes Flutter's `dart-defines` project
  property to put `ZAFE_LINK_HOST` in the `zafeLinkHost` manifest placeholder (unset →
  `links.zafe.invalid`, which matches nothing; a malformed host fails the build). Check the
  merge without a full build: `flutter build apk --config-only`, then
  `JAVA_HOME=~/android/jdk-17 android/gradlew -p android :app:processDebugMainManifest
  -Pdart-defines=<base64 of NAME=value>`. Landing site + `assetlinks.json`/AASA:
  `infra/site/` (README). iOS Associated Domains not added yet (iOS has never been built;
  the entitlement breaks signing without a team). `services/invite_links.dart` feeds
  `inviteLinks`, `moveLinks` (`/move-server`, `features/relay_move/move_link.dart`) and `paymentLinks` (its stream also delivers the launch link); `app.dart` opens
  `/welcome` + push `/join?invite=` (calling `beginAddVault` when a vault is active) and
  defers while keys are being made or on `/backup-prompt`. Test on a device with
  `adb shell "am start -a android.intent.action.VIEW -d 'cash.zafe.app://invite?invite=zafe-invite-v5:...'"`
  (quoted twice: the device shell splits it again; cold start: `adb shell am force-stop
  cash.zafe.app` first).
- **Two apps on one phone** (2026-12-26): Android gives a link that two apps verified for to the one installed
  last, without asking (AOSP `DomainVerificationService.filterToLastFirstInstalled`), but only among apps
  whose filter matches the path. So the apps claim different exact paths on the same host. Seen on Android 14 with the
  released 0.1.33 beside a debug build of this app (`pm set-app-links` stood in for the certificate). `zcash:` is claimed
  by both on purpose: Android asks. The launcher icon is the same mark on a turquoise tile
  (`#51DDD2`; `scripts/brand/brand.py` `LAUNCHER_*`); themed icons look the same, so the name tells them apart.
  Computers: no old desktop build was ever released, so `cash.zafe.Zafe*`, the installer ids and the data
  folder stay. A developer machine that ran a FROST desktop build shares that folder: clear it first.
- **Website** (`infra/site/`, Astro 7, static): a calm home page `/` (`hx-*`/`hc-*`
  classes; since 2026-10-23 four illustrated loops, each a Blender scene moving with an
  app-rendered card, `docs/site.md` §6; its only script is `loops.js`, the pause buttons),
  `/download`, `/support`, `/privacy`, the user docs under `/docs` (`src/pages/docs/`,
  page list in `src/docs/pages.ts`), the 3D story on `/showcase` (keep heavy motion off the
  home page: the user's call, a treasury product should feel sober), and the invite page
  `/join`. The site's one
  server code is the Worker (`infra/site/worker/index.js`: the iPhone waitlist in KV, the
  testnet host's `/invite`; README "The iPhone waitlist"); product truth for design work is `infra/site/PRODUCT.md`.
  **The two pages must not look alike** (round 12): home shows the app's real components on
  drawn (not 3D-rendered) scenes; the showcase has no logo intro, a fixed `light` nav (`Nav.astro`),
  a title card and a slim footer. Nav links marked `mobile` are the only ones on phones.
  Phones (2026-10-01 fixes): `body`'s `overflow-x: clip` doesn't stop the viewport
  scrolling sideways, so clip wide decorations on their section (`.lp-hero`) and check
  `scrollWidth == clientWidth` at 390 px; the viewport is `viewport-fit=cover` (Chrome
  on Android draws edge to edge) and footers pad `env(safe-area-inset-bottom)`; the 3D
  world starts phones at dpr 2 + MSAA 2 and stops adapting when a drop doesn't speed
  frames up (a 30 fps cap, not the GPU).
  **Showcase performance** (2026-10-23, measured in the user's Chrome on an Intel UHD laptop,
  1278x918 at dpr 1.25, 165 Hz, with a benchmark page that scrolls the page per variant):
  the showcase is the 3D, so it never falls back to stills (only without WebGL or if the
  module fails); a software renderer starts at the lowest level, reduced motion cuts.
  What it cost and what replaced it:
  - Phone screens were 2D canvases re-uploaded (780x1688, mipmapped) on every change:
    80-100 ms hitches all through each transition. Now `screen-shader.js` composites the
    app renders (uploaded once) and draws pushes, sheet, banners, taps, spinner and coins.
  - Live VSM shadows cost ~12 ms a frame: now baked at load (`bakeShadows`, a top-down
    lit render with shadows divided by one without; `ShadowMaterial` as an override shaded
    caster tops wrongly). Moving things cast nothing; phones/envelope get painted blobs.
  - Post-processing at the screen's dpr was the last big cost (18 vs 12 ms at dpr 1, where
    it matched no post at all). 8-bit buffers, fewer bloom levels and removing the frosted
    `backdrop-filter` cards changed nothing. Levels keep post down to dpr 1.
  - adapt(): median of ~1 s windows, target 17.5 ms, skips levels that cost the same on
    this screen; a frame cap is only assumed after two drops in a row don't help (one
    unhelpful MSAA drop once pinned the laptop at the top level at 24 fps).
  - Shaders compile (`compileAsync`, incl. the gold key material) and all textures upload
    at load; first use mid-scroll was an 80-100 ms hitch. Scroll scrub is direct (Lenis and
    the camera damping are the only smoothing); cover checks use cached ScrollTriggers.
  Headless Windows Chrome paces WebGL at ~27 fps and pauses covered windows: judge in a
  real window. Frame times quantize to vsync multiples (6.06 ms at 165 Hz).
  **Testing desktop-only CSS** (`(hover: hover) and (pointer: fine)`: the Google Play QR):
  headless Chrome reports neither, so a plain agent-browser run only sees the phone path. Use
  agent-browser >= 0.39 with `--session mouse --args
  --blink-settings=primaryHoverType=2,availableHoverTypes=2,primaryPointerType=4,availablePointerTypes=4`
  (0.32 split launch args on every comma and Chrome refused to start).
  The whole design/build/verify/ship flow is the project skill `.claude/skills/landing-page`
  (`frames.sh` + `sheet.py` capture a scroll section frame by frame into a contact sheet).
  Chose Astro over Next.js (Vizor's site) to keep a strict CSP with no inline code: the
  landing page bundles its motion (`src/scripts/story.js` → `world.js` Three.js world,
  `ui.js` pointer and text) as same-origin modules; `/invite` loads only the hand-written
  `public/assets/invite.js` (`<script is:inline src=…>`, never bundled; it's the only code
  that sees the invite). agent-browser reports no fine pointer, so check the custom
  cursor with `/showcase?pointer=fine`; the 3D world needs a few seconds after each scroll
  jump before a screenshot. agent-browser renders WebGL in software, and the page skips
  the world on software renderers (and gives up at runtime if it stays under ~20 fps at
  its lowest quality), so screenshots of the world need `/showcase?world=always`.
  Cache headers live in `public/_headers` (`/assets/...` blocks). The **static fallback** (no GPU, reduced motion, no
  JS) shows stills of the world rendered by `infra/site/stills.sh` (capture mode
  `/showcase?still`; also writes the social image `og-mainnet.png`); re-run it after changing the world
  or the story. `public/assets/boot.js` adds `html.js` before the first paint so the
  world's visitors never fetch the stills; anything only for the fallback goes under
  `:is(html:not(.js), html.stills)`.
  **SEO** (`docs/seo.md`): the public origin is one value, `site` in `astro.config.mjs`
  (`https://zafe.cash` since 2026-10-01: Cloudflare DNS; since 2026-10-29 served by
  Cloudflare Workers, www redirected to the apex by its own Worker `infra/site/www/`; mail to any `@zafe.cash` address is forwarded by Cloudflare
  Email Routing); canonical, og:url/og:image, `sitemap.xml`, `robots.txt` and
  `.well-known/security.txt` (Astro endpoints in `src/pages/`; security.txt's `Expires`
  is build + 1 year, so redeploy at least yearly) derive from it. `build.sh` validates
  only the two JSON files in `.well-known`. Registered in Google Search Console and Bing
  Webmaster Tools (DNS TXT); each production deploy submits the sitemap's URLs to
  IndexNow (`indexnow.sh`, key file `public/<key>.txt`, public by design; failures only
  warn).
  Head tags live in `Base.astro` (props `title`, `description`, `socialTitle`, `jsonLd`,
  `noindex`); social image `/assets/og-mainnet.png` (1200×630) in `config.ts`. Chat apps and X cache a link's card image by its URL, so when the picture changes, give the file a new name (it was `og.png`, which kept showing the testnet card). `/join` stays
  `noindex`, out of the sitemap and **not** disallowed in robots.txt (Google must fetch
  it to see the noindex). JSON-LD on `/` (Organization, WebSite, MobileApplication,
  FAQPage from the same `faq` array as the page) is the one inline `<script>`
  `build.sh` allows: exactly `type="application/ld+json"`, no other attribute, contents
  must parse as JSON. Raster icons + manifest: `icons.sh` (CSP has `manifest-src 'self'`).
  `astro.config.mjs` sets `inlineStylesheets: 'never'` and `build.format: 'file'`;
  `build.sh` greps the output and fails on any inline script/style/handler. Phone shots
  are the app's own renders (`tool/screens/*_render_test.dart` → `infra/site/assets.py`
  → WebP); fonts are the app's, subset to WOFF2. "Get Zafe" (`getUrl`/`getLabel` in
  `src/config.ts`) goes to `/download`. Landing copy must only claim shipped features. Look at it with agent-browser at 1280 and 390 wide, light and dark.
  **Design** follows `docs/site.md` (now laid out after vizor.cash; decisions at the top): teal only
  for the action and "needs you", gold only for amounts, Space Grotesk only at display
  sizes, real app crops and illustrations (`assets.py` CROPS; wide pillar art is padded to 5:4). The
  chain-view numbers are a real testnet transaction: never replace them with invented
  ones. Patina icons are inlined by `src/components/Icon.astro` (magenta → 38% layer).
  **Deploy**: `.github/workflows/site.yml` → Cloudflare Workers static assets
  (`infra/site/wrangler.jsonc`; `_headers`/`_redirects` read as is, clean paths from
  `html_handling`). Static requests are free and uncounted (Vercel counted each one; a
  monitor crawling every page every 46 s set off its usage alert, so we moved,
  2026-10-29). Only `run_worker_first` paths run the Worker. Cloudflare's Email Address
  Obfuscation, Rocket Loader and Bot Fight Mode must stay off: they inject scripts.
- **CI disk**: the Rust job's test binaries (arti, Halo 2, SQLCipher linked into each)
  filled the runner disk and `ld` died with `signal 7 [Bus error]`. `ci.yml` frees ~30 GB
  first and builds with `CARGO_PROFILE_DEV_DEBUG=line-tables-only`. A bus error or "No
  space left" in a link step means disk, not code.
- **Scanner**: `mobile_scanner` 7.4.2 with our own controller, so
  `features/scan/qr_scan_screen.dart` (every `/scan-*` route) handles lifecycle itself
  (stop on inactive only while running, because the permission prompt makes the app
  inactive; `start()` on resume also picks up a permission granted in Settings).
  `permission_handler` is only used for `openAppSettings()`. It bundles ML Kit's barcode
  model on Android (adds a few MB to the APK).
- Font family names in code must match `pubspec.yaml` exactly (`Space Grotesk`, `DM Sans`,
  `JetBrains Mono`); `scripts/check_typography.py` flags any other.
- `pubspec.yaml` must have a single `flutter:` key (a duplicate silently breaks FRB codegen).
- Cargokit is patched (`rust_builder/cargokit/gradle/plugin.gradle`): debug builds no longer
  add x86/x64 unless `-Pzafe.debugEmulatorAbis=true`. Build for a phone with
  `flutter build apk --debug --target-platform android-arm64` (~5 min cold).
  Stale emulator `.so` files can linger in `build/rust_lib_zafe/jniLibs`; delete them.
- **Release APKs** (`docs/releasing.md`, `.github/workflows/release.yml`): always
  `--split-per-abi` with one `--target-platform`. Plugins (ML Kit) bundle
  armeabi-v7a/x86_64 libs our Rust library lacks, so an unsplit APK installs on those
  devices and crashes (`libflutter.so is for EM_AARCH64`), and Flutter's Gradle plugin
  clears any `buildTypes.*.ndk.abiFilters` you set. Signing reads `android/key.properties`
  (gitignored); without it release builds use the debug key.

## Device testing and toolchain

- **Desktop builds under WSLg** (2026-12-09): `app/desktop/use-desktop-deps.sh on`, then
  `flutter build linux --release --dart-define=ZAFE_NETWORK=test
  --dart-define=ZAFE_RELAY_URL=https://testnet.relay.zafe.cash
  --dart-define=ZAFE_LINK_HOST=testnet.zafe.cash` (needs CI's apt list: `libgtk-3-dev`
  and friends, `.github/workflows/desktop-build.yml`); `use-desktop-deps.sh off` before
  any commit or Android build, then `git checkout -- app/pubspec.lock` (turning the
  overrides off re-resolves Firebase to newer versions). Launch with `GALLIUM_DRIVER=d3d12
  MESA_LOADER_DRIVER_OVERRIDE=d3d12`: WSLg's default Zink driver fails here and Mesa
  falls back to llvmpipe (software). That drew the welcome art as a strip until 2026-12-26: the art
  was fine, the fade over it was not. Impeller's `IPComputeLinearGradientT` (used by the SDF
  rectangles every desktop turns on) takes a `dot(position, delta)` in `mediump`; llvmpipe does
  that at 16 bits, so it overflows at 65,504 / width pixels (55 px in a 1,200 px window) and the rest gets
  the last colour; a radial one breaks 256 px from its centre. Fixed upstream (flutter/flutter#196997),
  not in 3.50.4. `GradientFill` draws in a 96-unit space instead. Same picture and speed on both
  drivers (Home to New payment and back: 31 ms a frame on D3D12, 110-123 ms on llvmpipe, before and after). To compare drivers, run the
  same bundle with `LIBGL_ALWAYS_SOFTWARE=1`; `glxinfo -B` names the renderer. Frame timing: a
  `flutter drive --profile -d linux` integration test with `watchPerformance` (needs
  `flutter_driver` as a dev dependency for the run only). Welcome to Create, average
  raster per frame on this WSLg: iOS slide + vector art 112 ms, fade + vector art 67 ms,
  fade + raster art 29 ms, blank pages 26 ms (WSLg's floor).
- **Toolchain**: `~/android/install-toolchain.sh`, then `source ~/android/env.sh`: JDK 17
  at `~/android/jdk-17`, Android SDK at `~/android/sdk` (platform 36, build-tools 36.0.0).
  env.sh puts `~/flutter` (3.41, too old for `pubspec.yaml`) first; Flutter 3.50 is at
  `~/flutter-3.50` (no `fvm` binary on this machine; `~/flutter-3.47` stays for old worktrees). Commands: `AGENTS.md` "Commands".
- **Fresh worktree**: plain `flutter analyze` reports ~50 errors in
  `rust_builder/cargokit/build_tool` until `dart pub get` runs there; `flutter analyze lib
  test` checks the app alone.
- **Emulator**: AVD `zafe` (API 35 x86_64, 4 GB RAM for proving; needs `/dev/kvm`
  access). Start it windowed with `emulator -avd zafe -gpu host -no-snapshot -no-audio`
  (emulator 37.2 or newer) and build with `--target-platform android-x64`. Renderer
  history under WSL: `-gpu swiftshader_indirect` segfaulted in the host `RenderThread`
  (2026-09-30, `dmesg`: "potentially unexpected fatal signal 11"), so we used
  `swangle_indirect`; from Flutter 3.47 Impeller crashes both (signal 4/11), and `-gpu
  host` (llvmpipe under WSLg) runs it. Emulator 37.2 needs `libxkbfile.so.1`: without
  sudo, `apt-get download libxkbfile1`, `dpkg-deb -x` it under `~/android/extra-libs`
  and set `LD_LIBRARY_PATH`. When the emulator dies mid-send the broadcast can still
  complete: check the vault log (`zafe proposals`) before retrying. **Use emulator
  37.3.10 or newer** (`sdkmanager emulator`): 37.2.12's gfxstream GLES translator loses its
  context when a Flutter app is killed mid-frame (relaunches), then `strlen(NULL)` on a
  `glGetString` result crashes the host `RenderThread` (`dmesg`: fatal signal 11, every 6-14
  relaunches with Impeller GLES, rarer with Skia, never with Settings). 37.3.10 fixes the
  release of GL resources when guest apps exit: 60 relaunches and all app flows clean
  (2026-12-19). Not the cause: Mesa (old 25.2.8 .2 crashed the same), Vulkan, the WSLg
  window. `-gpu lavapipe` (ANGLE) avoids it but traps (SIGILL) on a missing color buffer.
- **Android 10 unlock**: AVD `zafe29` (API 29, `-gpu host` runs Impeller) covers the
  pre-Android-11 path, where `MainActivity.unlock` asks for the PIN alone through
  `createConfirmDeviceCredentialIntent` and the Activity Result API. Set a PIN with
  `adb shell locksettings set-pin 1234`, then Settings > Viewing key: right PIN shows the
  key, Back (twice: keyboard, then screen) returns to Settings, wrong PIN keeps the
  prompt (all passed 2026-11-17). Typing a whole invite there times out in `agent-device
  fill`: open `cash.zafe.app://invite?invite=<invite>` instead. No notification prompt below 13.
- **Harness**: `scripts/app-harness.sh` runs the relay plus CLI members B and C and sets
  `adb reverse` for 8787/9067, so the app's localhost defaults work on a device. Its
  `cli` subcommand does not rebuild: `cargo build -p zafe-cli` after core changes.
- **agent-device tips**: prefer `find "<text>" click`; refs go stale after every
  snapshot; `scroll down --until 'label="..."'` before pressing bottom buttons. After a
  small-phone check, `adb shell wm size reset`: under a `wm size` override its taps miss
  (an Approve tap opened the Signers tab), and a swipe from the
  bottom edge opens the app switcher.
- **Phone measurements**: proof ~1.7 s on 8 threads, FROST round 2 12 ms / 6.8 MB
  (`scripts/android-bench.sh` measures them).
- **Recording the phone for review**: run `adb shell screenrecord --time-limit 180 /sdcard/x.mp4` as a background
  task (Bash `run_in_background`); started with `&` inside a foreground command it is killed when that returns and
  leaves an empty file. Stop early with `adb shell pkill -INT screenrecord`. Capture-protected screens (setup, keys,
  secrets) record black. The recording shows whatever is on screen, other apps included: look only at Zafe.
