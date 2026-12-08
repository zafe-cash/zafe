# Multi-device models: Signal, WhatsApp, 1Password, Bitwarden, Telegram

Accessed 2026-12-06. Primary sources only. Quotes are verbatim. Web pages and PDFs were saved as
local copies of the fetched pages (not kept) and each quote was grepped against them;
Signal Desktop source and strings were read from a checkout of tag v8.37.0; GitHub issue, PR and
README text was read live through `gh` (not saved). Exceptions are tagged
**[via WebFetch/search summary, not byte-verified]**. "UNVERIFIED" = not fetched.

Versions looked at: Signal Desktop v8.37.0 (released 2026-12-03, source read at that tag);
WhatsApp Encryption Overview white paper "Version 10 Updated October 30, 2026"; Bitwarden
Desktop v2026.11.0 (2026-11-19); Telegram Desktop v7.5.1 (2026-12-04); 1Password white paper
(PDF created 2024-12-10 per its metadata; no version string in the text).

---

## Signal (Signal Desktop v8.37.0)

### 1. Architecture

- **Linked companion with its own session keys, a shared account identity key, and a mandatory
  phone primary.** "Signal accounts always have a primary device associated with them — as of
  now, this an Android or iOS device with a phone number. People can link additional Desktop and
  iPad devices to their primary Signal account." and "All devices attached to an account share
  some keys for establishing and verifying the owner's identity, but every device has its own
  unique set of keys for encrypting and decrypting messages". Footnote: "linked devices for an
  account share an identity key pair, but independent prekeys, so they end up with independent
  session keys." (Signal blog, 27 Jan 2025, https://signal.org/blog/a-synchronized-start-for-linked-devices/)
- The Sesame spec names the two options: "With per-user identity keys, all devices under a user
  share the same key pair. With per-device identity keys, each device may have a different key
  pair." Signal's blog footnote puts Signal in the first; WhatsApp (below) chose the second.
  (https://signal.org/docs/specifications/sesame/)
- **Client fan-out, mailbox per device:** "senders must send multiple copies of any messages for
  this Signal account, with each message encrypted separately for every device on the account."
  "Each device on a Signal account has its own mailbox... Signal will hold a message in a
  device's mailbox for up to 45 days" (same blog post).
- **The primary can't be removed and can't be replaced by a linked device:** "Every Signal
  account must have a primary device. Your primary device is always associated with your Signal
  account and cannot be removed from your account, even if you do not use it regularly. Every
  device linked to a Signal account has its own set of encryption keys, and one device cannot
  generate new encryption keys for another device."
  (https://support.signal.org/hc/en-us/articles/8997185514138, updated 2026-06-01)
- **Phone offline:** desktop works alone, with limits: "After linking a device, your phone has to
  come online at least once every 30 days. Otherwise, your linked devices will become unlinked."
  "Linked devices will also become unlinked after 45 days of inactivity." "There is a limit of 5
  linked devices per account." (https://support.signal.org/hc/en-us/articles/360007320551-Linked-Devices,
  updated 2026-09-22). Note: a Signal developer wrote in 2021 "Linked devices are unlinked after
  30 days of inactivity" (Signal-Desktop#4730); the current doc says 45. Also: "Signal accounts
  are deleted after 120 days of inactivity." (https://support.signal.org/hc/en-us/articles/9021007554074)
- **History sync is opt-in at link time, one shot:** "you can choose to bring your chats and your
  last 45 days of media with you. Or, you can choose not to." Mechanism: "your primary device
  compresses all message history into a single transferable archive... we encrypt this archive
  with a strong, random, one-time-use 256-bit AES key that is securely transferred to the new
  linked device as part of the 'provisioning message.'" Media older than 45 days is not synced
  because attachments are re-fetched from the server, which deletes them after 45 days (blog).
- Reverse direction now exists as a file backup: "Signal Desktop backups let you create an
  end-to-end encrypted backup of your Signal Desktop data and restore it to Signal on your
  primary Android or iOS device." with "a 64-character recovery key"; "Any previously linked
  devices will need to be relinked afterwards."
  (https://support.signal.org/hc/en-us/articles/10870366816410, updated 2026-11-10)
- New (beta): accounts without a phone number get an "Account ID" (32 chars) + "Recovery Key"
  (64 chars); "Linked devices set up with a Signal Login account behave just like those linked
  to a phone with a number based account." Still registered on a phone (Android beta 8.28+).
  (https://support.signal.org/hc/en-us/articles/11197884108826, updated 2026-12-02)

### 2. Link flow

1. Desktop shows the QR on first launch ("To view the QR code on Desktop, open Signal.").
   Desktop copy (`_locales/en/messages.json` at v8.37.0): "Scan this code in the Signal app on
   your phone", "Tap into {settings}, then tap {linkedDevices}", "Tap {linkNewDevice}".
2. Phone: "Signal Settings > Linked devices > Link a new device."
3. Phone-side auth gate: "Entering your biometrics or the same code used to unlock your device
   (not your Signal PIN) will open the in-app camera and allow you to continue with linking a
   device."
4. "Use your phone to scan the QR code."
5. "Select either Transfer Message History or Don't Transfer. If Don't transfer is selected and
   you change your mind later, you'll need to reinstall Signal on the device you want to link
   and choose the transfer option." Dialog copy: "Finish linking" / "Transfer Message History —
   Transfer your text messages and your last 45 days of media" / "Don't transfer — No old
   messages or media will be transferred to your linked device"; then "Syncing messages..." /
   "Do not close Signal".
   (https://support.signal.org/hc/en-us/articles/360007320551-Linked-Devices)
- What the QR carries: "The new linked device puts this [temporary provisioning] address, along
  with the public key for a locally-generated Curve25519 keypair into the QR code." What comes
  back: "shared keys, account information, and a one-time-use linking token that
  cryptographically proves that the new device has permission to add itself to the Signal
  account." (blog)
- "A device can only be linked ... during the registration flow, which appears when you first
  install or reinstall the Signal app on that device." Linking a different account wipes:
  "You're attempting to link a different Signal account to this desktop. If you continue, all
  data currently in Signal Desktop will be deleted." (locale string)
- **2025 phishing of this flow** (third-party report: Google Threat Intelligence, Feb 2025):
  "threat actors have resorted to crafting malicious QR codes that, when scanned, will link a
  victim's account to an actor-controlled Signal instance." It was "a low-signature form of
  initial access due to the lack of centralized, technology-driven detections ... a compromise
  can go unnoticed for extended periods of time." Signal's response as reported there: "The
  latest Signal releases on Android and iOS contain hardened features designed to help protect
  against similar phishing campaigns in the future."
  (https://cloud.google.com/blog/topics/threat-intelligence/russia-targeting-signal-messenger)
  Signal's own description of the hardening: not found (see Could not verify). Signal's own
  current guidance: "Do not scan QR codes you are not familiar with."; "If you do not recognize
  any of the multiple devices, remove each device individually. When in doubt, remove every
  device listed." (https://support.signal.org/hc/en-us/articles/9932632052378)
- QR expiry time, total time to link: not documented in what I fetched.

### 3. Device list and revocation

- List lives on the primary: "Signal Settings > Linked devices on your primary device."
- Per device (from Signal Desktop's own strings at v8.37.0; the phone's list fields were not
  fetched, and whether this Desktop UI is live is UNVERIFIED): name (default "Linked device"), "Linked {date}", "Last active
  {date}", menu "Rename" / "Unlink". Confirm copy: "Unlink "{name}"" / "This device will no
  longer be able to send or receive messages if it is unlinked." No location shown.
- A linked desktop can't rename itself: "To change the name of this device, open Signal on your
  phone and navigate to Settings > Linked devices".
- Self-unlink from desktop = wipe: "Select Delete Data ... You will remain registered on your
  mobile device." (https://support.signal.org/hc/en-us/articles/360007321111)
- After a remote unlink the desktop keeps local data and shows "Unlinked" / "Click to relink
  Signal Desktop to your mobile device to continue messaging."; on relink "you will have the
  option to erase your current data and sync what is currently on your mobile phone".
- Contacts are not told (INFERRED, not stated in a fetched Signal page): linked devices share
  the account identity key, so linking should not change the safety number. The safety-number article lists only "a contact switches to a new
  phone or re-installs Signal" as the common causes
  (https://support.signal.org/hc/en-us/articles/360007060632). This is why the 2025 phishing was
  invisible to both the victim's contacts and (absent a look at the list) the victim.

### 4. Desktop layout

- Electron. Main window default 800x610, minimum 300x200 (`app/main.main.ts` at v8.37.0:
  `DEFAULT_WIDTH = ... 800`, `DEFAULT_HEIGHT = ... 610`, `MIN_WIDTH = 300`, `MIN_HEIGHT = 200`).
- Keyboard-driven navigation (pane layout itself not sourced): "Navigate by section ⌘ T / Ctrl T", "Previous
  chat", "Next chat", "Previous unread chat"; all shortcuts via "Ctrl /" or "Help > Show
  Keyboard Shortcuts". No command palette. (Signal support "Keyboard Shortcuts" article, fetched
  via help-centre API.)
- Settings on desktop now include a "Linked devices" section with "Link a new device" and a
  "Scan QR code" dialog ("Scan the QR code displayed on the device to link") — strings present
  at v8.37.0; whether this UI is shipped to all users is UNVERIFIED.

### 5. Notifications and background

- Tray (which OSes show these settings: UNVERIFIED): settings "Minimize to system tray", "Start minimized to tray", "Open at
  computer login"; flags `--start-in-tray`, `--use-tray-icon` (`app/SystemTraySettingCache.node.ts`).
  First close shows "Signal is still running — Signal will keep running in the notification
  area. You can change this in Signal settings."
- Notification content, three levels: "Name, content, and actions" / "Name only" / "No name or
  content"; plus "Draw attention to this window when a notification arrives".
- App closed = nothing arrives on that device; messages wait in its server mailbox up to 45 days.

### 6. Desktop security UX

- **No app lock:** "Signal Desktop does not currently support screen lock."
  (https://support.signal.org/hc/en-us/articles/360007059572, updated 2026-08-09). Requested
  since 2017 (Signal-Desktop#1850, 48 +1).
- **DB key in OS keystore since mid-2024** via Electron `safeStorage`. Maintainer, 2024-07-09:
  "We have implemented support for the Electron safeStorage API to start using the system
  keystore in a separate commit here: .../commit/e449702a3ad4d07a603b1779914810dc77d7efde ...
  our implementation also includes some additional troubleshooting steps"
  (https://github.com/signalapp/Signal-Desktop/pull/6849).
- **Linux:** the keystore is only trusted if a real backend is selected
  (`return safeStorageBackend !== 'basic_text';`, `app/main.main.ts:1778`). The chosen backend
  is remembered and a change is fatal: "Unable to access the database encryption key because the
  OS encryption keyring backend has changed from {previousBackend} to {currentBackend}. This can
  occur if the desktop environment changes, for example between GNOME and KDE. Please switch to
  the previous desktop environment." Flatpak: "Unable to decrypt the database encryption key
  using the OS encryption keyring. This can occur in certain containerized environments such as
  Flatpak." with a button "Continue with plaintext key". Only a kwallet5→kwallet6 migration is
  coded (`ts/util/linuxPasswordStoreMigration.main.ts`).
- **OS auth for sensitive actions:** Desktop backup setup: "If prompted, enter your computer
  password to authorize the setup." On Linux: "OS authentication prompts do not work out of the
  box [in the AppImage] ... In the Debian package, these are implemented with polkit policies
  installed to /usr/share/polkit-1/actions."
  (https://support.signal.org/hc/en-us/articles/360008216551, updated 2026-09-17)
- **Screen security (Windows 11, on by default):** "If you attempt to take a screenshot of
  Signal Desktop when screen security is enabled, nothing will appear." Trade-off stated: "some
  accessibility software (such as screen readers or magnification tools ...) may not function
  correctly"; "we made the setting easy to disable (Signal Settings → Privacy → Screen
  security), but it's difficult to accidentally disable." (https://signal.org/blog/signal-doesnt-recall/, 21 May 2025)
- Clipboard auto-clear, auto-lock timer: n/a (no lock).

### 7. Distribution and updates

- "Windows: Windows 10 or 11 / macOS: macOS 13 or later / Linux: amd64(x86_64) distributions
  only". Linux: "available for Linux as either a Debian package or an AppImage" — official apt
  repo (key at `updates.signal.org/desktop/apt/keys.asc`) and a GPG-signed AppImage ("gpg
  --verify signal-desktop.AppImage.gpg", key 4B16B7232DFAA439AD791002EF9F501F13EED94C;
  https://signal.org/download/linux/). No store listings in what I fetched; Flatpak/Snap are
  third party (issue #7944: "I understand that Flatpak packaging is 3rd party").
- Windows/macOS: "Signal periodically checks for updates and also checks for updates during
  startup ... a blue banner will appear above the chat list." Linux: "Updates are handled
  through APT." (https://support.signal.org/hc/en-us/articles/360007059212). Updates are
  signature-checked against a pinned key (`updatesPublicKey` in `config/default.json`).
- **Build expiry verified from the support site:** "Signal releases expire after 90 days"
  (https://support.signal.org/hc/en-us/articles/9021007554074). In source,
  `ts/util/buildExpiration.std.ts` `getBuildExpirationTimestamp` subtracts `SIXTY_DAYS` from the
  packaged expiry for updatable builds with auto-download off, and a server-supplied earlier
  expiry wins (the rest of that file was not read). Banner: "This version of
  Signal Desktop has expired. Please upgrade to the latest version to continue messaging."

### 8. Complaints (signalapp/Signal-Desktop, +1 counts on 2026-12-06)

- Packaging dominates the top of the list: rpm packages #1630 (291), AppImage #1758 (161, still open
  although an AppImage now ships), Flatpak #1639 (156). https://github.com/signalapp/Signal-Desktop/issues/1630
- History not arriving on a new desktop: #1651 "Synchronise all messages from mobile app during
  desktop app installation" (61), #444 (80); export from desktop #522 (214). Link-and-sync was announced in January 2025; Desktop backups are documented
  in a support article updated 2026-11 (ship date UNVERIFIED).
- Auto-unlink: #4730 "Don't automatically unlink until six months have passed" (59): "When I
  relink, all the conversation history from this time period is lost on this device."
  https://github.com/signalapp/Signal-Desktop/issues/4730
- Tray: #2210 close/minimize to tray (131); #7992 "Tray icon missing on 8.24.0 - no
  StatusNotifierItem is registered" (48, 88 comments, 2026-08).
- Keyring after safeStorage: #6970 "Database Error prevents Signal-Desktop to start" (open, 100+
  comments): "It prompts me to quit or to delete all data"; #6962 "Database error when switching
  from KDE to hyprland"; #7005; #7944 (2026-06) "the database key was stored as plaintext in
  `config.json`".
- App lock: #1850 (48). Web version #4466 (141). Wayland #3411 (72), #5719 (60).

---

## WhatsApp (white paper v10, 2026-10-30)

### 1. Architecture

- **Moved from mirror to independent companions in 2021, and said why.** Old model: "uses a
  smartphone app as the primary device, making the phone the source of truth for all user data
  and the only device capable of end-to-end encrypting messages ... Companion devices maintain a
  persistent secure connection with the phone and simply mirror its contents on their own UI."
  Cost: "companion devices are slower and frequently get disconnected — especially when the
  phone has a poor connection, its battery is running low, or the application process gets
  killed by the phone's OS. It also allows for only a single companion device to be operative at
  a time". (https://engineering.fb.com/2021/07/14/security/whatsapp-multi-device/)
- **Per-device identity keys:** "Prior to the introduction of multi-device, everyone on WhatsApp
  was identified by a single identity key from which all encrypted communication keys were
  derived. With multi-device, each device now has its own identity key." "The WhatsApp server
  maintains a mapping between each person's account and all their device identities."
- **Client fan-out:** "the WhatsApp client sending the message encrypts and transmits it N
  number of times to N number of different devices — those in the sender and receiver's device
  lists."
- **The primary signs the device list** (white paper): "Signed Device List Data - An encoded
  list identifying the currently linked companion devices at the time of signing. Signed by the
  primary device's Identity Key". Each link has an "Account Signature" (primary signs the
  companion's identity key) and a "Device Signature" (companion signs back).
  (https://www.whatsapp.com/security/WhatsApp-Security-Whitepaper.pdf, pp. 4-5)
- **Liveness is enforced by peers, not just the server:** "Signed Device Lists are expired with
  a Time to Live of 35 days or less ... Clients will only send and receive messages and calls
  with the primary device of an account with an expired Signed Device List." Primaries
  "periodically upload updated Signed Device List Data" (pp. 33-35).
- **Phone offline:** "Receive notifications and messages even when your phone is offline."
  (https://faq.whatsapp.com/451924530376167/?cms_platform=windows-desktop). The help pages
  give two different limits: "You'll need to log in to WhatsApp on your primary phone every 14 days to keep
  linked devices connected" (https://faq.whatsapp.com/1317564962315842/?cms_platform=android)
  vs "We'll also automatically disconnect linked devices after 30 days of inactivity."
  (https://faq.whatsapp.com/378279804439436/). Logging out of the primary: "Any linked devices
  ... will remain connected for 14 days after logging out."
  (https://faq.whatsapp.com/1421067466005147/?cms_platform=android)
- "linking up to four devices at a time ... You'll still need your primary device to register
  your WhatsApp account and link new devices."
- **Sync:** history is a one-time encrypted bundle at link ("the primary device encrypts a
  bundle of the messages from recent chats and transfers them to the newly linked device ...
  the keys are deleted"); ongoing "App State" (contact names, archive/star flags) is synced
  encrypted through the server; "App State does not include users' message content, nor keys".
  User-facing: "Not all messages and chats are synced to linked devices from your phone.
  WhatsApp Desktop syncs more message history than WhatsApp Web. To see or search your full
  history, check your phone." (https://faq.whatsapp.com/653480766448040/)

### 2. Link flow

- Two options (white paper p. 6-7). QR: "The companion client displays its public Identity Key
  (Icompanion) and a generated ephemeral Linking Secret Key (Lcompanion) in a linking QR code.
  Lcompanion is never sent to WhatsApp server." Code: "the companion device generates and
  displays a random 8-character alphanumeric code (Ccompanion) and the user types it into the
  primary device" (after the user gives a phone number on the companion; the low-entropy code
  drives an encrypted ECDH exchange).
- Phone steps: "Tap > Linked devices > Link a device. If prompted, verify your identity ... If
  your device has biometric authentication, follow the on-screen instructions. If you don't
  have biometric authentication enabled, you'll be prompted to enter the PIN you use to unlock
  your phone. Point your primary phone at the screen of the device you want to link to, and scan
  the QR code." For browsers: "You may be asked to create or use a passkey to continue."
- **Extra confirm on suspicious links:** "If we detect an unrecognized device, we'll ask you to
  confirm that you want to link this device. Tap Don't link if you don't want to link the
  device, and tap Link device to link the device." (https://faq.whatsapp.com/1317564962315842/?cms_platform=android)
- History: "It can take a few minutes for your message history to appear on linked devices".
- QR lifetime: not documented in what I fetched.

### 3. Device list and revocation

- On the phone: "tap > Linked devices. To log out of a linked device, tap the device > Log out."
  The 2021 post promised "see all the companion devices linked to their account as well as when
  they were last used, and ... log out of them remotely".
- Three ways out (white paper p. 33): "Companion devices can log themselves out from a WhatsApp
  account, may be logged out by the user's primary device, or may be logged out by the WhatsApp
  server." The primary then signs and uploads a new device list.
- **Other parties can see it, if they opt in:** "we have extended security codes to now
  represent the combination of all of someone's device identities". Help: codes change
  "because you or your contact reinstalled WhatsApp, changed phones, or added or removed a
  paired device"; notification is off by default and per device ("Show security notifications
  on this computer"). (https://faq.whatsapp.com/2974126929583030/). The 2021 post describes
  "Automatic Device Verification" so that a contact "needs to compare another user's security
  code only if that user reregisters their entire account".
- Data on the removed device: not documented in what I fetched.

### 4. Desktop layout

- Native Windows and Mac apps plus WhatsApp Web; no Linux app ("For all other operating
  systems, you can use WhatsApp Web in your browser."). Layout details: n/a in primary docs
  fetched (closed source). Min window size: UNVERIFIED.

### 5. Notifications and background

- Web settings: "Message notifications", "Show previews" ("show a preview of message text
  inside new message notifications"), "Background sync". "To disable notifications for WhatsApp
  Web ... simply close WhatsApp on your computer. You won't receive notifications while WhatsApp
  remains closed." (https://faq.whatsapp.com/797069521522888/?cms_platform=web). Windows/Mac
  variants of that page return "This feature isn't available on this plaform" (sic). Tray/start at
  login: UNVERIFIED.

### 6. Desktop security UX

- App lock exists on Web with its own password, not OS biometrics: "you'll need to enter your
  password to unlock WhatsApp Web ... Notifications will not appear when your app is locked."
  "between 6-128 characters"; timer "After 1 minute, After 15 minutes, After 1 hour, or After 8
  hours"; manual lock "Cmd Ctrl L" / "Ctrl Alt L". Mac app: "App lock is not yet available for
  WhatsApp on Mac." (https://faq.whatsapp.com/1726618467788240/)
- Local DB key storage, screen-capture protection: not documented in what I fetched.

### 7. Distribution and updates

- Windows: "from the WhatsApp Download page or the Microsoft App Store", "Windows 10 64-bit
  version 1903 and newer". Mac: App Store per search result **[search summary, not
  byte-verified]**. Update mechanics: via the stores (UNVERIFIED beyond that).

### 8. Complaints

- Closed source, no public tracker. WhatsApp's own "How to link a device" page currently
  carries: "There is a known issue for some linked devices not displaying up to one year of chat
  history. We're working to fix this as soon as possible."
- Warned against unofficial clients: "Your account may be temporarily or permanently banned if
  you link to an unofficial WhatsApp app or website."

---

## 1Password (1Password 8 desktop; support pages as served 2026-12-06)

White paper: https://1passwordstatic.com/files/security/1password-white-paper.pdf ("1Password
Security Design", 62 pages, PDF created 2024-12-10 per metadata; no version string). Glossary
terms are missing from the PDF's text layer in two extractors; they are shown as [..] and any
word I supply for a gap is marked as a guess.

### 1. Architecture

- **Every device is an equal peer of a server-held, end-to-end-encrypted account. No primary.**
  "All cryptographic keys are generated by the client on your devices, and all encryption is
  done locally." Data is "automatically backed up and available online in your 1Password
  account. Losing a device won't affect that data" (https://support.1password.com/lost-device/).
- **One account secret is copied to every device** (default accounts): the Secret Key. "Your
  Secret Key is 34 letters and numbers ... It's stored on devices you've used to sign in to your
  account, and in your Emergency Kit." "Your 1Password account password protects your data on
  your devices ... Your Secret Key protects your data off your devices." "We have no record of
  your Secret Key and can't recover it." (https://support.1password.com/secret-key-security/)
- **Per-device keys exist in passkey/SSO accounts:** "Each device key is uniquely and randomly
  generated, and never leaves the device on which it was created. To enroll a new device on a
  passkey or SSO-enabled account, the user must [..] first then authorize the new device using a
  previously enrolled device." The account secrets (a "credential bundle") are stored on the
  server "encrypted by the device key that's only stored on the device that created it." (white
  paper §9)
- Device-key storage is honest about desktop limits: "On iOS, macOS, and Android devices, we
  protect the [.. — presumably the device key] with the device's hardware security features; other devices don't
  reliably allow protecting an encryption key with hardware, nor do web browsers on any
  platform. In cases which we can't store the device key protected by a hardware mechanism, we
  store it (lightly obfuscated) on the computer's storage drive." (Appendix A)
- Each client registers a device record: "Generate device UUID", "Operating system (if
  available)", "User agent", "Hostname" (white paper §8.3).
- Offline: vault is cached locally and readable offline (white paper: "decrypts any locally
  cached data"); no inactivity expiry of a device found.

### 2. Link flow

- **Setup Code (QR) from a signed-in device:** "Select your name in the top right, then select
  Set up another device." On the new device: "Select Scan Setup Code if you have your Setup Code
  available. Otherwise select Enter account details manually"; mobile: "Scan your Setup Code and
  enter your 1Password account password." (https://support.1password.com/add-account/). The code
  carries everything but the password: "The add-device link is generated at the user's request
  from an already enrolled client and includes the domain name for the team, the user's email
  address, and their [..]", scheme "onepassword:" path "//team-account/add" with query fields
  "email", "server", and "key" (white paper §8.4). INFERRED: the gap is the Secret Key (the
  paper notes it "is often referred to as 'Account Key' internally"), so the code holds
  everything but the account password, which the support page says you still enter.
- Same-machine shortcut: "If you're already signed in to this account on 1Password.com in a
  browser on the same Mac, you can add it to the app without entering your account password or
  Secret Key".
- **Passkey/SSO accounts use approve-on-old-device plus a typed code** (white paper §9.3): "The
  1Password server sends a notification to all existing linked apps and browsers. They'll notify
  you that a new device wants to be set up and you need to approve the connection on the
  existing device." "The existing device then generates a 6-character setup code, uses it to
  create a CPace handshake"; the new device "asks you to enter your setup code"; both sides then
  check an HMAC and "If the values don't match on either device they break off the setup process
  and start over again." The code goes old → new (typed by the person), the opposite direction
  from Signal/WhatsApp's QR.
- Setup Code expiry: not found.

### 3. Device list and revocation

- On 1Password.com (profile): "Scroll down and select the gear button next to your lost or
  stolen device, then select Deauthorize Device." Paired with rotating the copied secret: "You
  can also regenerate your Secret Key and deauthorize the lost device ... An intruder won't be
  able to sign in to your account from other devices unless they also have your new Secret Key."
  (https://support.1password.com/lost-device/)
- Data on a deauthorized device: stays encrypted under the account password ("someone who has
  access to your device won't be able to view your passwords"); no remote wipe claimed.
- Other parties told: n/a (single-user secret store).

### 4. Desktop layout

- Main window plus **Quick Access**, a global floating search: "Quick Access lets you find any
  item you need without leaving the app you're working in." Open with "CtrlShiftSpace"
  (Windows/Linux) or "OptionCommandBackslash" (macOS; "On macOS 26 or earlier, the shortcut to
  show Quick Access is ShiftCommandSpace bar"), or from the tray/menu-bar icon.
  (https://support.1password.com/quick-access/). Shortcut list:
  https://support.1password.com/keyboard-shortcuts/. Min window size: UNVERIFIED.

### 5. Notifications and background

- Lives in the menu bar / system tray; Quick Access is reachable from it ("right-click in the
  system tray, then select Open Quick Access"). Linux caveat: "If you use GNOME and the
  1Password icon doesn't appear in your system tray, install the AppIndicator shell extension."
  (https://support.1password.com/install-linux/)
- "When 1Password automatically locks, Quick Access also locks."

### 6. Desktop security UX

- **Unlock with the OS:** Touch ID/Apple Watch (macOS), Windows Hello, and on Linux "system
  authentication lets you unlock the 1Password app the same way you log in to your Linux user
  account ... your Linux user password, instead of your 1Password account password / your
  fingerprint or other biometrics". (https://support.1password.com/system-authentication-linux/)
- **The password still comes back on a schedule and after restart:** "Sometimes you'll still
  need to enter your 1Password account password ... If you've restarted 1Password, including
  after updating 1Password or restarting your computer"; "If the amount of time in Settings >
  Security > 'Confirm my account password' has elapsed". Windows opt-in to skip that: "To unlock
  with Windows Hello without entering your account password after you quit 1Password or restart
  your PC, you can use the Trusted Platform Module with Windows Hello".
  (https://support.1password.com/windows-hello/)
- **Auto-lock is per device:** "Your unlock and auto-lock settings aren't synced between
  devices"; options "Lock when device locks or sleeps", "Lock after the device is idle for";
  "Unlock with device" (unlock with the OS session). (https://support.1password.com/unlock-auto-lock/)
- **Clipboard:** "For your security, 1Password automatically removes copied passwords from the
  clipboard." Setting: "Remove copied information and authentication codes after 90 seconds."
  (https://support.1password.com/copy-passwords/)
- Screen-capture protection: not found.

### 7. Distribution and updates

- Linux: own apt repo (rpm not checked) with signing key and debsig policy ("Installing the .deb package will
  configure the signing key and apt repository for automatic updates."), plus sandboxed
  fallbacks with reduced function: "The Snap Store as a Snap package ... Flathub as a Flatpak.
  The Flathub release isn't directly maintained by 1Password and may not make updates available
  as soon as they're released. These installation methods don't support integrations with other
  apps or system resources, such as: Using system authentication to unlock the 1Password app or
  1Password CLI. Turning on the SSH agent." (https://support.1password.com/install-linux/)
- Updates: "1Password checks for updates once a week ... If 1Password is locked, it will update
  itself automatically when 'Install updates automatically' is turned on in Settings >
  Advanced." (https://support.1password.com/update-1password/). No forced expiry found.

### 8. Complaints

- 1Password community forum: not attempted. The vendor's own docs
  name two recurring Linux pain points: missing GNOME tray icon, and Snap/Flatpak losing system
  authentication.

---

## Bitwarden (Desktop v2026.11.0)

### 1. Architecture

- **Equal peers of a synced encrypted vault; one account key reaches every device.** "Bitwarden
  stores all of your logins in an encrypted vault that syncs across all of your devices. Since
  it's fully encrypted before it ever leaves your device, only you have access to your data."
  "Your account encryption key (User Symmetric Key) is kept in memory while the app is unlocked"
  (https://bitwarden.com/help/bitwarden-security-white-paper/).
- A device is just a registered install: "A device is a unique installation of the Bitwarden app
  where you have logged in. Reinstalling, clearing app data, or clearing your cookies could
  result in a device appearing multiple times." (https://bitwarden.com/help/manage-devices/)
- **Per-device key only in "SSO with trusted devices":** "A new Device Key is generated by the
  client. This key never leaves the client." "Each Bitwarden app would be a separate trusted
  device, with a separate approval, even if they're on the same computer or smartphone."
  (https://bitwarden.com/help/about-trusted-devices/)
- Phone offline: irrelevant, any device works alone.

### 2. Link flow ("Log in with device")

1. New device: "enter your email address and select Continue. Then, select the Log in with
   device option". Prerequisite: "Log in normally to the initiating app ... at least once so
   that Bitwarden can recognize your device." (so the first login on a device is always
   password + 2FA or email code).
2. "Using Log in with device will send authentication requests to any Bitwarden app that you're
   currently logged in to for approval". New device shows (desktop strings): "A notification has
   been sent to your device." / "Make sure the Fingerprint phrase matches the one below before
   approving."
3. Approver: "Verify that fingerprint phrase matches and select Confirm access". "Note that this
   is a unique fingerprint that isn't the same as your account fingerprint phrase."
4. "Requests expire after 15 minutes if they aren't approved or denied."
- What moves: "The initiating client sends a request which includes the account email address,
  a unique Auth-request Public Key, and an access code ... When the request is approved, the
  approving client encrypts the account's User Encryption key using the Auth-request public key
  ... Auth-request Public and Private Keys are uniquely generated for each passwordless login
  request and only exist for as long as the request does."
  (https://bitwarden.com/help/log-in-with-device/)
- "If you use the Login with device option, you'll still need to use any currently active
  two-step login method."
- New-device check without 2FA: "you will be prompted to enter a one-time verification code sent
  to your account email ... when logging in from a device you have not logged in to previously"
  (since "March 4 2025"; https://bitwarden.com/help/new-device-verification/).

### 3. Device list and revocation

- "The Devices list shows every Bitwarden client app that has logged in to your account. For
  each device you can see the client type, when it was last active, and when it first logged in
  ... You can also use this list to approve or deny login requests from another device or device
  trust requests." Status "Request pending". In every client (extension: "Settings → Account
  security → Devices"; web: "Settings → Security → Devices").
- Per-device remote logout wording and what stays on disk: not captured (see Could not verify).

### 4. Desktop layout

- (Framework and pane layout not sourced.) Settings in "three sections; Security, Preferences, and
  App Settings". "Always on top" option. A 2026 redesign drew "New layout has poor usability"
  (bitwarden/clients#20804, 46 +1): "Try and type to search. You cannot."
- Shortcuts: https://bitwarden.com/help/keyboard-shortcuts/. No global quick-access palette in
  the docs fetched.

### 5. Notifications and background

- Strings at desktop-v2026.11.0: "Hide to tray" / "Hide to menu bar"; "When you close the
  window, Bitwarden is accessible from the tray. Recommended when using the SSH agent or browser
  integration."; "Start automatically on login".
- Closing matters for security state: "Closing the desktop app will cause the vault to lock or
  log out, depending on your chosen timeout action."
  (https://bitwarden.com/help/vault-timeout/)

### 6. Desktop security UX

- **Log in vs unlock are separate ideas:** "Unlocking Password Manager is, importantly,
  different than logging in to it ... Once logged in, you can freely use a PIN to unlock the
  app." with a stated cost: "Using a PIN can weaken the level of encryption that protects your
  application's local vault database." (https://bitwarden.com/help/unlock-with-pin/)
- **Biometrics per OS:** Windows Hello; Touch ID; Linux: "supported in Linux when your system
  has a polkit agent" (string: "Unlock with system authentication"). Restart rule is a setting:
  "uncheck Require master password or PIN on app restart ... If this setting remains checked,
  you will need to enter your master password or PIN every time the desktop app restarts."
  Store caveat: "Bitwarden desktop app installs from the Microsoft Store do not support
  biometric unlock." (https://bitwarden.com/help/biometrics/)
- **Timeout:** "Inactivity is measured by time since interacting with Bitwarden—not system idle
  time." Desktop options (strings): "On system idle", "On system sleep", "On system lock", "On
  restart", "Never". Warning: "The Never timeout option stores your encryption key unencrypted
  on your device".
- **Clipboard:** "Clear clipboard — Automatically clear copied values from your clipboard."
  (time options not tied to this setting in what I read). Known gap, open since 2020: clients#2621 "Windows 10 (and
  later): clipboard history keeps passwords after being copied" (48 +1).
- **Screen capture:** "Allow screen capture — Allow the Bitwarden desktop application to be
  captured in screenshots and viewed in remote desktop sessions. Disabling this will prevent
  access on some external displays."
- Memory hygiene: "When the Bitwarden client is locked, your encryption keys and vault data are
  purged as aggressively as possible from memory." (white paper)

### 7. Distribution and updates

- Release assets for desktop-v2026.11.0: `.exe` installer and portable, `.appx` (incl. `-store`
  builds), `.nupkg` (Chocolatey), universal `.dmg`/`.pkg`, `.deb`, `.rpm`, `.AppImage`,
  `.snap`, `.tar.gz` (https://github.com/bitwarden/clients/releases/tag/desktop-v2026.11.0).
  Linux advice: "We recommend installing the Snap or Flatpak versions ... because both fully
  support biometric unlock and automatic updates." In-app: "Restart to update".
- Features differ by channel (Microsoft Store: no biometrics; Linux packages may need a manual
  polkit policy: "Due to the installation method, biometrics support could not be automatically
  enabled.").

### 8. Complaints (bitwarden/clients, 7,057 issues; +1 on 2026-12-06)

- Top-reacted issues are browser-extension regressions (#17598, 202). Desktop-specific:
  #11611 "Desktop version 2024.10.0 is no longer free software" (74); #14113 "Start to Tray icon
  no longer working" (51); #2621 clipboard history (48, open); #20804 new layout (46); #18310
  "Blank White Window Overlay after unlocking via a password prompt" (44).
  https://github.com/bitwarden/clients/issues/14113

---

## Telegram Desktop (v7.5.1) — contrast case

### 1. Architecture

- **Server-side cloud sync; a device is a login session, not a key holder.** "Unlike WhatsApp,
  Telegram is a cloud-based messenger with seamless sync." "You can log in to Telegram from as
  many of your devices as you like — all at the same time. Just use your main mobile phone
  number to log in everywhere, your cloud chats will sync instantly." "Server-client encryption
  is used in Cloud Chats". (https://telegram.org/faq)
- The end-to-end part does not sync at all: "All secret chats in Telegram are device-specific
  and are not part of the Telegram cloud ... If you log out, you will lose all your secret
  chats." Telegram Desktop appears to lack secret chats (INFERRED from tdesktop#871 "Secret chat", open since 2015,
  184 +1).
- Desktop is a full peer; no phone needed after login. Account-level inactivity only: "don't
  come online for at least 18 months, your account will be deleted".

### 2. Link flow

- Desktop shows a QR: "Scan From Mobile Telegram" / "Open Telegram on your phone" / "Go to
  Settings > Devices > Link Desktop Device" / "Scan this image to Log In"; fallback "Log in
  using phone number" (lang.strings at v7.5.1).
- Token is short-lived and auto-rotated: "an expiration date (usually 30 seconds)"; "After the
  expiration of the current QR code, the auth.exportLoginToken method must be recalled and a new
  QR code must be generated automatically." (https://core.telegram.org/api/qr-login)
- Code login goes to existing devices first: "we may send the login code via Telegram instead
  of SMS."
- After-the-fact confirmation on existing devices: "Someone just got access to your messages!"
  / "We detected a new login to your account from {from}, {country}. Is it you?" / "Yes, it's
  me" / "No, it's not me!" (lang.strings).

### 3. Device list and revocation

- "Settings > Devices (or Privacy & Security > Active Sessions) and terminate your Telegram
  session on the old device." Available on any logged-in device, desktop included: "This
  device", "Active Devices", "Terminate all other sessions — Logs out all devices except for
  this one.", per session "System version", "IP address", "Location" ("This location estimate
  is based on the IP address and may not always be accurate."), "Incomplete login attempts".
- Auto-expiry is user-set: "Terminate old sessions" / "If inactive for...".

### 4. Desktop layout

- (Framework and layout not sourced.) Top complaints are layout/keyboard: #1121 "Auto DPI scaling"
  (open, 244), #1060 "Shortcuts" (open, 127), #4261 multiple accounts (232).

### 5. Notifications and background

- "Show tray icon", "Close to taskbar", "Launch Telegram when system starts", "Launch
  minimized"; "Desktop notifications", "Location on the screen", "Notifications count".

### 6. Desktop security UX

- Local passcode with OS biometrics on top: "When a local passcode is set, a lock icon appears
  at the top of your chat list. Click it to lock Telegram Desktop. Note: if you forget your
  local passcode, you'll need to log out of Telegram Desktop and log in again."; "Auto-Lock";
  "Unlock with Windows Hello" / "Unlock with Touch ID" ("You need to enter your passcode before
  you can use Windows Hello."). Forgetting the passcode costs nothing but a re-login, because
  the data is on the server.

### 7. Distribution and updates

- README at v7.5.1: Windows 7+ installers and portable, "macOS 10.13 and above", "Linux static
  build for 64 bit", Snap, Flatpak (Flathub). (https://github.com/telegramdesktop/tdesktop)
  Store listings and update mechanics: UNVERIFIED.

### 8. Complaints

- See §4; https://github.com/telegramdesktop/tdesktop/issues/871 (no secret chats on desktop).

---

## Cross-cutting observations

### The distinct models

| Model | Who | Keys | Phone needed? | Cost the team states |
|---|---|---|---|---|
| A. Mirror of the phone | WhatsApp before 2021 | Only the phone has keys | Always | "companion devices are slower and frequently get disconnected ... only a single companion device" |
| B. Linked companion, shared account identity, own session keys | Signal | "share an identity key pair, but independent prekeys" | To link; and "at least once every 30 days" | "one device cannot generate new encryption keys for another device", so a dead primary strands the account |
| C. Linked companion, own identity key, primary-signed device list | WhatsApp now | "each device now has its own identity key" | To link; list "Time to Live of 35 days or less" | "maintaining the secure user experience across devices without having to store people's private messages on our servers in new ways"; contacts' security codes change on link/unlink |
| D. Equal peers, one account secret copied to each | 1Password, Bitwarden | Secret Key / User key on every device | No | Revoking a device means rotating the copied secret: "regenerate your Secret Key and deauthorize the lost device" |
| D'. Equal peers with a per-device wrapping key | 1Password passkey/SSO, Bitwarden trusted devices | "Each device key ... never leaves the device" | No; an existing device approves | On desktop the key may be only "(lightly obfuscated) on the computer's storage drive" |
| E. Server-held state, device = session | Telegram cloud chats | None per device | No | E2E chats are "device-specific" and lost on logout |

Which of these copies a secret to the new device (the thing the brief rules out):

- **B (Signal) copies.** Devices "share an identity key pair" and the provisioning message
  carries "shared keys". Only the session keys are per device.
- **D and D' copy.** The Secret Key / User key / "credential bundle" is sent to the new device;
  in D' the per-device key only wraps the copy.
- **E has nothing to copy** because the server holds the data.
- **C (WhatsApp) is the only one where the new device's long-term key is born on it and never
  leaves.** The companion shows its own public identity key; the primary answers with an
  "Account Signature" over it and publishes a signed device list; the companion countersigns.
  What does get copied is data (history bundle, app state), under one-time keys.

So for a device that must hold its own signing share and nonce state, C is the only matching key
model (my reading, not a vendor's claim). The link *ceremonies* of D' (approve on an existing
device, short typed code, abort on mismatch) and Bitwarden (fingerprint phrase, 15-minute
request) are reusable on top of it. None of the five ships a no-account model; Signal's beta
"Account ID + Recovery Key" is the closest.

### Patterns

1. **New device shows the code, old device scans, old device authenticates first.** Signal:
   "Entering your biometrics or the same code used to unlock your device ... will open the
   in-app camera". WhatsApp: "This process requires biometric authentication before linking".
2. **QR carries a fresh public key, never a long-term secret.** Signal: "public key for a
   locally-generated Curve25519 keypair"; WhatsApp: "Lcompanion is never sent to WhatsApp
   server"; Bitwarden: keys "only exist for as long as the request does". Short lifetimes:
   Telegram "usually 30 seconds", Bitwarden "15 minutes".
3. **A second, human-checked value closes the phishing gap a bare QR leaves.** Bitwarden
   fingerprint phrase; 1Password "6-character setup code" over CPace with abort on mismatch;
   WhatsApp "If we detect an unrecognized device, we'll ask you to confirm". Signal's 2025
   incident is what happens without one: a scan alone linked "an actor-controlled Signal
   instance".
4. **Make the device list visible and tell someone when it changes.** WhatsApp folds devices
   into security codes; Telegram pushes "Is it you?" to existing sessions. Signal shares the
   identity key, so nobody is told.
5. **History transfer is an explicit choice at link time, sent device to device under a one-time
   key** (Signal "Transfer Message History / Don't transfer"; WhatsApp bundle whose "keys are
   deleted").
6. **Unlock ≠ log in.** Bitwarden says it outright; 1Password and Bitwarden both let OS
   biometrics unlock but bring the real secret back after restart or on a timer, and make that
   a per-device setting ("aren't synced between devices").
7. **Lock state and notifications go together:** WhatsApp "Notifications will not appear when
   your app is locked"; Signal offers "Name only" / "No name or content".
8. **Old builds die on a clock** (Signal "releases expire after 90 days") so protocol upgrades
   can be enforced; the cost is the "phone in a drawer" support article.

### Anti-patterns

1. **Trusting the Linux keyring to be stable.** Signal's DB became unopenable when the backend
   changed (GNOME ↔ KDE, Flatpak), with "quit or ... delete all data" as the choice (#6970), and
   a "Continue with plaintext key" escape hatch (#7944).
2. **Silent inactivity unlink with data loss.** Signal #4730: "When I relink, all the
   conversation history from this time period is lost on this device."
3. **Two documented numbers for one rule.** WhatsApp says both "every 14 days" and "30 days of
   inactivity"; Signal's doc says 30 (phone) and 45 (device) while a developer said 30.
4. **Features that depend on the install channel.** Bitwarden Microsoft Store build has no
   biometrics; 1Password Snap/Flatpak lose system auth; Signal AppImage loses OS auth prompts.
5. **No app lock on desktop** (Signal, requested since 2017) or a lock missing on one OS
   (WhatsApp Mac).
6. **Tray as an afterthought on Linux**: Signal #7992, Bitwarden #14113, 1Password's GNOME
   AppIndicator note.
7. **Clipboard clearing that ignores OS clipboard history** (Bitwarden #2621, open six years).

## Could not verify

- Signal's own write-up of the post-phishing hardening (extra confirmation step); only Google's
  report of it was fetched. Whether Signal now shows a post-link reminder: not fetched.
- Signal: QR lifetime; whether the Desktop "Link a new device" settings UI (strings at v8.37.0)
  is live for users; exact safety-number behaviour on linking is inferred from the shared
  identity key, not stated in a fetched Signal page.
- WhatsApp: which of 14 days / 30 days currently applies; QR lifetime; periodic "linked device"
  reminders; desktop tray/start-at-login; local key storage; window sizes; Mac App Store line
  (search summary only); app lock on the Windows app (page tab not opened). WhatsApp help pages
  were read through a browser session, saved as text; the direct download was refused.
- 1Password: white paper version (only the PDF date); the glossary words in the gaps; Setup Code expiry;
  rpm repo; device-list fields (last used, IP);
  community-forum complaints; store listings; screen-capture protection; default auto-lock
  time. Words marked [..] in white-paper quotes were lost by the PDF text extractor.
- Bitwarden: wording of per-device logout/removal; default vault timeout and clipboard values;
  desktop window minimum; Flathub/Snap "official" status beyond the help page's recommendation.
- Telegram: store listings, update signing, notification-preview options on desktop, session
  auto-termination default.
- Minimum window sizes for every product except Signal.
