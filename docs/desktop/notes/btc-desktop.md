# Desktop Bitcoin wallet UX research: Sparrow, Specter Desktop, Electrum, Keystone flows

Fetched 2026-12-06. Sources are official sites, official docs and the projects' GitHub repos (read with `gh`/`curl`; quotes are the source wording with HTML/Markdown markup, bracket styling and trademark signs removed). "Source code" claims are from the default branch on that date, not from a tagged release. Items marked UNVERIFIED were not confirmed.

Versions looked at:

| Product | Latest release | Date | Source |
|---|---|---|---|
| Sparrow | 2.5.7 | 2026-11-25 | https://github.com/sparrowwallet/sparrow/releases/tag/2.5.7 |
| Specter Desktop | v2.4.0 | 2026-11-30 | https://github.com/cryptoadvance/specter-desktop/releases/tag/v2.4.0 |
| Electrum | 4.8.4 | 2026-11-06 | https://github.com/spesmilo/electrum/blob/master/RELEASE-NOTES (no GitHub release objects; binaries on https://electrum.org) |
| Keystone 3 firmware | 4.0.2 | 2026-11-24 | https://github.com/KeystoneHQ/keystone3-firmware/releases/tag/4.0.2 |

---

## Sparrow Wallet (2.5.7)

### 1. Desktop layout
- Native app, not web tech: "Sparrow is a tab based desktop wallet, but it doesn't use browser technology." https://sparrowwallet.com/features/
- One top tab per open wallet or transaction; inside a wallet a fixed left rail of six large icon buttons: Transactions, Send, Receive, Addresses, UTXOs, Settings (labels from `wallet.fxml`: https://github.com/sparrowwallet/sparrow/blob/master/src/main/resources/com/sparrowwallet/sparrow/wallet/wallet.fxml). Screenshot: https://sparrowwallet.com/assets/images/docs/passport-receive.png (viewed: blue left rail, form pane right, status bar with a connection toggle bottom right). Docs call it "the blue menu on the left" (https://sparrowwallet.com/docs/airgapped-wallet-qr.html).
- Full menu bar: File, View, Tools, Help. View holds (checked against the menu nesting) theme System/Light/Dark, a "Camera" submenu ("Use HD Resolution", "Mirror Image"), "Hide Amounts", "Minimize to System Tray", "Lock Wallet", "Search Wallet", "Show Wallet Summary", a "Go To" submenu for the six wallet sections, and "Refresh Wallet"; most carry keyboard accelerators. Source: https://github.com/sparrowwallet/sparrow/blob/master/src/main/resources/com/sparrowwallet/sparrow/app.fxml
- Pointer affordances: drag and drop of files onto the window ("Drag and drop any of these files onto Sparrow, and the Verify Download dialog will open", https://sparrowwallet.com/download/); "Support camera zoom with mouse scroll where possible" (2.2.0 notes, https://github.com/sparrowwallet/sparrow/releases/tag/2.2.0).
- Keyboard: Ctrl/Cmd+S saves a PSBT (Coldcard's doc, in a step that begins "Using Sparrow, have the transaction view open": "Tap the keyboard shortcut Ctrl + S, or navigate to File > Save PSBT", https://coldcard.com/docs/ready-to-sign/); Cmd+, opens Settings on macOS (`AppController.java` line ~502).
- Window size is restored from config (`mainStage.setWidth(Config.get().getAppWidth())`, `SparrowDesktop.java`). Default/minimum size: UNVERIFIED. FAQ has entries for both "Sparrow icons and text are tiny" on high-DPI and "Sparrow is too big for my screen" (https://sparrowwallet.com/docs/faq.html).

### 2. Multi-device for one person
- No mobile app is offered: the download page lists only "Sparrow Desktop" and "Sparrow Server" (headless) builds (https://sparrowwallet.com/download/). Features page: "Sparrow is desktop focussed".
- Sharing a wallet between computers is by file or descriptor: File > Export Wallet / Import Wallet; Settings tab has "Descriptor:" with "Scan a QR code" / "Show as QR code" / "Edit..." and "Export..." (`settings.fxml`). "Sparrow supports importing and exporting Electrum wallets - even encrypted ones!" (features page). No sync server.

### 3. Notifications / background
- In-app toast for new transactions (ControlsFX `Notifications`, gated by `Config.get().isNotifyNewTransactions()`; collapses to "Multiple new wallet transactions" above 5) in `AppController.java`. Not an OS-native notification centre call as far as the code shows.
- "Minimize to System Tray" exists on Windows/macOS but is removed on Linux: `if(osType == OsType.UNIX || !TrayManager.isSupported()) { viewMenu.getItems().remove(minimizeToTray); }`. Maintainer: "Unfortunately Linux has no general concept of system tray ... so it can't be implemented there in a generic way." https://github.com/sparrowwallet/sparrow/issues/218
- Tray menu lists each hidden window by title (click to restore) plus "Quit Sparrow" (`TrayManager.java`). Tools menu has "Prevent Computer Sleep".
- Push notifications are an open request: https://github.com/sparrowwallet/sparrow/issues/1544. Autostart at login: not found (UNVERIFIED absence).

### 4. Onboarding on desktop
- File > New Wallet, name it, then one Settings screen (Policy Type, Script Type, keystores). Four keystore source buttons, e.g. "select 'Airgapped Hardware Wallet' from the four buttons below" (https://sparrowwallet.com/docs/airgapped-wallet-qr.html) and "Connected Hardware Wallet" (https://sparrowwallet.com/docs/connected-wallet.html). "Apply" then prompts for a wallet password.
- Seed backup is confirmed by re-entry: "Click Confirm Backup…, then Re-enter Words…" (https://sparrowwallet.com/docs/quick-start.html).
- Multisig: Policy Type = Multi Signature, set "M of N", then fill each "Keystore N" from USB, QR scan, file, or pasted xpub. Sparrow's own docs have no multisig walkthrough; the clearest official step list is Keystone's: "Select [Keystore 1] > [Airgapped Hardware Wallet] > [Keystone Multisig]. Choose [Scan] and use the computer's camera" and for the second key "[Coldcard Multisig]. Choose [Import File]" (https://guide.keyst.one/docs/btc-multisig-sparrow).
- The wallet definition is then pushed back to each signer: in Settings, "click on the bottom left corner Export, select "Keystone Multisig" and choose "Show QR code"" or "Export File" to microSD (https://guide.keyst.one/docs/btc-multisig).
- Descriptor backup: a descriptor QR dialog with a "Save PDF" button (2.5.0 notes: "restore the Save PDF button on the descriptor QR display dialog"), and PDFs can be re-imported ("Import a descriptor wrapped over several lines or followed by other text in a PDF", 2.5.7 notes).
- Import formats for multisig named in release notes: "BIP129, descriptor and Unchained wallet imports", Coldcard and Electrum multisig files (2.5.4 to 2.5.7 notes, https://github.com/sparrowwallet/sparrow/releases).

### 5. USB / QR / file signing
- One transaction editor for everything: "Transaction signatures are collected in the PSBT directly in the transaction editor." (features page). Flow: "Create Transaction" > "Finalize Transaction for Signing" > a Signatures area with a progress bar per required signature > "Broadcast Transaction".
- The signing choices sit side by side in one row. `headers.fxml` has a "Signatures" fieldset with a signatures progress bar and one horizontal box (`signButtonBox`) holding, in order, "Show QR", "Scan QR", "Save Transaction", "Load Transaction" and "Sign" (https://github.com/sparrowwallet/sparrow/blob/master/src/main/resources/com/sparrowwallet/sparrow/transaction/headers.fxml). The docs call the file pair "Save PSBT"/"Load PSBT" ("Click 'Load PSBT' and load the signed PSBT file", https://sparrowwallet.com/docs/airgapped-wallet-sdcard.html), so the label probably changes with state (not checked). Which buttons show for which keystore type was not checked.
- QR: "QR fountain codes implementing the UR standard that allows for any PSBT data length to be transmitted" (features page). Also reads BBQr (`QRScanDialog.java`). Scan dialog shows the webcam view plus a progress bar ("you will see the progress indicator fill as Sparrow reads the animated QR code") and has Camera and Resolution pickers.
- Camera is assumed for QR: "both sides need to be able to scan - the device uses its built-in camera, and Sparrow uses the webcam on your computer." No "scan QR from screen/image" entry appears in `app.fxml`, and code searches of the repo for "screenshot" and "From Image" returned nothing (absence in what was searched, not proof). The no-camera route is file or text: File > Open Transaction > "File...", "From ID...", "From Text...", "From QR..."; File > Save PSBT > "As Binary...", "As Base64...", "To Clipboard" > "As Hex"/"As Base64", plus a "Without Xpubs" variant.
- Why QR over file, in their words: "QR codes have a transparency advantage: the only data that can be transferred is what is displayed on the screens."
- USB: own library Lark (https://github.com/sparrowwallet/lark). Tools menu has "Install Udev Rules" for Linux.

### 6. Desktop security UX
- Wallet file password, framed as privacy: "even though the Passport is protecting your funds from being stolen, a password on the Sparrow wallet protects your privacy." Argon2 "configured to take at least 500ms on modern hardware" (features page).
- Keys unlocked only while signing: "have their private keys unlocked only for the duration of the signing".
- Manual "Lock Wallet"/"Lock All Wallets"; no inactivity timeout (open request https://github.com/sparrowwallet/sparrow/issues/1431, 2024-06-04).
- Address verification on device: USB "you can verify addresses on the device screen with a single click"; QR devices scan the address QR Sparrow shows. Docs push checking on device: "This check is the whole reason your hardware wallet has a screen".
- Seed hygiene copy: "never type them into your computer - a legitimate application will never ask you to."
- Support scam warning on the docs index: "The group admins (or 'Sparrow support') will not DM you." https://sparrowwallet.com/docs/
- OS keychain use, clipboard clearing: not found (UNVERIFIED).

### 7. Distribution and updates
- Assets (2.5.7): macOS `.dmg` (aarch64, x86_64); Windows `.msi` and standalone `.zip`; Linux `.deb`, `.rpm`, `.tar.gz` for amd64 and arm64; separate `sparrowserver` headless builds; `sparrow-2.5.7-manifest.txt` + `.asc`.
- macOS is signed and notarized in CI ("Codesign, package and notarize macOS distribution", https://github.com/sparrowwallet/sparrow/blob/master/.github/workflows/package.yaml). That workflow has no Windows signing step; whether the MSI carries an Authenticode signature is UNVERIFIED.
- Verification: PGP-signed SHA256 manifest. Notable: the app verifies its own next download. "If you already have Sparrow 1.8.3 or later installed ... Drag and drop any of these files onto Sparrow, and the Verify Download dialog will open and verify your download." Also offered for other software: "You can also use this tool to verify other software, like Bitcoin Core or the firmware for a hardware wallet." First install needs gpg on the command line.
- Reproducible: "The release binaries are reproducible from v1.5.0 onwards (pre codesigning and installer packaging)." https://github.com/sparrowwallet/sparrow#readme
- Updates: notice only. The app fetches `https://www.sparrowwallet.com/version`, checks a signature on it, and shows a status bar link "Sparrow <version> available" that opens the download page (`VersionCheckService.java`, `AppController.versionUpdated`). No auto-install. "It is safe to uninstall Sparrow, or to upgrade the installation without risking your data."
- Stores: Homebrew cask `sparrow` 2.5.7 points at the GitHub dmg (https://formulae.brew.sh/cask/sparrow; publisher is Homebrew, not confirmed official). Not on Flathub (404 for `com.sparrowwallet.Sparrow`, search finds none) or Snap (`sparrow-wallet` not found). winget, Microsoft Store, Mac App Store: UNVERIFIED.

### 8. User complaints
- Most-reacted issue overall is packaging: "Linux Flatpak / AppImage releases" #1, open since 2020-09-02, 15 thumbs-up, 30 comments (https://github.com/sparrowwallet/sparrow/issues/1); also #1079 "Distribute on flathub / snapcraft". Maintainer: "Java's packaging tool jpackage only supports .deb and .rpm at this time."
- Webcams are the largest recurring bug class: #1596 "Crash opening webcam on Windows 11" (open), #1806 Android phone as webcam on Ubuntu not recognized, #1769 "USB Webcam not working properly", #1215 crash on macOS Intel, #1567 "problems with more than one camera attached", #1660 "When the default selected camera is not accessible (eg, lid is closed while using an external screen ...), it's impossible to scan any QR code", #1808 camera window stays open and blocks the UI. Release notes show repeated camera work (2.2.0 "Switch camera library to openpnp-capture"; 2.3.0, 2.3.1, 2.5.4, 2.5.6, 2.5.7 camera fixes). FAQ has "Your system is missing a dependency for the webcam" for Windows.
- Update feedback: #1155 "Windows .EXE does not inform the user it updated Sparrow successfully" (open): "It just show a window saying 'Configuring' and then it suddenly disappears!"
- Multisig: #193 "Message signing with multisig wallet" (open, 16 comments); #1856 "Bitcoin stucked inside a sparrow multisig HELP"; #1414 multisig descriptor export formats differ per device.
- Lock timeout request #1431 (3 thumbs-up).

---

## Specter Desktop (v2.4.0)

### 1. Desktop layout
- A local web app (Flask server `specterd`, default "http://127.0.0.1:25441/") wrapped in Electron. README: https://github.com/cryptoadvance/specter-desktop#readme
- Left sidebar: network selector, Settings/Community/Docs, then collapsible lists "Wallets" (+ "Add wallet"), "Devices" (+ "Add device"), "Services" (+ "Add plugin"). Main pane: wallet title, tabs Transactions / Addresses / Receive / Send / Settings, sub-tabs History / UTXO, search, page size, Export. Screenshot (viewed): https://user-images.githubusercontent.com/47259243/223434020-cc88c8f5-200d-4acb-967c-3fdf3e8a8776.png
- Devices (signers) are first-class objects separate from wallets: add a device once, reuse it across wallets.
- Electron window: 80% of the primary display size (`dimensions = screen.getPrimaryDisplay().size`) with `minWidth: 1120` (`pyinstaller/electron/main.js`, `src/uiHelpers.js`). Menu shortcuts: "Settings..." `CmdOrCtrl+,`, "Specter Logs" `CmdOrCtrl+L` (`main.js`).

### 2. Multi-device for one person
- No mobile app; the same server is opened from a phone browser: "You can then access the Specter server with your phone by typing http://LOCAL_IP_OF_MACHINE_RUNNING_SPECTER:25441/ in the phone's browser." Same LAN, or Tor for remote (https://github.com/cryptoadvance/specter-desktop/blob/master/docs/faq.md).
- Catch: camera needs HTTPS. "with http and external access you will not get camera scanning functionality ... To fix that you will need a self-signed certificate".
- USB signers plugged into the local machine while the server is remote need a second local process, HWIBridge, with a domain whitelist; docs admit "We are currently working to make this process much easier and simpler." https://github.com/cryptoadvance/specter-desktop/blob/master/docs/hwibridge.md

### 3. Notifications / background
- Tray icon with a status line ("Launching Specter ..."), "Show Specter", preferences and quit (`uiHelpers.js` `initTray`). The Electron shell starts and stops the `specterd` daemon.
- Headless service mode is documented (`docs/daemon.md`). OS notifications: not found (UNVERIFIED).

### 4. Onboarding on desktop
- Order: choose connection (Electrum server or Bitcoin Core node), "Add a new device" (select signing device, upload public keys), "Create a new wallet" (type, pick devices, configure) (README).
- Key import options per device, from UI strings: "Get via USB", "Scan QR code", "Paste xpub", "Upload from SD Card", "Scan, paste or load xpubs" (https://github.com/cryptoadvance/specter-desktop/blob/master/babel/messages.pot).
- Multisig guide requires registering the wallet on each signer: "Signing devices can import (via USB, QR-Code, or SD-Card) the multisig-wallet file from Specter Desktop (Wallet --> Settings --> Export --> Export to wallet software)." https://github.com/cryptoadvance/specter-desktop/blob/master/docs/multisig-guide.md
- Backup: "Keep a copy of all (master) public keys and fingerprints (i.e. the Specter 'Printable PDF backup') with every seed backup." UI string "Save Backup PDF". FAQ: "you can recreate it as soon as you have master public keys of ALL the devices", but "If your ~/.specter folder is gone and only one of your devices is lost without a backup, then all your funds are LOST, even if you have a 1/4-multisig-wallet."
- Guide tells users to test recovery in a second app: "Recreate the (watch-only) wallet with a different software, e.g. Sparrow Wallet".

### 5. USB / QR / file signing
- Explicit per-transport buttons (UI strings): "Sign via USB (HWI)", "Sign with QR codes", "Sign with SD Card file", "Sign Transaction with file", "Sign with Bitcoin Core"; plus "Scan signed transaction", "Paste signed transaction", "Load signed transaction from file", "Save transaction to file", "Paste base64-encoded PSBT transaction here to import."
- How these are arranged on screen (one row, or per device) was not seen: only the string catalogue was read, and the template was not located. UNVERIFIED.
- No camera: paste or file ("The file should contain either base64 or binary encoded PSBT."). No QR-from-image/screen option was found in the string catalogue. Camera through Tor Browser fails: "Specter-DIY needs the camera which is not available in the Tor-browser (yet)" (faq.md); open issue #536.
- Pending work is visible on the wallet: strings "Funds waiting in unsigned transactions".

### 6. Desktop security UX
- App login only, no encryption at rest: "Does the Specter password encrypt my wallet data files? No. Specter authentication protects access to the app/session, but it does not encrypt the whole Specter data folder at rest." Advice is OS disk encryption. Auth modes `none`, `rpcpasswordaspin`, `usernamepassword` (faq.md).
- Address check on device: strings "Scan to Verify Address on Your Device", "Verify address via QR code".
- Electron shell verifies the `specterd` binary hash before running it ("Specterd version could not be validated. Trying again to download the Specter binary ...", `main.js`).

### 7. Distribution and updates
- Assets (v2.4.0): `Specter-Setup-v2.4.0.exe`, `Specter-v2.4.0.dmg`, `specter_desktop-v2.4.0-x86_64-linux-gnu.tar.gz`, `specterd` zips (osx arm64/x64, win64, linux), PyPI sdist, `SHA256SUMS` + `SHA256SUMS.asc`. Also pip, Docker and node-box app stores (Umbrel, RaspiBlitz, Start9, MyNode) per `docs/install_guide.md`.
- Signing: CI "signs SHA256SUMS with the Specter Signer GPG key"; "macOS signs + notarizes if APPLE_CERTIFICATE_BASE64 et al." are set, with an "unsigned fallback" (https://github.com/cryptoadvance/specter-desktop/blob/master/docs/release-guide.md). Windows Authenticode: not mentioned (UNVERIFIED).
- Updates: flash banner "Upgrade notification: new version {latest} is available." (`helpers.py`); install is manual: "Manual Updates: You'll need to check for updates and download new versions manually" (install_guide.md).
- Stores: Homebrew cask `specter` is at 2.0.5 while upstream is 2.4.0 (https://formulae.brew.sh/cask/specter). Not on Flathub or Snap under the ids tried.

### 8. User complaints
- Reaction counts are low (top is 5). Relevant ones: #1263 "Post Mortem for False Positive Trojan Alarm" (Windows Defender flagged the v1.4.6 installer: "Detected: Trojan:Win32/FormBook.AVP!MTB", https://github.com/cryptoadvance/specter-desktop/issues/1263); #836 Homebrew request; #1728 "Multisig beginner guide missing in specter".
- QR/camera: #904 "Scanning QR Codes does not work" (21 comments), #854 "Laptop not recognizing QR code", #536 Tor blocks QR scanning (open), #709/#1388 camera selection (open), #2323 autofocus override "resulting in poor QR reading" (open), #2282 "Camera not turning off in importing wallet flow".
- Update breakage: #1815 "macOS: Internal Server Error when updating to 1.10.4", #2413 "Failed to load database path after update" (open), #2393 "Unable to start Specter 2.0.2 on Linux".
- Links: https://github.com/cryptoadvance/specter-desktop/issues/<n>

---

## Electrum (4.8.4)

### 1. Desktop layout
- Qt6 app ("migrate from Qt5 to Qt6", 4.6.0 notes). Single window with a top tab bar: History, Send, Receive, plus optional Addresses, Channels, Coins, Contacts, Console, Notes toggled from the View menu (`electrum/gui/qt/main_window.py`, https://github.com/spesmilo/electrum/blob/master/electrum/gui/qt/main_window.py). Menus File, Wallet, View, Tools, Help. Status bar with lock, network and update buttons. Official screenshots: https://github.com/spesmilo/electrum-docs/tree/master/png (not viewed).
- Heavy keyboard support: Alt+1..n and Ctrl+PgUp/PgDn switch tabs, Ctrl+R/F5 refresh, Ctrl+F find, Ctrl+W/Ctrl+Q close, Ctrl+1..n recent wallets, mnemonic letters on every menu (`&File`, `&Wallet`...).
- Transactions open in a separate dialog with buttons "Sign", "Broadcast", "Add to History", "Share" (menu: "Copy to clipboard", "Show as QR code", "Save to file") and "Combine" > "Merge signatures from" (`transaction_dialog.py`).

### 2. Multi-device for one person
- Electrum ships for Android too (Google Play, F-Droid, APKs on https://electrum.org). The repo has two GUIs, `qt` and `qml` (https://github.com/spesmilo/electrum/tree/master/electrum/gui); release notes head the sections "Qt GUI (desktop)" and "QML GUI & Android".
- Two bundled plugins are declared for both GUIs. LabelSync (`"available_for": ["qt", "qml", "cmdline"]`): "Save your wallet labels on a remote server, and synchronize them across multiple devices where you use Electrum. Labels, transactions IDs and addresses are encrypted before they are sent to the remote server." (https://github.com/spesmilo/electrum/blob/master/electrum/plugins/labels/manifest.json). Nostr Cosigner (`"available_for": ["qt", "qml"]`): "It sends and receives partially signed transactions from/to your cosigner wallet. PSBTs are sent and retrieved from Nostr relays." (https://github.com/spesmilo/electrum/blob/master/electrum/plugins/psbt_nostr/manifest.json).
- So the model is: the wallet itself is rebuilt on each device from seed/xpubs; only labels sync, and only through an opt-in plugin; PSBTs travel between cosigner devices over Nostr, by file or by QR. No doc statement was found on running one cosigner's wallet on both a phone and a computer (UNVERIFIED).
- Multisig doc assumes separate wallets on separate machines, each built from its own seed plus the others' master public keys.

### 3. Notifications / background
- System tray icon created at startup (`QSystemTrayIcon`, `gui/qt/__init__.py`); incoming transactions use `self.tray.showMessage("Electrum", message, ..., 20000)`. Tooltip deliberately omits balance: "don't include balance in systray tooltip, as some OSes persist tooltips".
- Config option to hide on startup when the tray is visible (`GUI_QT_HIDE_ON_STARTUP`). Closing the window ends the process: open issue #10393 (2026-01-02) "when I close Electrum, the tray icon also disappears. I'd like for electrum to minimize to tray".
- Cosigner plugin shows a prompt when a PSBT arrives: "A transaction was received from your cosigner." / "Do you want to open it now?" (`plugins/psbt_nostr/qt.py`). Only while the app runs (UNVERIFIED for background delivery).

### 4. Onboarding on desktop
- Wizard: File > New/Restore, pick wallet type, then seed or keys. Multisig: "Each cosigner needs to do this: In the menu select File->New, then select 'Multi-signature wallet'. On the next screen, select 2 of 2. After generating a seed (keep it safely!) you will need to provide the master public key of the other wallet." and "You will need to do this in parallel for the two wallets. Note that you can press cancel during this step, and reopen the file later." https://github.com/spesmilo/electrum-docs/blob/master/multisig.rst
- Xpub exchange is manual copy/paste or QR; correctness check is by eye: "Check that both wallets generate the same set of Addresses."
- Hardware cosigners: "Coldcard: add feature to upload multisig wallet configuration to Coldcard via USB" (release notes).
- Backup: File > "Save backup" (wallet file copy); seed on paper.

### 5. USB / QR / file signing
- Cosigner transport, per docs: "you can transfer the file on a usb stick", "you can use QR codes", "you can use a remote server, with the CosignerPool plugin." Docs are stale on the third: 4.6.0 notes say "Nostr Cosigner: This plugin facilitates the exchange of PSBTs between cosigners of a multisig wallet. It replaces the former 'Cosigner pool' plugin. Instead of relying on a central server, it uses Nostr to send/receive PSBTs." Button text: "Send to cosigner"; confirmation "Your transaction was sent to your cosigners via Nostr."
- Every text input that can take a QR has three sources in one menu: "Read QR code with camera", "Read QR code from screen", "Read QR code from file", plus "Paste from clipboard" and "Read file" (`gui/qt/util.py`). "From screen" is the camera-less path on a desktop.
- Load side: Tools > Load transaction > "From file", "From text", "From the blockchain", "From QR code".
- QR format gap: #7905 "Support UR2.0 QR codes (for PSBTs)" is open with 16 thumbs-up: "It's implemented in almost all software and hardware wallets that support QR PSBT's. Electrum should add support for it."
- USB hardware wallets are plugins: bitbox02, coldcard, jade, keepkey, ledger, trezor (plugins dir).

### 6. Desktop security UX
- Two layers: "Your seed and private keys are encrypted using AES-256-CBC" and "your wallet file may be encrypted on disk"; "Wallet file encryption is activated by default since version 2.8." https://github.com/spesmilo/electrum-docs/blob/master/faq.rst
- 4.6.0 added an unlocked session: "When a password-protected wallet is unlocked, its password is kept in memory, and signing transactions will not require to enter the password. The unlocked state is rendered by the 'open lock' icon in the status bar."
- Screen capture defence on Windows: "by default screenshots will contain black rectangles in place of the Electrum windows, to try to avoid leaking secret keys" (4.6.0, "Inspired by Windows Recall").
- Phishing history shapes the copy. Site banner: "Warning: Do not download Electrum from a source other than electrum.org." In 2018 servers could show rich-text errors: "the server you are connected to can try to trick you by telling you to install malware (disguised as an update)" (https://github.com/spesmilo/electrum/issues/4968, 21 thumbs-up).
- Warns on close during sensitive work: "show warnings on wallet close if there are sensitive pending operations" (4.6.0).
- "support biometric authentication" appears under "QML GUI & Android" in the 4.7.0 notes, not under the desktop section; desktop OS keychain use: not found (UNVERIFIED).

### 7. Distribution and updates
- Files (https://electrum.org): source `.tar.gz`; Linux `x86_64.AppImage`; Windows standalone `.exe`, `-setup.exe` installer, `-portable.exe`; macOS `.dmg`; Android APKs. Each has a `.asc`.
- "Our executables are reproducible, and are signed independently by several builders. The current executables have been signed by ThomasV, SomberNight, Emzy, felixb".
- No hashes on purpose: "an attacker would be able to create valid hashes, this is why we do not publish hashes of our binaries here, it does not bring any security".
- Windows: "Electrum Windows builds are signed with a Microsoft Authenticode code signing certificate in addition to the GPG-based signatures. The advantage of using Authenticode is that Electrum users won't receive a Windows SmartScreen warning" (https://github.com/spesmilo/electrum/blob/master/contrib/build-wine/README.md). macOS: codesigned as "Developer ID Application: Electrum Technologies GmbH" and notarized (`contrib/osx/README.md`).
- Antivirus stance: "Electrum binaries are often flagged by various anti-virus software. There is nothing we can do about it, so please stop reporting that to us."
- Updates: opt-in on first run ("Would you like to be notified when there is a newer version of Electrum available?"), then a status bar button "Update to Electrum {} is available" linking to the site; the version announcement from `https://electrum.org/version` is checked against hard-coded signing keys (`update_checker.py`). Manual install: "To upgrade Electrum, just install the most recent version." Downgrades may fail: "The older version will not always be able to read the new wallet file."
- Stores: Flathub `org.electrum.electrum` 4.8.4 exists but is community-run and unverified (API: `"verified":false`; issue #8974 "Verify Electrum Flatpak", 9 thumbs-up). Homebrew cask 4.8.4 points to download.electrum.org. winget has `Electrum.Electrum` up to 4.8.4 (publisher of the manifest not checked). Snap `electrum`: not found.

### 8. User complaints
- Top reactions: #7544 Taproot (57), #7557 Apple Silicon native build (51), #4968 server-message phishing (21), #7905 UR2 QR codes (16, open), #8974 Flatpak verification (9, open).
- Camera: #7725 segfault opening Preferences on macOS from camera handling, #6018 "Windows Install: Camera Function not working", #6901 crash launching QR reader, #7963 crash on camera access (macOS), #7366 "Virtual webcams prevent Electrum open real webcam on Win10" (open). Notes show scanner rework: "rework QR code scanning on Windows and macOS (#7365)" (older release), "qr-reader: macos: add runtime requesting of camera permission" (4.6.0, desktop section) and "barcode scanning with QtMultimedia and zxing-cpp QR recognition" (4.8.3, under "GUIs"). The 4.6.0 line "replace QR code scanning library to make scanning fun again" is under "Android".
- Multisig coordination: #3160 "Cosigner Pool Fails to send transaction to cosigner" (20 comments), #5715 "Need a way to represent a cosigner: (xfp, derivation prefix, xpub, script type)" (open), #6088 "2of2 multisig wallet can seemingly spend coins without needing other cosigner" (open), many hardware-cosigner signing failures (#5446, #1975, #2738).
- Phishing reports: #5056 "'Security Update' phishing again", #5070, #5190.
- Tray: #10393 (open), #529, #3023.
- Links: https://github.com/spesmilo/electrum/issues/<n>

---

## Keystone (Keystone 3 Pro, firmware 4.0.2) with desktop software

### 1. Desktop layout
n/a. No Keystone desktop app was found: the guide lists a mobile app (Keystone Nexus) and third-party wallets; firmware updates run in a browser page (https://guide.keyst.one/docs/btc-firmware-update-usb). The desktop UI is Sparrow's.

### 2. Multi-device for one person
- The device pairs with many apps at once by showing a QR: "Tap the '...' icon and select 'Connect Software Wallet'" (https://guide.keyst.one/docs/sparrow). Each paired app is a watch-only view; nothing is synced between them.
- Nexus (phone) adds wallets by "[Scan to connect]" (https://guide.keyst.one/docs/nexusfaq).

### 3. Notifications / background
n/a (air-gapped device).

### 4. Onboarding with desktop software
- Single-sig: device shows QR, Sparrow "[Airgapped Hardware Wallet] and locate 'Keystone' ... Click on [Scan...]", then "[Apply] ... set a password".
- Multisig is created in the desktop wallet and imported back: "one can choose to create one on Sparrow, with Keystone as one of the Multisig participants, and then import it into Keystone 3 Pro." (https://guide.keyst.one/docs/btc-multisig-sparrow) Import "Via Camera" or "Via MicroSD Card" (https://guide.keyst.one/docs/btc-multisig).
- The device shows cosigners and asks for a human cross-check: "Compare wallet information with your co-signers or other wallets to ensure all information matches." and "Securely back up your wallet configuration; otherwise, irreversible loss of assets may occur."
- Mixed-vendor example in the official guide: Keystone by QR, Coldcard by microSD, in one Sparrow wallet.

### 5. USB / QR / file
- QR both ways with the computer's webcam: "Click [Show QR] on Sparrow Wallet" > device scans, signs, shows a QR > "Click [Scan QR] on Sparrow Wallet, then scan the QR code shown on Keystone." (https://guide.keyst.one/docs/btc-multisig-sparrow)
- microSD is offered for xpub and multisig-config transfer ("QR code or microSD card import"). Signing a PSBT from microSD on Keystone: not shown in the pages read (UNVERIFIED). The Sparrow docs do list Keystone under SD card devices ("Coldcard, Keystone, Passport or other airgapped hardware wallet using an SD card", https://sparrowwallet.com/docs/).
- USB exists and can be switched off: "Keystone 3 Pro supports secure USB data transmission ... Disable it when you want to change it to a charge-only mode." (https://guide.keyst.one/docs/turn-off-USB-data-transfer). USB for firmware needs an on-device tap: "Tap [Approve] to grant your Keystone wallet USB access".
- No documented path for a desktop without a camera in the Sparrow guides read; the single-sig Sparrow page even skips the scan-back step (goes from device QR straight to "Click [Broadcast Transaction]"), a docs gap.

### 6. Security UX
- "it's recommended to use Keystone to view or generate receive addresses ... because the internet-connected instance is prone to malware."
- "do not scan any external QR codes that were not generated by your Keystone device."
- Signing needs "passcode or fingerprint" on the device.

### 7. Distribution and updates
- Firmware only. Release notes publish "SHA-256 of the signed keystone3.bin for each firmware variant" (Web3, BTC Only, Cypherpunk) and source checksums (https://github.com/KeystoneHQ/keystone3-firmware/releases/tag/4.0.2); the GitHub release has no binary assets. Update via microSD or "WebUSB Update" in a browser. Checksum docs: https://guide.keyst.one/docs/verify-checksum (not read).

### 8. User complaints
Only one title search was run on the firmware repo (sparrow / QR / scan). Relevant hit: #2294 (open, 2026-09-24) large multipart QR payloads rejected after a full scan: the validator "hard-rejects any input longer than MPU_SANDBOX_CBOR_INPUT_MAX_SIZE = 14 * 1024 = 14336 bytes" (https://github.com/KeystoneHQ/keystone3-firmware/issues/2294). Other "Invalid QR Code" reports: #2326, #2335. Size limits on the signer side are a real constraint for large PSBT-like payloads. Webcam complaints land in the companion apps (see Sparrow 8).

---

## Camera-less desktops with other air-gapped signers (brief)

- Coldcard: "The COLDCARD supports the following transfer methods: SD card, Virtual Disk (if enabled), NFC (if activated), or QR code (Q only)." Virtual Disk makes the device appear as a USB drive so the desktop just saves a file: "Save the PSBT to the Virtual Disk, being sure to use the .psbt extension"; with "Enable & Auto" the device "will initiate the signing process immediately." https://coldcard.com/docs/ready-to-sign/ . Coldcard Q "Key Teleport" passes "Multisig PSBTs ... along to each signer" (https://coldcard.com/docs/key-teleport/).
- Passport: transport depends on the paired wallet. The Bitcoin Safe entry offers both ("choose Single-sig or Multisig, and QR Code or microSD"); the Sparrow entry read shows only QR ("Connect Wallet > Sparrow > Single-sig > QR code", "Present the animated QR codes being displayed by Passport Core, to the camera on your computer"); several mobile wallets are QR only (https://docs.foundation.xyz/passport/connect). Sparrow's own docs index lists Passport among SD card devices (https://sparrowwallet.com/docs/). Whether Passport's menu offers microSD for Sparrow: UNVERIFIED.
- SeedSigner: QR only by design: "Can only receive data via reading QR codes with its camera. Can only send data by displaying QR codes on its screen." (https://github.com/SeedSigner/seedsigner#readme). A desktop without a camera cannot read its signed output with the wallets above unless the QR reaches the screen another way (Electrum's "Read QR code from screen"/"from file").

---

## Cross-cutting observations

1. One transaction screen collects all signatures and offers every transport. Sparrow puts Show QR / Scan QR / Save Transaction / Load Transaction / Sign in one row under a signature progress bar (verified in the layout file). Specter has separate actions "Sign via USB (HWI)", "Sign with QR codes", "Sign with SD Card file" (labels verified, arrangement not seen). Electrum has Sign, Share (clipboard / QR / file) and Combine in the transaction dialog. No "advanced mode" gate for file or paste was seen in any of the three.
2. Webcam scanning is the weakest link on desktop. Sparrow and Electrum each replaced their camera library at least once, and all three trackers have open camera issues (wrong default camera, virtual cameras, lid closed, autofocus, crashes). Camera pickers and resolution toggles were added after complaints. Anti-pattern: QR scan with no fallback on the same screen.
3. Of the three, only Electrum was found to offer "Read QR code from screen" and "from file" next to the camera option. In Sparrow and Specter nothing equivalent was found in the files and searches described above; their fallback is file/paste. Hardware vendors cover camera-less desktops with microSD, USB virtual disk or NFC.
4. Multisig setup is a two-way trip in every product: collect keys into the coordinator, then export the wallet definition back to each signer (QR, file, USB) and have a human compare it. Docs treat the descriptor/config backup as mandatory and warn about fund loss without it. Printable PDF backups (Specter "Save Backup PDF", Sparrow descriptor "Save PDF") are the common artefact.
5. Cosigner coordination between people is mostly out of band. Electrum is the only one with a built-in channel (Nostr relays, replacing a central "Cosigner Pool" server), and its docs still describe the old plugin. Sparrow and Specter rely on passing files/QRs.
6. Nobody auto-updates. All three show an in-app notice that links to the website; Sparrow and Electrum check a signature on the version announcement. Electrum asks for consent to the check on first run. Electrum's 2018 fake-update phishing shows why an in-app message that says "install this" is dangerous when any server can inject text.
7. Verification is PGP everywhere, but usability differs: Electrum signs each file with several builders' keys and refuses to publish hashes; Sparrow and Specter sign a hash manifest; Sparrow alone lets the installed app verify the next download by drag and drop.
8. OS trust signals matter in practice: Electrum states Authenticode avoids SmartScreen warnings; Specter had a Defender false positive that needed a post-mortem; Electrum tells users to stop reporting antivirus flags. Sparrow and Specter have CI steps for macOS signing and notarization (Specter with a documented unsigned fallback when secrets are absent); Electrum documents a sign-and-notarize script.
9. Linux packaging is a standing complaint. Sparrow's most-reacted issue is the missing Flatpak/AppImage; Electrum's Flatpak exists but is unofficial and unverified; Specter's Homebrew cask lags upstream by several releases. Unofficial store listings drift.
10. Tray support is partial and inconsistent: Sparrow has minimize-to-tray on Windows/macOS but not Linux; Electrum has a tray icon and tray notifications but quits on close; Specter keeps a tray menu for its daemon. None documents autostart or notifications while closed.
11. Password scope varies and is spelled out: Sparrow encrypts the wallet file and frames the password as privacy for watch-only wallets; Electrum encrypts keys and file and added an explicit unlocked state; Specter states its password does not encrypt data at rest. Inactivity auto-lock is requested but absent in Sparrow.

## Could not verify

- Sparrow: default/minimum window size; whether the Windows MSI is Authenticode-signed; winget / Microsoft Store / Mac App Store presence; autostart; OS-keychain use; clipboard clearing; whether transaction toasts reach the OS notification centre.
- Sparrow has no multisig guide of its own in /docs; the multisig steps above come from Keystone's guide and from UI labels in source.
- Specter: Windows code signing; OS notifications; on-screen arrangement of the sign options and which show for which device type; whether the published v2.4.0 macOS build is actually notarized (the guide allows an unsigned fallback); current look of the UI (screenshot in README is from 2023).
- Electrum: any official guidance on running the same cosigner wallet on Android and desktop; whether the Nostr cosigner plugin delivers anything while the app is closed; who publishes the winget manifest; default window size. Docs screenshots were listed but not viewed.
- Keystone: PSBT signing via microSD on the device; any USB signing with Sparrow/Specter/Electrum; Keystone pages for Electrum and Specter (URLs tried returned 404); existence of any desktop companion app (none found, not proven absent); user complaints beyond one title search.
- Reaction counts are thumbs-up only, as returned by `gh issue list` on 2026-12-06.
- Homebrew casks are published by Homebrew; whether the projects maintain them was not checked.
