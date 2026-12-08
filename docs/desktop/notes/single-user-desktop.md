# Single-user desktop wallets: Ledger Wallet, Trezor Suite, Exodus, Rabby Desktop, Frame

Research date: 2026-12-06. Primary sources only. Each fact carries its source.

Evidence grades used below:

- **[src]** read directly in the product's source at the commit named (cloned today).
- **[doc]** official page fetched today. Quotes in "double quotes" were returned as verbatim by the fetch tool, which runs through a small model: treat wording as near-verbatim, not checked character by character.
- **[snip]** official page that refuses automated fetches (403 or JS-only); the content comes from a search-engine extract of that official URL. Lower confidence. Re-read in a browser before relying on it.

Source commits: `LedgerHQ/ledger-live@0e28d3e` (develop, 2026-12-04), `trezor/trezor-suite@1459be7` (develop, 2026-12-04), `RabbyHub/RabbyDesktop@39b0423` (publish/prod, 2026-03-09, repo archived), `floating/frame@dac4378` (develop, 2025-02-01, repo archived).

Status at a glance:

| Product | Desktop status (2026-12-06) | Latest desktop version seen |
|---|---|---|
| Ledger Wallet (was Ledger Live) | Active | 4.30.0, 2026-11-24 |
| Trezor Suite | Active | 26.11.2, 2026-11-19 |
| Exodus | Active (closed source) | not verified directly (Flathub community package shows 26.3.11) |
| Rabby Desktop | **Discontinued**: repo archived, in-app notice says the backend API is being shut down | v0.41.3-prod release 2025-11-13; tags to v0.41.5-prod 2026-03-09 |
| Frame | **Discontinued**: site says "Frame is no longer maintained", repo archived | v0.6.11, 2025-02-03 |

---

## 1. Ledger Wallet (formerly Ledger Live)

Rename: the download page calls it "Ledger Wallet™ ... FORMERLY Ledger Live" [doc] https://shop.ledger.com/pages/ledger-wallet (ledger.com/ledger-live 301-redirects there). The repo describes itself as "Mono-repository for Ledger Wallet apps and related packages" (https://github.com/LedgerHQ/ledger-live). Internals keep the old name: appId `com.ledger.live`, artifact `ledger-live-desktop-4.30.0-win-x64.exe`, URL schemes `ledgerlive` and `ledgerwallet` [src] https://github.com/LedgerHQ/ledger-live/blob/develop/apps/ledger-live-desktop/electron-builder.yml and https://download.live.ledger.com/latest.yml. Hardware wallets are now called "signers" in the copy. Support article exists but is JS-rendered and could not be read: https://support.ledger.com/article/why-ledger-live-is-now-known-as-ledger-wallet.

### 1.1 Desktop layout
- Electron. Default window 1024x768, **minimum 1024x700**; position and size are restored; frameless with `titleBarStyle: "hiddenInset"` on one platform branch [src] `apps/ledger-live-desktop/src/main/window-lifecycle.ts` lines 17-18, 168-173 and `src/config/windowConstants.ts` ("MIN_WIDTH ... 1024", "MIN_HEIGHT ... 700", "Single source of truth for main (window-lifecycle) and renderer (layout)"). https://github.com/LedgerHQ/ledger-live/blob/develop/apps/ledger-live-desktop/src/main/window-lifecycle.ts
- Navigation is a left sidebar. Current sidebar keys in the English strings: "Home", "Accounts", "Swap", "Discover", "Card", "Pay", "Refer a friend", "Agents", "[L] Recover" [src] `static/i18n/en/app.json` → `sidebar.*`. https://github.com/LedgerHQ/ledger-live/blob/develop/apps/ledger-live-desktop/static/i18n/en/app.json
- Top bar: global search ("Search assets"), "Transactions" history button, a sync activity indicator ("Portfolio up to date", "Last sync: {{timeAgo}}. Tap to refresh"), "Notifications", "My Ledger" [src] `topBar.*`. Note the mobile-flavoured word "Tap" in desktop tooltips: strings are shared with mobile.
- Settings tabs: "General", "Crypto assets", "Accounts", "About", "Help", "Experimental features", "Developer" [src] `settings.tabs.*`.
- Keyboard: the native menu holds only the app menu, "Edit" and dev tools [src] `src/main/menu.ts`. No command palette or shortcut list found in strings (grep for "keyboard shortcut", "command palette": no hits).
- Screenshots: none fetched from an official page (see Could not verify).

### 1.2 Phone + desktop
- Desktop and mobile are **peers**: each is a full client, both need the hardware signer to sign. Signing always happens on the Ledger device.
- **Ledger Sync** links them. Each app instance is a member with its own key: "Members who have access to the encryption key are Ledger Live applications"; each instance's keypair "will act as member credentials for the Ledger Live application in use" [doc] https://www.ledger.com/how-we-used-ledger-key-ring-protocol-in-ledger-live (2024-11-13).
- What syncs: the account list and names. "If you change the name, it will be updated everywhere as well" [doc] https://www.ledger.com/blog-ledger-sync-synchronize-your-crypto-accounts-effortless-private-and-secure. Balances and history do not: "No, read from the blockchain by each device independently" [doc] https://www.ledger.com/academy/topics/ledgersolutions/ledger-sync (updated 2026-11-16). App password and settings are per device (password is local encryption, see 1.6).
- Linking, two ways, shown as a chooser: "You can choose to sync directly with your Ledger, or by scanning a QR code on Ledger Wallet." Options "Display QR code" / "Use your Ledger"; QR flow has "Sync with phone" / "Sync with computer" and then a confirmation code: "Your Ledger Sync code ... enter this code in Ledger Wallet on your phone." [src] `walletSync.synchronize.*`.
- First activation needs the device: "Turn on Ledger Sync for this computer?"; wait copy "This can take up to 30 seconds. Please stay on this screen." [src] `walletSync.activate.*`, `walletSync.loading.*`. No email or password: "You just need your Ledger signer—no password needed." [doc] blog above.
- Revoke: Settings > General > Ledger Sync > Manage lists instances ("{{count}} Ledger Wallet apps synched", "Remove"). You cannot remove the instance you are on: "You can’t remove this computer while you’re using it ... To remove, use another phone or computer with Ledger Sync enabled. If you don’t have another device, select 'Delete sync' instead." "Delete sync" ends it for all: "Your crypto accounts across Ledger Wallet apps on different phones and computers will stop being in sync. This does not impact your funds in any way." [src] `walletSync.manage*`, `walletSync.autoRemoveError.*`, `walletSync.manageBackup.*`.
- Removal rotates the key: "just removing the member from an “allow list” or deleting the encryption key from its storage is not sufficient"; a new derivation and key are made and data re-encrypted [doc] key-ring post above.
- Error states worth copying: "Connect the same Ledger device you used for enabling Ledger Sync", "You can’t use this Ledger to sync", "Ledger Sync is temporarily unavailable due to some technical issues on our end." [src] `walletSync.*Error.*`.
- Supported signers: "Ledger Sync is supported on Ledger Nano S Plus™, Ledger Nano X™, Ledger Nano™ Gen5, Ledger Flex™, and Ledger Stax™." [doc] academy page.
- Newer: "Contacts" can be saved with a device confirmation ("Use the same Ledger device you used to add this contact") [src] `contacts.*`. Whether contacts sync across devices: not verified.

### 1.3 Notifications and background
- No tray icon, no autostart, no OS notifications in the main process: grep of `src/main` for `Tray(`, `setLoginItemSettings`, `new Notification` returns nothing [src].
- Closing the window quits: `app.on("window-all-closed", () => { ...; app.quit(); })` [src] `src/main/index.ts` line 257.
- Single instance lock (`app.requestSingleInstanceLock()`), same file line 50.
- Notifications are in-app only: a "Notifications" bell in the top bar and "Avatar, {{count}} unseen notifications" [src].

### 1.4 Onboarding
- Welcome → pick device → four choices: "Setup a new {{deviceName}}", "Connect your {{deviceName}}", "Restore your recovery phrase on a new device", "Restore using Ledger Recover" [src] `onboarding.screens.selectUseCase.*`.
- Ledger Sync is offered inside onboarding: "Sync with another Ledger Wallet app" [src] `walletSync.entryPoints.onboarding.title`, and as a banner later: "Your wallet isn't synced ... Keep your portfolio up to date when switching computers or using a phone".
- No software-wallet create/restore on desktop: the app is a companion to the hardware signer ("No device? Buy a Ledger").

### 1.5 Hardware signers
- USB only on desktop. "Bluetooth® pairing with the Ledger Wallet desktop app is not supported" [snip] https://support.ledger.com/article/360019138694-zd.
- Linux needs udev rules; the app has a built-in troubleshooting step: "Update the udev rules on Linux ... Click the button below to add the udev rules" with a "Set Rules" button and a terminal command [src] `connectTroubleshooting.steps.1.linux.*`. Rules live at https://github.com/LedgerHQ/udev-rules (pushed 2026-05-11).
- Windows troubleshooting step: "Run Ledger Wallet as Administrator" [src] same key group.
- AppImage needs FUSE: "Linux: the script runs the AppImage, which needs `libfuse2` like any packaged LWD." [src] `apps/ledger-live-desktop/docs/auto-upgrade.md`.

### 1.6 Security UX
- Optional **password lock**: "Set a password to secure the Ledger Wallet data on your computer, including account names, balances, transactions and public addresses." Losing it: "Keep your password safe. Losing it means resetting Ledger Wallet and adding the accounts again." Disabling it: "Ledger Wallet data will be stored unencrypted on your computer." [src] `settings.profile.*`, `password.*`. So: a password-encrypted local file, not the OS keychain.
- Auto-lock: "Automatically lock Ledger Wallet when inactive." Options "1 minute", "10 minutes", "30 minutes", "1 hour", "Never" [src] `settings.security.autoLock.*`.
- Discreet mode toggle ("Toggle discreet mode") [src] `settings.discreet`.
- Clipboard check: "Mismatch between the copied address and the one in the clipboard." [src] `common.addressCopiedSuspicious`.
- Address poisoning: "Hiding transactions without value can prevent some potential address poisoning attacks on Eth, Polygon, BSC, Tron..." [src] `settings.assetManagement.filterTokenOperationsZeroAmount.description`.
- No Tor. A Tor feature request exists and is closed: https://github.com/LedgerHQ/ledger-live/issues/2437.

### 1.7 Distribution and updates
- Formats (from the live update feed, v4.30.0, 2026-11-24): Windows NSIS `.exe` x64; macOS universal `.dmg` + `.zip`; Linux x64 `.AppImage` only. https://download.live.ledger.com/latest.yml, `/latest-mac.yml`, `/latest-linux.yml`; config [src] `electron-builder.yml` (NSIS `oneClick: false`, `perMachine: true`, so a UAC prompt: "Windows: installing and updating show a UAC prompt").
- GitHub releases carry **no binaries** (assets `[]` for `@ledgerhq/live-desktop@4.30.0`): downloads come only from Ledger's CDN.
- macOS: hardened runtime + notarization (`afterSign: scripts/notarize.js`). Windows: custom signing script [src] same file.
- A Mac App Store build config exists in the repo (`electron-builder-mas.yml`, "Mac App Store packaging, shared by all channels"). Whether it is published on the store: not verified. The download page lists no Mac App Store or Microsoft Store link [doc] shop.ledger.com page.
- Not on Flathub (API lookup for `com.ledger.live` returns "App not found"; https://flathub.org/api/v2/appstream/com.ledger.live). No deb/rpm/snap targets in the builder config.
- Auto-update: `electron-updater` with `autoDownload = false`, then the app **verifies a Ledger signature over the hash file before downloading** (secp256k1, embedded public key, with a signed key-rotation path) [src] `src/main/updater/init.ts`, `docs/auto-upgrade.md` ("When the update signature does not match the key the app trusts, the app fetches the next key ... checks that the trusted key signed it").
- Update UX strings: "Update to Ledger Wallet version {{version}} is available", "Downloading update...", "New update available, it will install and relaunch Ledger Wallet automatically when you close the app", "Install now and relaunch" [src] `update.*`. `autoInstallOnAppQuit = true`.
- Forced update exists: "Ledger Wallet Update Required ... This version of Ledger Wallet is not compatible with the latest device operating system." [src] `versionBlocking.*`.

### 1.8 User complaints
- Flatpak is the most-reacted issue in the repo (+13), opened 2023-09, kept alive by users bumping against the stale bot, closed 2025-07 with no package: https://github.com/LedgerHQ/ledger-live/issues/4686 (earlier duplicate https://github.com/LedgerHQ/ledger-live/issues/3317).
- "Only 4 Decimal Places" (+10): https://github.com/LedgerHQ/ledger-live/issues/553.
- ARM64 Windows build: https://github.com/LedgerHQ/ledger-live/issues/809. Apple Silicon build: https://github.com/LedgerHQ/ledger-live/issues/363.
- Tor integration request: https://github.com/LedgerHQ/ledger-live/issues/2437.
- The GitHub tracker is mostly developer/library issues; end-user complaints live in support channels I could not read.

---

## 2. Trezor Suite (desktop, web, mobile)

### 2.1 Desktop layout
- Electron. Initial size is **80% of the primary display**, clamped to 1920x1080; **minimum 420x420** (so the same web UI must reflow down to a phone-like width); bounds are stored [src] `suite-app/desktop-app-main/src/libs/screen.ts` (`MIN_WIDTH = 420`, `WINDOW_SIZE_FACTOR = 0.8`). https://github.com/trezor/trezor-suite/blob/develop/suite-app/desktop-app-main/src/libs/screen.ts
- Left sidebar with accounts; "Enable more networks" sits "at the bottom of the sidebar" [doc] https://trezor.io/learn/a/trezor-on-android. Settings are tabbed: Application, Device, Networks, Connected apps [doc] https://trezor.io/guides/trezor-suite/trezor-suite-desktop/trezor-suite-settings.
- One codebase serves desktop and web (https://suite.trezor.io/web/); mobile is a separate React Native app in the same monorepo (`suite-native/`). Differences between web and desktop builds are documented [src] `docs/packages/desktop-app/index.md`.
- Keyboard shortcuts documented are developer ones only: "Reload app F5, Ctrl+R, Cmd+R", "Restart app Alt+F5 ...", "Open DevTools F12 ..." [src] same doc. No command palette found.
- v26.11.2 notes show desktop-first table UI: "Selecting an asset on desktop now opens a new asset screen ...", "The asset table now has a “Show small balances” switch" https://github.com/trezor/trezor-suite/releases/tag/v26.11.2.

### 2.2 Phone + desktop
- **Peers, each tied to the hardware device.** No phone-to-desktop pairing at all: both derive the same thing from the same Trezor.
- Capability gap is stated openly: "On desktop, you can securely buy, sell, stake, swap, and send assets ..."; "On mobile (iOS and Android), you can buy, sell, and send assets ..."; "The mobile app is continuously being improved to bring more features." [doc] https://trezor.io/trezor-suite. Tor is desktop only: "you can enable Tor routing in Settings to hide your IP address" [doc] trezor-on-android page.
- iOS without Bluetooth hardware is a **viewer**: "Monitor your portfolio without connecting your device by syncing your accounts using XPUB." Android: "All Trezor models work fully via USB cable. Trezor Safe 7 can also connect via Bluetooth." [doc] same page.
- View-only is the default on desktop too: "By default, wallets stay visible in view-only mode after you disconnect your Trezor." Opt out with Auto-eject: "Automatically eject all wallets when you disconnect your Trezor. Your balances are hidden in Trezor Suite until you reconnect your device." [doc] + [src] `suite/intl/src/messages.ts` `TR_AUTO_EJECT*`.
- **Suite Sync** (new, blog dated 2026-06-30) replaces Dropbox/Google Drive labeling. It syncs only labels: "Suite Sync synchronizes wallet labels (wallet, account, address and output labels) between Suite instances that use the same wallet." [src] `docs/features/suite-sync.md` https://github.com/trezor/trezor-suite/blob/develop/docs/features/suite-sync.md
  - Design: local-first (Evolu), "Every Suite instance keeps its own local database and exchanges end-to-end encrypted changes through a **relay** server." The relay "sees only `ownerId`, encrypted data and some metadata". Relay URL is user-changeable; an onion address is used when Tor is on.
  - **No pairing step**: "Owners are not generated randomly. They are derived deterministically, so the same wallet produces the same owner on every Suite instance, and that is what lets instances find each other's data on the relay." Keys come from a SLIP-21 node the device releases.
  - One device confirmation, then cached: "After the first activation, keys are cached and the device is not needed for syncing". User copy: "To start using Suite Sync, you confirm it once on your Trezor Safe hardware wallet." [doc] https://trezor.io/guides/trezor-suite/suite-sync
  - Anti-abuse without accounts: relay storage is a quota "granted only to genuine Trezor devices" via the device attestation certificate. User-facing limit: "sync is limited to 1MB (approx. 2,500 edits per Trezor Safe device)"; "Data above this limit remains local-only." [doc]. Quota is spent only on first write, so viewing a wrong-passphrase wallet costs nothing [src].
  - Keys at rest: "encrypted at rest by the platform encryption service ... backed by the operating system's secure storage"; if decryption fails "the stored value is deleted, and the key is fetched from the device again next time" [src].
  - Turning off "disposes the subscription, deletes the local storage and removes the stored owner" [src]. There is no per-instance revoke list (no instance identity exists).
  - Why they left cloud drives: "We want to avoid using a cloud account to store label data."; "Mobile syncing isn't as reliable, and occasionally, the Dropbox authentication can expire" [doc] https://trezor.io/blog/news/permissionless-storage-with-suite-sync
  - Device split: "Older devices (Model One and Model T) use the Legacy labeling format." [doc] guide. Sources disagree slightly on scope: the blog says "synced across desktop, mobile, and web", the guide gives steps for desktop and mobile only.
- Not synced: settings, enabled networks, remembered wallets, app lock. All per device (nothing in the Suite Sync tables beyond `wallets`, `accounts`, `addresses`, `outputs` labels [src]).

### 2.3 Notifications and background
- Tray icon, optional: setting "Show icon in tray — Monitor when Trezor Suite is running in the background." Tray menu: "🟢 Trezor Bridge is running" / "🔴 Trezor Bridge not running" (click toggles), "Launch Trezor Suite", "Hide icon from tray", "Stop Trezor Bridge and Quit". On Windows a left click opens the menu. Balloon on device connect: "Device {name} connected" [src] `suite-app/desktop-app-main/src/modules/tray.ts` https://github.com/trezor/trezor-suite/blob/develop/suite-app/desktop-app-main/src/modules/tray.ts
- Autostart, optional: "Start Trezor Suite automatically in the background when you log in to your computer." It starts headless with `--bridge-daemon` and hides the macOS dock icon. Linux writes `~/.config/autostart/Trezor-Suite.desktop` itself and handles Flatpak (`flatpak run io.trezor.suite`) and AppImage (`$APPIMAGE`) paths; Windows/macOS use `app.setLoginItemSettings` [src] `libs/auto-start.ts`.
- **Quit is intercepted once to offer background mode**, but only for users who used third-party app connections (`hasUsedConnectWs`): modal "Run Trezor Suite in the background — Keep Trezor Suite running in the background for a better experience—this enables auto-launch when your Trezor is connected and seamless connection with third-party wallets." Four answers: background-always, background-now, quit-always (don't ask again), quit-now [src] `libs/auto-start.ts` `promptForAutoStartBeforeQuit`, strings in `suite/intl/src/messages.ts`.
- With autostart on, closing the window keeps the process alive ("Preventing app quit in daemon mode") [src] `createDesktopMainApp.ts` lines 279-320.
- The background process exists to serve other apps (bundled bridge on a local port, WalletConnect), not to notify about incoming payments. No OS notifications for transactions found.

### 2.4 Onboarding
- Connect device → firmware/authenticity checks → create or recover on the device → PIN → enable coins. New in 26.11.2: "Added security checks during device setup to help verify packaging and confirm it hasn't been tampered with." (release notes).
- Mobile can do device setup too: "create or restore your wallet on a new Trezor, manage your portfolio, create new accounts" [doc] trezor-on-android.
- Web users on unsupported browsers are pushed to desktop: "Your browser isn't supported. For the best experience, download and run the Trezor Suite desktop app in the background, or use a supported Chromium-based browser that is compatible with WebUSB." [src] messages.ts.

### 2.5 Hardware signers
- Desktop talks to the device from the Electron main process ("`@trezor/connect` is installed as regular node_module and works in nodejs context (electron main process)") [src] desktop-app index.md. Bundles a bridge, Tor, CoinJoin and Bluetooth helper binaries per OS/arch [src] `suite-app/desktop-app/electron-builder-config.js`.
- Standalone Trezor Bridge is deprecated and users are told to uninstall it [snip] https://trezor.io/guides/trezor-suite/deprecation-and-removal-of-standalone-trezor-bridge; the macOS uninstaller failing led to hiding the banner there: https://github.com/trezor/trezor-suite/pull/35712.
- Web uses WebUSB (Chromium only).
- Linux udev: rules file shipped inside the app (`suite/app-assets/files/bin/udev/51-trezor.rules`) and an in-app screen: "In some cases, Linux users need to install udev rules to access their Trezor. Install the following package and reconnect your Trezor." with "Download udev rules" and "Manual configuration (advanced)" [src].
- Bluetooth on desktop exists for Safe 7 (bundled `bin/bluetooth/*` helper, "Bluetooth pairing" in device settings [doc] settings guide).

### 2.6 Security UX
- No app password. Optional **biometric app lock** on Windows and macOS only (`isDesktop() && !isLinux()`): "Use Touch ID or Windows Hello authentication to access Trezor Suite."; lock screen "Trezor Suite is locked — Use Touch ID to unlock." Timeouts in code: lock 5 minutes after the window loses focus, full re-check after 24 h (`BLUR_LOCK_TIMEOUT_MS = 5 * 60 * 1000`, `MASTER_LOCK_TIMEOUT_MS = 24 * 60 * 60 * 1000`) [src] `modules/bioAuthModule.ts`, `SettingsGeneral.tsx` line 105. Failure copy: "Biometric authentication isn't currently available. Try restarting your computer, or open Trezor Suite on another device..."
- Discreet mode: "Hide balances" / "Show balances" [src]; mobile "Discrete mode: Hides your balances in Trezor Suite Mobile. Useful when using your device in public." [doc].
- **Tor is still built in** on desktop: "By default, Trezor Suite uses its own built-in Tor connection." Toggle in Settings > Application > Privacy [doc] https://trezor.io/guides/trezor-suite/trezor-suite-desktop/tor-in-trezor-suite. In source: Tor binaries bundled for mac/win/linux, string "Route all of Trezor Suite's traffic through the Tor network, increasing your privacy and security. It may take some time for Tor to load and establish a connection.", status labels "Enabling...", "Running slow", "Error", plus "Tor external" (experimental; Tails / Tor Browser) and "Open trezor.io links as .onion links" [src]. Not on mobile.
- Address poisoning: "Suite now warns you before you send funds to an address you’ve never transacted with, helping you catch addresses copied from phishing transactions." (v26.11.2). "Dust phishing protection — Hide suspicious microtransactions used in scams from your transaction history." [src].
- Address display "Spaced" in 4-character chunks for checking against the device [doc] settings guide.
- An opt-in local MCP server setting exists on desktop (`McpServer.tsx`, "Regenerate token") [src]: desktop as an automation endpoint.

### 2.7 Distribution and updates
- GitHub release v26.11.2 assets: Windows `Trezor-Suite-26.11.2-win-x64.exe` (NSIS); macOS `.dmg` + `.zip` for arm64 and x64 (separate, not universal); Linux `.AppImage` for x86_64 and arm64; **every file has a detached `.asc` PGP signature**; `latest*.yml` feeds. https://github.com/trezor/trezor-suite/releases/tag/v26.11.2
- **Flathub, verified** (`io.trezor.suite`, verified by website trezor.io, 26.11.2): https://flathub.org/apps/io.trezor.suite. Requested in 2021 (+11), done 2025-12: https://github.com/trezor/trezor-suite/issues/3697. deb/rpm/snap/repos still open in the Linux epic: https://github.com/trezor/trezor-suite/issues/4518.
- Manual verify instructions with `gpg --import satoshilabs-2021-signing-key.asc` / `gpg --verify ...AppImage.asc`, fingerprint "EB48 3B26 B078 A4AA 1B6F 425E E21B 6950 A2EC B65C"; AppImage needs `chmod u+x` and "on Debian, CentOS, and similar distributions, you may need a --no-sandbox flag." [doc] https://trezor.io/guides/trezor-suite/download-verify-trezor-suite (examples in that guide still show 22.4.3 file names).
- Windows signing publishers "SatoshiLabs, s.r.o." / "Trezor Company s.r.o."; macOS notarized (`afterSign: notarize.mjs`) [src] builder config.
- Auto-update: `electron-updater` plus an app-level PGP check: "we check signatures of downloaded files ... against the SL signing key which is included in the application at build time"; "Signature verification is a hard requirement for Desktop Update because of its autonomous nature" [src] `docs/releases/desktop_updates.md`.
- Update UX is a choice ladder: modal "Update available" with "What's new", "Download", "Not now", "Enable automatic updates"; after download "Update & restart" or "Update on quit"; a "Download in background" option. Setting: "Automatic Trezor Suite updates — Automatically download the latest version of Trezor Suite in the background and install it when restarting the app ... Updates occur without requiring your permission." Plus "Early Access Program" [src] messages.ts.

### 2.8 User complaints
- Top-reacted are feature asks, several now shipped: Android app (+17) https://github.com/trezor/trezor-suite/issues/2736, WalletConnect (+17) https://github.com/trezor/trezor-suite/issues/3260, coin control (+18) https://github.com/trezor/trezor-suite/issues/2770.
- Linux packaging: Flatpak https://github.com/trezor/trezor-suite/issues/3697; "Further Linux integrations [epic]" still open https://github.com/trezor/trezor-suite/issues/4518; "Add a wiki page link on how to install on linux to suite landing page" https://github.com/trezor/trezor-suite/issues/3192.
- Tor reliability: "Desktop app: Tor connection issues (Discovery error Accounts were not loaded properly / All backends are down)" https://github.com/trezor/trezor-suite/issues/3218.
- Labels storage: "Labels on SD card" (+7) https://github.com/trezor/trezor-suite/issues/3002; Trezor's own post admits the cloud-drive sync was unreliable on mobile (2.2).
- Bridge removal fallout: https://forum.trezor.io/t/uninstalled-trezor-bridge-now-trezor-wont-connect/26194 (title only, via search).

---

## 3. Exodus (desktop + mobile + sync)

exodus.com and its support centre return HTTP 403 to automated fetches, and the app is closed source. Everything here is **[snip]** unless marked. Treat this section as leads, not findings.

### 3.1 Desktop layout
Could not verify (no readable official source).

### 3.2 Phone + desktop
- Both are **full peers holding the same seed**. "Syncing your wallet means having the same Exodus wallet on multiple devices." [snip] https://www.exodus.com/support/en/articles/8598619-how-do-i-sync-my-exodus-wallet-to-a-different-device
- "Sync" is a **one-time seed transfer by QR**, not an ongoing link: the QR "temporarily encrypts the secret key"; the funded wallet shows the QR, the empty one scans; both show matching words to confirm, then confirm on the source device [snip] same article.
- Constraint: sync only goes from a funded wallet to an empty one; if the target holds crypto it shows "Cannot Sync" and the user must move funds first [snip] https://support.exodus.com/article/1070-mobile-how-do-i-link-my-desktop-and-mobile-wallets. Alternative: type the 12 words.
- No unlink: both devices hold the seed for good. Whether labels, notes or settings travel: not stated in any extract.
- Signing happens on whichever device you use (hot wallet on both).

### 3.3 Notifications and background
Could not verify.

### 3.4 Onboarding
Create new wallet (backup deferred), restore from 12 words, or sync from another device (3.2). Details not verified.

### 3.5 Hardware signers
- Trezor on desktop over USB: "Plug in your Trezor, then launch Exodus Desktop. Your device will connect automatically." [snip] https://support.exodus.com/article/1114-getting-started-with-exodus-and-trezor
- Ledger is mobile only: "Ledger is only supported on Exodus Mobile" [snip] https://www.exodus.com/support/en/articles/9811448-getting-started-with-exodus-and-ledger. So hardware support differs per platform, in opposite directions.

### 3.6 Security UX
- Optional password; auto-lock in Settings > Security with "Never, 5 minutes, 15 minutes, 30 minutes, 1 hour, and 2 hours", off by default; with a password set the desktop wallet also locks when the app closes [snip] https://support.exodus.com/article/899-understanding-the-lock-wallet-feature-inside-exodus and https://exodus.com/support/article/658-how-do-i-log-out-from-exodus.
- Mobile-only passkey cloud backup (iCloud / Google Drive), not restorable across OSes [snip] https://www.exodus.com/support/en/articles/8598900-how-do-i-back-up-my-wallet-with-a-passkey.

### 3.7 Distribution and updates
- Linux: `.deb` for Debian-based, `.zip` otherwise [snip] https://support.exodus.com/article/36-how-do-i-install-exodus.
- Updates: "In Exodus Desktop, auto-update is enabled by default. When a new version of Exodus is available, your wallet downloads it in the background, and the next time you open your wallet, it launches the updated version." but "Auto-updates are not available for Linux. Linux users will need to update Exodus manually." [snip] https://www.exodus.com/support/en/articles/8598613-how-do-i-update-exodus
- Verification: SHA256 release hashes in a "Release Hashes" section of the download page [snip] https://www.exodus.com/support/en/articles/8598686-how-can-i-verify-that-my-exodus-download-is-authentic.
- Flathub has `io.exodus.Exodus` but it is **not verified** (community repackaging) and lags (26.3.11 on Flathub) [direct API read] https://flathub.org/api/v2/appstream/io.exodus.Exodus.

### 3.8 User complaints
Could not verify (no public tracker; forum/subreddit not read).

---

## 4. Rabby Desktop (and Rabby extension / mobile)

**Status: discontinued.** The repo is archived (https://github.com/RabbyHub/RabbyDesktop, last push 2026-03-09). The last feature commit (v0.41.4, 2025-12-08, "feat: + offline alert") adds this banner: "Rabby Desktop backend API will be discontinued soon. User assets remain completely safe and unaffected, and can still be managed via Rabby Extension or the Rabby mobile app. A new Rabby Desktop is planned for a future release." [src] `src/renderer/components/OfflineAlert.tsx` https://github.com/RabbyHub/RabbyDesktop/blob/publish/prod/src/renderer/components/OfflineAlert.tsx. The extension (v0.94.19, 2026-12-03) and mobile app are active. rabby.io is JS-rendered and could not be read to see whether a desktop download is still offered.

### 4.1 Desktop layout
- Electron shell that embedded the extension's code plus a dapp browser. Default 1440x900, **minimum 1366x768**, max 2160x1080; a 400 px wallet side panel (`RABBY_PANEL_SIZE.width = 400`) [src] `src/isomorphic/const-size.ts`.
- Routes: Home, Dapps, Swap, Bridge, SendToken, SendNFT, NFT, Bundle, ApprovalManagePage, Settings, Unlock, Welcome, Import [src] `src/renderer/routes/`.
- Meanwhile the extension grew its own "desktop view" (full-tab UI; strings `page.desktopSmallSwap.*`, issues such as https://github.com/RabbyHub/Rabby/issues/4148 "Desktop view cuts off the address list when the browser uses vertical tabs"): the desktop experience moved into the browser tab.

### 4.2 Phone + desktop
- Rabby Desktop never linked to Rabby Mobile: issue "Support connecting Rabby Mobile" (2025-10-27): "it was really surprising to see Rabby Mobile missing from the `Connect Mobile Wallet Apps` list" https://github.com/RabbyHub/RabbyDesktop/issues/712.
- Extension → mobile is a **one-way QR export**: "Sync Wallet Address from Rabby Extension to Mobile — Your address data stays fully offline, encrypted, and securely transferred via a QR code."; "Your QR code contains sensitive data. Keep it private and never share it with anyone."; address picker with exclusions ("Sync not supported for {{type}} address with passphrase"); password re-check ("Verify Password") [src] https://github.com/RabbyHub/Rabby/blob/develop/_raw/locales/en/messages.json `page.syncToMobile.*`. No ongoing sync, no unlink.

### 4.3 Notifications and background
Tray icon with "Show", "Center Window", "Exit" [src] `src/main/streams/appTray.ts`. Autostart: none found.

### 4.4 Onboarding
Welcome → Import (seed, key, hardware, watch, WalletConnect mobile wallets) → Unlock with password [src] routes. Not examined further (product is dead).

### 4.5 Hardware signers
`node-hid` native module (README "Native Modules"). Open bugs at the end: "Trezor can't connect on Windows 11" https://github.com/RabbyHub/RabbyDesktop/issues/690, "Trezor One not visible in Rabby" https://github.com/RabbyHub/RabbyDesktop/issues/693, "Rabby Desktop doesn't show QR code on signing." https://github.com/RabbyHub/RabbyDesktop/issues/692, BitBox02 ask (+4) https://github.com/RabbyHub/RabbyDesktop/issues/580.

### 4.6 Security UX
Password unlock, "Auto lock time", "Lock Wallet" [src] `assets/locales/en/message.json`. Nothing else examined.

### 4.7 Distribution and updates
- Release assets: macOS `.dmg` (arm64, x64) and Windows x64 `.exe` only https://github.com/RabbyHub/RabbyDesktop/releases/tag/v0.41.3-prod. The builder config has a Linux AppImage target that was never released [src] `electron-builder.config.js`.
- `electron-updater` with a **force-update** path (`src/main/updater/force_update.ts`, `checkForceUpdate()` at startup) [src].

### 4.8 User complaints
- **Linux** is the top issue by far (+12, 2024-01, still open at archive). Maintainer: "Unfortunately we currently do not have plans to release a Linux version." A user: "especially now that you dropped the firefox plugin :-(" https://github.com/RabbyHub/RabbyDesktop/issues/606 (dupes https://github.com/RabbyHub/RabbyDesktop/issues/714).
- No link to the vendor's own mobile app: https://github.com/RabbyHub/RabbyDesktop/issues/712.
- On the extension: non-USD currencies "in Rabby wallet extension and desktop" (+36) https://github.com/RabbyHub/Rabby/issues/2065; "Remove Tracking" (+18) https://github.com/RabbyHub/Rabby/issues/1018; Ledger Bluetooth in the extension (+6) https://github.com/RabbyHub/Rabby/issues/2524.

---

## 5. Frame (frame.sh)

**Status: discontinued.** Site: "Frame is no longer maintained."; meta description "Frame has been deprecated, but we're warming up something new." [doc] https://frame.sh/. Repo archived (https://github.com/floating/frame), last commit 2025-02-01, last release v0.6.11 (2025-02-03). Users kept filing breakage until at least 2026-08 (e.g. "Balance values in dollar stopped updating" https://github.com/floating/frame/issues/1804, "Pylon RPC endpoint on Base and Optimism is currently down" https://github.com/floating/frame/issues/1758): a tray wallet that depends on the vendor's hosted services dies with them.

### 5.1 Desktop layout
- A **400 px wide, full-height, frameless, non-resizable, non-movable panel** that slides in from the screen edge; no normal main window. `trayWidth = 400`; `setResizable(false)`, `setMovable(false)`; macOS `type: 'panel'`; `skipTaskbar` except on Linux [src] `main/windows/index.ts`, `main/windows/window.ts` https://github.com/floating/frame/blob/develop/main/windows/index.ts
- Summon by tray click, by global shortcut (default Alt+/, user-settable "Summon Shortcut"), or on macOS by pushing the pointer to the screen edge ("Glide" setting). Hides on blur when "Auto-hide" is on [src] same file, settings labels in `resources/Components`.
- README: "Frame stays out of the way and sits quietly in your menu bar until needed" https://github.com/floating/frame#features. Separate small windows ("frames") hold dapps and dialogs.
- Tray context menu: "Summon"/"Dismiss" (shows the accelerator), "Quit" [src] `main/windows/systemTray.ts`. Optional gas price in the macOS menu bar (`menubarGasPrice`).

### 5.2 Phone + desktop
n/a: desktop only. Mobile was a request: "Android and iOS support" https://github.com/floating/frame/issues/1692. Frame's model is the reverse of a companion: the desktop app is the system-wide signer and browsers/CLIs connect to it.

### 5.3 Notifications and background
- The background presence *is* the product: lives in the tray, hides the dock icon (`app.dock.hide()`), "Run on Startup" setting via the `auto-launch` package, default off (`launch: false`) [src] `main/launch/index.js`, `main/store/state/index.ts`.
- A signing request summons the panel over whatever you are doing; a badge is updated (`store.updateBadge`). No use of OS notification APIs found.

### 5.4 Onboarding
Add an account from the panel: hardware (GridPlus, Ledger, Trezor), seed phrase, keystore, private key, or watch address (README features). Not examined further.

### 5.5 Hardware signers
USB via `node-hid` / Ledger node-hid transports; Trezor moved to node USB in the last weeks ("use node usb transport for Trezor (#1729)"). Linux source build needs `libudev-dev` (README). Issue "Don't hold the ledger lock when not in use" https://github.com/floating/frame/issues/1748.

### 5.6 Security UX
Hot signers are password-locked, with a "Lock Hot Signers on" setting (`accountCloseLock`) [src]. All permission requests from web content are denied (`setPermissionRequestHandler(... res(false))`). Per-dapp permissions (README).

### 5.7 Distribution and updates
- Assets v0.6.11: macOS `.dmg` + `.zip` (x64, arm64); Windows `Frame-Setup-0.6.11.exe`; Linux `.AppImage` (x64, arm64), `.deb` (amd64), `.tar.gz` (x64, arm64). Docs also name snap: "packaged as a `.deb`, `.snap`, `.AppImage`, and tarball" with `sudo snap install --dangerous` [doc] https://docs.frame.sh/docs/Getting%20Started/Installation/Linux. AUR `frame-eth` (README). Canary channel in a separate repo.
- Verification was checksums only (compare SHA-512 with the `latest*.yml`) [doc] https://docs.frame.sh/docs/Getting%20Started/Installation/. Users objected: "Currently the released files have hashes/checksums but not signatures. That does not really provide any security." https://github.com/floating/frame/issues/1530 (open).
- Updater: hourly check, `autoDownload = false`, user-triggered install [src] `main/updater/`.

### 5.8 User complaints
- Window model fights Linux window managers: "Single window mode — The way Frame handles its windows messes up too much with my window manager" https://github.com/floating/frame/issues/1649; "Linux show/hide shortcut doesn't work" (+5) https://github.com/floating/frame/issues/566; last commits are Linux fixes ("Fix context menu issues on Ubuntu 23+", "Frame 0.6.10 not opening - Debian distros" https://github.com/floating/frame/issues/1730).
- Antivirus false positive on a native module: https://github.com/floating/frame/issues/1752. Windows installer: "There is no way to select a folder for installation in Windows!" https://github.com/floating/frame/issues/1753. "add brew support" https://github.com/floating/frame/issues/1747.
- Missing basics users expected from a wallet: export accounts (+5) https://github.com/floating/frame/issues/568, address book (+4) https://github.com/floating/frame/issues/1686, account ordering (+5) https://github.com/floating/frame/issues/1697.

---

## Cross-cutting observations

1. **Nobody pairs a phone and a desktop as two different key holders.** Each product links devices that hold or can re-derive the *same* identity: same hardware seed (Ledger, Trezor) or the same copied seed (Exodus, Rabby). None of the five has a model where the desktop is a second device with its own share. A multisig product where each device holds its own share has no precedent in this cluster to copy; the closest structural match is Ledger Sync's "each app instance is a member with its own key, removal rotates the key".
2. **Two sync designs, with opposite revocation stories.** Ledger: per-instance member keys, a visible member list, per-instance "Remove", "Delete sync", and the rule that you can't remove the device you are on. Trezor: keys derived from the wallet, so zero pairing UX but no instance list and no revoke. Exodus/Rabby "sync" is a one-shot secret copy by QR with no unlink at all.
3. **Sync scope is kept small and named.** Ledger: account list and names. Trezor: labels only. Balances and history are always re-read from the chain per device. Settings, app lock and enabled networks stay per device everywhere.
4. **QR + short confirmation code is the standard link ceremony** (Ledger shows a code to type on the phone; Exodus shows matching words on both). Both directions are offered (Ledger: "Sync with phone" / "Sync with computer").
5. **Desktop is the complete client; mobile is the subset** (Trezor says so on its landing page; iOS is view-only for non-Bluetooth hardware). View-only after the signer leaves is the default, with an opt-out (Trezor auto-eject).
6. **Background presence is opt-in and tied to a concrete job.** Only Trezor (serve other apps) and Frame (system-wide signer) run in the tray. Trezor asks once, at quit, only for users who would benefit, with four explicit answers. Ledger has no tray, no autostart, and quits on close. None uses OS notifications for incoming activity.
7. **Update trust is layered above the OS.** Both hardware vendors verify their own signature inside the app before installing (Ledger secp256k1 with key rotation; Trezor PGP) on top of electron-updater. Trezor gives a consent ladder (Not now / Download / Update on quit / Update & restart / enable automatic); Ledger and Rabby keep a forced-update path for compatibility breaks.
8. **Linux is where goodwill is lost or won.** Top-voted issue for Ledger (Flatpak, never delivered) and Rabby Desktop (no Linux build at all). Trezor took four years to reach verified Flathub. AppImage alone brings libfuse2, `--no-sandbox`, udev and autostart-path problems; Exodus has no auto-update on Linux. An in-app udev helper screen (Ledger "Set Rules", Trezor "Download udev rules") is standard for USB devices.
9. **Anti-pattern: a tray-only window model.** Frame's panel broke on tiling WMs, multi-display setups and Linux shortcuts, and users asked for a normal single window. Anti-pattern: minimum sizes so large they exclude small laptops (Rabby 1366x768, Ledger 1024x700) versus Trezor's 420x420, which lets one responsive UI serve narrow windows.
10. **Anti-pattern: a desktop app that depends on a vendor backend with no fallback.** Both discontinued products (Rabby Desktop, Frame) left users with a client that stopped working when hosted services stopped. Rabby's exit message at least told users where their funds remain usable.

Also seen: desktop app lock differs by vendor (Ledger password-encrypted file with auto-lock 1 min to 1 h; Trezor OS biometrics, not on Linux; Exodus password with 5 min to 2 h). Keyboard affordances are thin everywhere: no command palette or documented user shortcuts found in any of the five.

---

## Could not verify

- **Exodus, nearly everything**: desktop layout and window sizes, tray/autostart/notifications, onboarding steps, code signing, store presence (Microsoft Store, Mac App Store), exact installer formats for Windows/macOS, current version, clipboard or address-poisoning protections, user complaints. exodus.com and its help centre return 403 to automated fetches; all Exodus claims above are search-engine extracts of official pages.
- Exodus: whether anything besides the seed (labels, notes, settings) transfers in a sync, and whether any ongoing sync exists.
- Ledger support articles (JS-rendered, empty to the fetcher): the rename article, "Use Ledger Wallet on multiple devices" (https://support.ledger.com/article/360014053240-zd), USB troubleshooting, Bluetooth-on-desktop wording (search extract only), any published signature-verification instructions for manual downloads.
- Ledger: whether the Mac App Store build is actually published; whether Contacts sync through Ledger Sync; official desktop screenshots; whether the frameless title-bar branch is macOS (line context not read); Ledger Recover desktop flow.
- Ledger academy claims that the tool reported but that look paraphrased or odd: that Sync covers "tracked tokens, and app settings", and that encrypted data "is stored on untrusted, decentralized or distributed networks". The engineering post says a Ledger backend stores it. Unresolved.
- Trezor: official desktop screenshots and exact sidebar item list; whether Suite Sync is live on web (blog says yes, guide lists desktop and mobile only); the wording of the standalone Bridge deprecation guide (search extract only); current signing key name (the guide shows the 2021 key with 22.4.3 examples).
- Trezor: whether closing the window without autostart enabled quits on Windows/Linux in every case (code path read only partly).
- Rabby: whether rabby.io still offers a desktop download; any official announcement of the shutdown outside the in-app banner; details of the planned "new Rabby Desktop"; code signing/notarization status of the last builds.
- Frame: the date the repo was archived; what "something new" is; Windows code signing and macOS notarization; whether the snap was published in the store (docs describe a local `--dangerous` install); Frame docs pages other than Installation (Overview URL returned 404).
- Subreddit and vendor forum complaint threads for all five were not read (only GitHub issues and one Trezor forum title).
