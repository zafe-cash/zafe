# Zafe on desktop: UX design for Windows, Linux and macOS

Research and design, 2026-12-06. Read-only study of `the repo` at `38668a6`.
Paths are relative to the repo unless they start with `~`. Plugin sources are in
`~/.pub-cache/hosted/pub.dev/<pkg>-<ver>/`.

What I could and could not check:

- I rendered the app's screen previews and looked at them. The size sweep already has a
  1280x800 case, so I judged today's desktop-size look from real PNGs in
  `app/build/screen_preview/sweep_*_tablet_1280x800_x1.0.png`, plus the story renders from
  `home_render_test`, `proposal_render_test`, `payment_request_render_test` and
  `sending_render_test`.
- No desktop runner exists (`app/` has `android/` and `ios/` only), so nothing here ran as
  a desktop build. Every macOS item is designed, not built or tested. This machine cannot
  build macOS at all.
- OS claims carry a URL where I fetched the page. Where I rely on memory I say so.
- Vizor's desktop code and the phone-to-desktop linking design belong to other agents. I
  use the Vizor summary in `research-vizor.md`
  and assume the desktop is a full member app.

One finding outside the brief: `flutter test tool/screens/welcome_render_test.dart` fails
today. `welcome_render_test.dart:94` taps a widget with the semantics label "Server
settings", and the Welcome screen no longer has one. The corner button is now "Zcash
server" (`welcome_screen.dart:164`). The test needs the new label.

## Contents

1. Twelve findings that shape everything
2. A. Audit of the current app
3. B. Information architecture and layout, with wireframes
4. C. Desktop capabilities, ranked
5. D. Platform conventions, plugin matrix, method channels
6. E. Security UX
7. F. Distribution and updates
8. Scope: v1, later, never
9. Open questions with recommended answers

---

## 1. Twelve findings that shape everything

1. **The app already survives a desktop-size window.** Every page sits in `AppColumn`, a
   centred column of at most 560 px (`core/layout/app_column.dart:8`, `app.dart:69`).
   Welcome already puts art beside content in wide windows. The size sweep covers
   1280x800, 800x620 and 2.0 text scale, and the problems file from its last run on
   20 November is empty. A desktop v0 is a runner plus platform fallbacks. The
   layout work is about using the space well, and none of it is a rescue.
2. **Signing state would land in a roaming folder on Windows.** `ZafePaths` puts the
   wallet DB, the log copy and the nonce files under `getApplicationSupportDirectory()`
   (`core/storage/zafe_paths.dart:37`). On Windows that is Roaming AppData
   (`path_provider_windows-2.3.0/lib/src/path_provider_windows_real.dart:119`). AGENTS.md
   says the nonce directory "must be excluded from backups/device transfer". A domain
   roaming profile copies it between machines. This needs a fix before any Windows build
   holds a share. See 6.2.
3. **The lock fails in two different ways on desktop.** `noScreenLock` counts as allowed
   (`core/security/device_auth.dart:20`), so a Windows PC without Hello would approve
   payments with no gate at all. On Linux `local_auth` has no implementation, so
   `hasScreenLock` throws, `unlock` returns `failed`, and every gated action is a dead end
   (`device_auth.dart:37`, `:84-95`). Desktop needs its own gate. See 6.3.
4. **The privacy cover would blank the window on every focus loss.** `privacyCoverFor`
   covers the app when the lifecycle is `inactive` and `topResumed` is null
   (`core/security/app_lock.dart:59`). On desktop `inactive` means "another window has
   focus". A treasurer comparing an address against an email would see a lock tile.
5. **There is no push on Windows or Linux.** `firebase_messaging` 17.0.0 lists android,
   ios, macos and web. `workmanager` 0.10.10 lists android, ios, macos, web. The desktop
   has to watch from its own process over the relay's long poll, which the app already
   uses (`services/live_vault_watch.dart`, `POST /v1/wait`).
6. **Sharing breaks on Linux, and backup health depends on sharing.** `share_plus` 13.3.1
   throws `UnimplementedError` for files on Linux (`lib/src/share_plus_linux.dart:21-22`)
   and falls back to `mailto:` for text (`:33`). Mailing an invite or a recovery code is
   wrong. Backup, history export, invite, recovery code and diagnostics all call
   `SharePlus`. The backup is marked done from the share result
   (`features/backup/export_screen.dart:119`). Desktop needs Save and Copy paths.
7. **No camera scanning on Windows or Linux with the pinned plugin.** `mobile_scanner`
   7.4.2 supports android, ios, macos and web (`README.md:23-25`), and `analyzeImage`
   is missing where the camera is. The desktop mostly shows QR codes for phones to scan.
   For reading one it needs paste, a file, or a dropped image decoded locally.
8. **Batch payments, CSV import and CSV history export already exist.** Fifty recipients
   (`features/send/send_screen.dart:47`), CSV import (`:213`), history export
   (`features/proposals/activity_screen.dart:30`). On desktop these become a table and a
   save dialog. They are not new features to design.
9. **The copy says "phone" 71 times.** `grep -i phone` over `app/lib/src` finds 71 string
   lines, and `scripts/check_docs_sync.py` ties bold labels in the docs to `app/lib`.
   Labels such as "This phone", "Checked on this phone" and "Remove from this phone" need
   a device word chosen in one place, and the docs need the same treatment.
10. **macOS reports text scale 1.0, always.** The macOS embedder sends a hard-coded
    `@"textScaleFactor" : @1.0`
    (https://raw.githubusercontent.com/flutter/flutter/master/engine/src/flutter/shell/platform/darwin/macos/framework/Source/FlutterEngine.mm).
    Windows reads `HKCU\Software\Microsoft\Accessibility\TextScaleFactor`
    (https://raw.githubusercontent.com/flutter/flutter/master/engine/src/flutter/shell/platform/windows/settings_plugin.cc)
    and Linux sends the GTK text scaling factor
    (https://raw.githubusercontent.com/flutter/flutter/master/engine/src/flutter/shell/platform/linux/fl_settings_handler.cc).
    I read these on the `master` branch, not at the 3.47.7 tag, and the Linux file shows
    only that a scaling factor from `FlSettings` is sent, not where it comes from. So the
    2.0 text scale check needs an in-app zoom on the Mac, and the other two need a check
    on a real build.
11. **Vizor's two fixed window sizes are the wrong model for Zafe.** Vizor locks the
    window to 1080x720 or 416x851. A 1366x768 laptop at 125 % scaling has about 1093x614
    logical pixels, so 1080x720 does not fit. Zafe's own rule is "same widget tree at
    every size (resizing keeps state)" (`docs/app-notes.md`, "Large screens"). I design
    free resizing with breakpoints.
12. **Old desktop code paths are still in the tree.** `material_theme.dart:86` has an
    `_isDesktop` branch that removes page transitions, and `app_theme_host.dart:151` has
    a macOS window appearance channel. `AppButton` already tracks hover and draws a focus
    ring (`core/widgets/app_button.dart:230`, `:374`). `AppMenu` already handles Escape
    and arrow keys (`core/widgets/app_menu.dart:44-52`). Less is missing than the "mobile
    only" note suggests.

---

## 2. A. Audit of the current app

### 2.1 How the app is built today

- Router: `app/lib/src/app.dart`. Four tabs live in a
  `StatefulShellRoute.indexedStack` (`/home`, `/activity`, `/signers`, `/settings`,
  `app.dart:355-373`). Every other in-vault screen is a top-level route pushed over the
  tab bar. A redirect sends vault routes to `/welcome` or `/setup` when there is no vault
  (`app.dart:259-287`).
- Pages: `page()` wraps each screen in `CupertinoPage(AppColumn(child))` (`app.dart:69`).
  Welcome is the one page that takes the whole window (`app.dart:290`).
- Screen frame: `ZafeScreen` is a top bar with a boxed back button, a scrolling list, and
  a call to action pinned to the bottom when the window is at least 360 px tall
  (`core/layout/mobile/zafe_screen.dart`).
- Tabs: a floating pill bar with four icons and no labels
  (`core/layout/mobile/app_mobile_tab_bar.dart`, `features/home/vault_shell.dart`).
- Overlays: bottom sheets capped at 560 px (`core/layout/mobile/app_mobile_sheet.dart:74`),
  `AppMenu` popovers, and `showAppConfirm` dialogs (`core/widgets/app_confirm.dart`).
- Lock: `AppLockGate` wraps the whole app (`app.dart:492`).

### 2.1a Shared layout and widgets

| Piece and file | Today | On desktop |
|---|---|---|
| `MobileTopNav` `core/layout/mobile/mobile_top_nav.dart` | 72 px bar. The account form has the vault avatar, name and sync status. The back form has a 44 px boxed back button and a 22 px title. | The account form's content moves to the sidebar on medium and expanded. The back form stays as the header of the detail pane. The back button hides when the pane shows a selected row with nothing stacked on it. |
| `AppMobileTabBar` `core/layout/mobile/app_mobile_tab_bar.dart` | Floating pill, four icons, no labels | Compact only. Rail or sidebar above that, with labels. Tab screens drop their 112 px bottom padding there. |
| `ZafeScreen` `core/layout/mobile/zafe_screen.dart` | Call to action pinned to the bottom of the window above 360 px height | In a pane above the compact breakpoint the action sits right-aligned under the content, not at the window's bottom edge. |
| `AppColumn` `core/layout/app_column.dart` | Centres a 560 px column and rewrites `MediaQuery` | Becomes the pane rule: whole window, onboarding column, list, detail. |
| `showAppMobileSheet` `core/layout/mobile/app_mobile_sheet.dart` | Bottom sheet capped at 560 px | Compact only. Popover or inline field above that (3.11). |
| `MobileListRow` `core/widgets/mobile/mobile_list_row.dart` | Label and value, stacks at 1.5 text scale or when narrow | Same widget. Gains a hover fill, a focus ring and a right-click menu. |
| `MobileTextField` `core/widgets/mobile_text_field.dart` | Field with a leading icon and a trailing Paste or Clear pill | Same. The system context menu and Mod+V work in it. The Paste pill stays, since on desktop it also takes images. |
| `PaymentCard`, `DetailRow`, `SignerRow`, `ApprovalDots` `core/widgets/mobile/zafe_detail.dart` | The payment card and signer rows | Same widgets. `PaymentCard` gets a wide variant that shows the full address. |
| `MobileTransactionProgressScreen` `core/widgets/mobile/mobile_transaction_progress_screen.dart` | Full-screen progress and the Sent moment | Fills the detail pane. At 1280x800 today the art already clips to the column (`sweep_sending_tablet_1280x800_x1.0.png`). |
| `AppButton` `core/widgets/app_button.dart` | Hover and focus colours exist | No change. A signing button never gets `autofocus`. |
| `CopyButton`, `ClipboardCountdown` `core/widgets/` | Copy with a "Copied" state, and a 60 s countdown for secrets | Same. |

I read `app_column.dart`, `zafe_screen.dart`, `app_menu.dart`, `app_confirm.dart` and
`full_address_viewer.dart` in full and the others by outline and by their renders.

### 2.2 What it looks like at 1280x800 today

I opened about twenty of the 1280x800 sweep renders: needs_you, payment, welcome, tabs,
setup_words, settings_rows, settings_servers, creating_keys, lock, sheet_primer, recover,
sending, picker_ours, request_cards, move_server, replace, backup_words, create_more,
join_fact, home_notices and fields. I did not open every sweep case. In each one I
opened, a 528 px column of cards sits in the middle of a pale window with about 375 px
of empty space on each side. The sweep images are from the 20 November run, and
`sweep_problems.txt` from that run is empty. Three things stand out.

- The call to action sits at the bottom edge of the window, 500 px below the content it
  belongs to. See `sweep_move_server_tablet_1280x800_x1.0.png` and
  `sweep_lock_tablet_1280x800_x1.0.png`. On a phone the thumb is there. On a desktop the
  eye is not.
- The payment review hides the address behind a "Full address" button and shows
  `uregtes .... c4cyl8s` (`sweep_payment_tablet_1280x800_x1.0.png`). On a phone that is
  a fair trade. On a 1280 px window it withholds the one value a signer must check while
  700 px sit empty.
- Sheets dim only the column in the sweep renders
  (`sweep_sheet_primer_tablet_1280x800_x1.0.png`,
  `sweep_backup_words_tablet_1280x800_x1.0.png`). That may come from how the sweep mounts
  sheets. On a real wide window a sheet rising from the bottom edge of a 560 px strip
  will look like a phone inside a monitor either way.

Welcome is the exception and already looks right: art on the left, name, three facts and
three actions on the right (`sweep_welcome_tablet_1280x800_x1.0.png`).

### 2.3 Screen by screen

"Column" means keep the current screen in a centred column. "Pane" means it becomes the
list or the detail side of a split. "Desktop layout" means it gets its own arrangement on
wide windows. Every screen keeps its phone layout below the compact breakpoint (3.2).

#### Onboarding and setup

| Route and file | What it is | On desktop | Notes |
|---|---|---|---|
| `/welcome` `features/onboarding/welcome_screen.dart` | Art, three facts, Create, Join, "I'm already in a vault" | Keep as is | Already splits art and content at width >= 600. Move the corner "Zcash server" button into the app menu too. |
| `/create` `create_vault_screen.dart` | Name, your name, members and signatures steppers, More options (expiry, server) | Desktop layout: art stays on the left, form on the right | Steppers need arrow keys and typed numbers. More options can sit open on a wide window. |
| `/join` `join_vault_screen.dart` | Paste or scan an invite, your name | Desktop layout, same split | Autofocus the invite field. Scan becomes "Choose image". Accept a dropped link, text file or QR image. |
| `/setup` `setup_screen.dart` | Waiting room: invite card with QR, link, Share and Copy, members list, safety words, "They match" | Desktop layout: invite on the left, members and safety words on the right | Share becomes Copy link. The safety words want a large size here because people read them aloud on a call. |
| Creating keys, `setup_screen.dart:670` | Art, "Creating your vault keys...", who we wait for | Column | Fine today. The line "You can close Zafe. It tells you when the vault is ready." is only true on desktop if background running is on (4.2, item 2). |
| `/backup-prompt` `backup/backup_prompt_screen.dart` | "Back up now" or "Later" | Column | No change. |
| `/restore` `backup/restore_screen.dart` | Pick a backup file or paste its text, then 12 words or passphrase | Column, plus drop target | Dropping the backup file anywhere on the window should fill it. |
| `/recover` `recover/recover_screen.dart` | Recovery code as QR, "Send code to a co-signer", vault link field, safety words per co-signer, "Words match" | Desktop layout: code and link on the left, co-signer rows on the right | Share becomes Copy code and Save QR image. |
| `/scan-invite`, `/scan-relay`, `/scan-seat-link`, `/scan-recovery`, `/scan-recipient` `scan/qr_scan_screen.dart` | Camera with frame, torch, "Choose image" | Replace on Windows and Linux | No camera plugin there. The scan buttons become "Choose image", and paste and drop of an image work on the field itself. See 4.2, item 5. |

#### The four tabs

| Route and file | What it is | On desktop | Notes |
|---|---|---|---|
| `/home` `home/home_screen.dart` | Vault name and sync status, balance card, New payment and Receive, Needs you cards, notices, recent activity, pull to refresh | List pane | Vault name and sync status move to the sidebar. Pull to refresh becomes a Refresh command, F5 or Ctrl/Cmd+R. |
| `/activity` `proposals/activity_screen.dart` | Sections by week and month, Export | List pane | The best fit for a split. Add a filter field later. Export opens a save dialog. |
| `/signers` `signers/signers_screen.dart` | Backup health card, seat move cards, signer rows, "Replace a lost phone" | List pane, detail on the right | A row opens the member's detail on the right: full key, name, backup state. Rename moves there from a sheet. |
| `/settings` `settings/settings_screen.dart` | Privacy (Tor, Hide amounts), Security, This phone, App | List pane, sub-screens on the right | Tor stays first. "This phone" becomes "This computer". |

#### Pushed in-vault screens

| Route and file | What it is | On desktop | Notes |
|---|---|---|---|
| `/proposal/:id` `proposals/proposal_screen.dart`, `proposal_parts.dart` | Payment card, timeline, details, "Checked on this phone", Approve and sign, Reject, Send now, Cancel | Detail pane with a two-column desktop layout | The main desktop win. Full addresses inline, signers beside the payment. See 3.6. |
| `/proposal/:id/send` `proposals/sending_screen.dart` | Signing and proving progress, then the Sent moment | Detail pane | The Sent art plays inside the pane. It must not take over the window. |
| `/send` `send/send_screen.dart` | Three steps: recipient, amount, review. Add recipient, Import CSV, memo sheet | Detail pane with a desktop layout | One form: a recipients table on the left, the live review on the right. See 3.7. |
| `/payment-request` `send/payment_request_screen.dart` | A `zcash:` link: who asks, amount, pay from which vault | Column, as a dialog-size page | Arrives from a deep link, possibly with no vault open. Keep it standalone. |
| `/receive` `receive/receive_screen.dart` | QR, address, Share, Copy | Detail pane | Share becomes Save QR image. The address is selectable text. |
| `/received/:txid` `received/received_screen.dart` | Status, time, block, confirmations, txid | Detail pane | No change beyond selection and right-click copy. |
| `/status` `home/sync_status_screen.dart` | Sync and server status, repair actions | Detail pane | Opened from the sidebar's status line. |
| `/replace-signer` `signers/replace_signer_screen.dart` | Paste the recovery code, safety words, vault link with Share and QR, Approve move | Detail pane | Scan becomes Choose image. Share becomes Copy. |
| `/export` `backup/export_screen.dart` | 12 words, check, then "Save or share the file" and "Copy as text" | Detail pane, concealed by default | Primary action becomes "Save backup file...". See 6.5 and 6.6. |
| `/viewing-key` `settings/viewing_key_screen.dart` | The UFVK, selectable | Detail pane, concealed by default | |
| `/vault-protection` `settings/vault_protection_screen.dart` | Four plain facts about the threshold | Detail pane | Add one desktop fact about this computer (6.9). |
| `/vault-server`, `/vault-server/follow` `settings/vault_server_screen.dart`, `relay_move/relay_move_screen.dart` | Server address, status, move, follow a move | Detail pane | |
| `/pick-server` `settings/relay_picker.dart` | Server list, Other address, scan, paste, token | Detail pane | A list with live status, so it stays a pushed page, per the sheet rule. |
| `/zcash-server` `settings/zcash_server_screen.dart` | lightwalletd choice | Detail pane | Reachable before a vault exists, so it also works as a plain column from Welcome. |
| `/vaults` `vaults/manage_vaults_screen.dart` | Vault rows with a per-vault menu, Add vault | Detail pane | The per-vault menu is also the right-click menu on a vault in the sidebar. |
| `/diagnostics` `settings/diagnostics_screen.dart` | Scrubbed log, Share, Copy, Clear | Detail pane | Share becomes Save report. |

#### Sheets, menus and dialogs

| Overlay and file | Today | On desktop |
|---|---|---|
| Vault switcher `vaults/vault_switcher_sheet.dart` | Bottom sheet from the Home avatar | A popover from the vault name in the sidebar |
| Full address `core/widgets/mobile/mobile_address_verify_sheet.dart` | Sheet with the chunked address and Copy | Not needed on wide windows, where the address shows in full. Stays for compact. |
| Fee info `mobile_tx_fee_info_sheet.dart`, device check `proposal_parts.dart:678` | Info sheets behind a "?" | Popovers anchored to the "?" |
| Memo `send_screen.dart:892`, rename vault, rename signer, my name `home/rename_sheet.dart` | Sheets with one field | Inline fields where the value lives on wide windows. The sheet stays for compact. |
| CSV errors `send_screen.dart:839` | Sheet with up to 8 row errors | Errors shown on the rows of the table |
| Notification primer `notifications/notification_primer.dart` | Sheet: "Turn on notifications" | Becomes the "Keep Zafe running" question on Windows and Linux (4.2, item 2). Absent on macOS, where the system asks. |
| Seat link QR `replace_signer_screen.dart:458` | Sheet with a QR | Popover or inline |
| `AppMenu` `core/widgets/app_menu.dart` | Popover for short choices: lock delay, theme, vault actions | Same widget. Also the base of right-click menus. |
| `showAppConfirm` `core/widgets/app_confirm.dart` | Centred dialog for what can't be undone | Same. Focus starts on the safe button. Escape cancels. Enter never confirms a destructive choice. |
| Lock screen `core/security/app_lock_gate.dart` | "Zafe is locked", Unlock at the bottom | Centred card with the button under the title. A password field on machines that use the app password. |

---

## 3. B. Information architecture and layout

### 3.1 Principles

1. One widget tree, three arrangements. The window decides the arrangement. No "desktop
   mode" setting and no second set of screens.
2. A wide window shows more of the same thing. It adds no new concepts. The full address,
   the signers and the timeline are all on the phone already, one tap away.
3. Type roles stay as they are. The desktop token set was removed on 2026-11-16 and I
   would not bring it back. 14 px stays the minimum. Density comes from layout.
4. Nothing on desktop needs a hover to be found. Hover adds speed for people who use it.

### 3.2 Window sizes and breakpoints

- Default window: 1200x780 logical pixels, or 85 % of the screen's work area if that is
  smaller. Remember size and position per network build.
- Minimum window: 400x600. The app is already checked at 360x640 and 320x568 at 2.0 text
  scale, so 400x600 has margin.
- No maximum. Content stops growing at 1440 px and centres beyond that.
- Free resizing, no locked aspect ratio. This departs from Vizor on purpose, for the
  1366x768 laptop case and because Zafe's layout rule is state-preserving resize.

Breakpoints use the effective width, which is the window width divided by the text scale.
A 1280 px window at 2.0 scale behaves as 640 px and gets the phone layout, the one layout
already tested at 2.0. This is how the 2.0 text scale rule carries over without a second
set of checks.

| Effective width | Name | Navigation | Content |
|---|---|---|---|
| under 720 | Compact | Bottom tab bar, as on the phone | One column, pushed pages cover it |
| 720 to 1079 | Medium | Icon rail, 72 px, with labels under the icons | One column up to 640 px, pushed pages cover it |
| 1080 and up | Expanded | Sidebar, 220 px | List pane 400 px plus detail pane filling the rest, content up to 720 px |

Text size: Windows and Linux follow the system setting through Flutter. On top of that,
all three get View > Zoom in, Zoom out and Actual size (Ctrl or Cmd with plus, minus and
0), stored as a multiplier from 1.0 to 2.0. It never goes below 1.0, because 14 px is the
minimum size in `docs/brand.md`. System scale times zoom is capped at 2.25, the top of
the Windows range. On the Mac the zoom is the only route to large text, since the
embedder reports 1.0.

### 3.3 Navigation

Sidebar, top to bottom:

1. **Vault.** Emblem, name, and the sync status line that Home shows today ("Synced",
   "Syncing...", the Tor label, a failure label). Clicking the name opens the vault
   popover: every vault with its emblem, cached balance and a dot when it needs you, then
   "Add vault" and "Manage vaults". Clicking the status line opens `/status`.
2. **Home, Activity, Signers, Settings.** Icon and label. The Signers badge keeps its
   current rule (`vault_shell.dart:21-25`). Home gets a count of Needs you items.
3. **Bottom.** A lock button and, in testnet builds, a TESTNET tag.

I chose a sidebar over top tabs for three reasons. It holds the vault switcher and status
without a second bar. It has room for labels, which the phone's icon-only pill does not.
And a tall list of rows is the shape DAO tools such as Safe have taught treasurers to
expect.

New payment and Receive stay on Home's balance card. They do not move into the sidebar.
One place for the action, same as the phone.

With two or more vaults the popover is the switcher. I would not list every vault in the
sidebar itself. Most members have one or two vaults, and the dot on the vault name
already says "another vault needs you" (`home_screen.dart:215`).

### 3.4 List and detail

In the expanded arrangement each tab is a list pane and a detail pane.

- Home: the list is the balance card, actions, Needs you cards, notices and recent
  activity. The detail is the selected payment or receipt.
- Activity: the list is the full history. The detail is the selected item.
- Signers: the list is the signers and seat cards. The detail is a member or a seat flow.
- Settings: the list is the settings groups. The detail is the chosen sub-screen.

Rules:

- The detail pane is never empty. On Home it opens on the first Needs you item, else the
  latest activity item, else Receive when the vault has no money. On Activity it opens on
  the newest item. On Signers it opens on your own row. On Settings it opens on Server.
- Selecting a row replaces the detail. A flow inside the detail (proposal, then sending)
  stacks there and has its own back button.
- A flow that must not be interrupted keeps the list visible but ignores row clicks while
  it is busy, the way `PopScope` already blocks back during a send
  (`send_screen.dart:333`).
- Shrinking the window to medium or compact turns the detail into a pushed page over the
  list. Growing it puts the list back. State survives both ways.

Cost, stated plainly: `/proposal/:id`, `/received/:txid`, `/send`, `/receive` and the
settings sub-screens are top-level routes today, and notification taps and deep links
push them (`app.dart:109-113`, `:219-221`). A split needs a second navigator for the
detail side inside the shell, with the same routes resolving to "cover the window" when
narrow and "fill the detail pane" when wide. `AppColumn` generalises into a pane rule
that returns a rectangle per role: whole window, onboarding column, list, detail. The
redirect list in `app.dart:257-276` and the "switch tabs with `context.go`" rule stay.
I estimate one to two weeks with tests, most of it in go_router wiring and the size
sweep. It is the largest single piece of desktop UI work.

### 3.5 Home

Typical, 1280x800:

```
+----------------+--------------------------------+------------------------------------------+
| [#] Ops fund v |  Vault balance            (o)  |  Review payment                          |
| * Synced       |                                |                                          |
|                |  42.3748 ZEC                   |  12,450.25 ZEC                           |
| [H] Home     2 |  $5,668.30                     |  Treasurer Alice · 5e17b2...8c9d         |
| [A] Activity   |  ** o  2 of 3 signers to send  |  "Q4 grants round, second tranche"       |
| [S] Signers  * |                                |                                          |
| [G] Settings   | [ New payment ] [  Receive  ]  |  (the payment review of 3.6 continues    |
|                |                                |   here, full height)                     |
|                |  NEEDS YOU                     |                                          |
|                | >[#] 12,450.25 ZEC             |                                          |
|                |      Treasurer Alice           |                                          |
|                |      Q4 grants, 2nd tranche    |                                          |
|                |  [#] Move Grants to            |                                          |
|                |      relay.dao.org             |                                          |
|                |  /!\ Back up this vault     >  |                                          |
|                |                                |                                          |
|                |  Recent activity      See all  |                                          |
|                |  (v) Received  Sep 21   +0.5   |                                          |
|                |  (/) Sent      Sep 21    3     |                                          |
| [Lock]         |  (/) Sent      Sep 21    0.8   |                                          |
+----------------+--------------------------------+------------------------------------------+
   220 px                    400 px                            fills, content <= 720
```

In the split, a Needs you card selects its item and the detail pane carries the
buttons. The card's own "Approve or decline" button goes away there, because the review
it leads to is already on screen. On compact the card keeps its button, as today.

Labels in the wireframes are the app's current ones unless marked. "NEEDS YOU" as a
visible heading and the Home count in the sidebar are proposed.

Minimum, 400x600: the phone layout unchanged. This is `home_light.png`.

```
+--------------------------------------+
| [#] Ops fund                 Synced  |
| +----------------------------------+ |
| | Vault balance               (o)  | |
| | 42.3748 ZEC                      | |
| | $5,668.30                        | |
| | ** o  2 of 3 signers to send     | |
| +----------------------------------+ |
| [ New payment ]  [    Receive    ]   |
| +----------------------------------+ |
| | [#] 12,450.25 ZEC                | |
| |     Treasurer Alice              | |
| | [     Approve or decline       ] | |
| +----------------------------------+ |
| Recent activity            See all > |
| (v) Received  Sep 21         +0.5    |
|   [ Home ][ Activ ][ Sign ][ Sett ]  |
+--------------------------------------+
```

### 3.6 Payment review

This is where the desktop earns its place. A signer's job is to check who gets how much,
then decide. The phone shows a shortened address and puts the rest behind a tap. The
desktop has room to show every value at once, so it should.

Typical, 1280x800, detail pane about 660 px wide:

```
+----------------+----------------------+----------------------------------------------------+
| (sidebar)      | (Home or Activity    |  < Review payment                                  |
|                |  list, selected row  |                                                    |
|                |  highlighted)        |  12,450.25 ZEC                                     |
|                |                      |                                                    |
|                |                      |  To   Shielded                           [Copy]    |
|                |                      |  u1k3v 8m2qa 9xw4t zl0pd 7hn3c r5ye2 ...           |
|                |                      |  ... 4kd8s w2m9x f6d8s 0a                          |
|                |                      |                                                    |
|                |                      |  Message      Q4 grants round, second tranche      |
|                |                      |  Network fee  0.00015 ZEC                      (?) |
|                |                      |  Change to vault  2.37485 ZEC                      |
|                |                      |  Checked on this computer  Matches (/)         (?) |
|                |                      |  Expires      in 6 d 4 h, block 3,612,960          |
|                |                      |  ------------------------------------------------  |
|                |                      |  (/) Proposed by Treasurer Alice 5e17b2...8c9d     |
|                |                      |      Sep 21, 19:43                                 |
|                |                      |  (/) Approved by Treasurer Alice 5e17b2...8c9d     |
|                |                      |  ( ) Waiting for 1 more approval                   |
|                |                      |      You or Bob c84d1e...e8d7                      |
|                |                      |                                                    |
|                |                      |  [  Reject  ]              [ Approve and sign  ]   |
|                |                      |  Approving signs the payment on this computer.     |
|                |                      |  It can't be withdrawn afterwards.                 |
+----------------+----------------------+----------------------------------------------------+
```

When the detail pane is at least 880 px wide (a window of about 1500), the timeline and
signers move to a right-hand column 280 px wide and the payment keeps the left. Below
that they stack as drawn.

Design notes:

- The full address shows in mono, in groups of five, wrapped. No "Full address" button on
  wide windows. `FullAddressText` exists already (`core/widgets/full_address_viewer.dart`).
- A batch shows a table: number, address in full, amount, memo. It scrolls inside the
  pane, with the total and fee fixed under it.
- The actions sit at the bottom of the pane, right-aligned, primary on the right. The
  pane is the unit. The window's bottom edge is not.
- "Checked on this phone" becomes "Checked on this computer". The check is the same
  `verify_pczt` run locally before approving and again before signing. Nothing in the
  protocol changes.
- Approve still goes through `confirmUnlock` with the reason "Approve this payment. It
  can't be undone." (`proposal_screen.dart:79-85`).
- No keyboard shortcut approves or sends. Enter does not trigger Approve. The button must
  be clicked, or focused and activated with Space. A stray Enter must never sign.
- The phone shows expiry inside the status line, as " · expires in ..."
  (`features/proposals/proposal_status.dart:48-51`). The wide layout gives it a row and
  adds the block height. That is the same fact with more room.
- No dollar value on the payment. Fiat beyond the balance card is an undecided idea in
  the tracker, and the desktop should not settle it by accident.

Minimum, 400x600: today's `proposal_review_light.png`, with the shortened address and the
"Full address" sheet.

```
+--------------------------------------+
| [<] Review payment                   |
| +----------------------------------+ |
| | Payment                          | |
| | 12,450.25 ZEC                    | |
| | Shielded                         | |
| | u1k3v8m .... f6d8s0a [Full addr] | |
| +----------------------------------+ |
| (/) Proposed by 5e17b2...8c9d        |
| (/) Approved by 5e17b2...8c9d        |
| ( ) Waiting for 1 more approval      |
| Message         Q4 grants round ...  |
| Network fee            0.00015 ZEC   |
| Checked on this computer   Matches   |
| [        Approve and sign          ] |
|               Reject                 |
+--------------------------------------+
```

### 3.7 Send

On the phone Send is three steps because one step fits one screen. On a wide window the
same state is one form. The steps do not go away. They are all visible.

Typical, 1280x800:

```
+----------------+----------------------+----------------------------------------------------+
| (sidebar)      | (Home list)          |  < New payment                                     |
|                |                      |                                                    |
|                |                      |  #  Address                     Amount    Message  |
|                |                      |  1  [u1k3v8m2qa9xw4t...f6d8s0a] [ 12.50 ] [Audit ] |
|                |                      |  2  [Zcash address           ]  [      ] [       ] |
|                |                      |                                                    |
|                |                      |  [+ Add recipient]  [Import CSV]                   |
|                |                      |  Drop a CSV file here, or paste rows from a sheet. |
|                |                      |                                                    |
|                |                      |  ------------------------------------------------  |
|                |                      |  Total             12.50 ZEC                       |
|                |                      |  Network fee       0.00015 ZEC                 (?) |
|                |                      |  Left in vault     29.87 ZEC                       |
|                |                      |  Approvals needed  2 of 3 signers                  |
|                |                      |                                                    |
|                |                      |  [ Cancel ]                    [ Propose payment ] |
+----------------+----------------------+----------------------------------------------------+
```

- Proposed copy in this wireframe: "Left in vault" (the Send form has no transaction
  yet, so it shows balance minus total and fee), "Add recipient", and the drop hint.
- The address field takes focus on open. Tab moves across the row, then to the next row.
- Paste of several lines, or of tab-separated cells from a spreadsheet, fills rows through
  the same parser as the CSV import (`features/send/recipients_csv.dart`). Row errors show
  under the row in the destructive colour. The errors sheet is not needed.
- The fee is exact and updates as rows change. It uses the existing `estimateFee`
  (`send_screen.dart:604-613`).
- The limits stay: 50 recipients, 512-byte memos, and a vault never pays its own address
  (`send_screen.dart:47`, `recipients_csv.dart:3`, `send_screen.dart:291-299`).
- Propose runs `propose_and_approve` under one unlock, as today.
- Each row's full address shows on focus or hover in a line under the table, so a pasted
  address can be compared before proposing.

Minimum, 400x600: the three-step wizard, unchanged.

```
+--------------------------------------+
| [<] New payment                      |
| [> Zcash address            [Paste]] |
|                                      |
|                                      |
|                                      |
| [          Choose image            ] |
| [   Import recipients from CSV     ] |
| [    Enter address to continue     ] |
+--------------------------------------+
```

### 3.8 Signers

Typical, 1280x800:

```
+----------------+--------------------------------+------------------------------------------+
| (sidebar)      |  Signers                       |  Bob                                     |
|                |                                |                                          |
|                |  Backups: 2 of 3               |  [##]  Bob  c84d1e...e8d7                |
|                |  [ Back up now ]               |                                          |
|                |                                |  Your label   [ Bob (ops)        ]        |
|                |  [#] You  a3f09c...6f50        |  Key  c84d1e 2a77b9 0c15d3 ... e8d7 [Copy]|
|                |       Backed up                |  Backup       Saved on 13 Nov            |
|                | >[#] Bob  c84d1e...e8d7        |                                          |
|                |       Backed up                |  ---                                     |
|                |  [#] Cara  0b92e4...9d8c       |  Lost their device?                      |
|                |       No backup                |  [ Replace a lost device ]               |
|                |                                |                                          |
|                |  [ Replace a lost device ]     |                                          |
+----------------+--------------------------------+------------------------------------------+
```

- The backup card and row labels are the current ones ("Backups: 2 of 3", "Backed up",
  "No backup", seen in `backups_some_light.png`). Proposed in this wireframe: the member
  detail pane as a whole, "Your label", "Lost their device?" and "device" for "phone".
- A seat move card ("Alice is moving to a new device", "Keep my seat", "Stop helping")
  stays a card at the top of the list, as today. Its flow (`/replace-signer`, safety
  words, approve) opens in the detail pane.
- Member names are claims. A name a member gave itself always shows with its short key,
  and nothing that holds a member label gets an ellipsis. The detail pane shows the whole
  key, which helps on a call.
- Rename happens inline in the detail pane on wide windows. One field, opened from the
  screen it changes, so the sheet rule is kept either way.

Minimum, 400x600: the current Signers tab, with rename in a sheet.

```
+--------------------------------------+
| Signers                              |
| +----------------------------------+ |
| | Backups: 2 of 3                  | |
| | [         Back up now          ] | |
| +----------------------------------+ |
| [#] You   a3f09c...6f50   Backed up  |
| [#] Bob   c84d1e...e8d7   Backed up  |
| [#] Cara  0b92e4...9d8c   No backup  |
| [     Replace a lost device        ] |
|   [ Home ][ Activ ][ Sign ][ Sett ]  |
+--------------------------------------+
```

### 3.9 Settings

Typical, 1280x800:

```
+----------------+--------------------------------+------------------------------------------+
| (sidebar)      |  Settings                      |  Server                                  |
|                |                                |                                          |
|                |  PRIVACY                       |  Address        relay.zafe.cash          |
|                |  Use Tor                 ( o)  |  Status         Connected                |
|                |  Hide amounts            ( o)  |  Notifications  On while Zafe runs       |
|                |                                |                                          |
|                |  SECURITY                      |  Everyone in Grants uses this server to  |
|                |  Lock app       After 5 min v  |  work on payments together. It only sees |
|                |  Back up                    >  |  encrypted messages.                     |
|                |  Viewing key                >  |                                          |
|                |  How it's protected         >  |  [ Move to another server ]              |
|                | >Server    relay.zafe.cash  >  |                                          |
|                |                                |                                          |
|                |  THIS COMPUTER                 |                                          |
|                |  Zcash server   zec.rocks   >  |                                          |
|                |  Notifications  On          >  |                                          |
|                |  Password                   >  |                                          |
|                |                                |                                          |
|                |  APP                           |                                          |
|                |  Theme             System   v  |                                          |
|                |  Payment sounds          (o )  |                                          |
|                |  Diagnostic report          >  |                                          |
|                |  Open-source licenses       >  |                                          |
+----------------+--------------------------------+------------------------------------------+
```

- Tor stays the first row. Toggles and `AppMenu` rows act in place. Rows with a chevron
  open in the detail pane.
- "Notifications" opens the desktop notification choices (4.2, item 2). On the phone it opens the
  system settings.
- "Password" appears only on machines that use the app password (6.3).
- No "Desktop" or "Advanced" group. Every desktop-only row lives in the group it already
  belongs to.

Minimum, 400x600: the current Settings tab, sub-screens pushed.

```
+--------------------------------------+
| Settings                             |
| PRIVACY                              |
| Use Tor                        ( o)  |
| Hide amounts                   ( o)  |
| SECURITY                             |
| Lock app             After 5 min  v  |
| Back up                           >  |
| Viewing key                       >  |
| How it's protected                >  |
| Server           relay.zafe.cash  >  |
| THIS COMPUTER                        |
|   [ Home ][ Activ ][ Sign ][ Sett ]  |
+--------------------------------------+
```

### 3.10 Onboarding: create, join, restore

Typical, 1280x800. The art panel from Welcome stays put while the right side changes, so
the flow reads as one place.

Create:

```
+------------------------------------------+-------------------------------------------------+
|                                          |  < New vault                                    |
|                                          |                                                 |
|        (vault door illustration,         |  Vault name                                     |
|         same panel as Welcome)           |  [ e.g. Grants committee               ]        |
|                                          |  Your name                                      |
|                                          |  [ Shown to the other members          ]        |
|                                          |                                                 |
|                                          |  Members            [-]  3  [+]                 |
|                                          |  Signatures needed  [-]  2  [+]                 |
|                                          |                                                 |
|                                          |  More options                                   |
|                                          |  Payments expire after   7 days  v              |
|                                          |  Server          relay.zafe.cash  >             |
|                                          |                                                 |
|                                          |                         [ Create vault ]        |
+------------------------------------------+-------------------------------------------------+
```

Join:

```
+------------------------------------------+-------------------------------------------------+
|                                          |  < Join a vault                                 |
|        (illustration)                    |                                                 |
|                                          |  Invite                                         |
|                                          |  [ Paste the invite or link you received  ]     |
|                                          |  [ Paste ]  [ Choose image ]                    |
|                                          |  Or drop a QR image or a link on this window.   |
|                                          |                                                 |
|                                          |  Your name                                      |
|                                          |  [ Shown to the other members          ]        |
|                                          |                                                 |
|                                          |                           [ Join vault ]        |
+------------------------------------------+-------------------------------------------------+
```

Restore, reached from "I'm already in a vault", then "Yes, restore it":

```
+------------------------------------------+-------------------------------------------------+
|                                          |  < Restore vault                                |
|        (illustration)                    |                                                 |
|                                          |  Backup                                         |
|                                          |  +-------------------------------------------+  |
|                                          |  |  Drop your backup file here               |  |
|                                          |  |  [ Choose file ]   [ Paste as text ]      |  |
|                                          |  +-------------------------------------------+  |
|                                          |                                                 |
|                                          |  Words or passphrase                            |
|                                          |  [ The 12 words, or your passphrase     ]       |
|                                          |                                                 |
|                                          |                        [ Restore vault ]        |
+------------------------------------------+-------------------------------------------------+
```

The waiting room after Create, at 1280x800:

```
+------------------------------------------+-------------------------------------------------+
|  Grants                                  |  Members  2 of 3 joined                         |
|                                          |  [#] You   a3f09c...6f50                        |
|  Invite                                  |  [#] Bob   c84d1e...e8d7                        |
|  +----------------+                      |  ( ) Waiting for 1 more                         |
|  |   QR code      |  https://zafe.cash/  |                                                 |
|  |                |  join#zafe-invite... |  Safety words                                   |
|  +----------------+  [ Copy link ]       |                                                 |
|  Anyone with this invite can join until  |     regular   fancy   about   business          |
|  the vault is sealed. It lasts 72 hours. |                                                 |
|                                          |  Compare them with every member on a call, in   |
|  [ Leave setup ]                         |  person or in a chat you trust. If anyone sees  |
|                                          |  different words, stop.                         |
|                                          |  [x] I compared these words with every member   |
|                                          |                               [ They match ]    |
+------------------------------------------+-------------------------------------------------+
```

Before the first vault can hold a key share, desktop adds one step that the phone does
not have: "Protect Zafe on this computer". It offers Touch ID or Windows Hello where the
OS has them, or asks for a password where it doesn't (6.3). It comes after the form and
before the invite is created or accepted, because a share must never exist ungated.

Minimum, 400x600: the phone screens. Create fits with More options collapsed.

```
+--------------------------------------+     +--------------------------------------+
| [<] New vault                        |     | [<] Join a vault                     |
| [ e.g. Grants committee            ] |     | [ Paste the invite or link ...     ] |
| [ Shown to the other members       ] |     | [ Paste ]  [ Choose image ]          |
| Members            [-]  3  [+]       |     | [ Shown to the other members       ] |
| Signatures needed  [-]  2  [+]       |     |                                      |
| More options                      v  |     |                                      |
| [          Create vault            ] |     | [           Join vault             ] |
+--------------------------------------+     +--------------------------------------+

+--------------------------------------+
| [<] Restore vault                    |
| [ Choose file ]  [ Paste as text ]   |
| [ zafe-backup-v1:...               ] |
| [ The 12 words, or your passphrase ] |
| [          Restore vault           ] |
+--------------------------------------+
```

### 3.11 Sheets, menus and confirms on desktop

The user's rule is "no sheet on a sheet", with pushed screens for typing, lists with live
status and multi-step flows. The desktop mapping keeps the rule and changes the shapes.

| Phone | Compact window | Medium and expanded |
|---|---|---|
| Pushed screen | Pushed screen | Detail pane, or a covering page on medium |
| Bottom sheet, quick pick or info | Bottom sheet | Popover anchored to its trigger, at most 360 px wide |
| Bottom sheet, one short field | Bottom sheet | Inline field on the screen it changes |
| `AppMenu` | `AppMenu` | `AppMenu`, also opened by right-click |
| `showAppConfirm` | Dialog | Dialog, at most 440 px wide |

A popover never opens another popover. A confirm may open over anything, as today.

Dialog keyboard rules: focus starts on the safe choice ("Keep it", "Cancel"). Escape
picks the safe choice. Tab moves between the two buttons. Enter activates only the
focused button, and the destructive one never has initial focus.

### 3.12 Pointer, keyboard, selection, drag and drop

**Hover.** Rows get the subtle fill that `MobileListRow` uses when pressed. Buttons
already have hover colours. Icon-only buttons get a tooltip with their semantics label.
Shortened keys and addresses show the full value in a tooltip after 500 ms, and the full
value is always reachable without hover.

**Focus order.** Sidebar, then list pane, then detail pane, top to bottom. F6 jumps
between the three regions. A newly opened detail page focuses its first field if it has
one. It never focuses a signing button. The focus ring is the one `AppButton` draws
today, extended to rows and fields.

**Shortcuts.** Ctrl on Windows and Linux, Cmd on macOS.

| Keys | Action |
|---|---|
| Mod+N | New payment |
| Mod+1 to Mod+4 | Home, Activity, Signers, Settings |
| Mod+Shift+V | Vault popover |
| Mod+R or F5 | Refresh |
| Mod+L | Lock Zafe |
| Mod+, | Settings |
| Mod+F | Focus the Activity filter, once it exists |
| Mod+plus, minus, 0 | Zoom in, out, actual size |
| Escape | Close popover or dialog, else back in the detail pane |
| Up, Down | Move selection in the list pane |
| Mod+C | Copy the selection, or the focused row's main value |
| Mod+V on Join, Send, Restore | Paste into the main field, text or QR image |
| Mod+Q, Alt+F4 | Quit. Asks first while a payment is sending. |

There is no shortcut for Approve, Reject, Send now, Cancel payment, Keep my seat or
Remove. Those need a deliberate click or a focused Space.

**Right-click menus.** Built on `AppMenu`.

- Activity or payment row: Open, Copy amount, Copy address, Copy transaction ID, Open in
  explorer.
- Address anywhere: Copy address.
- Signer row: Rename, Copy key.
- Vault in the popover: Rename, Back up, Viewing key, Remove from this computer. These
  are the items of `VaultActionsMenu` (`features/vaults/vault_actions.dart`).
- Text fields: the system's Cut, Copy, Paste, Select all.

**Selection and copy.** Detail panes sit in a `SelectionArea`, so any shown value can be
selected and copied. Three details matter.

- A copied amount is the exact decimal with no ticker and no thousands separators, for
  example `12450.25`. It pastes into a spreadsheet as a number.
- A copied address is the full address with no group spaces, whatever the screen shows.
  `fullAddressCopyText` already trims (`full_address_viewer.dart:7`).
- Balances hidden by "Hide amounts" are not selectable.

Secrets are not ordinary selectable text. The 12 words, the backup text, the viewing key
and the recovery code copy only through their buttons, which use `copySecret` and the
60 second clear (`core/platform/sensitive_clipboard.dart:5`).

**Drag and drop in.**

| Drop | Where | Result |
|---|---|---|
| `.csv` file | Send, or Home | Opens Send with the rows filled |
| Backup file | Restore, or Welcome | Opens Restore with the file loaded |
| Image with a QR code | Join, Send, Replace, Recover, Server picker | Decoded locally and treated as a scan |
| Link or text: `zafe://`, `https://zafe.cash/join#...`, `zcash:` | Anywhere | Same handling as a deep link (`services/invite_links.dart`) |

A drop never acts by itself. It fills a field or opens a review, and the person still
presses the button. Dropping needs a new plugin such as `desktop_drop`. None of the
current plugins covers it.

**Drag out.** The receive QR can be dragged out as a PNG. Nothing secret can be dragged.

**Scrolling.** Visible scrollbars on hover for mouse users, no overscroll glow, no pull
to refresh.

### 3.13 Copy

Add a single device word, "phone" or "computer", resolved in one file, and use it in the
71 strings. Three groups need different handling.

- Own device: "This phone" becomes "This computer", "Checked on this computer", "Remove
  from this computer", "Your key share exists only on this computer".
- Someone else's device: "Alice is moving to a new phone" assumes what Alice holds. Once
  desktops exist it should say "a new device" on every platform, phone included. The same
  goes for "Replace a lost phone" and the notification texts in
  `notifications/vault_updates.dart:106-149`.
- Docs: `scripts/check_docs_sync.py` requires each bold label in the docs to exist in
  `app/lib`. Both variants will exist in `app/lib`, so the check passes, but the docs
  should say which label shows where. The Rust side also has "phone" in user-facing
  strings (`crates/zafe-core/src/repair.rs`, `node.rs`, `app/rust/src/api/repair.rs`).

---

## 4. C. Desktop capabilities

I list each idea, then cut it down. The threat model I judge against: a desktop is easier
to infect than a phone, is more often shared or managed, shares its screen in meetings,
and keeps files in places that backups and sync tools copy. The attention budget I judge
against: a signer opens Zafe to check and approve, a few times a week.

### 4.1 Ranking

| # | Idea | Value | Who wants it | Cost | Risk | Verdict |
|---|---|---|---|---|---|---|
| 1 | Big-screen payment review with every value shown | High. Fewer blind approvals. | Every signer | Part of the layout work | None new | **v1** |
| 2 | Notifications without push: keep running, OS notifications | High. Without it a desktop-only signer stalls a payment and nobody knows why. | Every desktop signer | Medium: tray plugin, long polls for all vaults, per-OS quirks | A background process holds keys in memory for longer | **v1**, autostart later |
| 3 | Files for backups: save dialog, open, drop | High. It replaces the share sheet, which doesn't exist here. | Everyone | Low | Backup files in synced folders. They are encrypted. | **v1** |
| 4 | Deep links: `zafe://` and the join page's "Open in Zafe" | High for onboarding | New members | Low to medium, per OS | Another app can claim the scheme | **v1** |
| 5 | QR from an image: paste, drop or choose | High. It replaces the camera. | Everyone | Low to medium: one decoder | None | **v1** |
| 6 | Batch table: paste rows, drop CSV, edit in place | Medium to high | DAO treasurers, payroll | Low on top of the Send layout | Wrong row pasted. The review shows every row. | **v1** |
| 7 | History export through a save dialog | Medium | Treasurers, accountants | Low | A plaintext CSV of a shielded vault's history on disk | **v1**, with one honest line of copy |
| 8 | Address book, local | High for recurring payees | DAOs, teams | Medium | A poisoned entry pays the wrong party. Names are claims. | **Later**, first after v1 |
| 9 | Activity filter and search | Medium | Vaults with long histories | Low | None | **Later** |
| 10 | Local Zcash node: allow `http://127.0.0.1` on every network | Medium for the privacy-minded | Node runners | Low: one rule in `checkEndpointUrl` | None. Loopback only. | **Later** |
| 11 | Webcam QR scanning | Low to medium | People joining from a phone-held QR | Medium: a forked plugin, camera permissions, GStreamer on Linux | Camera permission in a wallet. Not much else. | **Later** |
| 12 | Watch-only vault from a viewing key | Medium | Accountants, auditors | Medium to high | A UFVK on one more machine. No proposals visible, which confuses. | **Later**, needs its own design |
| 13 | Blank recovery sheet to print | Low to medium | Families, careful DAOs | Low | None if it prints no secrets | **Later** |
| 14 | Reports and statements | Medium | DAOs with reporting duties | Medium | Scope creep into accounting software | **Later**, after the CSV proves insufficient |
| 15 | Coinholder voting | Medium, in bursts | Vaults that hold ZEC through a vote | High, blocked upstream | New vault events, a gate on every member | **Later**, not desktop work |
| 16 | Start at login | Medium | Desktop-only signers | Low | An always-running wallet | **Later**, opt in |
| 17 | Multiple vaults side by side | Low | A few people in many vaults | High | Two views of one wallet lock and one active vault | **Never** as windows. The vault popover with dots covers the need. |
| 18 | Ledger or Keystone as a signer over USB | Would be high | Security-minded DAOs | Not possible today | n/a | **Never** until the devices do FROST |
| 19 | PCZT files in the app | Low | Tinkerers | Medium | High. See below. | **Never** in the app. The CLI has it. |
| 20 | Bundled local relay | Low | Almost nobody | High | A relay that sleeps when the laptop lid closes | **Never** |
| 21 | Printing or saving the 12 words | Low | People who want paper | Low | High | **Never** |
| 22 | Balance in the tray or menu bar | Low | Nobody who thought about it | Low | Shoulder surfing, screen shares | **Never** |
| 23 | Command palette, global hotkeys | Low | Power users | Medium | A hotkey that signs | **Never** |

### 4.2 Notes on the ones that need an argument

**1. Big-screen review.** Covered in 3.6. It adds no facts. Every value is on the phone
already, some of them one tap away. If signers later want more, such as the previous
payment to the same address, that waits for the address book.

**2 and 16. Notifications without push.** Windows and Linux have no FCM. macOS could use
APNs through `firebase_messaging`, but that needs an Apple push entitlement and a relay
that speaks APNs for desktop tokens, and it would make the Mac behave differently from
the other two. One design for all three is simpler. The window closes, the process stays,
and it watches each vault's relay with `/v1/wait`.

Why the same process and not a helper: the wallet lock, the keygen lock, `SeqCounter` and
the log cache are all per process (AGENTS.md, "Keygen is a step function", "Envelope
seqs", "Rollback and loss"). A second process would race them. This is also the argument
for a single instance (6.7).

What exists and what is missing: the live watch covers the active vault
(`services/live_vault_watch.dart`). Other vaults are checked on a timer and by push on the
phone (`notifications/vault_watch.dart:103-117`). Desktop needs one long poll per vault,
which stays far under the hosted limit of 300 requests a minute per key.

The UX:

- macOS: closing the window leaves the app running, which is what Mac apps do. The Dock
  icon shows a badge with the count of items that need you. No menu bar icon in v1.
- Windows and Linux: closing the window quits, unless "Keep Zafe running" is on. The
  question comes once, at the moment the phone shows its notification primer, with the
  same weight: "Get notified on this computer? Zafe keeps running after you close its
  window." with "Turn on" and "Not now". When on, Zafe has a tray icon with Open, Lock
  and Quit.
- If it is off, Home shows the existing "Notifications are off" notice card with the
  desktop reason, "Zafe only tells you about payments while it's open."
- GNOME has no tray without an extension. There Zafe minimises instead of hiding, so it
  can't get lost.
- Notification text carries no amounts, as on the phone ("No amounts show on the lock
  screen", `notification_primer.dart`). A click opens the item through the same payload
  path as a phone tap (`app.dart:73-113`).
- Start at login is a later, opt-in switch under Notifications. It adds little on Linux
  with an app password, because Zafe would start locked and can't watch until unlocked.

The cost in security terms: a process that runs all day keeps identity seeds in memory
all day. The lock is a UI gate on the phone too, and background checks there already read
the keys. I would say so in the docs and not pretend the tray icon is a vault door.

**3 and 7. Files.** `file_picker` 13.1.0 has save dialogs on all three systems. On Linux
it goes through the desktop portal (`file_picker_linux-2.0.2/lib/src/xdp_filechooser.dart`).
The backup counts as saved when the write succeeds, which is a stronger signal than the
phone's "share sheet wasn't dismissed". For the history CSV, add one line under the save
button: "This file shows the vault's payments to anyone who opens it." It is true and
most people will not think of it.

**4. Deep links.** `app_links` 7.2.2 supports all three. On Windows the app must write
the scheme to the registry itself and forward links to the running instance from
`main.cpp` (https://raw.githubusercontent.com/llfbandit/app_links/main/doc/README_windows.md).
An `https://zafe.cash/join` link cannot open a Windows app without MSIX, and Linux has no
equivalent at all. So the join page should show an "Open in Zafe" button that builds the
`zafe://join?invite=...` link in the browser from the fragment. The invite then never
reaches the server, same as today. Testnet uses `zafe-testnet://`
(`features/onboarding/invite_link.dart:5`).

For `zcash:` payment links the app has a handler already (`app.dart:196-222`). On
desktop, register for `zcash:` only if no other app has it, as Vizor does, and never ask
to become the default. A multisig is rarely someone's everyday wallet.

A local program can claim `zafe://` and receive invites. An invite is a bearer credential
until membership locks. The safety words are the control for that case, since an
impostor joiner changes the words. Pasting the link into the app always works and
bypasses the scheme.

**5 and 11. QR codes.** Decode images in Rust behind the bridge, with a crate such as
`rqrr`, for paste, drop and file choice on all three systems. This also replaces
`analyzeImage`, so desktop needs no scanner plugin at all in v1. A screenshot of a QR
from a video call is the common desktop case, and Ctrl+V of that screenshot covers it.
The webcam can come later through Vizor's fork of `mobile_scanner`. I would not lead with
it. Holding a phone up to a laptop camera is a worse experience than pasting, and it
drags in camera permissions and GStreamer packaging.

**6. Batch table.** Already built as CSV import with a 50-recipient cap. The desktop work
is the table in 3.7. One protocol note: the verifier caps actions so padding can't raise
the fee, and the fee must equal ZIP 317 exactly. The table shows the exact fee from
`estimate_fee`, never an estimate range.

**8. Address book.** The tracker lists "Contact names on every address surface (basis for
the address book)" and Vizor has one. For DAOs paying the same grantees it is the most
useful thing after the review. It is not v1 because it needs decisions that are not
about desktop: local or shared through the encrypted log, how a name is shown next to an
address without turning a label into trust, and how import works. My starting position:
local only, labels shown beside the full address and never instead of it, CSV import and
export. A shared book in the log is a `VAULT_EVENT` bump gated on every member.

**10. Local node.** `checkEndpointUrl` allows plain http only on regtest
(`core/config/endpoints.dart:112-115`). A desktop user running their own lightwalletd on
the same machine can't point Zafe at it on mainnet. Allowing http for loopback addresses
on desktop builds is a small change with a real privacy gain for the people who want it.
Tor refuses local addresses (AGENTS.md, "Tor"), so the screen must say that Tor doesn't
apply to a local server.

**12. Watch-only.** An accountant with the viewing key and no share is a real DAO role.
But a UFVK holder sees the chain and none of the vault log, so no proposals, names or
approvals. That is a different product from a member's view, and it needs its own design.

**13 and 21. Paper.** Printing the 12 words sends them through a print spooler, often a
networked printer with a disk, sometimes a cloud print service. No. A blank sheet with
the vault name, the date, the address's first and last characters, twelve numbered blanks
and a line for where the file is kept gives the same result with nothing secret printed.

**15. Voting.** `docs/coinholder-voting.md` lists the blockers: stable NU7 pins, a voting
DB that stores `alpha` in plain SQLite, new vault events gated on every member, and an
upstream change for FROST-signed votes. A long ballot does read better on a big screen,
and when voting ships it will fit the list and detail panes. Nothing about it is desktop
work now.

**17. Side by side.** The app has one active vault and one global wallet lock (tracker,
"Tech debt"). Two windows on two vaults means reworking both for a handful of users.
The dot on the vault name and Mod+Shift+V get to another vault in one step.

**18. Hardware signers.** The tracker's own line is "Hardware members (Keystone, Ledger)
if they gain FROST support" (`docs/tracker.md:331`). A FROST share is not a spending key
a Ledger app knows how to hold, and a round needs nonce commitments and binding to the
exact request. No shipped device does this for RedPallas. There is nothing to design
until one does.

**19. PCZT files.** Three invariants make this a bad fit for the app. First, `alpha`
links `rk` to `ak` and "never leaves the members", so any export has to strip it, and an
export without it can't be signed by the receiver. Second, a PCZT built elsewhere fails
`verify_pczt` unless it follows Zafe's rules: `OvkPolicy::Custom`, change to the internal
address with an empty memo, the exact ZIP 317 fee. Third, a share leaves only for votes
in the log. So a file-based flow would either fail or need a path around the checks.
`zafe interop` in the CLI exists for frost-zec interop and is the right home for it.

**20. Local relay.** A relay must be reachable by every member at any hour. A laptop is
neither reachable nor awake. The docs already link "Run your own server" for people with
a VPS.

---

## 5. D. Platform conventions and feasibility

### 5.1 macOS (designed, not built or tested)

- **Menu bar.** A real menu is expected. Zafe: About, Settings (Cmd+,), Lock Zafe
  (Cmd+L), Quit. File: New payment, Add vault, Export history. Edit: the standard items.
  View: Zoom in, Zoom out, Actual size, Refresh. Vault: the vault list and Manage vaults.
  Window and Help as usual, with Help linking the docs. Flutter's `PlatformMenuBar`
  covers this.
- **Title bar and traffic lights.** A unified title bar with the content running under
  it and the traffic lights inset over the sidebar. The sidebar leaves 28 px at the top.
  The existing window appearance channel follows the theme
  (`core/theme/app_theme_host.dart:151-170`) and needs its native half.
- **Closing.** The red button closes the window and leaves the app running. Clicking the
  Dock icon reopens it. Cmd+Q quits.
- **Touch ID.** `local_auth_darwin` 2.0.5 supports macOS. With `biometricOnly: false`
  (`device_auth.dart:41-45`) it falls back to the account password, and Apple Watch
  unlock works where set up. A Mac with a login password always has a "screen lock", so
  the `noScreenLock` hole does not appear here.
- **Keychain.** `flutter_secure_storage` 11.2.0 defaults to the data protection keychain
  on macOS (`lib/options/macos_options.dart:24`). That needs a signed app with a keychain
  access group entitlement. Unsigned debug builds fail on it, which will be the first
  thing a Mac build hits. The store passes only iOS options today
  (`core/storage/zafe_secure_store.dart:36-40`), so it needs `mOptions` with the same
  "this device only, after first unlock" setting, which also keeps items out of iCloud
  Keychain.
- **Sandbox and entitlements.** I recommend the App Sandbox with: outgoing network,
  user-selected files read and write, the keychain access group, and later the camera.
  The sandbox moves the data directory into the app's container, which separates testnet
  and mainnet by bundle ID for free. Arti inside the sandbox needs only outgoing
  connections. This is untested.
- **Hardened runtime and notarization.** Both are required for a Developer ID app to
  open without warnings. The Rust library must be signed inside the bundle.
- **Universal binary.** Build the Rust library for `aarch64-apple-darwin` and
  `x86_64-apple-darwin` and join them with `lipo`. Flutter builds a universal app by
  default. The SQLCipher build with vendored OpenSSL needs to work for both targets.
- **Backups.** Time Machine copies `~/Library`. The signing state directory must carry
  the "excluded from backup" resource value. See 6.2.

### 5.2 Windows

- **Title bar.** Keep the standard system title bar in v1. A custom one costs snap
  layouts, accessibility and a week. The window title is "Zafe" or "Zafe Testnet".
- **Windows Hello.** `local_auth_windows` 2.0.2 uses `UserConsentVerifier`
  (`windows/local_auth.h:5`). It needs Hello set up, where a PIN counts. A machine with
  only a password reports "not available", which today would mean no gate. See 6.3.
- **Secrets.** `flutter_secure_storage_windows` 4.2.2 keeps an AES-256-GCM key in
  Credential Manager with `CRED_PERSIST_LOCAL_MACHINE` (`windows/..._plugin.cpp:296`) and
  writes each value to `<key>.secure` under Roaming AppData (`:158`, `:494`). The write
  truncates the file in place (`:494`), so a crash mid-write can destroy the identity or
  the vault material. Vizor vendored a fork for exactly this. Zafe should not use the
  plugin on Windows. See 6.1.
- **SmartScreen.** A new signed installer shows a warning until it earns reputation.
  Microsoft's own pages say an EV certificate no longer gives instant reputation and that
  Artifact Signing doesn't either
  (https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation,
  https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options).
  A Store install avoids SmartScreen.
- **Clipboard history and cloud clipboard.** Win+V history and cross-device sync will
  capture a copied backup unless the app adds the opt-out formats
  `ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory` set to 0
  and `CanUploadToCloudClipboard` set to 0
  (https://learn.microsoft.com/en-us/windows/win32/dataxchg/clipboard-formats). That is
  the Windows half of `copySecret`.
- **Screen capture.** `SetWindowDisplayAffinity` with `WDA_EXCLUDEFROMCAPTURE` removes
  the window from captures on Windows 10 2004 and later, and older versions show it
  black. Microsoft says it is not a security feature
  (https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity).
  It still stops the common accident, a screen share.
- **MSIX or installer.** MSIX gives package identity: full notification features, clean
  uninstall, protocol registration, https link activation and Store delivery. It also
  redirects AppData writes into the package's own folder and needs a trusted signature
  to sideload. A classic per-user installer keeps paths plain and mirrors Vizor's
  Velopack setup. See F.
- **winget.** A manifest in the community repository pointing at the signed installer.
  Cheap once the installer exists. Later.
- **Notifications.** `flutter_local_notifications_windows` 3.1.1 works without MSIX but
  can't cancel or list shown notifications there (`README.md:8`). Zafe can live with
  that. It needs an app user model ID and a GUID, different for testnet.
- **ARM64.** Vizor ships x64 and arm64. Start with x64, which runs on ARM under
  emulation. Proving speed under emulation would need a measurement.

### 5.3 Linux

- **GTK.** The Flutter runner is GTK 3. Use the system header bar on GNOME and a plain
  title bar elsewhere, which is the template's behaviour. The window class and the
  desktop file name must match the application ID or the dock shows a generic icon.
- **Wayland and X11.** Both work. On X11 any program in the session can read keystrokes
  and capture any window, so the app password and capture protection are weaker there.
  On Wayland, capture goes through a portal that asks the user. Global shortcuts and
  window positioning are restricted on Wayland, and I use neither.
- **Secret storage.** `flutter_secure_storage_linux` 3.0.3 uses libsecret. Machines
  without a Secret Service exist: minimal window managers, some remote sessions, some
  containers. A locked or missing default collection throws
  (`linux/include/Secret.hpp:229-283`). Vizor needed a "keyring coordinator" and a base64
  codec because gnome-keyring corrupts backslash escapes. KWallet's Secret Service
  doesn't work from inside Flatpak
  (https://bugs.kde.org/show_bug.cgi?id=466197). And any program in the session can read
  an unlocked keyring. I recommend not using the keyring at all on Linux. See 6.1.
- **OS authentication.** There is none in the plugin set. `local_auth` has no Linux
  implementation. polkit could ask for the user's password, but it needs an installed
  policy file, which rules out AppImage and Flatpak. The app password is the gate.
- **Notifications.** `flutter_local_notifications_linux` 8.0.2 talks to
  `org.freedesktop.Notifications` over D-Bus. Clicks reach the app only while it runs,
  which fits the keep-running design.
- **Tray.** KDE, Xfce, Cinnamon and most others host StatusNotifierItem icons. GNOME
  needs an extension. Zafe detects a host over D-Bus and minimises when there is none.
- **Packaging.** AppImage, Flatpak, deb. See F.
- **Dependencies.** GTK 3 and libsecret only if the keyring were used. Without it and
  without the camera, the list is GTK 3 and the usual Mesa stack. That is a real
  packaging gain from the choices above.

### 5.4 Plugin support matrix

Versions are the resolved ones in `app/pubspec.lock`. Platform lists come from each
plugin's `pubspec.yaml` in the pub cache.

| Plugin, pinned | macOS | Windows | Linux | Gap and fallback |
|---|---|---|---|---|
| `app_links` 7.2.2 | Yes | Yes. Registry and instance forwarding are the app's job. | Yes, via `app_links_linux` 1.0.4 and a desktop file | https links open the app only on macOS with associated domains. Elsewhere the join page's "Open in Zafe" button uses `zafe://`. |
| `file_picker` 13.1.0 | Yes, `file_picker_darwin` 2.3.2 | Yes | Yes, `file_picker_linux` 2.0.2 over the desktop portal | A window manager without a portal has no dialog. Fallback: a typed path field. |
| `firebase_core` 5.0.0 | Yes | Yes | No | Not used on desktop. |
| `firebase_messaging` 17.0.0 | Yes, APNs | No | No | No push on desktop. The app watches the relay itself. `_registerPush` already survives a missing Firebase (`vault_watch.dart:130-134`), but the plugin should not be registered on desktop at all. |
| `flutter_local_notifications` 22.3.2 | Yes | Yes, `_windows` 3.1.1. No cancel or list without MSIX. | Yes, `_linux` 8.0.2. No scheduling. | `notificationsEnabled()` and `requestNotifications()` only ask the Android implementation and return true elsewhere (`vault_watch.dart:83-98`). macOS needs its own permission request. |
| `flutter_secure_storage` 11.2.0 | Yes, `_darwin` 0.4.3, data protection keychain | Yes, `_windows` 4.2.2, but non-atomic files in Roaming AppData | Yes, `_linux` 3.0.3, libsecret | Use the plugin on macOS only. Windows and Linux use Zafe's own sealed store (6.1). |
| `in_app_update` 5.0.0 | No | No | No | Android only. `AppUpdateNotifier` already returns idle elsewhere (`services/app_update.dart:42`). Desktop gets its own updater behind the same "Update ready" card (F). |
| `local_auth` 3.0.2 | Yes, `_darwin` 2.0.5 | Yes, `_windows` 2.0.2, needs Hello | No | App password on Linux and on Windows without Hello (6.3). |
| `mobile_scanner` 7.4.2 | Yes | No | No | No camera in v1 on any desktop. QR images decode in Rust. |
| `permission_handler` 12.0.3 | No | Yes, `_windows` 0.2.2 | No | The app only calls `openAppSettings()`. On desktop that button opens the OS notification settings by URL, or is hidden. |
| `share_plus` 13.3.1 | Yes, share picker | Yes, on Windows 10 1809 and later | Text goes to `mailto:`, files throw | Don't use it on desktop. Save dialog and Copy instead. |
| `url_launcher` 6.3.3 | Yes | Yes | Yes | None. |
| `workmanager` 0.10.10 | Yes, but only while the app runs | No | No | Not used on desktop. Both calls are already guarded by `Platform.isAndroid` (`vault_watch.dart:103`, `:117`). |
| `path_provider` 2.1.6 | Yes | Yes. Support dir is Roaming AppData. | Yes. `$XDG_DATA_HOME/<app id>` | Zafe must choose its own local, non-roaming directory on Windows (6.2). |
| `shared_preferences` 2.5.6 | Yes | Yes, a JSON file in Roaming AppData | Yes, a JSON file | Preferences hold only settings and endpoints. Roaming is acceptable for those. |
| `pretty_qr_code`, `flutter_svg`, `go_router`, `flutter_riverpod` | Pure Dart | Pure Dart | Pure Dart | None. |
| `flutter_rust_bridge` 2.11.1 with cargokit | Supported by cargokit | Supported | Supported | Unproven for this crate: SQLCipher with vendored OpenSSL needs perl and make on each build host, and arti must build for each target. Budget time here. |

New dependencies desktop would add: a window plugin for size, minimum size and
close-to-hide, a tray plugin, a drop plugin, and an updater per OS. Each is a supply
chain addition to a wallet and deserves a source read before it goes in.

### 5.5 Android-only method channels

`grep "MethodChannel(" app/lib` finds ten uses across nine channel names.

| Channel and caller | Android today | macOS | Windows | Linux |
|---|---|---|---|---|
| `xyz.zafe/secure_screen`, `core/platform/secure_screen.dart:10` | `FLAG_SECURE` | `NSWindow.sharingType = .none`. Reported not to be honoured by ScreenCaptureKit on recent macOS. I could not confirm from Apple's page, so test on a Mac. | `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` | No equivalent. No-op. The Dart side currently records a missing handler to the crash log each time (`secure_screen.dart:16-18`), so it needs a real no-op. |
| `xyz.zafe/clipboard`, `core/platform/sensitive_clipboard.dart:7` | Marks the clip sensitive, clears if unchanged | Write with the `org.nspasteboard.ConcealedType` marker and "current host only" so Universal Clipboard skips it. From memory, confirm on a Mac. | Add the three opt-out formats (5.2) | Add the `x-kde-passwordManagerHint` type for Klipper. From memory. The Dart fallback clear after 60 s already works everywhere (`:26-31`). |
| `xyz.zafe/device_auth`, `core/security/device_auth.dart:48` | Strong biometric or device credential | Not used. `LocalDeviceAuthenticator` through `local_auth` | Not used. `local_auth` plus the password fallback | Not used. App password. |
| `xyz.zafe/privacy`, `core/security/app_lock_gate.dart:37` | Reports whether the activity is top resumed, for the cover | Not needed. No cover on focus loss. | Same | Same. The desktop rule replaces `privacyCoverFor`: cover only while locked. |
| `xyz.zafe/system_settings`, `core/platform/system_settings.dart:3` | Opens the security settings to set a screen lock | Not needed, a Mac login has a password | Open `ms-settings:signinoptions` to set up Hello | Not applicable. The password step replaces it. |
| `xyz.zafe/payment_feedback`, `core/feedback/payment_feedback.dart:9` | SoundPool sounds and haptic taps | Play the sounds with a small audio call. No haptics. | Same | Same. If sound is not worth a dependency in v1, hide the "Payment sounds" row. A switch that does nothing is worse than no switch. |
| `xyz.zafe/haptics`, `core/feedback/app_haptics.dart:4` | No handler | No-op | No-op | No-op |
| `xyz.zafe/modal_corners`, `services/native_modal_corners.dart:6` | No handler | No-op | No-op | No-op |
| `xyz.zafe/window_appearance`, `core/theme/app_theme_host.dart:151` and `:175` | Sets the night mode | Sets the window's appearance to match the theme. The Dart half exists. | Set the title bar to dark or light with the DWM immersive dark mode attribute | GTK follows the system. Optional. |

---

## 6. E. Security UX on desktop

### 6.1 Secrets at rest

What has to be stored: per vault the identity seeds, the invite, the vault material and a
create token, plus the recovery identity during a seat recovery
(`core/storage/zafe_secure_store.dart`). The wallet key and the nonce key derive from the
identity seeds, so everything hangs on those.

| OS | Recommended store | Why |
|---|---|---|
| macOS | Keychain through `flutter_secure_storage`, data protection keychain, this device only | Keychain items belong to the app's code signature. Other apps can't read them without a prompt. |
| Windows | Zafe's own sealed file, written with `zafe_core::durable`, in Local AppData. Its key is wrapped by DPAPI for the user, or derived from the app password. | The plugin's files are non-atomic and roam. DPAPI ties the key to the Windows account. |
| Linux | Zafe's own sealed file in the state directory, key derived from the app password with Argon2id. No keyring. | The keyring is missing on some machines, broken in several known ways, and readable by every program in the session when unlocked. |

The sealed file is one format for Windows and Linux: XChaCha20-Poly1305, a versioned
header as for every other Zafe format, written through `durable` with temp file, fsync
and rename. The core already has all of these pieces for nonce files. It would add one
constant to `zafe_proto::version`.

On Windows, DPAPI or Credential Manager protects against another Windows account and
against a stolen disk only if the disk is encrypted or the account password is strong.
It does not protect against a program running as the user. Neither does the Linux
keyring. Only the macOS keychain and a password-derived key raise that bar, and a
keylogger lowers it again. I would write the docs with that honesty and without
adjectives.

Vizor wraps secrets with PBKDF2-SHA256 at 100,000 rounds. Zafe should use Argon2id. A
memory-hard function matters more than usual here because an attacker with the file can
guess offline with no rate limit.

### 6.2 Where the files live, and what copies them

The nonce and pool files must never come back from an older copy. A restored nonce that
was already used can be asked to sign again, and two signatures under one nonce with
different co-signers or commitments leak information about the share. AGENTS.md handles
this on phones by excluding the directory from backups and by logging `PoolReset` on a
restore. On desktop there are more ways for old state to return.

| What copies or rolls back the state | Can Zafe prevent it | What to do |
|---|---|---|
| Windows roaming profiles | Yes | Keep all vault state in Local AppData, never Roaming. Change `ZafePaths` to pick the directory per OS. |
| OneDrive folder backup | Not affected | It covers Desktop, Documents and Pictures, not AppData. Keep nothing in Documents. |
| Windows File History | Mostly not affected | It covers libraries by default. Local AppData is outside them. |
| macOS Time Machine | Yes | Set the "excluded from backup" resource value on the signing directory, as the iOS note in AGENTS.md already plans. |
| macOS Migration Assistant | Partly | It honours the same exclusion for the files, but the keychain may migrate. Then the identity arrives and the nonces don't, which is the restore case, and it should log `PoolReset`. |
| Linux home backups (Deja Dup, rsync, borg) | No | Use `$XDG_STATE_HOME/<app id>`, add a `CACHEDIR.TAG` for tools that honour it, and disclose. |
| Disk images, VM snapshots, btrfs or ZFS snapshots | No | Detect and disclose. |
| A copy of the data folder to another machine | Detectable | Store the machine's ID in the state. A mismatch is treated as a restore. |

Detection, which needs a core review before anyone builds it: at start, compare the local
pool and nonce files against the vault log. If the log already shows a commitment as used
or assigned and the local file still holds its nonce, the local state is older than the
log. Treat that exactly like a restore: drop those nonces and log `PoolReset`. This uses
the mechanism that exists for restored phones and adds no new protocol. Whether replay
gives enough information to do this for interactive rounds as well as one-tap pools is a
question for whoever owns `node.rs`. I flag it and do not claim it.

The docs line for people: "Don't bring Zafe back from a disk backup or a VM snapshot.
Restore it with your backup file and words."

### 6.3 The gate: OS authentication or an app password

Today's rule on phones is that a device with no screen lock may still approve, with a
note in Settings (`settings_screen.dart:318-395`). On a desktop I would not carry that
over. A desktop sits unlocked on a desk, gets shared, and has no habit of locking in a
pocket. My rule for desktop: a key share exists on the computer only behind OS
authentication or an app password.

| Machine | Gate |
|---|---|
| Mac | Touch ID, Apple Watch or the login password through `local_auth`. Always available. |
| Windows with Hello (face, fingerprint or PIN) | Hello through `local_auth` |
| Windows without Hello | App password. The step offers "Set up Windows Hello" as the other choice and opens `ms-settings:signinoptions`. |
| Linux | App password |

**Setting the password.** One step, shown before the first vault's keys exist, titled
"Protect Zafe on this computer".

```
+--------------------------------------------------+
|  Protect Zafe on this computer                   |
|                                                  |
|  Password                                        |
|  [ ................................ ] (show)     |
|  Again                                           |
|  [ ................................ ]            |
|  At least 10 characters.                         |
|                                                  |
|  Zafe asks for it when it opens and before you   |
|  approve. If you forget it, restore from your    |
|  backup or ask your co-signers to move your      |
|  seat.                                           |
|                                                  |
|                             [ Set password ]     |
+--------------------------------------------------+
```

- One rule, length. No character classes. Any characters are allowed. Vizor restricts to
  ASCII and restores the keyboard layout afterwards, because a password typed in one
  layout can't be typed in another. I would allow anything and show a Caps Lock hint and
  the show toggle, which catches the same mistakes without telling people what a password
  may contain.
- The last sentence matters. A forgotten password is not a dead end, because the backup
  file and the seat move both exist. In a 2-of-2 with no backup it is one, which is
  already true of a lost phone and is what the backup prompt is for.
- No password hint, no recovery question, no reset. Each of those is a second, weaker
  password.

**Unlocking.** The lock screen shows the title, a password field with focus, and Unlock.
Enter submits. A wrong password shows "Wrong password" in the destructive colour under
the field. After five wrong tries the field waits, doubling from 5 seconds. That slows a
person at the keyboard. It does nothing against someone who copied the file, which is
why length is the one rule.

**Before approving.** `confirmUnlock` asks for the password again with the same reason
text the OS prompt would show, in an `showAppConfirm`-shaped dialog with one field. I
considered a "don't ask again for 5 minutes" grace period and rejected it. An approval
can't be withdrawn, and typing a password a few times a week is the right cost.

**Changing it.** Settings, This computer, Password. Old, new, again. Changing re-wraps
the store's key and does not re-encrypt the wallet DB, whose key derives from the
identity.

**What the password protects.** On Linux, and on Windows when chosen, the store's key is
never on disk. Zafe needs the password once per process start, to open the store. After
that the key stays in memory until Zafe quits, and the lock is a UI gate that asks for
the password again and compares. That is the phone's model too, and it is what lets a
locked Zafe keep watching the relay. So the password protects a copied file, a backup of
the home folder and another account on the machine. It does not protect against a
program that can read Zafe's memory while it runs.

### 6.4 App lock and auto-lock

The phone locks by time spent in the background (`lockOnResume`, `app_lock.dart:34-45`). A desktop app
is rarely "in the background" in that sense. It sits open behind other windows all day.
Desktop rules:

- Lock when the OS session locks, the machine sleeps, or the user switches away. Always,
  whatever the setting.
- Lock after a period with no keyboard or pointer input in Zafe. Options: After 1 minute,
  After 5 minutes, After 15 minutes, Off. Default 5 minutes. "Immediately" has no
  sensible desktop meaning, so the desktop menu leaves it out.
- Lock on launch when a vault exists, as today (`lockOnLaunch`).
- Lock from the sidebar button, the menu and Mod+L.
- `weakenedBy` keeps its rule that loosening the setting needs an unlock first.
- No privacy cover on focus loss. The cover shows only while locked. People must be able
  to read an address in Zafe while typing in another window.
- Hidden in the tray, Zafe locks on the same idle timer. It keeps watching the relay
  while locked, as the phone's background checks do, and notifications still arrive.

A running send is not interrupted by a lock. The lock is a UI gate over a process that
keeps working, as on the phone. The update flow already waits for sends
(`home_screen.dart:341-364`), and Quit should ask during one.

### 6.5 Clipboard

- `copySecret` gets its native halves per OS (5.5). The 60 second clear stays.
- On desktop, saving a file beats copying. The backup screen's primary action becomes
  "Save backup file...", and "Copy as text" stays as the second choice for people who
  keep it in a password manager.
- Clipboard managers exist on every desktop and most ignore the opt-out hints. The
  countdown line under a copied secret (`ClipboardCountdown`) is honest about the 60
  seconds. On desktop it should also say it once, where it applies, "Clipboard history
  tools may keep a copy."
- Zafe reads the clipboard only when the person presses Paste or Mod+V. It never reads
  it on focus. That is the current behaviour and it should stay.
- Address-swapping malware replaces a copied address with the attacker's. Zafe can't see
  that happen. What it can do is already designed: the Send table and the review show
  the full address in groups, so a member can compare it against the source. A second
  signer on a different device is the real control, and it is the product.

### 6.6 Screen capture and screen sharing

Screen sharing in a meeting is the desktop's own risk. A treasurer shares a screen on a
DAO call with Zafe open in another window.

- `SecureScreen` routes keep their list: join, scan screens, setup, export, restore,
  recover, replace signer, viewing key (`app.dart:296-441`).
- Windows excludes those windows from capture. macOS may or may not, depending on the
  capture API. Linux can't.
- Because exclusion is not dependable on two of three systems, secrets on desktop start
  concealed on all three: the 12 words, the backup text, the viewing key and the recovery
  code show as dots with a "Show" button, and hide again when the window loses focus.
  One rule everywhere is easier to explain than three.
- Safety words stay visible. They are meant to be read aloud and are not secret after
  the commitments.
- "Hide amounts" already exists for balances. Mention it in the docs next to screen
  sharing. No new "presentation mode".
- I would not promise "screenshots are blocked" anywhere in the desktop UI or docs.

### 6.7 Single instance

Two Zafe processes on one data directory would race the wallet DB, the nonce files and
the sequence counter. A nonce claimed by rename tolerates two processes
(`FileNonceStore::take`), but `SeqCounter` and the keygen lock are per process.

- The real guard is an OS file lock on a `zafe.lock` in the data directory, taken in Rust
  before anything opens. If it is held, the second process forwards its link and exits.
- The runner adds the polite part. Windows: `SendAppLinkToInstance()` from `app_links`
  in `wWinMain`, which also forwards deep links. Linux: the GTK application must be
  unique. The Flutter template uses the non-unique flag, so this is a change to make,
  and Vizor uses D-Bus plus a lock file. macOS: one instance per bundle by default.
- A second launch brings the first window forward, including from the tray.
- If the lock is held and no window answers, say "Zafe is already running." with a Quit
  button. No "open anyway".
- Testnet and mainnet have different data directories and lock names and run side by
  side.
- A home directory on a network file system shared by two machines defeats file locks.
  Local state directories avoid it on Windows. On Linux with NFS homes the machine ID
  check from 6.2 catches the second machine.

### 6.8 Shared and managed computers

- Each OS account has its own Zafe data. Two people sharing one OS account share one
  Zafe, with the app password as the only separation. The docs should say that a seat
  belongs to one person on one account.
- "Remove from this computer" deletes the share, the wallet DB, the log copy and the
  signing directory (`ZafePaths.deleteVault`). On desktop it should also say whether a
  backup exists, as the phone confirm does.
- On a managed machine the administrator can read files, install monitoring and capture
  the screen. An EDR agent may upload memory dumps. Nothing in the app can change this.
  One sentence in the docs: "Use a computer you control. Your employer's IT can see what
  a work computer does."
- A public or borrowed computer: don't. The docs say it once.
- Remote desktop sessions: the session lock rule covers disconnects on Windows. Hello is
  often unavailable over RDP, so those users land on the app password.

### 6.9 Malware, said plainly

A desktop wallet's weak point is the desktop. The copy should say what is true and stop.

What the threshold does for you: one infected computer can't spend alone. It needs t
signers.

What it doesn't do: malware on your computer can sign what you approve, show you a
different payment than the one it signs, and read your key share once you unlock. The
"Checked on this computer" line is computed by the same machine, so it protects against
a lying co-signer or relay and not against a compromised computer.

So the advice that follows is about the group, not the app: keep at least one signer of
every payment on a different kind of device, such as a phone. For a 2-of-3 that means
not all three on laptops. This belongs on the "How it's protected" page as a fifth fact
on desktop, in one or two sentences, with no warning styling. The warning budget in
`docs/onboarding.md` is four items and this should not become a fifth.

I would also add nothing that looks like antivirus: no "secure environment" checks, no
jailbreak-style detection, no green shields. They can't deliver, and they teach people
to trust a badge.

---

## 7. F. Distribution and updates

### 7.1 What a non-technical member should experience

Someone sends them an invite link. The page at `zafe.cash/join` knows their system,
offers one download, and after install the "Open in Zafe" button carries the invite in.
They never see a hash. Verification should be something the OS does for them, through a
signature it already trusts, and something a careful member can do by hand from the same
page.

### 7.2 Per OS

**macOS.** A signed and notarized DMG with a universal app, dragged to Applications.
Gatekeeper shows the developer name and no warning. Updates through Sparkle 2, which
checks an EdDSA signature on each update against a key in the app. This is Vizor's path
and the standard one. It needs an Apple Developer Program membership for a Developer ID
certificate. The memory notes say the App Store needs an organisation account for wallet
apps. Developer ID distribution outside the store has no such rule, but the developer
name shown to users is the account holder's legal name. If the account is an individual,
that is a person's name on a public wallet. See the open questions.

**Windows.** Two workable routes.

- A signed per-user installer with its own updater, as Vizor does with Velopack. No
  administrator rights, plain paths, the release process stays in GitHub Actions like
  the Android sideload build. The first weeks of each new certificate show a SmartScreen
  warning.
- The Microsoft Store with MSIX. No SmartScreen, updates handled by the Store, signing
  by the Store. It adds a review step and MSIX path redirection.

I recommend the signed installer first and the Store as a second channel later, because
the installer route is the one Vizor has already proven with the same stack and it keeps
testnet and mainnet releases on the same pipeline. The certificate is the hard part. An
Authenticode certificate also shows a legal name, and Microsoft's Artifact Signing has
eligibility rules by country and by organisation history that I could not settle from
their pages (https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options).
Shipping unsigned is not an option for a wallet. It trains members to click through the
very warning that would stop a fake Zafe.

**Linux.** An AppImage and a `.deb` on GitHub Releases, each with a detached signature
and a `SHA256SUMS` file. The app checks the release feed and shows the update card,
which opens the download page. AppImage needs no install and runs on most distributions.
The `.deb` gives Ubuntu and Debian users a menu entry and the URL scheme registration.
Flatpak on Flathub is the friendliest for non-technical people, with a software centre
entry and automatic updates, and my choice to skip the keyring removes its main
technical obstacle. But Flathub expects builds from source on its own infrastructure,
and a Flutter plus Rust offline build there is a known time sink. Later.

An AppImage can't register `zafe://` by itself. On first run Zafe should offer once to
add itself to the applications menu, which writes a desktop file with the scheme.

### 7.3 Verifying by hand

The download page shows, per file, the SHA-256 and the name the OS should display as the
signer. One short "How to check" section per OS: right-click, Properties, Digital
Signatures on Windows. `spctl` or the Gatekeeper dialog on macOS. The signature file and
one command on Linux. The signing keys' fingerprints also go in the repo's README, so
the page and the repo have to agree.

### 7.4 Updates

- Check at launch, on unlock and every 6 hours, as the Android updater does
  (`services/app_update.dart:11`).
- Download in the background, verify the signature against a key pinned in the app,
  install on restart. Never restart by itself.
- The UI is the existing notice card: "Update ready. Restart Zafe to finish updating",
  or "Restarts after the payment is sent" during a send (`home_screen.dart:341-364`).
- The existing "Update Zafe" card for vaults whose other members run a newer version
  (`home_screen.dart:329-340`) stays and now has a button that starts the update.
- Release classes carry over (`docs/releasing.md`, "Release class"). An essential
  release shows the card with warning styling and blocks new proposals until installed,
  which matches the phone's immediate update. It never blocks approving or sending a
  payment already in flight, and never blocks Keep my seat.
- No update prompts as dialogs, no "what's new" screens.
- The update channel is the largest supply chain risk the desktop adds. Signing keys
  live in protected CI environments with required reviewers, as the mainnet relay deploy
  already does. The updater's own code deserves the same source read as any new plugin.
- The relay must be promoted before a desktop build that needs it, as for the phone.

### 7.5 Keeping testnet and mainnet apart

The Android builds are already two apps. Desktop needs the same on every axis.

| Axis | Mainnet | Testnet |
|---|---|---|
| Display name, window title | Zafe | Zafe Testnet |
| macOS bundle ID | `xyz.zafe.zafe` | `xyz.zafe.zafe.testnet` |
| Windows product name and notification app ID | Zafe | Zafe Testnet |
| Linux application ID, desktop file, D-Bus name | `xyz.zafe.zafe` | `xyz.zafe.zafe.testnet` |
| Data directory | Follows the ID or product name on all three (`path_provider_linux` uses the application ID, `path_provider_windows` the product name) | Separate by construction |
| Keychain and sealed store | Under the bundle ID or in the data directory | Separate |
| Single-instance lock | In the data directory | Separate, so both run together |
| URL scheme | `zafe://` | `zafe-testnet://`, already in `invite_link.dart:5` |
| Icon | Seam on verdigris | Same with a TESTNET band |
| Ticker | ZEC | TAZ, already build-time |
| In-app marker | None | A TESTNET tag at the bottom of the sidebar |
| Update feed | Mainnet tags | Testnet tags |
| Download page | `zafe.cash/download` | `testnet.zafe.cash`, already split by host |

The network is compile-time (`core/config/network_config.dart`), so a build can't switch.
A regtest developer build gets a third ID so it never touches either.

The IDs above reuse Android's `xyz.zafe.zafe`. If the Flathub route comes later, its
verification wants an ID under a domain the project controls, which would be
`cash.zafe.*`. Deciding the ID family once, before the first desktop release, avoids a
data migration.

---

## 8. Scope

### 8.1 v1, in build order

1. **Runners and separation.** Windows and Linux runners, macOS runner written but
   unverified. App IDs, names, icons and data directories per network. `ZafePaths` picks
   a local, non-roaming, backup-excluded directory per OS.
2. **Single instance and deep links.** The Rust file lock, instance forwarding,
   `zafe://`, and the join page's "Open in Zafe" button.
3. **Secrets and the gate.** The sealed store on Windows and Linux, the keychain on
   macOS, the "Protect Zafe on this computer" step, the password lock screen, the desktop
   auto-lock rules, no cover on focus loss.
4. **Platform fallbacks.** Save and Copy in place of Share, QR from images in place of
   the camera, native halves for `copySecret` and `SecureScreen`, secrets concealed by
   default, the device word in the copy.
5. **Navigation.** Sidebar and rail, the vault popover, the three breakpoints with the
   effective-width rule, zoom, the macOS menu bar, shortcuts, right-click menus,
   selection.
6. **Payment review layout.** Full addresses, the batch table, actions at the bottom of
   the pane.
7. **List and detail split** for Home and Activity, then Signers and Settings.
8. **Send as one form,** with paste of rows and CSV drop.
9. **Watching without push.** A long poll per vault, OS notifications, the Dock badge on
   macOS, "Keep Zafe running" with a tray icon on Windows and Linux.
10. **Distribution.** Signed installers, the updater behind the existing cards, the
    download page.
11. **Checks.** The size sweep gains desktop sizes with the sidebar, and the docs and
    `check_docs_sync.py` learn the desktop labels.

If v1 has to shrink, items 7 and 8 can ship after the first release. Items 1 to 4 and 9
can't. Without them the build is unsafe or silently useless.

### 8.2 Later

- Address book, local first.
- Activity filter and search.
- Loopback http for a local Zcash node.
- Start at login.
- Webcam scanning.
- Flatpak, Microsoft Store, winget, Mac App Store.
- Blank recovery sheet to print.
- Watch-only vault for accountants.
- Reports beyond the CSV.
- Coinholder voting, when upstream allows.
- Windows ARM64 native build.
- Sleep inhibition while a payment collects signatures and proves.

### 8.3 Never, with reasons

- **Hardware wallets as signers,** until a device supports FROST for RedPallas. Nothing
  to connect to.
- **PCZT import or export in the app.** `alpha` must not leave the members, outside
  PCZTs fail the member checks, and shares leave only for logged votes. The CLI serves
  interop.
- **A bundled relay.** A relay has to be reachable and awake.
- **Printing or saving the 12 words.** Printers and files are where secrets leak.
- **Multiple windows on different vaults.** One wallet lock and one active vault. The
  popover covers the need.
- **Balance in the tray or menu bar.** A treasury balance in the corner of every screen
  share.
- **Shortcuts that approve, send or reject.** A signature needs a deliberate act.
- **A grace period after unlock for approvals.** Approvals can't be withdrawn.
- **"Secure environment" checks or malware scanners.** They can't keep the promise.
- **Fixed window sizes.** They fail on common laptops and break the resize rule.
- **Telemetry or crash reporting,** on desktop as on mobile (`scripts/check-no-telemetry.sh`).
- **Restoring a phone's backup onto the desktop to run both.** Two devices on one share
  would share nonce pools. The tracker's decision is restore, then Remove. Whether a
  person can hold two seats, or link devices some other way, belongs to the linking
  design.

---

## 9. Open questions, each with my recommended answer

1. **May a desktop hold a share with no gate at all, as a phone without a screen lock
   can?** Recommended: no. Require OS authentication or an app password before the first
   share exists.
2. **Linux secrets: keyring or app password?** Recommended: app password only, with
   Argon2id. It removes a class of bugs and a dependency and gives real protection for
   the file.
3. **Windows without Hello: block, or app password?** Recommended: app password, with
   "Set up Windows Hello" offered beside it.
4. **Should Windows users be able to choose the app password even with Hello?**
   Recommended: yes, as a choice in Settings, This computer, Password. Not asked during
   setup.
5. **How does a desktop-only member get notified?** Recommended: Zafe keeps running
   after its window closes. On by default on macOS, where that is normal, and asked once
   on Windows and Linux.
6. **Split view in v1 or after?** Recommended: in v1 for Home and Activity. It is the
   reason to open Zafe on a big screen. Signers and Settings can follow.
7. **Camera on desktop?** Recommended: not in v1. Paste, drop and choose an image.
8. **Do co-signer strings say "phone" or "device"?** Recommended: "device" for other
   people's hardware on every platform, phone included, and "this phone" or "this
   computer" for your own.
9. **Who is the named publisher on the certificates?** An Apple Developer ID and a
   Windows certificate both show a legal name. Recommended: a company or other legal
   entity, decided before any desktop release. An individual's name on a public wallet
   conflicts with the repo's own privacy care.
10. **Windows channel: own installer or the Store?** Recommended: signed installer with
    updater first, Store later.
11. **Linux channel?** Recommended: AppImage and `.deb` with signatures first, Flathub
    later.
12. **Which ID family, `xyz.zafe.zafe` or `cash.zafe.*`?** Recommended: decide now.
    `xyz.zafe.zafe` matches Android. `cash.zafe.*` matches the domain and Flathub's
    verification. I lean to matching Android unless Flathub is a firm goal.
13. **macOS sandbox on or off?** Recommended: on, with four entitlements. It needs a Mac
    to confirm that arti, SQLCipher and the keychain work inside it.
14. **Can the core detect signing state that is older than the log?** This decides how
    much of 6.2 is prevention and how much is a sentence in the docs. Recommended: have
    the owner of `node.rs` review it before the first desktop build holds real funds.
15. **Does an essential update block new proposals on desktop?** Recommended: yes for
    new proposals, never for approving, sending or keeping a seat.
16. **Payment sounds on desktop?** Recommended: keep the switch only if the sounds ship.
    Otherwise hide the row in v1.
17. **Is a phone plus a desktop for one person one seat or two?** Not mine to answer.
    The layout works for both. The security section assumes one share lives on one
    device.
18. **Should the phone review gain the Expires row I drew for desktop?** Recommended:
    yes, so the two reviews never differ in facts.

## Sources fetched for this report

- https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity
- https://learn.microsoft.com/en-us/windows/win32/dataxchg/clipboard-formats
- https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation (via search)
- https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options (via search)
- https://raw.githubusercontent.com/flutter/flutter/master/engine/src/flutter/shell/platform/windows/settings_plugin.cc
- https://raw.githubusercontent.com/flutter/flutter/master/engine/src/flutter/shell/platform/linux/fl_settings_handler.cc
- https://raw.githubusercontent.com/flutter/flutter/master/engine/src/flutter/shell/platform/darwin/macos/framework/Source/FlutterEngine.mm
- https://raw.githubusercontent.com/llfbandit/app_links/main/doc/README_windows.md
- https://docs.flatpak.org/en/latest/sandbox-permissions.html
- https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Secret.html (via search)
- https://bugs.kde.org/show_bug.cgi?id=466197 (via search)

Not confirmed from a primary source. These come from memory or from a search summary
and need a check before anyone builds on them:

- macOS `sharingType` behaviour under ScreenCaptureKit.
- The macOS and KDE clipboard concealment markers, and "current host only" for Universal
  Clipboard.
- What Time Machine, Migration Assistant, Windows File History and OneDrive folder
  backup include by default.
- GNOME having no tray without an extension, and which desktops host tray icons.
- polkit needing an installed policy file.
- Sparkle 2's signature scheme and Velopack's behaviour. Both come from the Vizor
  summary and from memory.
- That a Developer ID or Authenticode certificate shows the account holder's legal name.
- Flathub's source-build expectation and how hard a Flutter plus Rust build is there.
- Microsoft's Artifact Signing eligibility rules.
- The Flutter engine's text scale behaviour at the pinned 3.47.7, as opposed to `master`.
- Everything about macOS behaviour at run time. Nothing was built.
