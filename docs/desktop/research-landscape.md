# Desktop and phone-plus-computer UX in wallets and multi-device apps: what the field does, and what it means for Zafe

Researched 2026-12-06. Sources are official docs, help centres, GitHub repos, releases and issues, and the live Safe web app. Every claim has a URL. Where I could not read a source directly I say so, and section 9 lists what stayed unverified.

Detailed notes, with more quotes and more products than this report repeats, are in `notes/`:

- `notes/core-multisig.md` (Safe, Nunchuk, Keeper, Casa, Unchained, Squads, Den, Fireblocks, BitGo, Vultisig, Frostsnap)
- `notes/btc-desktop.md` (Sparrow, Specter, Electrum, Keystone, air-gapped signers)
- `notes/single-user-desktop.md` (Ledger Wallet, Trezor Suite, Exodus, Rabby Desktop, Frame)
- `notes/zcash-desktop.md` (Zkool, Ywallet, Zingo PC, Zecwallet, Zodl, ZF frost-tools, others)
- `notes/multidevice-models.md` (Signal, WhatsApp, 1Password, Bitwarden, Telegram)
- Screenshots of Safe's web app were taken during research and not kept.

How the evidence was gathered. I researched the multisig cluster myself. Four parallel research agents covered the other clusters under a rule of "URL plus verbatim quote, or mark it unverified". I spot-checked the claims that feed the ranking against the raw source (Zkool docs, Ledger's string file, Signal's blog). Quotes that came through the web-fetch tool pass through a small model, so treat their wording as near-verbatim. Quotes from source code, release notes and GitHub issues are exact.

---

## 1. The test every pattern has to pass: what a Zafe seat is

These facts come from `AGENTS.md` and `README.md` in the repo. They decide most of the ranking in section 7, so the designer should confirm each in code before building on it.

1. A seat is identity keys, a FROST key share and nonce state. Members pre-publish a pool of nonce commitments so that an approval is one tap. Nonces are deleted before a share leaves the device, and "never reuse" is a funds invariant.
2. A backup carries the seat's identity seeds and key share, and never its nonces (`crates/zafe-core/src/backup.rs`, `docs/app-notes.md` line 899). Restoring it on another device needs no approval from anyone. The restored device is the same member with the same identity.
3. A restore marks the state directory so that the next proposal load logs `PoolReset` once (`mark_pool_reset` in `app/rust/src/api/proposals.rs`). That retires the member's unassigned commitments, which are the ones the original device holds nonces for. So a restore is visible in the vault log, and it breaks one-tap signing on the device it was copied from.
4. One identity has one relay inbox. Clients read it from cursor 0 and ack by cursor, and envelope sequence numbers are issued per process. Two running copies of one seat would share that inbox and publish commitments under one name while holding different nonces. I did not trace what the code does next. Nothing in `AGENTS.md` describes two copies as a supported state.
5. A member with no backup gets the seat back through a seat move. That takes t approvals, helpers, safety words per co-signer and a wait, and the old phone can veto with "Keep my seat". A seat move gives the new device a new identity key.
6. Membership size is fixed. Changing t or n needs resharing, which is a prototype and not shipped.
7. Push is FCM only. The relay also has long polls (`POST /v1/wait`), so a running desktop app can hear about new work, and a closed one hears nothing.
8. Viewing keys for auditors already exist, and a headless member (`zafe` CLI) already runs on desktop for tests.
9. The relay is blind and there is no account, no email and no telemetry.

Put together: Zafe cannot do what most wallets mean by "sync my wallet to my computer". A backup can already put a seat on a second device, and the protocol treats that as a replacement, not as a second copy. That one constraint separates Zafe from almost every product below, and the two products that share it (Vultisig, Frostsnap) are the most useful to read.

---

## 2. Multisig and treasury products

### 2.1 Safe{Wallet} (web) and Safe{Mobile}

Desktop app. Safe had a desktop app and dropped it. On Safe's forum in June 2023, a reply to "Has the product focus shifted from the desktop app to the web app?" said: "We will be deprecating this soon." (https://forum.safefoundation.org/t/is-the-safe-desktop-app-deprecated/3583; the page does not state the replier's role, so I cannot confirm it was official). The current release ships only a web tarball (https://github.com/safe-global/safe-wallet-monorepo/releases/tag/web-v1.111.0). The "desktop" product is a browser tab.

The web app holds no key. "The Safe web interface does not hold a private key." "Therefore it cannot sign or execute transactions." (https://help.safe.global/en/articles/8997878213-why-do-i-need-to-connect-a-signer-wallet). It works read-only with no wallet connected. I loaded a public Safe and saw every screen with "New transaction" disabled.

Layout, observed live at 1440x900 (screenshots listed above):

- A fixed left sidebar, about 230 px, collapsible. "New transaction" sits at the top, then Overview, Assets, Transactions, Address book, Apps, Settings, then a DeFi group, with Help at the bottom.
- A top bar with the account switcher (name, address, a "3/7" threshold chip, balance), network, search, a notifications bell and "Connect Wallet".
- Transactions has three tabs, Queue, History and Messages.
- A history row is one line (nonce, type, amount, time, status). It expands in place into two columns. The left shows what the payment is. The right is an "Audit log 3/3" timeline: Created by, Signed (1/3) by, Signed (2/3) by, Signed (3/3) by, Executed by, each with a timestamp.
- Overview puts "Pending transactions" in its own card on the right ("No transactions to sign").
- History has an Export button ("Export your transaction history for financial reporting.").

Phone and computer. There is no pairing. Both read the same queue from Safe's servers. The phone signs because the user imports an owner key into it: "you need to import an owner key by importing a seed phrase or directly a raw private key" (https://help.safe.global/en/articles/6250843247-how-signer-keys-are-stored). The rebuilt mobile app (October 2025) is positioned as the co-signer's tool: "Signer-first Design: Specifically optimized for co-signing and quick action on queued transactions." and "Real-time Notifications: Instant alerts for pending and executed transactions" (https://safe.global/blog/secure-signing-now-seamlessly-mobile-safe-labs-introduces-an-all-new-safe-mobile-app). The marketing line is "Track and sign transactions on the go" (https://safe.global/mobile).

Roles without keys. Safe has a proposer role: "Proposers are addresses that can prepare and suggest transactions for your Safe without having the ability to sign them." They can "Create and propose new transactions, prepare transaction details including complex batch payments" and cannot "Sign transactions, or modify Safe settings" (https://help.safe.global/en/articles/1671337645-proposers). Workspace (June 2026) goes further and lets people in by email with no key: "Team members can now log in with an email address", with the caveat "Email login doesn't replace wallet signing." (https://safe.global/blog/introducing-workspace-the-onchain-operating-environment-for-treasury-teams).

Per device or shared. The local address book is "Personal to your browser or app data", and "If you clear browser data, reset local app data, or use another browser/device without importing your data," the entries "may not be available". It has CSV import and export. The Workspace address book "is shared with members of a Workspace", admins edit and members view (https://help.safe.global/articles/9590725697-address-book).

Notifications on desktop. Browser web push, per browser and per Safe. Confirmation requests need proof of ownership: "enabling notifications, specifically 'Confirmation requests' requires you to verify your ownership per Safe with a signature." (https://help.safe.global/en/articles/9750082418-how-to-start-receiving-web-push-notifications-in-the-web-wallet).

What this means for Zafe. Safe's split is the cleanest in the field: the big screen is where you read, prepare, audit and export, and the phone is where a co-signer says yes. Zafe's users already have the phone half. The expand-in-place row with the audit timeline is the single most reusable desktop pattern I saw, because Zafe's vault log already holds exactly that data (who proposed, who approved, who sent). The risk in copying Safe is its server. Safe can show a queue to anyone because its backend knows everything. Zafe's relay is blind, so a keyless desktop has nothing to read unless a member's device gives it something.

### 2.2 Nunchuk

A full desktop peer. Nunchuk ships a Qt desktop app (https://github.com/nunchuk-io/nunchuk-desktop, 2.9.6 on 2026-11-26) alongside iOS and Android (2.9.7 on 2026-12-02, https://apps.apple.com/app/id1563190073), released in step.

Group wallets. Create with "Open Nunchuk → Add Wallet → Select Group Wallet." Join with "Simply tap the invite link on your phone. Alternatively, scan the QR code or manually paste in the wallet link". The redesign in February 2025 happened because the first design tied encryption to a per-device key: "the reliance on separate Matrix encryption keys for end-to-end-encrypted (E2EE) communication turned out to be inconvenient and prone to issues when users switched devices or reinstalled the app". Now keys derive from the wallet descriptor, and "By backing up this file, you can reconstruct the group wallet and its encrypted communication channel whenever you need." The post advertises own-device use: "Securely manage funds across multiple devices for yourself" (https://nunchuk.io/blog/group-wallet).

One person, two devices. Nunchuk's answer is one key per device, each a separate signer in the multisig. Its own guide is titled "Creating a self-managed, multi-device multisig wallet" (resources.nunchuk.io; the host did not resolve when I tried, so I have this only from a search summary and from users citing it in issues). A software key signs only on the device that holds it.

That model is where its worst bugs live:

- "I ended up creating two different accounts with separate emails and followed the guide for setting up a collaborative wallet. It was a bit of a roundabout way" (https://github.com/nunchuk-io/nunchuk-desktop/issues/63). The person had to pretend to be two people.
- Signatures made on one device not appearing on the others (https://github.com/nunchuk-io/nunchuk-desktop/issues/19, https://github.com/nunchuk-io/nunchuk-desktop/issues/41).
- "if a 'ready to broadcast' TX is canceled on mobile (android) it does not get canceled in desktop version, even after restarting the desktop app." (https://github.com/nunchuk-io/nunchuk-desktop/issues/50)
- "Signing out all devices remotely doesn't work." and the device list showing more devices than the user owns (https://github.com/nunchuk-io/nunchuk-desktop/issues/30).

Desktop details. Webcam selection fails with more than one camera (https://github.com/nunchuk-io/nunchuk-desktop/issues/87), and a user asked for "a magnify Option for the QR window" because a hardware signer could not read a QR on a 15 inch laptop (https://github.com/nunchuk-io/nunchuk-desktop/issues/41). One of the two most-voted issues (3 votes each, tied with the Flathub request) is that you cannot copy an xpub from a screen that shows it (https://github.com/nunchuk-io/nunchuk-desktop/issues/45).

Distribution. AppImage for x86_64 and aarch64, macOS dmg for both chips, Windows installer and portable zip, with `SHA256SUMS` and `SHA256SUMS.asc`. The notes are candid: "macOS: DMG containing a Developer ID signed, notarized and stapled app." "Windows: unsigned setup EXE", and the filenames say `-unsigned`. "Reproducible-build verification is active for Linux x86-64 and ARM64. Windows and macOS remain standby." (https://github.com/nunchuk-io/nunchuk-desktop/releases/tag/2.9.5). A Flathub request is open (https://github.com/nunchuk-io/nunchuk-desktop/issues/77).

What this means for Zafe. Nunchuk proves that "each device is its own signer" works for one person across phone and laptop, and also shows the cost. Cross-device state bugs (a cancel that reaches one device and not the other) are the complaints. Zafe has an advantage: its vault log is one ordered, signed history that every member replays, so "cancelled on one, still open on the other" cannot persist the way it does in Nunchuk. I could not verify Nunchuk's desktop layout from a primary screenshot. Its own homepage shows only the phone.

### 2.3 Bitcoin Keeper and Keeper Desktop

The phone is the wallet. The desktop app exists only to reach USB hardware: "Keeper Desktop is a companion desktop app that allows you to securely use hardware wallets with the Bitcoin Keeper mobile app." "Use with the Bitcoin Keeper mobile app to: Add device, perform healthcheck, verify address, and sign transactions." (https://github.com/bithyve/keeper-desktop/releases/tag/keeper-desktop-v0.2.0).

The whole app is a welcome screen, a connect screen and some modals. The desktop shows a QR that carries a fresh channel key, the phone scans it, and the two talk over an encrypted socket. The copy in the source reads "This QR will give your mobile app the key to establish a secure E2E…", "Scan Me", and "Make sure no one is around you when you scan this. You can always refresh to get fresh key session." (https://github.com/bithyve/keeper-desktop/blob/main/src/screens/ConnectScreen/ConnectScreen.tsx, https://github.com/bithyve/keeper-desktop/blob/main/src-tauri/src/channel.rs). The desktop keeps no wallet state.

It is a Tauri app with rpm, deb, AppImage, dmg, exe and msi builds plus signed checksums (https://github.com/bithyve/keeper-desktop/releases).

What this means for Zafe. This is the cheapest shape a desktop companion can take: the desktop shows a QR, the phone scans, and the phone's camera does the work. The desktop needs no camera, no keys and no storage. Zafe has no USB hardware to bridge today, but the same shape serves a different job, which is typing a payment on a real keyboard and handing it to the phone (section 7, approach B).

### 2.4 Casa

Casa is a phone app (https://apps.apple.com/app/id1314586706). I found no desktop app. A computer appears only as a web page for USB hardware keys. The phone produces a signing link, and "you must access that link from your laptop or desktop computer to sign the transaction." Moving it across is manual: "you can use AirDrop or other application to send the signing link instantly from your iPhone to your Mac", or "copy the link address URL from the phone, then paste it into a place where you can send it to yourself." (https://support.casa.io/knowledge/how-to-sign-with-a-hardware-device-without-email-access). It used to be email only. Casa changed it in 2021 because "we never want anything (including our email service, or yours), to prevent you from completing a transaction." (https://blog.casa.io/product-update-bitcoin-invoices-email-less-hw-signatures).

A mobile key follows the person to a new phone by restore or an encrypted QR backup (https://docs.casa.io/updates).

What this means for Zafe. "Send yourself a link" is a real, shipped phone-to-computer handoff, and it is clumsy. A QR on the computer screen that the phone scans is the same idea without the detour through a chat app.

### 2.5 Unchained

Web first. Hardware keys sign in the browser on a computer (https://help.unchained.com/how-do-i-sign-a-transaction-with-my-ledger; read through a search summary). The iOS app arrived in January 2026 and added drafting and routing: "Easily draft a transaction from your vaults directly in the iOS app", "You can now send signing requests to your connections, key agents, and Unchained directly from the iOS app.", "Start a draft, confirm details, and come back to complete it when ready." (https://www.unchained.com/blog/mobile-vault-spend-streamline-transactions-directly-from-your-ios-app).

What this means for Zafe. Drafts that survive across sessions matter once a payment is typed in one place and approved in another.

### 2.6 Squads and Den

Squads is a web app. Its "mobile" is the same site inside a wallet's browser: "The Squads app can also be used on mobile devices via in-app browsers of mobile wallets like: Phantom; Backpack; Solfare, and more." (https://docs.squads.so/main/additional-resources/squads-on-mobile). It splits roles three ways: "Proposer - only allows creating transactions in the Squad without allowing to vote or execute them", "Voter - only allows signing transactions", "Executor - only allows executing transactions" (https://docs.squads.so/main/navigating-your-squad/members/permissions).

Den sits on Safe and sells coordination. Its bots send reminders over Discord, Telegram, Slack and SMS until a transaction executes (https://docs.onchainden.com/notifications/overview; the site timed out on direct fetch twice, so this rests on a search summary).

What this means for Zafe. Both confirm that treasury teams work at a desk and want to be nagged where they already are. Den's bots are the pattern Zafe cannot copy as is. A bot that knows a payment is waiting is a server that knows a payment is waiting, which breaks the blind relay.

### 2.7 Fireblocks and BitGo (visible patterns only)

Fireblocks is the clearest "desk prepares, phone approves" product. Its App Store text: "Use the Fireblocks Mobile app to authorize operations initiated from your Fireblocks web console." "The Fireblocks Mobile app holds one crypto key share" and "Operations are initiated from the Fireblocks web console, and then a push notification is sent for approval using the Fireblocks Mobile app." (https://apps.apple.com/us/app/fireblocks/id1439296596). A key share is not in the phone's cloud backup, and a new phone needs re-enrolment that an owner approves (https://support.fireblocks.io/hc/en-us/articles/20538130228892-Cold-Wallet-Mobile-Key-Share-Backup-Recovery; the help centre blocks automated reads, so this is from a search summary).

BitGo's phone app is an approvals queue called BitGo Verify (https://support.bitgo.com/support/solutions/articles/158000466698-navigating-bitgo-verify; search summary only).

What this means for Zafe. Institutions that could have put a share on the desktop chose not to. The share lives on the phone, behind biometrics, and the desktop has none.

### 2.8 Vultisig, the closest analogue

Vultisig is a threshold-signature wallet where each device holds its own share. "Each device has its own share, and its own backup" (https://docs.vultisig.com/getting-started/backup-recovery). "Every share sits on a device you hold." "You need at least two devices. Add more if you want a fallback when one is gone." It recommends 2-of-3 and marks 2-of-2 "Not recommended". It covers groups too: "Shared control: each person holds a device share" (https://docs.vultisig.com/app-guide/creating-a-vault/secure-vault).

It ships on iOS and macOS, Android, and a Windows and Linux desktop app built with Wails (https://github.com/vultisig/vultisig-ios, https://github.com/vultisig/vultisig-windows/releases).

Pairing. One device shows a QR and the others scan it. They talk through "Vultisig relay server" or, in local mode, "local WiFi (mDNS)" (same Secure Vault page).

Adding a device is a ceremony. "Reshare changes which devices hold shares. Addresses stay the same. Funds stay put." It can "Add a device (for example 2-of-2 → 2-of-3)" or "Replace a lost device, if you still have the threshold". The docs are honest about what resharing does not do: "Resharing does not invalidate the old set—it creates a new parallel set." "Every share changes. Old backups belong to the old set only. Do not mix the two." (https://docs.vultisig.com/app-guide/vault-management/vault-reshare; I confirmed both sentences in the docs source, https://github.com/vultisig/docs/blob/main/app-guide/vault-management/vault-reshare.md).

Desktop without a camera. The desktop app accepts a QR as an uploaded image, and that path has had bugs. One issue: "A keysign QR saved with the download button (`VaultKeysignQR-*.png`) can fail to read when the co-signing device uploads it: 'Failed to read QR code'" because the saved image was too small for a dense code (https://github.com/vultisig/vultisig-windows/issues/5188). Another: "Upload QR button missing in Add Address screen (Windows)" (https://github.com/vultisig/vultisig-windows/issues/2631).

What this means for Zafe. Vultisig treats "my phone and my laptop" as two shares, and treats adding the laptop later as a reshare. That matches Zafe's cryptography, and it shows what Zafe lacks: resharing is not shipped, so in Zafe today a second device can only be a seat chosen when the vault is created. Vultisig's admission that old shares still work after a reshare is also a warning about promising "revoke" too easily.

### 2.9 Frostsnap, the closest technical cousin

Frostsnap is a Bitcoin FROST wallet with a Flutter and Rust app on desktop and Android. Today the app only coordinates and hardware devices hold the shares. The team plans software shares: "you will be able to have a key held by the device running the coordinator app (your phone or laptop). And with remote keygen and signing, multiple coordinator apps will be able to participate in the same wallet and talk to each other over NOSTR" (https://github.com/frostsnap/frostsnap/issues/619). That is the per-device-seat model again.

Three open issues read like a list of what Zafe will meet. The first two were filed on 2026-12-01 and 2026-12-02 by the same outside contributor, so they are one person's reports and days old. The third is from June 2026 and has a maintainer's answer.

- Layout. "the desktop app is the phone layout in a big window": "There's no menu bar and no keyboard shortcuts. Send and Receive sit in a floating bar at the bottom, transactions are cards sized for a phone, and most pages open as bottom sheets. There's also nowhere to see coins or addresses in a table, like in Sparrow. Everything works, but next to Sparrow it doesn't feel like a desktop wallet." The proposed fix is "a menu bar, keyboard shortcuts, a transactions table and a status bar", while "Verifying an address, the keygen check code and signing keep their full-screen prompts." (https://github.com/frostsnap/frostsnap/issues/711)
- Copied nonce state. "a signer whose saved nonce state is rolled back can be led into reusing a nonce, even by an honest app". The reporter lists who is exposed: "any software signer is affected by an SD card restored from a backup or cloned, a VM snapshot, or a restored state file", and "the in-app key planned in #619 is affected, since a phone or laptop restored from an OS backup rolls the app's state back." A follow-up says a test reproduced it, adds "a copy of the same state on a second signer signs from the original's streams too", and corrects the severity: "two uses aren't quite enough on their own. a third use exposes the share. it's still nonce reuse and still worth closing." It also notes a limit: "a rollback of both the signer and the coordinator to a matching older state can't be caught at this layer". (https://github.com/frostsnap/frostsnap/issues/694; no maintainer reply when I read it.) Zafe's design differs, since it deletes nonces before a share leaves and keeps them out of backups. The issue still shows which desktop habits cause trouble: OS backups, VM snapshots and copied state folders.
- Data at rest. A user dumped the desktop app's SQLite file and read device names from it. A maintainer answered: "The solution is to password encrypt the database on desktop", and "A short term mitigation is to use disk encryption on your machine, however this does not prevent other software from snooping once booted." (https://github.com/frostsnap/frostsnap/issues/506)

Also useful: Flutter's `mobile_scanner` covers only macOS on desktop, so Frostsnap wrote its own "Camera capture library for Linux and Windows, optimized for QR scanning." (https://github.com/frostsnap/frostsnap/blob/master/frostsnapp/desktop_camera/README.md). It ships AppImage, dmg, a zip and an APK, each with a `.asc` signature (https://github.com/frostsnap/frostsnap/releases/tag/v0.4.1).

---

## 3. Desktop coordinators and single-user wallets

### 3.1 Sparrow, Specter and Electrum

Layout. All three are desk tools and look it.

- Sparrow: "Sparrow is a tab based desktop wallet, but it doesn't use browser technology." (https://sparrowwallet.com/features/). One tab per open wallet, and inside it a left rail of six large buttons: Transactions, Send, Receive, Addresses, UTXOs, Settings (https://github.com/sparrowwallet/sparrow/blob/master/src/main/resources/com/sparrowwallet/sparrow/wallet/wallet.fxml). It has a full menu bar with "Hide Amounts", "Lock Wallet" and "Minimize to System Tray", and a status bar.
- Specter: a left sidebar listing Wallets, Devices and Services, with tabs in the main pane. Signers are objects you add once and reuse across wallets (https://github.com/cryptoadvance/specter-desktop#readme). Its Electron window has a minimum width of 1120.
- Electrum: a Qt window with top tabs, keyboard shortcuts on everything (Alt+1..n for tabs, Ctrl+F to find) and mnemonics on every menu (https://github.com/spesmilo/electrum/blob/master/electrum/gui/qt/main_window.py).

Signing transports sit side by side. Sparrow: "Transaction signatures are collected in the PSBT directly in the transaction editor." (features page), with Show QR, Scan QR, Save Transaction, Load Transaction and Sign in one row under a signature progress bar (https://github.com/sparrowwallet/sparrow/blob/master/src/main/resources/com/sparrowwallet/sparrow/transaction/headers.fxml). Specter labels them by transport: "Sign via USB (HWI)", "Sign with QR codes", "Sign with SD Card file" (https://github.com/cryptoadvance/specter-desktop/blob/master/babel/messages.pot). None hides file or paste behind an advanced switch.

The webcam is the weakest part of every desktop wallet. Sparrow's tracker has a crash opening the webcam on Windows 11 (https://github.com/sparrowwallet/sparrow/issues/1596), trouble with more than one camera (https://github.com/sparrowwallet/sparrow/issues/1567), and "When the default selected camera is not accessible (eg, lid is closed while using an external screen ...), it's impossible to scan any QR code" (https://github.com/sparrowwallet/sparrow/issues/1660). Sparrow changed its camera library in 2.2.0 and has shipped camera fixes in most releases since (https://github.com/sparrowwallet/sparrow/releases). Electrum replaced its scanner twice ("replace QR code scanning library to make scanning fun again", 4.6.0, https://github.com/spesmilo/electrum/blob/master/RELEASE-NOTES). Specter has "Scanning QR Codes does not work" with 21 comments (https://github.com/cryptoadvance/specter-desktop/issues/904).

Only Electrum gives a camera-free QR path on the same menu: "Read QR code with camera", "Read QR code from screen", "Read QR code from file", plus paste (https://github.com/spesmilo/electrum/blob/master/electrum/gui/qt/util.py).

Multisig setup is a round trip. Each product collects keys into the coordinator, then exports the wallet definition back to every signer, and asks a person to compare. Electrum's doc: "Check that both wallets generate the same set of Addresses." (https://github.com/spesmilo/electrum-docs/blob/master/multisig.rst). Specter's FAQ warns that without the descriptor backup "all your funds are LOST, even if you have a 1/4-multisig-wallet." (https://github.com/cryptoadvance/specter-desktop/blob/master/docs/faq.md). Coordination between people is out of band, except Electrum's Nostr plugin: "Instead of relying on a central server, it uses Nostr to send/receive PSBTs." (Electrum 4.6.0 notes).

Background. Sparrow has "Minimize to System Tray" on Windows and macOS and removes it on Linux. The maintainer: "Unfortunately Linux has no general concept of system tray ... so it can't be implemented there in a generic way." (https://github.com/sparrowwallet/sparrow/issues/218). Electrum shows a tray notification for incoming transactions and leaves the balance out of the tooltip on purpose ("don't include balance in systray tooltip, as some OSes persist tooltips"), but quits when you close the window, and users ask it not to (https://github.com/spesmilo/electrum/issues/10393).

Security copy. Sparrow frames the wallet password as privacy for a watch-only file: "a password on the Sparrow wallet protects your privacy." It has manual lock and no idle timeout, which users request (https://github.com/sparrowwallet/sparrow/issues/1431). Electrum 4.6.0 blanks its windows in Windows screenshots: "by default screenshots will contain black rectangles in place of the Electrum windows ... Inspired by Windows Recall". Specter says plainly that its password is not encryption: "Specter authentication protects access to the app/session, but it does not encrypt the whole Specter data folder at rest."

Updates. Nobody auto-installs. All three show a notice that links to the website. Sparrow and Electrum check a signature on the version announcement. Electrum has a reason: in 2018 servers could show rich text in the app and "try to trick you by telling you to install malware (disguised as an update)" (https://github.com/spesmilo/electrum/issues/4968). Sparrow lets the installed app verify the next download: "Drag and drop any of these files onto Sparrow, and the Verify Download dialog will open and verify your download." (https://sparrowwallet.com/download/).

Windows trust. Electrum: "The advantage of using Authenticode is that Electrum users won't receive a Windows SmartScreen warning" (https://github.com/spesmilo/electrum/blob/master/contrib/build-wine/README.md). Specter needed a post-mortem after Defender flagged its installer as a trojan (https://github.com/cryptoadvance/specter-desktop/issues/1263).

Linux packaging is the top complaint. Sparrow's most-reacted issue, open since 2020, is "Linux Flatpak / AppImage releases" (https://github.com/sparrowwallet/sparrow/issues/1). Electrum's Flatpak exists but is community-run and unverified (https://github.com/spesmilo/electrum/issues/8974).

Keystone. I found no Keystone desktop app. Its phone app is Keystone Nexus, firmware updates run in a browser page (https://guide.keyst.one/docs/btc-firmware-update-usb), and the desktop UI people use with it is Sparrow's. The device pairs with many apps by showing a QR: "Tap the '...' icon and select 'Connect Software Wallet'" (https://guide.keyst.one/docs/sparrow). Each paired app is a watch-only view and nothing syncs between them. Signing is QR both ways through the computer's webcam (https://guide.keyst.one/docs/btc-multisig-sparrow), with microSD for keys and wallet files. Other air-gapped signers cover computers with no camera by file: Coldcard's Virtual Disk appears as a USB drive ("Save the PSBT to the Virtual Disk", https://coldcard.com/docs/ready-to-sign/), Passport offers "QR Code or microSD" (https://docs.foundation.xyz/passport/connect), and SeedSigner is QR only (https://github.com/SeedSigner/seedsigner#readme).

What this means for Zafe. Zafe has no PSBT round trip, because its relay carries proposals and shares. That is a large UX lead over this whole class. What carries over is the desktop grammar (a rail, a table, a status bar, shortcuts, a menu bar) and the lesson that a QR scanner on a computer must never be the only way in.

### 3.2 Ledger Wallet and Trezor Suite

Ledger Live is now "Ledger Wallet" (https://shop.ledger.com/pages/ledger-wallet). Both it and Trezor Suite are complete desktop clients with a left sidebar. Ledger's minimum window is 1024x700 (https://github.com/LedgerHQ/ledger-live/blob/develop/apps/ledger-live-desktop/src/main/window-lifecycle.ts). Trezor's is 420x420, so one responsive UI serves a phone-width window (https://github.com/trezor/trezor-suite/blob/develop/suite-app/desktop-app-main/src/libs/screen.ts). Ledger's desktop tooltips say "Tap to refresh" because the strings are shared with mobile.

Ledger Sync is the best linking and revocation UX I found, and the closest precedent for a per-device key.

- Each app install is a member with its own key: "Members who have access to the encryption key are Ledger Live applications" (https://www.ledger.com/how-we-used-ledger-key-ring-protocol-in-ledger-live).
- It syncs a small, named set: the account list and names. Balances and history do not sync: "No, read from the blockchain by each device independently" (https://www.ledger.com/academy/topics/ledgersolutions/ledger-sync).
- Linking is a QR plus a typed code, offered in both directions: "Display QR code" or "Use your Ledger", then "enter this code in Ledger Wallet on your phone."
- There is a member list with Remove, and the rule about the device in your hand is spelled out: "You can't remove this computer while you're using it", "To remove, use another phone or computer with Ledger Sync enabled. If you don't have another device, select 'Delete sync' instead." Ending it says what it does not touch: "This does not impact your funds in any way."
- Removal rotates the key, because "just removing the member from an 'allow list' or deleting the encryption key from its storage is not sufficient".

(Strings from https://github.com/LedgerHQ/ledger-live/blob/develop/apps/ledger-live-desktop/static/i18n/en/app.json, which I re-read directly.)

Trezor's Suite Sync (2026) goes the other way. It syncs only labels, through a relay that "sees only `ownerId`, encrypted data and some metadata", and it needs no pairing because "the same wallet produces the same owner on every Suite instance" (https://github.com/trezor/trezor-suite/blob/develop/docs/features/suite-sync.md). The price is that there is no device list and no revoke. Trezor left cloud drives because "Mobile syncing isn't as reliable, and occasionally, the Dropbox authentication can expire" (https://trezor.io/blog/news/permissionless-storage-with-suite-sync).

Trezor also says out loud that desktop is the complete client: "On desktop, you can securely buy, sell, stake, swap, and send assets", "On mobile (iOS and Android), you can buy, sell, and send assets" (https://trezor.io/trezor-suite). A wallet stays visible view-only after the device is unplugged, with an opt-out.

Background presence. Ledger has no tray, no autostart, and quits when the window closes (https://github.com/LedgerHQ/ledger-live/blob/develop/apps/ledger-live-desktop/src/main/index.ts). Trezor has an optional tray icon and optional autostart, and asks about running in the background once, at quit, only for users who would benefit, with four answers: always, this time, never, not now (https://github.com/trezor/trezor-suite/blob/develop/suite-app/desktop-app-main/src/libs/auto-start.ts).

App lock. Ledger uses a password that encrypts local data, with auto-lock at 1, 10 or 30 minutes, 1 hour or never, and says what turning it off means: "Ledger Wallet data will be stored unencrypted on your computer." Trezor uses Touch ID or Windows Hello, on Windows and macOS only, and locks 5 minutes after the window loses focus. Ledger also checks the clipboard after a copy: "Mismatch between the copied address and the one in the clipboard."

Updates. Both verify their own signature inside the app before installing, on top of the OS signature. Trezor: "Signature verification is a hard requirement for Desktop Update because of its autonomous nature" (https://github.com/trezor/trezor-suite/blob/develop/docs/releases/desktop_updates.md). Trezor offers a ladder: Not now, Download, Update on quit, Update and restart, or turn on automatic updates. Ledger keeps a forced-update screen for compatibility breaks.

Linux. Ledger's most-reacted issue was a Flatpak request that closed after two years with no package (https://github.com/LedgerHQ/ledger-live/issues/4686). Trezor took from 2021 to December 2025 to reach a verified Flathub listing (https://github.com/trezor/trezor-suite/issues/3697).

### 3.3 Exodus, Rabby Desktop and Frame

Exodus "syncs" by copying the seed once over a QR. "Syncing your wallet means having the same Exodus wallet on multiple devices." (https://www.exodus.com/support/en/articles/8598619-how-do-i-sync-my-exodus-wallet-to-a-different-device). There is no unlink. Exodus blocks automated reads, so everything about it here comes from search summaries of its help pages.

Rabby Desktop is discontinued. The repo is archived and the last build shows: "Rabby Desktop backend API will be discontinued soon. User assets remain completely safe and unaffected, and can still be managed via Rabby Extension or the Rabby mobile app." (https://github.com/RabbyHub/RabbyDesktop/blob/publish/prod/src/renderer/components/OfflineAlert.tsx). Its top issue was the missing Linux build (https://github.com/RabbyHub/RabbyDesktop/issues/606). It never linked to Rabby's own phone app, which surprised users (https://github.com/RabbyHub/RabbyDesktop/issues/712).

Frame is discontinued too ("Frame is no longer maintained.", https://frame.sh/). It was a 400 px panel that lived in the tray and slid in from the screen edge. That window model fought Linux window managers. Users asked for "Single window mode — The way Frame handles its windows messes up too much with my window manager" (https://github.com/floating/frame/issues/1649). Its releases had checksums and no signatures, and a user objected that this "does not really provide any security." (https://github.com/floating/frame/issues/1530).

What this means for Zafe. Two of five desktop wallets in this cluster died, and both left a client that stopped working when the vendor's servers did. Zafe's per-vault relay that anyone can run is a real answer to that, and worth saying on the desktop download page.

---

## 4. Zcash wallets on desktop

### 4.1 Zkool, the only shipped Zcash FROST wallet on desktop

Zkool (https://github.com/hhanh00/zkool2, v6.39.0 on 2026-12-06) is Flutter and Rust on all five platforms. It is the product a Zcash reader will compare Zafe with, so the detail matters.

Coordination runs through the chain. "ZKool uses the Zcash blockchain and leverages encrypted memos to send and receives the commitments, signature packages, signature shares, etc." The costs are in its own docs (https://hhanh00.github.io/zkool2/frost/overview.html, `dkg.html`, `mpc.html`):

- Each member needs a separate funded account to pay for messages, "called the **funding account**."
- Setup is slow and needs the app open: "The DKG takes about 5-10 minutes." "the process needs their ZKool open to make progress. Otherwise, the DKG pauses until then."
- Members agree participant IDs and addresses by hand and type them in: "The form must be filled correctly otherwise the DKG will not succeed."
- The payment proposal still travels outside the app: "Send this file to the other signers. It can be done out of band, by email, by USB, by posting on the shared drive, etc." And the file "reveals the amount, the recipient, the memo and the group's viewing key."
- Group size is "Between two and seven participants." Zafe's `docs/site.md` says 2 to 5, which is out of date.

One person on two devices means cloning the share. Each member has "a **backup string** that starts with `zkfrost`. It holds your share of the secret key", and "to restore your membership on another device, you need the backup string *and* the group viewing key." A member can also export the account or copy the whole database. Zkool has no concept of a device, a second device or revoking one. Its code stores signing nonces as rows in the wallet database, and its docs say nothing about two copies of one share answering the same session (my agent read `rust/src/frost/sign/exec.rs` and found no guard, which is absence of evidence only).

Layout. The phone UI in a 1280x720 window. The code has no navigation rail and no breakpoints. The docs say "I am using the MacOS version but the app behaves similarly on other platforms." Its one desktop gesture is hover: "Most buttons and fields have a tooltip that explains what they do. Hover over them with the mouse on desktop, or long press on mobile." (https://hhanh00.github.io/zkool2/guide/start.html).

Cameras are optional and files are the default: "If your devices have cameras, turn on 'File Transmission via QR Codes' in the Settings of both wallets." (https://hhanh00.github.io/zkool2/recipe/cold.html).

App lock uses the OS: "The PIN is set in the device Operating System. ZKool does not have a PIN code. On Windows, a password is *not* an acceptable authentication method." (https://hhanh00.github.io/zkool2/recipe/security.html).

Distribution. exe, zip, dmg, AppImage, deb, flatpak file, even a bootable ISO, and no checksum or signature files (https://github.com/hhanh00/zkool2/releases/tag/zkool-v6.39.0). Complaints are about Linux packaging: "Linux AppImage requires GLIBC_2.43, breaking the usual AppImage portability guarantee" (https://github.com/hhanh00/zkool2/issues/1628). A user also could not tell why the group setup stalled: "the other participants are not receiving any messages ... How do I find out what's wrong ... No errors produced" (https://github.com/hhanh00/zkool2/issues/1225).

What this means for Zafe. Zafe's relay, push, invite links, safety words and in-app proposals remove every item on that cost list. On desktop the comparison will still be made, and Zkool has a desktop build today. Zafe should not follow Zkool on the two-device question. A backup string that doubles as an undocumented multi-device feature is the anti-pattern.

### 4.2 Zingo PC

Zingo PC is a separate Electron app on the same Rust core as Zingo mobile (https://github.com/zingolabs/zingo-pc, 3.0.0 on 2026-12-02). It was designed for desktop: a left sidebar (Dashboard, Send, Receive, History, Messages, Address Book), a top bar that always shows the server and its health, native menus with shortcuts, and a window bounded between 1150x600 and 1500x800.

It never assumes a camera. QR input comes from "an image (file, drag and drop, or a pasted screenshot) or the camera".

Sync runs only while the app is open, and it says what that costs. Other wallets "are synced in the background, one after another, when the app starts and every 15 minutes", because "a wallet you had not looked at for a while started days behind." "Sending and shielding take longer while a run is going: the scan and the proofs share the processor."

OS authentication depends on how you installed it. "macOS: Touch ID; Windows: Windows Hello; Linux (`.deb`): polkit", but "If you are running the **AppImage**, device authentication is not available and the option will remain disabled." Where Linux has no secret service, the setting falls back to a plain file "which offers no tamper protection".

Windows signing did not make Windows quiet. "Our Windows builds are code signed, but a recently issued certificate has to accumulate reputation before Windows stops flagging it." A missing `VCRUNTIME140.dll` once shipped an app that opened and then hung: "It is invisible during development."

Data moves read as lost funds. The Linux wallet folder moved between versions with no migration, and "older versions removed a wallet whose file they could not find". Wallet formats upgrade one way.

(All from the repo README and `docs/windows-signing.md`.)

### 4.3 Zecwallet, Zodl, Vizor and the rest

Zecwallet Fullnode was "a z-Addr first, Sapling compatible wallet and full node for zcashd that runs on Linux, Windows and macOS". It "will download the **entire blockchain (about 36GB)**, and requires some familiarity with the command line" (https://github.com/ZcashFoundation/zecwallet, last release April 2023). It was a desktop front end for a node, and it has no bearing on a light client beyond showing where desktop Zcash users came from.

Zecwallet Lite is the cautionary tale. It "is now sunset and is no longer maintained." (https://www.zecwallet.co). Because of how it was built, "when its server is down, the app does not open." (https://forum.zcashcommunity.com/t/45545/22), so users could not reach their keys: "nothing opens and you can't get your keys" (https://forum.zcashcommunity.com/t/45516/2). An impostor site appeared later (https://forum.zcashcommunity.com/t/55634/8). A desktop-only user who went looking for a replacement in October 2025 found nothing that ran: "Zashi seems to be very nice, but only mobile? ... I don't want to have my wallet on a mobile device", Zkool "cannot run at the moment because of a glibc error", "Zingo-PC ... screen stuck in black" (https://forum.zcashcommunity.com/t/52423). Zecwallet also once had an Android companion app that connected to the desktop wallet. I could not find how it paired.

Zodl (formerly Zashi, now run by Zcash Open Development Lab, https://forum.zcashcommunity.com/t/54726) has no desktop app. People have asked since 2024 (https://forum.zcashcommunity.com/t/46585). Running the iOS app on a Mac was switched off "because additional work is required to make input work correctly." (https://github.com/zodl-inc/zodl-ios/issues/877). A native macOS target is in an open pull request: "split-view navigation, Keystone hardware-wallet support end-to-end ... notarized-archive build path" (https://github.com/zodl-inc/zodl-ios/pull/1864). Notarized DMG tooling is merged (https://github.com/zodl-inc/zodl-ios/pull/1899). Their update proof of concept is careful: "Six layers — TLS + SPKI pinning with OCSP fallback, Ed25519-signed checksums, SHA-256, codesign TeamID verification, mounted-bundle version check, and Apple notarization." and "no IP collection by the developer" (https://github.com/zodl-inc/poc-macos-dmg). I found nothing for Windows or Linux.

Vizor, which another agent is reading in code, publishes the most complete desktop release assets in this ecosystem: a Windows installer with a signed update feed, an AppImage with `.asc`, `.sha256` and `.zsync`, a macOS DMG and a Sparkle appcast (https://github.com/chainapsis/vizor-wallet/releases). Its wallet link copies an account from desktop to phone with a one-time key in a QR that expires after 1 minute (`docs/vizor-reference.md` section 12.6 in the Zafe repo). That is a copy of a single-user wallet, so it does not carry over to a seat.

The Zcash Foundation's FROST tools are command line only. A share sits in a plain file: "it stores secrets unencrypted in the config file." (https://github.com/ZcashFoundation/frost-tools/blob/main/frost-client/README.md). They have no notifications: "The user should then notify the others that a signing session has started (e.g. via instant messaging again)" (https://frost.zfnd.org/zcash/ywallet-demo.html). The FROST book's one statement on several devices treats them as participants: "users can share the responsibility between multiple entities or persons (or even multiple devices they own)." (https://frost.zfnd.org/zcash.html).

Ywallet's Microsoft Store listing was withdrawn: "The Microsoft Store version is discontinued due to a change of their policy regarding self-custody crypto wallets." (https://ywallet.app/installation).

What this means for Zafe. No Zcash wallet links one person's phone and desktop. Each one makes you restore the same secret again. And a desktop-only Zcash user has had a hard time since 2023, which is demand Zafe can meet on Linux and Windows.

---

## 5. Multi-device models outside crypto

The five products split into the models below. The table is my agent's summary, with each team's own words.

| Model | Who | Keys | Cost the team states |
|---|---|---|---|
| A. Mirror of the phone | WhatsApp before 2021 | Only the phone has keys | "companion devices are slower and frequently get disconnected ... only a single companion device" |
| B. Linked companion, shared account identity, own session keys | Signal | "share an identity key pair, but independent prekeys" | "one device cannot generate new encryption keys for another device" |
| C. Linked companion, own identity key, list signed by the primary | WhatsApp now | "each device now has its own identity key" | contacts' security codes change when a device is added or removed |
| D. Equal peers, one secret copied to each | 1Password, Bitwarden | The same key on every device | revoking means rotating: "regenerate your Secret Key and deauthorize the lost device" |
| D'. Equal peers, plus a key that never leaves each device | 1Password with passkeys or SSO, Bitwarden trusted devices | "Each device key ... never leaves the device" | on desktop the key may be only "(lightly obfuscated) on the computer's storage drive" |
| E. Server holds the state, a device is a session | Telegram | None per device | end-to-end chats are "device-specific" and lost on logout |

Sources: https://signal.org/blog/a-synchronized-start-for-linked-devices/, https://engineering.fb.com/2021/07/14/security/whatsapp-multi-device/, https://www.whatsapp.com/security/WhatsApp-Security-Whitepaper.pdf, https://1passwordstatic.com/files/security/1password-white-paper.pdf, https://support.1password.com/lost-device/, https://bitwarden.com/help/about-trusted-devices/, https://telegram.org/faq.

Zafe's seat rules out A, D and E. B, C and D' fit: the new device makes its own keys and an existing device authorises it.

Link flows.

- The new device shows a code, the old device scans it, and the old device authenticates first. Signal: "Entering your biometrics or the same code used to unlock your device (not your Signal PIN) will open the in-app camera and allow you to continue with linking a device." (https://support.signal.org/hc/en-us/articles/360007320551-Linked-Devices). WhatsApp does the same and offers an 8-character code for when a camera is no use (white paper, pp. 6-7).
- The QR carries a fresh public key, never a long-term secret. Signal's holds "the public key for a locally-generated Curve25519 keypair". Telegram's login token lasts "usually 30 seconds" (https://core.telegram.org/api/qr-login). Bitwarden's requests "expire after 15 minutes" (https://bitwarden.com/help/log-in-with-device/).
- A bare scan can be phished. In 2025 attackers made "malicious QR codes that, when scanned, will link a victim's account to an actor-controlled Signal instance", and "a compromise can go unnoticed for extended periods of time" (Google Threat Intelligence, https://cloud.google.com/blog/topics/threat-intelligence/russia-targeting-signal-messenger; this is a third-party report, and I did not find Signal's own account of the fix). Signal's linked devices share the account's identity key, so I infer that linking does not change the safety number and contacts get no signal. Signal's pages do not say this in so many words.
- The products that close the gap add a value a person checks. Bitwarden: "Make sure the Fingerprint phrase matches the one below before approving." 1Password's passkey flow has the old device generate "a 6-character setup code" that the person types on the new one, and "If the values don't match on either device they break off the setup process". WhatsApp: "If we detect an unrecognized device, we'll ask you to confirm that you want to link this device."

Device lists. Signal shows name, linked date and last active on the phone, with Rename and Unlink, and a desktop cannot rename itself. WhatsApp folds devices into the security code so contacts can notice a change. Telegram pushes "We detected a new login to your account from {from}, {country}. Is it you?" to existing sessions.

Liveness rules are a known source of grief. Signal: "your phone has to come online at least once every 30 days. Otherwise, your linked devices will become unlinked." A long-running issue asks "Don't automatically unlink until six months have passed", because "When I relink, all the conversation history from this time period is lost on this device." (https://github.com/signalapp/Signal-Desktop/issues/4730). WhatsApp's help pages give two different numbers for the same rule, 14 days and 30 days.

Desktop presence. Signal, Bitwarden, 1Password and Telegram all offer tray, start at login and close-to-tray as settings. Signal explains the first close: "Signal is still running — Signal will keep running in the notification area. You can change this in Signal settings." Signal's notification content has three levels: "Name, content, and actions" / "Name only" / "No name or content". WhatsApp ties notifications to the lock: "Notifications will not appear when your app is locked." (https://faq.whatsapp.com/1726618467788240/). The tray breaks on Linux for all of them (https://github.com/signalapp/Signal-Desktop/issues/7992, https://github.com/bitwarden/clients/issues/14113, and 1Password's note that GNOME needs an extension, https://support.1password.com/install-linux/).

Desktop security.

- Signal Desktop has no app lock: "Signal Desktop does not currently support screen lock." People have asked since 2017 (https://github.com/signalapp/Signal-Desktop/issues/1850).
- 1Password and Bitwarden separate unlock from login. Bitwarden: "Unlocking Password Manager is, importantly, different than logging in to it" (https://bitwarden.com/help/unlock-with-pin/). OS biometrics unlock, and the real password returns after a restart or on a timer. 1Password: "Your unlock and auto-lock settings aren't synced between devices" (https://support.1password.com/unlock-auto-lock/).
- The Linux keyring cannot be trusted to stay put. After Signal moved its database key into the OS keystore, a change of desktop environment left users with a fatal error ("Unable to access the database encryption key because the OS encryption keyring backend has changed from {previousBackend} to {currentBackend}.") and a choice to "quit or ... delete all data" (https://github.com/signalapp/Signal-Desktop/issues/6970). Flatpak users got a "Continue with plaintext key" button.
- 1Password is honest about desktop hardware: "other devices don't reliably allow protecting an encryption key with hardware", so the key is stored "(lightly obfuscated) on the computer's storage drive."
- Clipboard. 1Password: "Remove copied information and authentication codes after 90 seconds." Bitwarden clears it too, but Windows clipboard history keeps the value, an issue open since 2020 (https://github.com/bitwarden/clients/issues/2621).
- Screen capture. Signal on Windows 11: "If you attempt to take a screenshot of Signal Desktop when screen security is enabled, nothing will appear." with the stated cost that "some accessibility software ... may not function correctly" (https://signal.org/blog/signal-doesnt-recall/).
- Features change with the install channel. Bitwarden's Microsoft Store build has no biometrics. 1Password's Snap and Flatpak lose system authentication. Signal's AppImage loses OS prompts.

Old builds expire. "Signal releases expire after 90 days" (source file `ts/util/buildExpiration.std.ts` in Signal-Desktop).

---

## 6. Synthesis: the patterns that matter for Zafe

Each pattern lists who does it, why it works and the risk in copying it.

### 6.1 A share lives on one device, and a second device is a second key

Who. Nunchuk (one key per device), Vultisig ("Each device has its own share"), the ZF FROST book ("or even multiple devices they own"), Frostsnap's plan, Fireblocks (the share stays on the phone), WhatsApp and Ledger Sync (each install has its own key).

Why it works. Losing or revoking one device never means rotating a secret that other devices hold. With FROST it also avoids two machines drawing on one nonce stream, the failure a contributor reported against Frostsnap (https://github.com/frostsnap/frostsnap/issues/694, one reporter, days old, unanswered).

Risk. It makes "both my devices" a membership question. Nunchuk users ended up making two accounts. Vultisig needs a reshare to add a device. In Zafe the count of seats is fixed at creation.

### 6.2 The big screen prepares and audits, the phone approves

Who. Safe (web holds no key, mobile is "Signer-first"), Fireblocks ("Operations are initiated from the Fireblocks web console"), Unchained, BitGo Verify, Casa (the computer is a page for one job).

Why it works. Typing addresses, memos and batch payments is a keyboard job. Approving is a glance and a biometric. The secret stays in the phone's secure hardware, which desktops cannot match (1Password says so about its own product).

Risk. Every one of these has a server that knows the queue. Zafe's blind relay means the desktop gets its view from a member's device or holds a seat itself.

### 6.3 A keyless "proposer" role

Who. Safe proposers, Squads' Proposer permission, Safe Workspace's email members.

Why it works. An assistant, an accountant or a member's own laptop can prepare work with no power to move money.

Risk. In Zafe a proposal is a signed entry in the vault log, so a new role is a replay rule that every member's app must understand (an event version bump with a gate). It is a protocol feature, not a UI one.

### 6.4 Desktop shows a QR, the phone scans it

Who. Keeper Desktop, Signal, WhatsApp, Telegram, Ledger Sync, Vultisig, Bitwarden's variant with a push.

Why it works. Every phone has a good camera and every computer has a screen. It needs no desktop camera at all.

Risk. A scan alone was phished at scale against Signal in 2025. Carry only a fresh public key in the QR, expire it fast, require an unlock on the phone before the camera opens, and add a short value both screens show. Zafe already has safety words and the code for them.

### 6.5 Never make a desktop camera the only way in

Who. Electrum (camera, screen, file, paste on one menu), Zingo PC (image file, drag and drop, pasted screenshot), Vultisig (upload image), Zkool (file by default, QR "if your devices have cameras").

Why it works. Webcams are the largest bug class in desktop wallets (Sparrow, Electrum, Specter, Nunchuk all have long camera issue lists), and desktops often have none.

Risk. Small. The paste and image paths need the same validation as the scan. Vultisig's saved QR images were too low-resolution to read back.

### 6.6 A sidebar, tables and expand-in-place rows, not a wide phone

Who. Safe, Sparrow, Specter, Ledger, Trezor, Zingo PC, Zodl's macOS pull request ("split-view navigation").

Why it works. The opposite draws a complaint by name, "the phone layout in a big window", "most pages open as bottom sheets" (https://github.com/frostsnap/frostsnap/issues/711, one contributor's report with pull requests attached). Zkool and Ywallet ship exactly that.

Risk. Building two UIs. Trezor's 420 px minimum shows one responsive UI can cover both. That Frostsnap proposal keeps full-screen prompts for the moments that need attention (verifying, signing), which fits Zafe's rule that only what matters interrupts.

### 6.7 An audit timeline on every payment, and an export

Who. Safe's "Audit log 3/3" with who and when, and its history Export.

Why it works. Treasuries need to answer "who approved this" later, and accountants want a file.

Risk. Export on a shielded vault is a privacy decision. It should be the member's deliberate act, to a local file.

### 6.8 Share little between a person's devices, and name it

Who. Ledger Sync (accounts and names only), Trezor Suite Sync (labels only), Safe (address book local unless a Workspace shares it), 1Password (lock settings per device).

Why it works. Chain data is re-read by each device. Small scope means small damage.

Risk. People expect labels and contacts to follow them (Safe's own help page has to warn that local entries vanish with browser data). In Zafe the vault log already carries member names, so some of this comes free, and anything else should be said to be per device.

### 6.9 A device list where the person can see and remove devices

Who. Ledger Sync (list, Remove, "You can't remove this computer while you're using it"), Signal, WhatsApp, Telegram ("Is it you?"), Bitwarden.

Why it works. It is how people notice a device they did not add.

Risk. Promising more than removal does. Vultisig admits old shares still sign after a reshare. Nunchuk's "sign out all devices" did not work (#30). In Zafe a seat that has moved leaves the old share mathematically alive until helpers finish, and the copy should say what is true.

### 6.10 Background presence is opt-in, asked once, and explained

Who. Trezor (asks at quit, four answers), Signal ("Signal is still running"), Bitwarden ("Hide to tray", "Start automatically on login"), Telegram, 1Password.

Why it works. A desktop app that is closed hears nothing. For an approvals product, silence is the failure. Asking once at the moment it matters respects the person.

Risk. The tray is unreliable on Linux (Sparrow removed the feature there, and Signal, Bitwarden and 1Password all have open breakage). A tray-only app is worse still. Frame's users asked for a normal window.

### 6.11 Notifications that reveal little, tied to the lock

Who. Signal's three levels, WhatsApp ("Notifications will not appear when your app is locked"), Electrum (no balance in the tray tooltip).

Why it works. A work laptop is shown on projectors and shared screens.

Risk. Too little content makes a notification useless. Zafe's push is already content-free, so desktop should match it: "A payment needs you", and nothing else.

### 6.12 App lock by the OS, with the limits said out loud

Who. Trezor (Touch ID, Windows Hello, not Linux), Zingo PC (plus polkit on `.deb` only), Zkool (OS PIN, and on Windows a password does not count), 1Password and Bitwarden (OS unlock, password back after restart), Ledger (password with timed auto-lock).

Why it works. It is the phone habit people already have, and Zafe's "unlock to approve or send" needs an equivalent.

Risk. Linux. Authentication depends on the package format, and the keyring can change under you (Signal #6970). A design that stores the only copy of a key in the Linux keyring will lock someone out (https://github.com/signalapp/Signal-Desktop/issues/6970). A Frostsnap maintainer (https://github.com/frostsnap/frostsnap/issues/506) and 1Password's white paper agree that a desktop cannot protect a key the way a phone can, so a passphrase-derived key is the honest base and the OS keystore a convenience on top.

### 6.13 Updates verified by the app's own key, with consent

Who. Ledger, Trezor, Signal (pinned update key), Sparrow and Electrum (signed version notice, manual install), Zodl's proof of concept, Vizor.

Why it works. Electrum's 2018 fake-update phishing is the reason. An in-app "install this" must be something only the vendor can say.

Risk. Auto-update is a direct line into every member's seat. The Bitcoin tools chose notify-only for that reason. Trezor's ladder (Not now, Download, Update on quit, automatic if you choose) is a middle course. Zafe also has version gates between members, so a desktop that lags can stall a vault, which argues for a clear "update needed" state like Ledger's.

### 6.14 Signed, checksummed downloads, and a first-party Linux package

Who. Sparrow (signed manifest, reproducible), Electrum (several builders sign, Authenticode), Trezor (`.asc` per file, verified Flathub), Signal (apt repo), Nunchuk (signed sums, honest `-unsigned` filenames), Frostsnap (`.asc` per file).

Why it works. Linux packaging is the top-voted complaint for Sparrow, Ledger, Rabby and Signal. Unofficial store listings drift or go unverified (Electrum's Flatpak, Exodus on Flathub, Specter's Homebrew cask). On Windows, unsigned or newly signed installers hit SmartScreen and antivirus (Specter #1263, Zingo's notes).

Risk. Cost and time. Stores are also not dependable for self-custody apps. Microsoft's policy pushed Ywallet out.

### 6.15 The app must open when its server is gone

Who, by counter-example. Zecwallet Lite, Rabby Desktop, Frame.

Why it matters. People could not reach their keys. Zafe already separates the relay from the keys and lets a vault move relays. The desktop build should keep "open, show the vault, export a backup" working offline.

### 6.16 Desktop onboarding: links have to land, and the first screen offers "I already use this"

Who. Nunchuk joins a group wallet three ways: "Simply tap the invite link on your phone. Alternatively, scan the QR code or manually paste in the wallet link" (https://nunchuk.io/blog/group-wallet). Zingo PC registers a "`zcash:` URI scheme handler" so links open the app (https://github.com/zingolabs/zingo-pc). Ledger offers "Sync with another Ledger Wallet app" inside onboarding. Signal goes further and allows linking only then: "A device can only be linked ... during the registration flow, which appears when you first install or reinstall the Signal app on that device." (https://support.signal.org/hc/en-us/articles/360007320551-Linked-Devices). Zkool puts create and restore on one form with a "Restore Account?" switch. Sparrow confirms a seed by re-entry, as Zafe does with backup words.

Why it works. Most new users of a shared vault are joiners holding a link (`docs/onboarding.md` in the Zafe repo makes this point). On a computer the link arrives in a chat window or email, and a click has to open the app or, failing that, paste has to work. A camera is the wrong default for joining on desktop.

Risk. A custom link handler has to be registered per OS and per package format, and it is one more thing that differs between AppImage, Flatpak and a `.deb` (see 6.14). Paste must always work. Zafe's safety words carry over unchanged, and a wide window has room to show each member's status beside them. For restore, see approach F in section 7 on what the desktop screen must say.

---

## 7. One person with a phone and a computer in a multisig

This is the question the brief singled out. The field uses six approaches. I rank them for Zafe below, best first, with the trade-offs. Section 1 lists the Zafe facts the ranking leans on.

### A. The desktop is a complete seat holder on its own, and a seat lives on one device at a time (build this first)

What it is. The desktop app can create, join, restore and recover, exactly like the phone. A member picks where their seat lives.

Who does it. Nunchuk and Vultisig ship full desktop peers. Sparrow, Specter and Electrum are desktop only. Trezor says desktop is its complete client.

Why first. It needs no protocol change. It serves the treasurer who works at a desk and the desktop-only Zcash user who has had no good option since Zecwallet died. Every other approach assumes it exists.

Trade-offs.

- It does not answer "both". The person chooses a device.
- Zafe has two ways to change device, and they behave differently. Backup and restore needs nobody's approval and keeps the same identity, so the old device must stop being used, and nothing in the protocol forces that (see F). A seat move needs t approvals and a wait, and gives the new device a new key, so the old one is cut off once it finishes. A person going from phone to desktop will reach for the backup because it is faster. The desktop restore screen is where the design has to deal with that.
- A desktop seat has no push. It hears about approvals only while the app runs, so tray and start-at-login become part of the product (6.10), and the copy has to say so.
- The seat's secrets sit on a machine with weaker key protection than a phone (6.12). Desktops also get backed up, snapshotted and cloned as whole disks, which is how old nonce state comes back to life in the Frostsnap report. Zafe excludes its nonce directory from Android backups today. Desktop needs its own answer (Time Machine, Windows File History, VM snapshots, a synced home folder).
- Co-signers may want to know that a seat is on a computer. Showing the device type next to a member is a small, honest step. I did not check whether the descriptor can carry it.

### B. A keyless desktop that prepares, and the phone proposes (the cheap way to give people both)

What it is. The desktop holds no seat. The person types a payment there (recipient, amount, memo, or a batch from a file), the desktop shows it as a QR, and the phone scans it and opens its normal propose screen with everything filled in. The phone verifies and signs as it does today.

Who does it. Keeper Desktop is this shape for a different job. Fireblocks, Safe and Unchained split prepare and approve the same way. Casa's signing link is the clumsy version.

Why second. No keys leave the phone, nothing changes in the log or relay, the desktop needs no camera, and it uses the phone's camera, which works. A payment request already has a standard encoding in Zcash (ZIP 321), which Vizor builds per `docs/vizor-reference.md`.

Trade-offs.

- The desktop shows nothing about the vault unless it also holds a viewing key (approach E). Alone it is a typing aid.
- The phone must show the exact values again before proposing, because the desktop is untrusted input. Zafe's "exact values" rule already demands that.
- It could be a web page on zafe.cash, with no install. That is a product decision, and the site's strict CSP and no-telemetry stance would apply.

### C. Two seats for one person, chosen when the vault is made (works today, needs honest copy)

What it is. The person joins twice, once from the phone and once from the desktop, as two members.

Who does it. Nunchuk's "self-managed, multi-device multisig", Vultisig's Secure Vault, the ZF FROST book.

Why third. It already works with no code, because each install is its own identity. People will do it whether or not Zafe mentions it. For a personal vault or a couple, "my phone, my laptop, and a backup" as 2-of-3 is the setup Vultisig recommends.

Trade-offs.

- It changes what the threshold means. In a 2-of-3 with a co-signer, one person holding two seats can pay alone. The create flow should make that visible, for instance by showing names with their keys as it does now, so nobody mistakes two seats for two people.
- It cannot be added later. n is fixed until resharing ships. Vultisig shows the experience once it does, a ceremony with every device present.
- Every approval from that person is one tap on each device they want to count.
- Nunchuk's bug list (signatures and cancels not reaching the other device) is the risk class. Zafe's single ordered log should prevent it, and it is worth a test with two seats owned by one tester.

### D. A linked desktop with its own key, authorised by the phone (the best long-term answer, and a protocol project)

What it is. The phone stays the seat holder. The desktop makes its own keypair, the phone authorises it with a scan and a short check, and the vault log records it as that member's device. The linked desktop can read the vault and propose under the member's name. It never produces a signature share. The phone can remove it.

Who does it. Signal and WhatsApp (linked companions), Ledger Sync (per-install member keys, a list, Remove, rotation), 1Password with passkeys and Bitwarden trusted devices (a key that never leaves the device, approved from an existing one). Safe's proposer is the same idea applied to permissions.

Why fourth. It gives the experience people expect from Signal: both devices show the same vault, and the laptop is where you prepare. It is also the largest change. Proposals from a delegate key are a new replay rule, so it needs an event version bump gated on every member updating. The relay needs to let the delegate read. The delegate needs the vault's viewing key and log key, which is a new message carrying secrets and falls under the post-quantum sealing rule in `AGENTS.md`.

Trade-offs.

- Revocation is only as strong as what the delegate learned. Removing it stops it proposing. It cannot unlearn the viewing key. Ledger rotates on removal. A Zcash viewing key cannot be rotated without moving the funds.
- A liveness rule ("the phone must check in every N days") invites Signal's complaints. A delegate that holds no signing power may not need one.
- Co-signers should see that a proposal came from a linked device. WhatsApp's security-code change and Telegram's "Is it you?" are the precedents, and Signal's linking, which changes nothing a contact can see as far as I can tell, is the counter-example.

### E. A watch-only desktop with the viewing key (already possible, limited)

What it is. The desktop imports the vault's viewing key and shows balance and history.

Who does it. Trezor's view-only mode, Sparrow's watch-only wallets, Casa's guide to a watch-only copy in Sparrow.

Why fifth. Zafe already has viewing keys for auditors. On its own it shows the chain, and I expect it shows nothing about open proposals or who approved, because those live in the relay's log, which only members read. I did not confirm that in code.

Trade-off. It pairs well with B: the desktop shows the vault and drafts a payment, and the phone proposes.

### F. Copying the seat to a second device (do not offer it, and close the door that is already open)

What it is. Restore the phone's backup on the desktop and keep using both.

Who does it. Zkool (the `zkfrost` string, the account file, the database copy), Exodus and Rabby (seed by QR), frost-client (copy the config file).

Why not. In Zafe this is already possible, because a backup holds the identity and the share and a restore needs no approval. What happens next is not designed for. The restore logs `PoolReset`, which retires the commitments the phone holds nonces for, so the phone's one-tap approvals stop working until it publishes a new pool. Both devices then read one inbox and write under one name. I did not trace the outcome in code, and the designer should before desktop ships. The field offers no reassurance. Zkool's docs are silent on two copies. The Frostsnap report (https://github.com/frostsnap/frostsnap/issues/694, one contributor, unanswered) found that "a copy of the same state on a second signer signs from the original's streams too", in a design that keeps nonce state longer than Zafe does.

Why people will do it anyway. Every wallet they know works this way, and with Zafe on desktop the backup is the obvious way to "add my computer".

What follows for the desktop build.

- Restore on desktop should say in plain words that it moves the seat to this computer and that the phone must stop being used for this vault.
- If the app can tell from the log or the relay that another device is active on the seat (a `PoolReset` it did not write, commitments it holds no nonces for), it should say so on both devices. Whether it can tell is a question for the code.
- If people need both, give them B now and D later, so the copy is never the easy answer.

### The one-line version

Ship A. Add B for people who have both. Let C happen and make it legible. Treat D as the real "linked devices" feature once resharing or delegate keys are on the roadmap. Never offer F, and make restore on desktop say that it replaces the phone.

---

## 8. Anti-patterns and the complaints people raise most

1. The phone layout in a big window. Frostsnap (https://github.com/frostsnap/frostsnap/issues/711). Zkool and Ywallet ship it. Bitwarden's redesign drew "New layout has poor usability" with 46 votes (https://github.com/bitwarden/clients/issues/20804).
2. A desktop QR scanner with no fallback. Sparrow (https://github.com/sparrowwallet/sparrow/issues/1596, https://github.com/sparrowwallet/sparrow/issues/1567, https://github.com/sparrowwallet/sparrow/issues/1660). Specter (https://github.com/cryptoadvance/specter-desktop/issues/904). Electrum, where virtual webcams block the real one (https://github.com/spesmilo/electrum/issues/7366). Nunchuk (https://github.com/nunchuk-io/nunchuk-desktop/issues/87). Vultisig (https://github.com/vultisig/vultisig-windows/issues/5188).
3. Backup that doubles as multi-device. Zkool's `zkfrost` restore (https://hhanh00.github.io/zkool2/frost/overview.html), Exodus's seed copy with no unlink. For why it is dangerous with nonces, https://github.com/frostsnap/frostsnap/issues/694.
4. Cross-device state that drifts. Nunchuk (https://github.com/nunchuk-io/nunchuk-desktop/issues/19, https://github.com/nunchuk-io/nunchuk-desktop/issues/41, https://github.com/nunchuk-io/nunchuk-desktop/issues/50). Signal, history lost after a silent unlink (https://github.com/signalapp/Signal-Desktop/issues/4730).
5. A device list that misleads or cannot remove. Nunchuk (https://github.com/nunchuk-io/nunchuk-desktop/issues/30). Trezor Suite Sync has no list at all. Vultisig's reshare leaves old shares valid (https://docs.vultisig.com/app-guide/vault-management/vault-reshare).
6. Linking with a bare scan. Signal's 2025 phishing (https://cloud.google.com/blog/topics/threat-intelligence/russia-targeting-signal-messenger).
7. Linux as an afterthought. Sparrow (https://github.com/sparrowwallet/sparrow/issues/1), Ledger (https://github.com/LedgerHQ/ledger-live/issues/4686), Rabby (https://github.com/RabbyHub/RabbyDesktop/issues/606), Signal with 291 votes for rpm packages (https://github.com/signalapp/Signal-Desktop/issues/1630), Zkool's glibc-bound AppImage (https://github.com/hhanh00/zkool2/issues/1628), Zingo's blank window under Ubuntu's sandbox rules (https://github.com/zingolabs/zingo-pc), and features that vanish in AppImage, Snap or Flatpak (Zingo, 1Password, Bitwarden, Signal, sources in sections 4.2 and 5).
8. Trusting the Linux keyring. Signal (https://github.com/signalapp/Signal-Desktop/issues/6970, https://github.com/signalapp/Signal-Desktop/issues/7944).
9. No app lock, or none on one OS. Signal (https://github.com/signalapp/Signal-Desktop/issues/1850). Sparrow has no idle timeout (https://github.com/sparrowwallet/sparrow/issues/1431). WhatsApp has none on Mac (https://faq.whatsapp.com/1726618467788240/). Trezor has none on Linux.
10. Plaintext or lightly protected state on desktop. Frostsnap (https://github.com/frostsnap/frostsnap/issues/506). frost-client's plain TOML (https://github.com/ZcashFoundation/frost-tools/blob/main/frost-client/README.md). Specter's password that encrypts nothing (https://github.com/cryptoadvance/specter-desktop/blob/master/docs/faq.md).
11. Windows warnings on install. Specter's Defender false positive (https://github.com/cryptoadvance/specter-desktop/issues/1263). Zingo, signed and still flagged until the certificate earns reputation (https://github.com/zingolabs/zingo-pc). Electrum's download page telling users to stop reporting antivirus flags (https://electrum.org).
12. An app that needs its vendor's server to open. Zecwallet Lite (https://forum.zcashcommunity.com/t/45545/22), Rabby Desktop (https://github.com/RabbyHub/RabbyDesktop), Frame (https://frame.sh/).
13. Data that moves or upgrades one way. Zingo PC's moved wallet folder and one-way format (https://github.com/zingolabs/zingo-pc/issues/125). Zkool's "Import and *replace*" (https://hhanh00.github.io/zkool2/recipe/database.html).
14. Tray-only or tray-broken. Frame (https://github.com/floating/frame/issues/1649). Signal (https://github.com/signalapp/Signal-Desktop/issues/7992). Bitwarden (https://github.com/bitwarden/clients/issues/14113). Electrum quits on close (https://github.com/spesmilo/electrum/issues/10393).
15. Values that cannot be copied, or leak when they are. Nunchuk, cannot copy an xpub (https://github.com/nunchuk-io/nunchuk-desktop/issues/45). Bitwarden, Windows clipboard history keeps secrets (https://github.com/bitwarden/clients/issues/2621).
16. Two numbers for one rule. WhatsApp's 14 days (https://faq.whatsapp.com/1317564962315842/?cms_platform=android) and 30 days (https://faq.whatsapp.com/378279804439436/). Signal's 30 and 45 (https://support.signal.org/hc/en-us/articles/360007320551-Linked-Devices).
17. Silent setup stalls. Zkool, "No errors produced" (https://github.com/hhanh00/zkool2/issues/1225). Zafe's per-member setup status already answers this, and the desktop layout has room to show it better.

---

## 9. What I could not verify

- Nunchuk's own multi-device guide (resources.nunchuk.io did not resolve) and its desktop layout from a primary screenshot. Whether a Nunchuk account syncs wallets across a person's devices today.
- Den's notification docs and Fireblocks' help centre were unreachable for direct reads. Those claims rest on search summaries. BitGo's original mobile launch post now redirects.
- Safe's old "sign transactions" help article, read only through a search summary.
- Exodus, almost entirely. Its site blocks automated reads.
- Whether Vultisig guards against one share being live on two devices after a backup import.
- Zkool's behaviour when one share is live on two devices. Frostsnap #694 is a reporter's analysis with no maintainer reply yet.
- Signal's own description of its post-phishing hardening, and its QR lifetime.
- Window minimums for most products. I have Ledger, Trezor, Rabby, Signal, Specter, Zingo PC and Zkool's default.
- Whether the 2023 forum reply about Safe's desktop app was official, and what that app was built with.
- Signal's safety-number behaviour on linking is my inference from the shared identity key.
- What Zafe does when one seat runs on two devices after a restore. I confirmed in code only that a backup carries the identity seeds and that a restore queues one `PoolReset`.
- Reddit and vendor forum complaints were not read. The complaint evidence is GitHub issues and the Zcash forum.
- Zafe facts I inferred from `AGENTS.md` and did not check in code: that a viewing-key-only client cannot read the vault log, whether the descriptor can record a device type, and whether a restoring device can detect another active device on the seat.
- I did not reread Vizor's code. Another agent has it. Vizor claims here come from `docs/vizor-reference.md` and its public release page.
