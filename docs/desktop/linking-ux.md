# Linked computer on the phone: UX research and recommendation

Research for the phone side of the linked computer ([research-multidevice.md](research-multidevice.md)
§2d and §3.2). Written 2026-12-08 after the owner rejected the "Continue on this phone"
strip (`mockups/phone/link_home_light.png`). Nothing here is built. Where it differs from
§3.2 or from the P1 and P2 mocks it says so.

In the sources, "opened" means the page or source file was read. Two Signal
screenshots were viewed (§3.1). For every other product the wording comes from help pages
and from the apps' own string files, and no layout is claimed. Unverified items are marked.

## 1. Recommendation in one table

| Moment | Pattern | Zafe components | Closest precedent |
|---|---|---|---|
| Draft arrives from the computer | One notification, and a **Needs you** card. Both open the existing **Payment request** screen (full address), then the existing Review step, then the unlock | `RequestCard`, `PaymentRequestScreen`, the Review step of `SendScreen`, `confirmUnlock` | Safe mobile's queue for web-made transactions; Duo re-showing a pending push when the app opens; hardware wallets' "review on device" |
| A computer this phone didn't link reads the vault | A warning `NoticeCard` above Needs you (the slot "Money left without approval" uses), and a notification. Both open Linked computers, where Unlink is | `NoticeCard`, the Linked computers screen, `showAppConfirm` | Element's "unverified devices" state that stays until resolved; Google's device list with innocent causes first |
| This phone linked a computer | The row appears on Linked computers. One local notification 1 to 3 hours later. No Home card | local notification; `AppNoticeCards` only when notifications are off | Signal: "You linked a new device", sent 1 to 3 hours after linking |
| Linking | Signers › Link a computer › unlock › scan › one check screen (words and what it gets) | `ZafeScreen`, `PointRow`, `SetupSafetyWordsCard`, `AppButton` | Signal (QR on the computer, phone scans, one consequence sentence); Element ("They match" / "They don't match") |
| Linked computers | A list of at most two rows: name, linked day, last seen day. Tap a row to unlink, behind a confirm | `MobileSurfaceCard`, `MobileReviewIconBadge`, `showAppConfirm` | Signal's linked devices list |

No screen needs a new component. The rejected strip was the only one.

## 2. Why the strip failed

- Home already has one place for "this needs you": the Needs you section
  (`features/home/needs_you.dart`). The strip added a second place with its own shape,
  colour and button size, next to it. That is the "other atoms" the owner saw.
- The strip copied Apple Handoff. Handoff is an ambient hint drawn by the operating system
  (an icon in the Dock or the App Switcher), for work that needs no decision and carries no
  risk ([Apple](https://support.apple.com/en-us/102426), opened). A payment from a machine
  the phone doesn't trust is the opposite case: it needs a decision and a careful read.
- Products that ask the phone to approve something started elsewhere use a notification
  plus a pending item inside the app, never a continuity strip (§4.2, §4.3).
- `design.md` (frames 30 to 34, P1 and P2) and §3.2 step 2b already said "a Needs you card". The
  mock drifted from the spec. The research supports the spec.

## 3. Signal, the primary precedent

Signal Desktop is the closest match: the phone is the primary device, the desktop is linked
by a QR the phone scans, and the phone manages what is linked. Strings below are quoted from
Signal's own resources:
[Android `strings.xml`](https://github.com/signalapp/Signal-Android/blob/main/app/src/main/res/values/strings.xml),
[iOS `Localizable.strings`](https://github.com/signalapp/Signal-iOS/blob/main/Signal/translations/en.lproj/Localizable.strings),
[Desktop `messages.json`](https://github.com/signalapp/Signal-Desktop/blob/main/_locales/en/messages.json)
(all opened 2026-12-08).

### 3.1 Linking, both screens

| Step | Signal shows | Source |
|---|---|---|
| Desktop, first run | A QR with "Scan this code in the Signal app on your phone" and three numbered steps: "Open Signal on your phone", "Tap into Settings, then tap Linked Devices", "Tap Link a New Device". The code rotates; after too many rotations: "Refresh code" | Desktop `Install__*` |
| Phone, entry | Settings › "Linked devices". Header: "Use this Signal account on another device." Button: "Link a new device". Empty: "No linked devices" | Android `LinkDeviceFragment__*` |
| Phone, before the camera | A sheet "Before linking, confirm it's you", then the system unlock ("Unlock to link a device") | Android, iOS `LINK_NEW_DEVICE_AUTHENTICATION_*` |
| Phone, scanner | "Scan the QR code displayed on the device to link." | Android `AddLinkDeviceFragment__*` |
| Phone, the one consequence | "Link this device?" / "This device will be able to see your groups and contacts, access your chats, and send messages in your name." Button: "Link New Device" | iOS `LINK_DEVICE_PERMISSION_ALERT_*`, `CONFIRM_LINK_NEW_DEVICE_ACTION` |
| Phone, history | "Finish linking": "Transfer message history" ("Transfer your text messages and your last 45 days of media") or "Don't transfer" ("No old messages or media will be transferred to your linked device") | Android `LinkDeviceSyncBottomSheet_*`; [Signal blog, 27 Jan 2025](https://signal.org/blog/a-synchronized-start-for-linked-devices/) (opened) |
| Phone, hand back | "Finish linking on your other device" | Android `AddLinkDeviceFragment__finish_linking_*` |
| Phone, done | A toast: ""%s" linked". Desktop: "Syncing messages", "This may take a few minutes" | Android `LinkDeviceFragment__s_linked`; Desktop `BackupImportScreen__*` |
| Errors | "This QR code is not valid. Please make sure you are scanning the QR code that is displayed on the device you want to link."; "You can only have %1$d linked devices."; "The device you're trying to link is out of date. Please upgrade and try again." | Android |

The linked device names itself. The phone lists it by that name, falls back to
"Unnamed device", and offers "Edit name" / "Rename".

There is no code comparison in Signal's flow. The QR is the only channel check.

Two screenshots from Signal's blog post were viewed. The phone's "Finish Linking" step is a
bottom sheet over the scanner, with the QR still visible behind it: a title, a close
button, and two full-width rows, each an icon, a bold label, one grey line and a chevron.
There is no primary button; the choice is the tap. The desktop's "Syncing messages" is one
centred title, a progress bar, one line of detail, a lock line at the bottom and Cancel.
One thing per screen on both.

### 3.2 The phone's list

- Row: name, "Linked %s", "Last active %s" (Android `DeviceListItem_*`; Desktop
  `Preferences--LinkedDevices--DeviceList--createdAt`, `--lastSeenAt`).
- Unlink sits on the row (tap on the phone; a row menu with "Rename" and "Unlink" on
  desktop). Confirm: "Unlink "%s"?" / "By unlinking this device, it will no longer be able
  to send or receive messages." Button "Unlink". Then a toast: ""%s" unlinked".
- Footer under the list: "Messages and chat info are protected by end-to-end encryption on
  all devices".
- Limit: "Your primary device manages what's linked, you can link up to 5 devices."

### 3.3 After a device is linked

- A system notification, title "You linked a new device", body "A new device was linked to
  your account %1$s. Tap to view." It opens the linked devices list.
- It is sent **at a random time 1 to 3 hours after linking**, kept for up to 7 days
  ([`NewLinkedDeviceNotificationJob.kt`](https://github.com/signalapp/Signal-Android/blob/main/app/src/main/java/org/thoughtcrime/securesms/jobs/NewLinkedDeviceNotificationJob.kt),
  opened: `Random.nextInt(60, 180)` minutes). Signal's code doesn't say why. My reading: a
  person who borrowed the phone for a minute can't dismiss the notice before handing it
  back.
- Only when notifications are off, an in-app banner (a "megaphone") shows the same text
  with "View device" and "OK"
  ([`Megaphones.java`](https://github.com/signalapp/Signal-Android/blob/main/app/src/main/java/org/thoughtcrime/securesms/megaphone/Megaphones.java),
  opened: `shouldShowNewLinkedDeviceMegaphone` requires notifications to be disabled).
- If that new device is gone again before the person looks: a dialog "Device unlinked" /
  "The device that was linked %1$s is no longer linked."

### 3.4 Unexpected devices

Signal can't tell an unexpected device from an expected one: every link is made by the
phone. Its defences are the unlock before linking, the delayed notice, and the list.

The background: in February 2025 Google reported Russia-aligned groups getting people to
scan a QR that was really a device-link code, hidden behind fake group invites and pairing
pages. Google called it "a low-signature form of initial access", with "a high risk that a
compromise can go unnoticed for extended periods of time"
([Google Threat Intelligence, 20 Feb 2025](https://cloud.google.com/blog/topics/threat-intelligence/russia-targeting-signal-messenger),
opened). Google says only that "the latest Signal releases on Android and iOS contain
hardened features" against it, without listing them. Signal's apps today refuse link codes
that arrive from outside the link screen (whether that began with those releases is my
inference): "It looks like you're trying to link a Signal device. Tap continue and then tap
"Link a New Device" and scan the QR code again." and "Make sure you only scan QR codes that
come directly from Signal." (iOS `LINKED_DEVICE_URL_OPENED_ACTION_SHEET_*`).

### 3.5 The desktop when it is unlinked, or the phone is gone

- Unlinked: a warning banner in the left pane, title "Unlinked", action "Click to relink
  Signal Desktop to your mobile device to continue messaging."
  ([`DialogRelink.dom.tsx`](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/DialogRelink.dom.tsx),
  opened). Mobile linked devices: "This device is no longer linked. Re-link Signal with
  your phone to continue messaging." / "Re-link device". Old chats stay readable until the
  person relinks or deletes.
- Idle phone: "Open Signal on your phone to keep your account active", then a modal
  "Account action required".
- Idle linked device: the phone shows "Inactive linked device" / "To keep "%1$s" linked,
  open Signal on that device within %2$d days." with "Got it" and "Don't remind me", in the
  last 7 days before expiry, every 3 days (`Megaphones.java`).
- Expiry figures (the phone must come online every 30 days; a linked device unlinks after
  45 days idle) come from Signal's support page, which refused automated reading (403):
  **unverified**, [support.signal.org](https://support.signal.org/hc/en-us/articles/360007320551-Linked-Devices).

### 3.6 What the desktop can't do, and how it says so

- Account settings: a card "This is a linked device" / "To manage your account settings,
  open Signal on your primary device."
- Payments: "Check your primary device for this payment's status".
- The pattern: one plain sentence at the spot where the missing action would be, naming
  the phone. No disabled buttons, no explanation of why.

### 3.7 Signal mapped to Zafe

| Signal | Zafe | Why |
|---|---|---|
| QR on the computer, phone scans, with numbered steps beside the QR | **Copy.** Frame 30 has it | Phones always have a camera |
| Unlock before the camera opens | **Copy.** `confirmUnlock` before the scanner, as §3.2 says | It makes a link need the phone's owner, not only the phone |
| One consequence sentence at the moment of linking | **Copy, and cut ours down to it.** The mocks say the consequences on three screens (intro, confirm, linked) | Signal says it once |
| Link codes refused from deep links and the system camera | **Copy.** A `zafe-link-v1:` code is accepted only by the scanner opened from Link a computer. The general scanner answers "Open Signers › Link a computer to scan this." | The 2025 attack was exactly this. Zodl does the same for payments: "Looks like you used a third-party app to scan for payment." / "Rescan in Zodl" ([Zodl strings](https://github.com/zodl-inc/zodl-android/blob/main/ui-design-lib/src/main/res/ui/common/values/strings.xml), opened) |
| Delayed "You linked a new device" notification | **Copy** (§6.2) | It covers the borrowed, unlocked phone, which the words can't |
| In-app banner only when notifications are off | **Copy**, as a dismissable `AppNoticeCards` notice | Attention budget |
| List row: name, linked, last active | **Copy.** The mock row already reads "Linked 6 Dec · seen today" | |
| Unlink confirm states the consequence | **Copy, with our harder truth**: what it saw stays | Signal's unlink ends access; ours can't take back the viewing key |
| The "X linked" toast | **Doesn't fit.** Zafe has no toasts; the new row is the feedback | AGENTS.md UX rules |
| Device names itself, phone can rename | **Change.** The name is a claim from an unverified machine. Show the kind the code states ("Linux computer") plus the day this phone linked it, which the phone knows. No rename until someone needs it | "Member names are claims" (AGENTS.md) |
| Message history choice | **Doesn't fit.** The computer rebuilds everything from the log and the chain | Nothing to choose |
| No code comparison | **Keep ours.** Four words, because the risk runs the other way: a wrong vault on the computer means handing out a wrong address (§2d "Why words on top of a QR") | |
| "Inactive linked device" reminder | **Skip.** The row's "seen 3 Sep" says it. A computer the relay pruned (90 days) is simply gone from the list | Interrupt only for what matters |
| Desktop: "This is a linked device… open Signal on your primary device" | **Copy the form.** Frame 32's "Approve on your phone", in the place of the button | |
| Desktop "Unlinked" banner, data kept until relink | **Keep frame 34**: a full screen, "Link again" / "Remove vault" | A view-only vault that stopped updating must not look current |

## 4. What the others do

### 4.1 Handoff (not the pattern for this)

- Apple Handoff: an icon in the Dock or App Switcher while the other device is near and
  awake. No notification, nothing inside the app
  ([Apple](https://support.apple.com/en-us/102426), opened).
- Chrome "send to your devices": one notification; the entry lives 10 days
  ([Google](https://support.google.com/chrome/answer/10051760?hl=en),
  [Chromium source](https://chromium.googlesource.com/chromium/src/+/HEAD/components/send_tab_to_self/send_tab_to_self_entry.cc),
  both opened). Google Maps "Send to phone": a notification only
  ([Google](https://support.google.com/maps/answer/7101463?hl=en), opened).
- All three move something harmless. None asks for a decision.

### 4.2 Approve on the phone what started elsewhere

- **Duo**: a push; tapping it opens the full request. A push expires after 60 seconds, and
  "Duo Mobile checks for pending push requests whenever it's opened"
  ([Duo guide](https://guide.duo.com/android),
  [Duo Push](https://duo.com/product/multi-factor-authentication-mfa/authentication-methods/duo-push),
  opened).
- **Microsoft Authenticator**: a bare Approve / Deny got tapped blindly (about 1% of people
  accept a prompt they didn't start, on the first try). The fix ties the approval to the
  originating screen: type the number shown there, and see the app name and place
  ([Microsoft Learn](https://learn.microsoft.com/en-us/entra/identity/authentication/how-to-mfa-number-match),
  [Microsoft blog](https://techcommunity.microsoft.com/blog/microsoft-entra-blog/defend-your-users-from-mfa-fatigue-attacks/2365677),
  opened).
- **Google prompt**: full screen with device, place and time, "Yes, it's me" / "No, don't
  allow" ([Google](https://support.google.com/accounts/answer/7026266), opened).
- **Monzo** card approval: in the app, within 10 minutes
  ([Monzo](https://monzo.com/ie/help/using-monzo/help-3ds-payment), opened).
- **UPI collect requests**: a push plus a "Pending with me" list showing who asks and how
  much ([ICICI](https://www.icici.bank.in/mobile-banking/imobile-pay/collect-money),
  opened). Because *anyone* could send one, fraud followed, and NPCI ordered
  person-to-person collect requests ended from 1 Oct 2025
  ([Business Today](https://www.businesstoday.in/personal-finance/banking/story/npci-to-tighten-upi-rules-peer-to-peer-collect-feature-to-end-in-october-489244-2025-08-13),
  opened; that it took effect is unverified).

What carries over is a notification that opens the full request; the request findable in the app when
the notification is missed; a short life; approval bound to content the person reads, not a
bare yes; only a sender the person set up may put requests in the list.

### 4.3 Crypto

- **Safe mobile** (transactions created on the web): the push is only a pointer,
  "Confirmation required" and the Safe's name. Home has a "Pending transactions" entry; the
  queue item opens the confirm screen
  ([safe-wallet-monorepo `notificationParser.ts`](https://github.com/safe-global/safe-wallet-monorepo/blob/dev/apps/mobile/src/services/notifications/notificationParser.ts),
  [`PendingTxList.container.tsx`](https://github.com/safe-global/safe-wallet-monorepo/blob/dev/apps/mobile/src/features/PendingTx/components/PendingTxList/PendingTxList.container.tsx),
  opened). This is the closest product to Zafe, and its answer is Zafe's Needs you.
- **WalletConnect / Reown**: a request expires (5 minutes to 7 days); on expiry the request
  "should be removed"; wallets should "Notify the user of pending and expired requests" and
  "Verify user intent remains valid after long delays"
  ([Reown best practices](https://docs.walletconnect.com/wallets/web/best-practices.md),
  [extended sessions](https://docs.walletconnect.com/wallets/custodians/extended-sessions.md),
  opened). MetaMask Mobile names the source apart from the payment ("Request from") and
  ends with "You can now return to your browser"
  ([strings](https://github.com/MetaMask/metamask-mobile/blob/main/locales/languages/en.json),
  opened).
- **Hardware wallets**: the host is untrusted. Trezor: "Malware on your computer or phone
  can change what you see on those screens"; check "above all the destination address and
  the amount"; "If anything doesn't match, don't approve."
  ([Trezor](https://trezor.io/guides/trezor-devices/trezor-fundamentals/what-is-a-trusted-display),
  opened). Ledger: the prompt starts with "Review", fields in a fixed order, "what they see
  is what they sign", a deliberate hold to sign
  ([Ledger design guidelines](https://developers.ledger.com/docs/device-app/integration/design-guidelines/transactions),
  opened).
- **Zodl** (was Zashi): a scanned ZIP 321 request opens a "Payment Request" screen with
  "Requested By", "For:", "Fee", "Total" (Zodl strings, above).
- **Sparrow with an air-gapped signer**: the computer drafts, shows a QR, the signer shows
  address and amount to compare
  ([Sparrow](https://sparrowwallet.com/docs/airgapped-wallet-qr.html), opened). Step 2a's
  QR hand-over is this.
- **Ledger Sync**: QR, then a code typed across; a list with "Remove" per row; the removed
  side reads "This app is no longer synced"
  ([Ledger Live strings](https://github.com/LedgerHQ/ledger-live/blob/develop/apps/ledger-live-mobile/src/locales/en/common.json),
  opened).

### 4.4 Device lists, alerts, comparing codes

- **Element** (your own second device, short code compared): "Compare unique emoji",
  buttons **"They match" / "They don't match"**; a new unverified login shows "New login.
  Was this you?" with "Yes, it was me" / "No"; unverified devices stay flagged until
  verified or removed
  ([element-web strings](https://github.com/element-hq/element-web/blob/develop/apps/web/src/i18n/strings/en_EN.json),
  opened).
- **Telegram**: "We detected a new login to your account from %s. Is it you?" with "Yes,
  it's me" / "No, it's not me!"; silence counts as yes after a period
  ([Telegram Android strings](https://github.com/DrKLO/Telegram/blob/master/TMessagesProj/src/main/res/values/strings.xml),
  [API](https://core.telegram.org/api/auth), opened). Silence as consent is the weak part.
- **Google**: the device page lists innocent reasons for an unknown device before telling
  people to secure the account
  ([Google](https://support.google.com/accounts/answer/3067630), opened). Moving critical
  alerts from email into the app raised engagement twenty-fold
  ([Google blog](https://blog.google/technology/safety-security/why-design-important-security/),
  opened).
- **WhatsApp**: unlock before scanning; up to four devices
  ([WhatsApp help](https://faq.whatsapp.com/1317564962315842/?locale=en_US&cms_platform=android),
  [limits](https://faq.whatsapp.com/378279804439436/?locale=en_US), opened).
- **Comparing codes**: with both codes in view and a plain confirm, people do well; picking
  the matching code from a list let 72% of attacks through and "should be strongly
  discouraged" (Tan et al., CHI 2017, 661 people,
  [paper](https://users.ece.cmu.edu/~lbauer/papers/2017/chi2017-fingerprints-author.pdf),
  opened by the research agent).

## 5. A payment drafted on the computer

### 5.1 The options

| Option | Verdict |
|---|---|
| Handoff strip on Home | Rejected (§2) |
| Full-screen takeover when the app opens | No. A computer that may be compromised would get to put a screen with a Continue button under the thumb whenever it likes. That is the prompt-fatigue setup Microsoft had to fix. Zafe takes over the screen for nothing today |
| Notification only | No. A missed or swiped notification would leave the draft unfindable. Duo and Safe both keep the request in the app |
| Pay screen prefilled, opened straight from the card | No. The Review step shows a short address with a **Full address** button. That is right for an address typed on this phone, wrong for one that came from another machine |
| **Needs you card and a notification, both opening Payment request, then Review** | **Yes** |

### 5.2 The flow (step 2b, over the relay)

1. **Computer**: `Send to phone`. Its dialog says where to look and what to check (§5.5).
2. **Phone, closed**: a notification. The relay already pushes the recipient of every
   envelope (`zafe-relay/src/lib.rs`, envelope send ends in `relay.push`), so a `Draft`
   envelope wakes the phone with no relay change. New work: the background check must read
   the link inbox, and the `Draft` kind itself (commit 3cc80e0 added only `LinkHello`,
   `LinkMaterial`, `LinkSync`).
3. **Phone, Home**: a `RequestCard` in Needs you. It sits after the seat cards and before
   co-signers' payments: it is the person's own, and it is the only one that expires in
   minutes.
4. **Tap the notification, the card or Review**: the existing **Payment request** screen.
   It is already the screen for "a payment that came from outside this phone", and it
   shows the amount, the **full address** in mono, and the memo.
5. **Continue**: the existing Review step (fee, approvals needed), `Propose payment`,
   `confirmUnlock`. The phone proposes and approves as today.
6. **Computer**: reads the proposal from the log, closes its dialog and shows the payment
   as waiting, "1 of 2 approved".

A card never proposes from Home. This is the existing rule: "never approves from Home since
the card lacks the address" (`docs/app-notes.md`, Needs you).

### 5.3 The card: `RequestCard` as it is

| Prop | Value | Note |
|---|---|---|
| `tileKey` | this member's key | The person's own tile, as the seat card does. No monitor icon |
| `amount` | `12.5` + ticker | Masked in privacy mode like every card |
| `who` | `From your computer` | With two linked computers: `From your Linux computer` |
| `detail` | the memo, or `To u1k3v8m…f6d8s0a`, then ` · expires in 8 min` | The existing `_detail` shape |
| `action` | `Review` | Opens the request. Never proposes |
| `onDecline`, `declineLabel` | drops the draft; `Discard` | Nothing is logged: a draft is not a vote |

Three or more waiting items stack as today (`_FanStack`). A draft that expires leaves the
way a declined card does.

### 5.4 The screen: `PaymentRequestScreen`, with three changes for a draft

| Today (a `zcash:` link) | For a draft from the linked computer |
|---|---|
| Callout "Check who sent this / Zafe can't tell who made this payment link…" | Removed. The sender is known: the envelope is signed by the computer this phone linked. Section label instead: `From your computer` |
| "Pay from" with a vault picker | The draft's vault, fixed, no Change |
| Checkbox "I know who sent this, and the address and amount are what I expect" | Kept, reworded: `The address and amount are what I expect` |
| Continue / Don't pay | `Continue` / `Discard` |

The checkbox stays because the phone is the trusted display, and the person has just typed the
payment elsewhere, so they are primed to tap through. Hardware wallets answer with a
deliberate gesture, Microsoft with a typed number. Zafe already has this gesture for
payments that arrive from outside, so a draft gets the same one. The trade-off is one more
tap on a payment the person made themselves. It is the only friction added.

The Review step's `PaymentCard` label reads `From your computer` where a link reads
"Payment request".

### 5.5 Copy

| Surface | Copy |
|---|---|
| Notification | **Ops fund: payment from your computer** / `12.5 ZEC to u1k3v8m…f6d8s0a. Open Zafe to check it.` With amounts hidden: `Open Zafe to check it.` |
| Card | `12.5 ZEC` / `From your computer` / `Grant: Q4 audit milestone · expires in 8 min` / [Discard] [Review] |
| Request screen | Title **Payment request**. `From your computer`. `Amount` `12.5 ZEC`. `To` full address. `Memo sent with the payment` "Grant: Q4 audit milestone". `Pay from` Ops fund, 2 of 3 to approve. ☐ `The address and amount are what I expect`. [Continue] [Discard] |
| Not enough funds | The screen's existing line: `Not enough funds: short by 1.2 ZEC` |
| Draft can't be read | The existing callout shape: **This draft can't be paid** / `<reason>. Nothing was sent. Send it from your computer again.` |
| Opened after 10 minutes | `It expired. Send it from your computer again.` |
| Computer, after Send to phone | **Check it on your phone** / `Read the address there before you propose.` / `12.50 ZEC to u1k3v8m…f6d8s0a` / `Waiting for your phone` / `Show a code instead` |
| Computer, picked up | The dialog closes. The payment appears under Waiting, `1 of 2 approved` |
| Computer, 10 minutes passed | `Your phone didn't pick it up.` [Send again] |

### 5.6 Step 2a (QR only) ships first, and needs one change

The person scans the computer's QR from New payment. Nothing appears on Home.

Today that scan does not pass through Payment request. `/scan-recipient` hands the parsed
request back to the Send form (`send_screen.dart`, `_apply`), and the Review step then
shows the short address with a **Full address** button. Only a `zcash:` link opened from
outside the app reaches Payment request (`services/invite_links.dart`). So as built, a
draft scanned from the computer can be proposed without the full address ever being on
screen, which is the case §5.1 rules out.

Change: a scanned code that carries an amount opens Payment request, as an outside link
does. A scanned bare address keeps filling the form. The phone can't tell that a plain
ZIP 321 code came from its own computer, so "Check who sent this" stays, and it is true.

Computer copy for frame 33: **Scan with Zafe on your phone** /
`On your phone: New payment, then scan.` / `12.50 ZEC to u1k3v8m…f6d8s0a`.

## 6. Security moments

### 6.1 A computer this phone didn't link

It means a reader is on the relay's list for this member, signed by this member's
key, and this phone has no record of it. Three causes fit:

1. This phone was restored or reset and lost its record of its own computer (harmless).
2. Another device holds this member's key and linked it (serious, and Unlink alone is not
   enough: the seat must move).
3. The relay lists something false.

The card can't tell these apart, so it must not offer one button that looks like the cure.
A plain alarm that opens the screen where the facts and both remedies are fits better than
a `RequestCard` with Unlink on Home. That is why this differs from §3.2 ("a Needs you card
… [Unlink]").

Unlink stops the reading but not the copied key. Today the only cure for that is a seat
move, which the co-signers start (Signers › Replace a lost device opens the flow for
*another* member's seat, so it would be a dead end here). Moving your own seat while you
still hold the phone is the Phase 3 hand-over (§3.3 of the spec), not built. Until then
the copy sends the person to their co-signers. The existing "Your seat is on another
device" card won't fire for this: it reads the log, and a grant is not in the log.

- **Home**: a warning `NoticeCard` above Needs you, where "Money left without approval"
  sits. It stays until the computer is unlinked.
- **Notification**, once per computer.
- **Linked computers**: the unknown row comes first, with the reason under it and Unlink.

| Surface | Copy |
|---|---|
| Notification | **Ops fund: a computer you didn't link** / `It can see the balance and payments. Open Zafe to unlink it.` |
| Home `NoticeCard` | **A computer you didn't link** / `It can see Ops fund's balance and payments.` |
| Row on Linked computers | `Linux computer` / `Not linked from this phone · seen today` |
| Under the row | `If you restored this phone, this may be your own computer: unlink it and link again. If not, another device may hold your key. Unlink it and tell your co-signers.` |
| Confirm (`showAppConfirm`) | **Unlink this computer?** / `It stops getting new payments. What it already saw stays on it.` / [Unlink] |

### 6.2 This phone linked a computer

Only the linking phone and the relay can know. The grant is not in the log, so co-signers
see nothing (§2d "Why the grant is not in the log"), and there is nothing to show them.

- **At once**: the new row on Linked computers. No toast, no Home card.
- **1 to 3 hours later**: one local notification, Signal's pattern (§3.3). The app
  schedules nothing today (it only shows notifications at once), but it already registers
  a Workmanager one-off task with an `initialDelay` (`vault_watch.dart`), and the same
  call with a 1 to 3 hour delay can raise this one on Android. It is for the
  phone that was borrowed while unlocked, or the person talked through the steps by someone
  else. The words don't help there, because the attacker reads them out.
- **Notifications off**: the same text as a dismissable notice through `appNoticesProvider`
  (`AppNoticeCards`), shown once.

| Surface | Copy |
|---|---|
| Notification | **Ops fund: you linked a computer** / `Linux computer, today 14:02. Not you? Open Zafe to unlink it.` |
| Notice (notifications off) | **You linked a computer** / `Linux computer, 6 Dec 14:02. Not you? Unlink it in Signers.` |

Trade-off: one notification the person didn't need, each time they link. A link gives away
the whole history for good, so it is worth one.

## 7. Linking

### 7.1 Keep

- The entry on the Signers tab, under Replace a lost device: linking is per vault, and
  Signers is where devices live. Because it starts inside a vault, no vault picker is
  needed.
- The intro: `link_window` art and `PointRow`s, as "How it's protected" uses them.
- `SetupSafetyWordsCard` for the words, with **They match** / **They don't match**. The
  app has two labels today: setup says "They match" (and has no button for a mismatch),
  recovery says "Words match" on each co-signer's row, and §3.2 used "Words match" /
  "They differ". I picked setup's, because this screen is setup's card with one set of
  words, and added Element's exact negative. Both codes in view with a plain confirm is
  the form the research supports (§4.4).
- Unlock before the camera.

### 7.2 Change

| Mock | Change | Why |
|---|---|---|
| Four screens: intro, scan, confirm, words | Three: intro, scan, **one check screen** holding the vault, the words and the one lasting consequence | Signal asks one question after the scan. The confirm screen repeated the intro, and its Computer card showed two unverified claims (a name, a server) |
| Consequences on intro, confirm and linked screens | Say "for good" once, on the check screen, where the tap is | Minimal text |
| Signers button always reads "Link a computer" | Once linked it reads **Linked computer** and opens the list | A state is not an action |
| Linked screen: device card, two `PointRow`s, a footnote, a bottom "Unlink this computer" | A list of rows. Tap a row to unlink (confirm). **Link another computer** below while under two | The relay allows two per member; a bottom Unlink is ambiguous with two rows. The `PointRow`s repeat the intro |
| Computer tile in the brand tint | `MobileReviewIconBadge` with `AppIcons.monitor` (the row shape of `_AddressRow` in `send_screen.dart`) | Brand colour means "act here" (`docs/brand.md`); a status row isn't one |
| Link codes | Accepted only by the scanner opened from this flow, never from a deep link or the payment scanner | §3.4 |

The merged check screen changes the protocol order. The phone posts the grant and the hello right
after the scan, so the computer can show its words, and the tap on They match sends the
view material. Backing out or They don't match revokes the grant, as §3.2 already does for
a mismatch. Until the tap the computer holds nothing readable. A pending grant found at the
next launch is revoked. If core prefers consent before any grant, keep the confirm screen
and trim it to the vault row and the one sentence.

### 7.3 Copy

| Screen | Copy |
|---|---|
| Signers button | `Link a computer`; once linked `Linked computer` |
| Intro (title **Link a computer**) | `Sees the vault` / `The balance, every payment and who signs, on a bigger screen.` · `Drafts payments` / `You check and propose them on this phone.` · `Never signs` / `Your key stays on this phone.` / [Scan its code] |
| Unlock reason | `Link a computer to Ops fund` |
| Scanner | `Scan the code on your computer` |
| Check screen (title **Link this computer?**) | Vault row: `Ops fund` / `2 of 3 to send`. Words card: `lamp river onion quiz` / `Compare them with your computer's screen. Link only a computer in front of you.` Below: `Until you unlink it, it sees the balance, every payment and the signers' names. What it has seen stays on it.` / [I compared them. They match.] [They don't match] |
| They don't match | **Not linked** / `Someone else may have seen the code. Show a new one on the computer and scan again.` |
| Code older than 2 minutes | `That code expired. Scan the new one on your computer.` |
| Not a link code | `That isn't a link code. Scan the one Zafe shows on your computer.` |
| Link code met elsewhere | `Open Signers › Link a computer to scan this.` |
| Server differs | `Ops fund is on relay.dao.org. Set that server on the computer, then scan again.` |
| Older server | `This server can't link computers yet.` |
| Two already linked | `Two computers are linked. Unlink one first.` |

## 8. Linked computers screen

| Element | Copy |
|---|---|
| Title | **Linked computer** (two: **Linked computers**) |
| Row | `Linux computer` / `Linked 6 Dec · seen today` |
| Row, not seen lately | `Linked 6 Dec · seen 12 Nov` |
| Below the rows | [Link another computer] |
| Confirm (`showAppConfirm`, destructive) | **Unlink this computer?** / `It stops getting new payments. What it already saw stays on it.` / [Unlink] |
| Unlink failed | On the row, in the error style: `Couldn't unlink. Try again.` |
| None linked | The intro (§7.3) is the empty state |

"Seen" is a day because the relay keeps a day (`last_seen_day`), as Signal's "Last active"
does. A computer unseen for 90 days is pruned by the relay and leaves the list. No reminder
before that (§3.7).

Computer side, unchanged from the frames: "Approve on your phone" where Approve would be
(frame 32); **Unlinked on 9 Dec** with Link again / Remove vault (frame 34).

## 9. Components per surface

| Surface | Existing widgets | New |
|---|---|---|
| Draft on Home | `NeedsYou`, `RequestCard`, `SignerTile` | None |
| Draft review | `PaymentRequestScreen` (`ZafeScreen`, `MobileSurfaceCard`, `FullAddressText`), then `SendScreen` Review (`PaymentCard`, `ActionButton`), `confirmUnlock` | A flag for the three changes in §5.4 |
| Draft notification | `vault_updates.dart` (`VaultUpdate`), `vault_watch.dart` | A link-inbox read in the check |
| Unknown computer | `NoticeCard` (warning) | None |
| New link notice | local notification; `AppNoticeCards` | A delayed local notification |
| Signers entry | `AppButton` secondary, `AppIcons.monitor` | None |
| Intro | `ZafeScreen`, `OnboardingBanner('link_window')`, `MobileSurfaceCard`, `PointRow`, `AppButton` | None |
| Check screen | `ZafeScreen`, `SetupSafetyWordsCard`, a vault row (`VaultEmblem`, `labelLarge`, `labelMedium`), primary and ghost `AppButton` | None |
| Linked list | `ZafeScreen`, `MobileSurfaceCard`, `MobileReviewIconBadge`, `AppIcon`, `AppTappable`, `showAppConfirm` | The row is a composition of these, shaped like `_AddressRow`. `SignerRow` doesn't fit: its tile is drawn from a signer's key and means "a signer" |

Render every screen from these widgets in `tool/screens/link_mock_render_test.dart`, as
P1 and P2 already are, at 360×640 and at 2.0 text scale, light and dark.

## 10. Decisions for the owner

1. The draft is a Needs you card that opens Payment request (§5), replacing the strip.
   With it, a scanned request with an amount also opens Payment request (§5.6).
2. The reworded checkbox stays on a draft's request screen (§5.4).
3. The unknown computer is a `NoticeCard` that opens Linked computers, not a card with
   Unlink on Home (§6.1).
4. A delayed "you linked a computer" notification (§6.2).
5. Confirm and words merge into one check screen, which means the grant is posted before
   the final tap (§7.2).

## 11. Not verified

- Screenshots: only the two in Signal's blog post were viewed. Everything else is help-page
  text and source strings. Signal's support site sits behind a bot check.
- Signal's 30-day and 45-day expiry figures, and WhatsApp's device-row text.
- Revolut, N26, PayPal, Coinbase Wallet and Fireblocks pages refused automated reading and
  are left out.
- Whether a backup restore keeps this phone's record of its linked computers. If it
  doesn't, every restored phone with a linked computer meets §6.1 once; the copy allows
  for that.
- The delayed notification on iOS (no iOS build exists yet).
- A draft's push: the relay sends at most one push per device per 30 seconds
  (`PUSH_WINDOW_SECS`), with a trailing one, so a draft is announced within that window.
