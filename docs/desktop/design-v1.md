# Zafe desktop: design v1 (rejected look, kept for its state coverage)

**Superseded by [design.md](design.md).** The user rejected this version's look (2026-12-07: "a CRM", "cluttered", "a fusion of phone and desktop"). Its state coverage (§8: every error kind, sync failure, stage, worst-case data, access) and the alert mapping (§7) still list what each desktop screen must handle; build those states in the approved look.

Status 2026-12-07: a design, not built. It replaces the layout part of
[research-desktop-ux.md](research-desktop-ux.md) ("one widget tree, phone layout reflowed"),
which the user overruled after seeing the Linux build: "it should feel like a native desktop
app with its own UX". That document's audit, capability ranking, platform notes and security
sections still stand. Decisions in [../desktop.md](../desktop.md) are unchanged except the
window minimum (open question 1).

Mockups: one HTML page, 79 frames, each in light and dark, built from the app's own fonts,
colour tokens, Patina icons, app icon and illustrations. It was generated in a session
scratchpad (`desktop-design/index.html`; screenshots of three review rounds in
`desktop-design/shots/v1`, `v2`, `v3`), which does not survive a reboot: copy it somewhere
durable if it should be kept (question 12). Frame ids below (`D1`, `F5`, ...) are the ids
printed above each frame in that page. A script checked every frame for content outside the
window, clipped controls and text under 14 px.

## 1. What is wrong today

Screenshots of the running Linux build are frames `Z-home`, `Z-review`, `Z-sheet`, `Z-lock`,
`Z-settings`.

- `app/lib/src/app.dart:71` wraps every page in `AppColumn` (560 px), and `:360` wraps the
  vault shell in it too. `windowArrangement` then measures 560 px, picks the phone
  arrangement and draws the phone tab bar. The sidebar in `desktop_nav.dart` never renders.
- Every screen is a 528 px strip of phone cards in a 1200 px window. Buttons are 50 px,
  fields 60 px, radii 20 px, body text 16 px.
- The payment request hides the address behind "To uregtes .... q72hydf >" and puts Approve
  at the window's bottom edge, 300 px under the content.
- "Do you have your backup?" is a bottom sheet glued to the bottom of the window.
- The password setup puts its button at the window's bottom edge, 350 px under the fields
  (`Z-lock`). The lock screen is reported to do the same with its field (no screenshot).
- Copy still says "Replace a lost phone". A stray green bar sits beside "Synced".

## 2. Direction

**One Zafe desktop design on Windows, Linux and macOS, with each system's own window
frame.** The model is Linear, 1Password 8 and Signal: one product, recognisable everywhere,
that still closes, drags, snaps and takes menus the way the system does.

Why not per-OS styling:

- Flutter draws every pixel. Imitating AppKit, WinUI and libadwaita means three control sets
  that are each slightly wrong, and three sets of screens to test against the protocol rules.
- The audience moves between machines (a DAO treasurer on a Mac, a co-signer on Linux). They
  compare screens on calls: safety words, addresses, the approval timeline. Those must look
  the same.
- Zafe already has an identity (Verdigris, Space Grotesk amounts, Patina icons). The fix is
  desktop density and desktop patterns, not another skin.

What follows the system (frame `A1`):

| | macOS | Windows | Linux |
|---|---|---|---|
| Window frame | Hidden title bar, traffic lights inset in the sidebar's top 48 px | Hidden title bar, caption buttons at the right of the toolbar row | The system header bar (GNOME) or title bar (X11, KDE), untouched |
| Drag region | Toolbar row and sidebar top | Toolbar row | The system bar |
| Menus | System menu bar (`PlatformMenuBar`) | None; commands live in the sidebar, search and context menus | None |
| Close | Hides, keeps running | Asks once: keep running in the tray or quit | Quits (no reliable tray) |
| Unlock | Touch ID or login password | App password | App password |
| Shortcut modifier | Cmd | Ctrl | Ctrl |

No vibrancy, acrylic or blur. Surfaces are opaque: the sidebar in the window colour, the
content on the ground colour, one hairline between. Light and dark follow the system unless
Settings says otherwise.

### Principles

1. **Tables and panes, not cards.** Content sits on one surface with hairlines. A card is
   left for the Needs you list and for dialogs.
2. **Show the whole value.** A window this size never shortens the one thing a signer must
   check. Addresses are full on the review, the composer and Receive.
3. **The action sits with its content.** Decisions are pinned at the bottom of the inspector
   they belong to, never at the window's edge.
4. **Five alert surfaces, one job each** (section 7). No toasts, no bottom sheets.
5. **Nothing needs hover or a shortcut.** Both only add speed.
6. **No key approves, declines or sends.** Those need a click, or focus and Space, then the
   password.
7. **Same words as the phone.** Only the container changes, plus "phone" becomes "device"
   or "this computer".

## 3. Tokens

All colours are existing primitives (`core/theme/primitives.dart`). Nothing is added to the
palette. Frame `A2` shows every token; `A4` is the high-contrast variant.

### Colour roles

| Role | Light | Dark | Use |
|---|---|---|---|
| window | `#F1F5F5` | `#080B0B` | Sidebar, lock screen, art panels |
| ground | `#FFFFFF` | `#111515` | Content pane, inspector |
| base | `#F1F5F5` | `#161B1B` | Wells (address blocks), segmented track, skeletons |
| raised | `#E5EAE9` | `#1E2323` | Secondary button, pills, popover in dark |
| line | `#D9DFDF` | `#1E2323` | Hairlines |
| line strong | `#C9D0CF` | `#353E3D` | Field and outline-button borders |
| text accent / text / secondary | `#090E0E` / `#3C4645` / `#55615F` | `#FFFFFF` / `#C4CCCB` / `#9DA9A7` | Titles and values / body / labels, metadata, placeholders |
| brand | `#00736C` | `#51DDD2` | Primary button, selection, focus ring, "needs you" |
| value | `#835A00` | `#F3BA3C` | Ticker, received money, "Matches", "Sent" |
| warning / error | `#A55115` / `#A82571` | `#FFAE81` / `#E96CAD` | Sync failures / errors and destructive |
| hover / selected row | text accent at 4.5 % / brand at 10 % | white at 5 % / brand at 13 % | Rows, ghost buttons |

Measured contrast (WCAG, computed from the hex values): body 9.8 and 11.3, secondary 6.4 and
7.6, secondary on a hovered row 5.9 and 6.7, on a selected row 5.6 and 5.8, brand text on a
selected row 5.0 and 8.5, value on a selected row 5.3 and 8.0, warning on its strip 5.2 and
9.6, error on its strip 5.8 and 5.7, "Synced" on the sidebar 4.9 and 11.3. The muted grey
(`#7E8987`, 3.6:1 in light) is not used for text on desktop; placeholders use secondary.
Disabled labels are exempt (WCAG 1.4.3).

### Type

Seven roles, bundled weights only, 14 px minimum kept. A desktop set goes back into
`app_typography.dart` (it was removed on 2026-11-16 when no desktop build existed);
`check_typography.py` already allows sizes there.

| Role | Font | Size / line | Use |
|---|---|---|---|
| display | Space Grotesk 500, tabular | 40 / 44 | Balance |
| title | Space Grotesk 500, tabular | 28 / 34 | Payment amount, onboarding titles |
| heading | Space Grotesk 500 | 20 / 28 | Pane headings, safety words (22 / 28) |
| subheading | Space Grotesk 500, tabular | 16 / 24 | Toolbar title, amounts in tables |
| label | DM Sans 500 | 14 / 20 | Buttons, row titles, column heads |
| body | DM Sans 400 | 14 / 20 | Everything else |
| mono | JetBrains Mono 400, 500 | 14 / 22 | Addresses, keys, codes |

12 / 16 DM Sans 500 appears in three non-reading places only: the count badge, the shortcut
keycap and the network tag. It needs an entry in the typography check.

### Metrics (logical px)

| | |
|---|---|
| Sidebar | 232; rail 56 |
| Toolbar row | 48 (macOS, Windows); Linux has the system bar above it |
| Inspector | 360; 320 under 1100; 280 at the minimum |
| Content padding | 32; 24 under 1100; 16 in the narrow arrangement |
| Content width | Tables up to 1120 then centred; forms 400 (onboarding) to 720 (settings) |
| Rows | Table 44, group 36, head 36; sidebar and menu 32 |
| Controls | 32 high, radius 8; decision buttons 40, radius 10; toolbar and inline 28, radius 7 |
| Fields | 32 high (40 in onboarding and dialogs), radius 8, 1 px border, 2 px brand when focused |
| Dialog | 440 wide (stepped tasks 520 to 560), radius 14, padding 24 |
| Popover / menu | Radius 12 / 10, padding 16 / 4, at most 380 wide |
| Card / well | Radius 12 / 10 |
| Spacing | 4, 8, 12, 16, 24, 32, 48 |
| Window | Default 1200x780, minimum 940x560 (question 1) |

### States and cursors

| State | Treatment |
|---|---|
| Hover | Row or ghost control: hover fill. Primary: one brand step darker (light) or lighter (dark). |
| Pressed | Twice the hover fill; primary two steps. |
| Focus (keyboard) | 2 px brand ring with a 2 px gap on controls; an inset 2 px brand frame on a table row (`A3`). Never shown for mouse clicks. |
| Selected | Brand tint, a 2 px brand bar at the row's left edge. |
| Disabled | Raised fill, disabled text, and the reason in words beside it. |
| Busy | Spinner in the button, label in the present tense ("Saving"). |

Cursors: arrow everywhere, including buttons and rows (desktop convention); I-beam in text
fields and over selectable values; the hand only on links that leave the app or open help.
Resize cursors come from the system frame.

## 4. Shell: how pages and the window size themselves

This replaces `AppColumn` on desktop. The phone build is untouched.

- **`DesktopFrame`** sits above the router's navigator (in `MaterialApp.router`'s `builder`).
  It reads the real window `MediaQuery` and draws: the toolbar row (drag region, caption
  buttons on Windows), the sidebar when a vault exists and the app is unlocked, the strip
  under the toolbar, and the content pane where the navigator renders. Because the sidebar
  is outside every route, a pushed page can never cover it.
- **`page()`** on desktop no longer wraps in `AppColumn`. Each route declares a pane role:

  | Role | Layout | Screens |
  |---|---|---|
  | `table` | Full pane, padding 32, content up to 1120 | Home, Activity, Signers (many members), Receive |
  | `split` | Left content plus a fixed inspector | Payment, new payment, Signers |
  | `form` | Section list 200 plus a column up to 760 | Settings and its sub-pages |
  | `onboarding` | Art panel 44 % plus a 400 form | Welcome, create, join, restore, password |
  | `steps` | Full window: title, stepper, two columns, footer | Setup, recover a seat |
  | `centre` | One block up to 480, centred | Lock, backup prompt, check your vault |

- The `StatefulShellRoute` builder returns the branch navigator directly on desktop.
- **Arrangements**, by effective width (window width divided by text scale times zoom):

  | Effective width | Arrangement | Frames |
  |---|---|---|
  | 1100 and up | Sidebar 232, inspector 360 | most |
  | 940 to 1099 | Rail 56 with tooltips, inspector 320, Approvals column folds | `A5`, `E3`, `F8`, `S6` |
  | under 940 (zoom or system text scale only) | Narrow: rail, one column, tables become two-line rows, the inspector becomes a page | `A6` |

  The phone arrangement (bottom tab bar, sheets) is never used on a desktop build.
- **Height.** Every pane scrolls on its own. The inspector's footer and the composer's
  summary stay pinned. At 560 high the review shows amount, address and both buttons without
  scrolling.
- **Zoom.** View > Zoom in, Zoom out, Actual size (Mod plus, minus, 0), 100 % to 200 %,
  multiplied with the system text scale and capped at 2.25. macOS reports text scale 1.0, so
  zoom is its only route to large text.
- Window size and position are remembered per network build.

## 5. Navigation

Frames `D1`, `K1` to `K4`.

**Sidebar**, top to bottom:

1. **Vault switcher.** Emblem, name (wraps to two lines), a dot when another vault needs
   you. Opens a popover (`K1`): every vault with its rule, balance and Needs you count, then
   Add vault and Manage vaults. Right-click a vault: Rename, Back up, Viewing key, Remove
   from this computer.
2. **New payment.** The one global action, as in Safe. Mod+N.
3. **Home** (count of Needs you), **Activity**, **Receive**, **Signers** (dot for seat
   moves and rebuilds).
4. **Settings**, under a rule.
5. **Footer.** The sync status line (one of the labels in section 8.2; opens the status
   popover `K3`), or the sending progress while a payment sends. Lock (Mod+L). The network
   tag on testnet and regtest.

**Toolbar row.** Back and a one-level crumb on pushed pages, the page title, a page menu
where one exists, Search.

**Search (Mod+K, `K2`).** Finds payments by amount, address, Tx ID or message; signers by
name or key; vaults; places and settings by name. Enter opens the result. It contains no
command that signs, sends, declines, cancels or removes. It is justified for an activity log
that grows without bound and for people with several vaults; if cut from v1, the Activity
filter field covers the first case (question 6).

**Shortcuts.**

| Keys | Action |
|---|---|
| Mod+N | New payment |
| Mod+1 to 4 | Home, Activity, Receive, Signers |
| Mod+, | Settings |
| Mod+K | Search |
| Mod+F | Focus the filter on Activity or in a batch |
| Mod+R, F5 | Check now |
| Mod+L | Lock |
| Mod+plus, minus, 0 | Zoom |
| F6 | Next region: sidebar, content, inspector |
| Up, Down, Enter | Move in a table or menu, open the row |
| Escape | Close the popover, menu or dialog (safe answer); else back |
| Mod+C | Copy the selection, or the focused row's main value |
| Mod+V | Paste into the page's main field, text or a QR image |
| Mod+Q, Alt+F4 | Quit; asks while a payment is sending |

Never bound: Approve, Decline, Send now, Collect signatures, Cancel payment, Keep my seat,
Stop helping, Remove, Move.

**Context menus** (`K4`), built on `AppMenu`: a payment row (Open, Copy amount, Copy
address, Copy Tx ID, Open in explorer), an address (Copy address), a signer (Copy key,
Rename), a vault (above), text fields (the system's). Copy only; nothing destructive.

**Selection and copy.** Values on detail pages are selectable. A copied amount is the plain
decimal with no ticker; a copied address has no spaces. Hidden amounts and secrets (backup
words, viewing key, recovery code, backup text) are not selectable and copy only through
their buttons, with the 60 s clipboard clear.

**Drop targets.** A CSV on Home or the composer; a backup file on Welcome or Restore; a QR
image on Join, the composer, Replace a lost device, Recover, the server picker; a `zafe://`,
`zafe.cash/join#`, `zafe.cash/move#` or `zcash:` link anywhere. A drop only fills a field or
opens a review. Needs a plugin such as `desktop_drop` (not a dependency today).

**macOS menu bar.** Zafe: About, Settings, Lock, Quit. File: New payment, Export history,
Close window. Edit: the standard items. View: Zoom in, Zoom out, Actual size, Check now.
Vault: one item per vault, Add vault, Manage vaults. Window and Help: standard, with Help
opening the docs.

## 6. Screens

Each screen lists its layout, its exact copy where it differs from the phone, and a state
matrix. "As phone" means the string in `app/lib` is used unchanged apart from the device
word. Section 8 has the matrices that cut across screens.

### 6.1 Welcome, create, join (`B1` to `B4`)

No sidebar until a vault exists. Art panel left (`welcome_vault`, `create_stones`,
`join_doorway`, the phone's own SVGs), a 400 px form right, the button directly under the
form, back at top left, the gear (Zcash server, Tor) at top right.

- "I'm already in a vault" opens a popover on the link (`B1b`): "Do you have your backup?",
  "Without one, your co-signers can move your seat to this computer.", **Yes, restore it**,
  **No, ask my co-signers**.
- Create: More options is always open. Approval window is the app's four choices (1, 3, 7,
  14 days). Server opens the picker page (`J3`).
- Join: no camera. **Paste**, **Choose image...**, "or drop a QR image here". The field
  shows what the invite is for ("Ops fund · 2 of 3 · relay.zafe.cash").
- Before the first key share exists on Windows and Linux: "Protect Zafe on this computer"
  (`B2`), as built, with the fields under the title and the button under the fields.

| State | Shows | Frame |
|---|---|---|
| First run | Welcome | `B1` |
| Opened by an invite link | Join, filled, with "Opened from a link. Join only if you expected this invite. You'll compare safety words with every member first." | `B4` |
| Bad invite | Under the field: "This doesn't look like a Zafe invite." | `B4` note |
| Expired invite | "This invite expired. Ask the vault's creator to share it again." | `B9` |
| Private server | "This server is private: it needs its create token. Ask whoever runs it." with **Pick another server** | `B9` |
| Server unreachable, Tor connecting or failed | The error sentence under the button, button stays | `L6` |
| n-of-n rule | The warning line "Payments need every member to sign..." in the warning colour | `B3` |
| Passwords differ, too short | Under the field; button disabled | `B2` |
| Payment link with no vault | One-off notice on Welcome: "No vault yet" | `L6` |
| Long vault or member name | Field scrolls; names wrap wherever they are shown later | `K1`, `G4` |

### 6.2 Setup ceremony (`B5` to `B9`)

A full-window stepper: **Invite members**, **Compare safety words**, **Create keys**. Two
columns (the task left, members right), actions in a footer: the destructive one left, the
primary right.

- Step 1: QR, the link in a well, **Copy link**, **Save QR image...**, "Send it only to your
  co-signers, over a channel you trust. Anyone with it can join, for 3 days."
- Step 2: the four words at 22 px in four wells. **They match** (40 px), **They don't
  match**. Neither takes Enter.
- Step 3: the `key_shards` art, "Creating your vault keys...", "Waiting for A and B. You can
  close Zafe. It tells you when the vault is ready." On Linux the last two sentences are
  "Keep Zafe open until the vault is ready." (no tray).
- Then "Vault keys ready · Your share is on this computer." and the backup prompt (`B8`).

| State | Shows | Frame |
|---|---|---|
| Waiting for members | Members list with "Waiting..." | `B5` |
| Server unreachable while waiting | "Can't reach the server. Retrying..." in the warning colour | `B9` |
| Setup gone (creator) | "This setup is no longer on the server." **Leave setup** | `B9` |
| Setup gone (member) | "The creator cancelled this setup. Ask them for a new invite." | `B9` |
| Words not ready | "Waiting for 1 member." / "Waiting for 2 members.", button disabled | `B9` |
| They match failed | "Couldn't start. Try again." | `B9` |
| Safety check changed | The error text and **Abandon setup** | `B9` |
| Keys stalled (`keygenIncomplete`) | "Key generation stopped: some members never took part. Ask them to open Zafe, then try again together." | `B9` |
| Cancel, leave, abandon | Confirms | `L2` |
| Locked or closed mid-setup | Continues; returns to the same step | `B9`, `L9` |

### 6.3 Restore and recover a seat (`B10` to `B12`)

- Restore: "Restoring moves your seat to this device. Remove the vault from the old one." A
  drop zone, **Choose backup file...**, **Paste backup text**, then the words field. Busy:
  "Decrypting...".
- Recover: the stepper **Send code**, **Co-signers approve**, **Check and save**. Left: the
  code as QR and text, **Copy code**, **Save QR image...**, the Vault link field. Right: the
  stage line with progress, then one row per co-signer with its four words and **Words
  match**. Footer: **Start over with a new code**.
- Check your vault: the end of the address at 22 px mono, **It matches: save the vault**,
  **It doesn't match** (asks first on desktop, `L2`).

| `RecoveryStage` | Stage line | Frame |
|---|---|---|
| `waiting` | "Waiting for your co-signers to approve." | `B11` note |
| `pending` | "Your co-signers wait up to 3 days before finishing, in case the old device still works." | `B11` note |
| `repairing`, none confirmed | "Approved. Press Words match for a co-signer you compared words with." | `B11` note |
| `repairing`, no count yet | "Approved. Your co-signers' devices are rebuilding your key." | `B11` note |
| `repairing`, with count | "Approved. Rebuilding your key: 1 of 2 co-signers done." | `B11` |
| `done` | "Done. Saving the vault on this computer.", then Check your vault | `B12` |

| Other state | Shows |
|---|---|
| Co-signer on an old version | Its row: "Needs to update Zafe before you can compare words" |
| Bad vault link | "That isn't a vault link. It starts with "zafe-seat-v1:"." |
| Bad backup text, empty clipboard | "That isn't backup text. It starts with zafe-backup-v1:" / "Nothing on the clipboard. Copy the backup text again, or choose the file." |
| Vault already here | ""Ops fund" is already on this computer." |
| Server unreachable | Stage line: "Can't reach the server." in the warning colour |
| Address doesn't match | "Not saved. Tell your co-signers, and share this new code." |

### 6.4 Lock and password (`C1` to `C3`)

- Lock: the Seam mark, "Zafe is locked", the password field focused, **Unlock**. Enter
  unlocks. Nothing about any vault is on this screen. macOS: one **Unlock** button.
- Wrong password: "Wrong password" under the field. After five tries: "Wait 20 s, then try
  again.", counting down, field and button disabled. macOS: "Couldn't confirm it's you",
  "Too many attempts. Try again later".
- A gated action opens the password dialog (`C3`): the title is the reason string the app
  already passes ("Approve this payment. It can't be undone."), one line restates amount and
  recipient, the confirm button repeats the verb. All 22 `confirmUnlock` reasons use it.
- If this seat has a pending move, the "Your seat is moving to a new device" confirm comes
  first, as today.
- Idle lock: Off, After 1 minute, After 5 minutes (no "Immediately"). The privacy cover does
  not blank the window on focus loss.

### 6.5 Home (`D1` to `D5`, `A5`, `A6`)

Balance row: "Vault balance", the amount at 40 px, fiat, the signer dots with "2 of 3
signers to send", the Hide amounts eye. Then **Needs you**, then **Recent activity** (the
six latest rows of the Activity table, **All activity**).

**Needs you** is one list for everything waiting on this person. Each row: a tile, one line
of title, one line of detail, the amount if any, one verb. Order: money at risk, your seat,
payments by expiry, other members' moves, housekeeping.

| Row | Title · detail | Button |
|---|---|---|
| Unapproved spend | "Money left without approval" · "Check with the other members now. Based on this computer's history from 2 Dec." | **See activity** |
| My seat is moving | "Your seat is moving to a new device" · "Every approval is in · moves in 2 d 4 h" | **Keep my seat** |
| Payment to vote on | "{who} asks to send" · "To {address} · {memo} · expires in ..." | **Review** |
| Payment ready | "{who} · approved" · "Every signature is in" | **Send now** |
| Payment to approve again | "{who} asks to send" · "Approve again so this payment can be signed." | **Review** |
| Server move by a member | "Move Ops fund to relay.dao.org" · "Alice asked · 1 of 3 moved · your funds don't move" | **Not now**, **Move** |
| Server already moved | "Ops fund moved to relay.dao.org" · "Move to continue · your funds don't move" | **Move** |
| Another signer's seat move | "{who}" · "Moving to a new device · 1 of 2 approved" or "Old device kept the seat on 3 Dec · call them first" | **Compare safety words** |
| Back up | "Back up this vault" · "It holds money, and your key share lives only on this computer" | **Back up** |
| Update ready | "Update ready" · "Restart Zafe to finish updating" (or "Restarts after the payment is sent", no button) | **Restart** |
| One-off notices | The five `appNoticesProvider` notices | **Dismiss** |

Change from the phone: a payment row has **Review**, not Approve and Decline. On a screen
that can show the whole address, approving from a summary is the wrong default (question 3).

| State | Shows | Frame |
|---|---|---|
| First run, empty vault | Balance 0.00, the `empty_ledger` art, "No activity yet", "Receive funds first: share the vault address with the payer.", **Receive your first ZEC** | `D2` |
| Has funds, no payments yet | "How about proposing your first payment?" in place of the table | `D2` note |
| First load | Skeleton rows, "Loading activity..."; on failure "Couldn't load activity. Try again in a moment." | `D4` |
| First sync | Footer "First sync..."; balance appears when known | `D2` |
| Syncing with old data | Under the balance: "Syncing... balance as of block 3,603,877, 2 h ago" | `D3` |
| Any sync failure | The strip, footer label, popover | `D3`, `L3`, `L4` |
| Hide amounts | Every amount "••••••", fiat hidden | `L9` |
| Seven things waiting, long names, 310,442.19048213 ZEC, 7 of 10 | List scrolls with the page, names wrap, amount keeps every digit | `D5` |
| Another vault needs you | Dot on the switcher, counts in the popover | `K1` |
| 1024x700, 940x560 | Rail | `A5` |
| 200 % | Narrow arrangement | `A6` |
| High contrast, keyboard | | `A4`, `A3` |

### 6.6 Activity (`E1` to `E3`)

A table grouped "This week", then by month ("November 2026"), then "Earlier". Columns:
Payment (status tile and title), To or from, Message, Approvals (dots and "1 of 2"), Date,
Amount. A segmented filter (All, Needs you, Open, Sent, Received) with counts, a filter field
("Address, message, amount or Tx ID"), **Export CSV...** (password, then the system save
dialog, file name `Zafe-{vault}-history-{date}.csv`).

| State | Shows | Frame |
|---|---|---|
| Typical | | `E1` |
| No activity | Same empty state as Home | `D2` |
| Filter with no result | "No sent payments match "u1zzz"", **Clear filter** | `E2` |
| Loading, load failed | As Home | `D4` |
| Export failed | Under the button: "History not exported. Try again." | `L6` |
| Row kinds | Needs your approval, Waiting for approvals, Ready to send, Sending, Sent, Received, Expired, Cancelled, Rejected, Sent anyway, "Ops fund moved to {host}", sweep ("To vault") | `E1` |
| Batch | "3 recipients" in To | `E1` |
| Long memo | One line, ellipsis (a memo is not a member label); full text on the payment | `E1` |
| 128 rows and more | Virtualised list; group heads stick | |
| Under 1100 | Approvals folds away | `E3` |

### 6.7 Payment review (`F1` to `F9`, `C3`)

A page with an inspector.

- **Left.** Who asks ("Treasurer Alice 5e17b2...8c9d asks to send", "You proposed sending",
  "... asks to move funds"), the amount at 28 px, **To** with the pool pill and **Copy**, the
  full address in a well (groups of five, first and last two groups emphasised), then rows:
  Message, Network fee (?), Change to vault, Checked on this computer (?) "Matches", Expires
  ("In 6 days · block 3,612,960"). After sending: Tx ID in full, Block and confirmations,
  **Copy Tx ID**, **Open in explorer**.
- **Batch** (`F2`): a table of #, full address, message, amount that scrolls inside the pane;
  a filter field and **Export CSV**; Total, fee, change and the check pinned under it.
- **Inspector.** "Approvals" with dots, the timeline (the phone's steps), then pinned at the
  bottom the status text and the actions for the state.
- **Menu (...)**: Copy payment details, Export as CSV. Nothing that signs.

Every proposal state, with its pill, last timeline step, text and buttons, is drawn in `F5`:

| State | Pill | Text | Buttons |
|---|---|---|---|
| `open`, not voted | Needs your approval | "Approving signs the payment on this computer. It can't be withdrawn afterwards." | **Approve**, **Decline** |
| Checking | Needs your approval | "Checking on this computer..." | Approve disabled |
| Check failed | Does not match | "This transaction does not do what the request says. Don't approve it. (...)" | Approve disabled, **Decline** |
| Check unavailable | Needs your approval | "Couldn't check." | **Check again**, **Decline** |
| `open`, I approved | Waiting for approvals | "You approved this payment." or "You approved and signed this payment." plus "Waiting for 1 more approval." | **Cancel payment** if mine |
| `open`, I declined | Waiting for approvals | "You rejected this payment. Waiting for 2 more approvals." | |
| `approved`, ready | Ready to send | "Expires in about 6 days if it isn't sent." | **Send now** |
| `approved`, not ready | Ready to send | same | **Collect signatures & send** or **Resume sending** |
| Can approve again | Ready to send | "Only if a co-signer isn't answering: signs with the others." | **Resume sending**, **Approve again** |
| Needs re-approval, one-tap blocked | Approve again | "Approve again so this payment can be signed." | **Approve again** |
| Needs a new proposal | Can't be signed | "A signer's device was replaced, so this payment can't be signed. Nothing was sent. Propose it again." (others: "Ask its proposer to propose it again.") | **Propose again** if mine |
| Sending | (title "Sending...") | "Asking signers for signatures...", "Signatures 1 of 2" with "The private transaction proof is built on this computer meanwhile. Keep Zafe open.", "Every signature is in. Building the transaction; keep Zafe open." | none (`F3`) |
| Send failed | Not sent yet | The error, "Nothing was sent; the vault's funds haven't moved." | **Try again**, **Start over with other signers**, **Cancel payment** (`F3b`) |
| `sent` | Sent | "Sent!" "It confirms on-chain shortly." | **Open in explorer** (`F4`) |
| Sent anyway | Sent anyway | "It was signed before it was cancelled" / "declined" | **Open in explorer** |
| Expired | Expired | "This payment expired before it was sent. Nothing left the vault." | **Propose again** |
| `rejected` | Rejected | "Won't be sent" | |
| `cancelled` | Cancelled | | |
| Cancelled or rejected, still sendable | Still sendable | "It may already be signed, so it can still be sent until it expires. Move its funds back to the vault to stop that (needs 2 approvals)." | **Make it unsendable** |
| Being invalidated | Cancelled | "Being made unsendable: a proposal moves its funds back to the vault." | **Open that proposal** |
| Decline after signing | | "Your signature is already out, so you can't decline this payment. Its proposer can cancel it." | |
| Not found | | "Proposal not found" | **All activity** |

Other frames: sweep, a proposal with no payments (`F6`: "Move funds back to the vault", no
recipient block); worst case (`F7`: 20,999,999.99999999 ZEC, a 420-character memo with
Arabic, Chinese and emoji, seven approvals, six names in "Waiting for"); 1024x700 (`F8`);
received (`F9`, no inspector).

Rules: amounts never truncate; from 28 px they step to 20 px, then wrap, before losing a
digit. Member labels wrap with the key whole. The sending art plays inside the inspector
(`F4`) and never takes the window. The sidebar footer and the taskbar or Dock icon show
progress while a payment sends, so leaving the page hides nothing.

### 6.8 New payment (`S1` to `S6`)

A composer. Left: **Recipients**, one block per recipient (number, the address field that
grows to show the whole address, amount with the ticker, message, remove), **Add
recipient**, **Import CSV...**, "Paste rows from a spreadsheet, or drop a CSV file: address,
amount, memo". Right: **Summary** (Recipients, Total, Network fee, Left in vault, Approvals
needed, Expires) with **Propose payment** pinned, and "You approve it as you propose it. 1
more signer approves." Propose asks for the password ("Propose and approve this payment").

| State | Shows | Frame |
|---|---|---|
| One recipient | | `S1` |
| Batch with bad rows | Error under each row; summary "5 · 2 need fixing"; button disabled, "Fix the marked rows to continue." | `S2` |
| Dropping a CSV | The pane becomes the target: "Drop to add recipients" | `S3` |
| Unreadable file | In the page: "Couldn't import this file. Nothing was added. ... Format: address,amount,memo (amount in ZEC, memo optional)." | `S3` |
| 50 rows | "50 recipients at most" replaces Add recipient; the list scrolls, the summary stays | `S2` note |
| Not enough funds | Under the summary: "Not enough ZEC in the vault to cover the amount and the fee." | `S4` |
| Funds held | "Some funds are held by open payments. Wait for one to finish, or send less." | `F5` |
| Own address | On the row: "This is the vault's own address. Enter a recipient." | `S2` |
| Still confirming | Summary: "0.5 ZEC more is still confirming." | `S1` note |
| Fee unknown | "Unavailable"; "Couldn't work out the fee." under the summary | `S2` |
| Message too long | Counter "513/512" in the error colour, "Message is too long" | |
| Server move in progress, old server down | Strip: "Payments resume when 1 more member moves to relay.dao.org." | `S4` |
| Empty vault | Composer opens; summary "Not enough ZEC ..." with **Receive** | |
| `zcash:` link | A page first: "Check who sent this", the claims marked "(not verified)", "Pay from", the checkbox, **Continue**, **Don't pay** | `S5` |
| Unpayable link | "This link can't be paid" · "{problem}. Nothing was sent. Ask the sender for a new link." **Close** | `S5` note |
| Leaving with typed rows | Kept until the app quits; Back returns to them | `L9` |
| 940x560 | Rail, 280 summary | `S6` |

### 6.9 Receive (`R1`)

QR at 240 px (draggable out as a PNG), the full address in a well, **Copy vault address**,
**Save QR image...**, "Money sent here arrives in Ops fund. It needs 2 of 3 signers to
leave." The address always comes from `node::ufvk_address`. While the first sync runs the
address is already shown. Unreadable wallet data shows the `walletDatabase` strip.

### 6.10 Signers (`G1` to `G4`)

Heading "2 of 4 to send", the backup health strip ("Backups: 2 of 4." and the app's
sentence, **Back up now** when it is mine to do), a **Needs you** block for seat moves and
rebuilds, then the table: Signer (tile, name, key), Backup ("Backed up" / "No backup"), Seat
("This computer", "Moving to a new device"). Selecting a row opens the inspector: tile, name,
key, **Your label** (a field; "Only you see this label."), the full key in a well with
**Copy**, Backup, "Named themself", and **Replace a lost device...**

Every seat-move and rebuild row is drawn in `G2`:

| State | Title · text | Button |
|---|---|---|
| My seat, pending | "Your seat is moving to a new device" · "Every approval is in. It moves in 2 d 4 h unless you keep it." | **Keep my seat** |
| My seat, kept and asked again | · "You kept it on 3 Dec; your co-signers asked again. Call them." | **Keep my seat** |
| My seat, finishing | "Your seat is still finishing on the server." | |
| Other, awaiting approvals | "{who} is moving to a new device" · "Approvals: 1 of 2. Compare safety words with {who} before approving." | **Check and approve** |
| Other, old device kept it | · "The old device said it still has this seat on 3 Dec: call {who} first." | **Check and approve** |
| Other, pending | · "Every approval is in. It moves in 2 d 4 h unless their old device keeps it. Helpers done: 1 of 2." | **Stop helping** |
| A helper stopped | · "{who} stopped helping" | |
| Rebuild, I help | "Rebuilding {who}'s key" · "This computer is a helper, with {names}. It does its part whenever Zafe runs." | |
| Rebuild, stalled | · "{names} rebuild it on {who}'s new device when they open Zafe. If one can't for a while, help in their place." | **Help instead of {name}** |
| Rebuild, offer | · "{x} offers to help instead of {y}. Waiting for you to agree." | **Agree** |
| Too many moves | "The server holds too many open moves for this seat. Ask the server's operator, or move the vault to another server." | **Server...** |
| Seat on another device (planned guard, copy proposed) | "Your seat is in use on another device" · "An entry signed with your key didn't come from this computer. Signing is paused here." | **Use this computer**, **Remove from this computer** |

**Replace a lost device** (`G3`) is a page with three steps: Code (paste or drop; "That isn't a
recovery code. It starts with "zafe-recover-v1:"."), Vault link (QR, **Copy link**,
"Waiting for {who}'s new device. Ask them to keep its recovery screen open."), Safety words
(the four words, "Call {who} or meet in person. Approve only if their new device shows these
words next to your key, {short}.", the checkbox, **Approve move**).

Twelve members with long, Arabic, Korean and emoji names: `G4`. Names never get an ellipsis
and the key always shows; `plain_name` still strips what it strips.

### 6.11 Settings, server, backup (`J1` to `J7`)

A sidebar place (Mod+,) with a section list and one scrolling page. Rows act in place: a
switch, a menu on the row (`J1b`), or a button that opens a sub-page with a crumb back.

| Section | Rows |
|---|---|
| Privacy | **Use Tor** (switch; "Connecting...", "Connected", "Couldn't connect" with **Try again**; the explanation line), **Hide amounts** |
| Security | **Lock app** (menu), **Password** (**Change...**: Current password, New password, Again) |
| {vault name} | **Back up** ("Saved" / "Not yet"), **Viewing key** (**Show...**, password), **How it's protected**, **Server** (host and status) |
| This computer | **Zcash server**, **Keep running when closed** (Windows; on Linux the line "Zafe checks for payments only while it is open."), **Text size** (zoom), **Diagnostic report** ("Stays on this computer") |
| App | **Theme** (System, Light, Dark), **Payment sounds**, **Open-source licenses** |

- **Vault server** (`J2`): Address, Run by, Status, Notifications ("While Zafe is running"),
  Create token; the sentence; **Move to another server...** opens the picker sub-page (`J3`).
- **Mover's waiting room** (`J4`): one row per member with "Moved" or **Copy move link**
  (replaces Nudge), "Ops fund switches when 3 of 4 have moved.", **Cancel move** (asks first).
- **Following a move** (`J5`): a dialog from the Needs you row or a move link. Nothing
  connects to the new server before **Move** is clicked.
- **Back up** (`J6`): the 12 words in a 4x3 grid, **Copy words**, **I saved them**; then
  "Check your words"; then "Backup ready" with **Save backup file...** and **Copy as text**.
  The backup counts as done when the file is saved.
- **Zcash server** (`J7`), **Viewing key** (concealed until **Show**, **Copy viewing key**,
  the app's warning sentence), **How it's protected** (the three facts), **Diagnostic
  report** (**Save report...**, **Copy**, **Clear log**), **Manage vaults** (the switcher's
  list as a table with the same right-click menu) follow the sub-page pattern of `J2`.

| Server and move state | Shows |
|---|---|
| Status | "Checking...", "Needs an update", "Can't reach it", "Connected" |
| Members must update | "Alice and Bob must update Zafe first."; Move disabled |
| Two moves | "Two moves were found. Ask your group which server to use."; Move disabled; strip `L3` |
| Private server | Create token field, "Needed to restore the vault here", **Save token** |
| Picker results | "Couldn't connect.", "Its certificate isn't trusted.", "No answer in time.", "Not a Zafe server.", "It runs an older Zafe server and can't hold new vaults."; "No notifications"; **Try again** |
| Moving (mine) | `J4`, strip "Moving Ops fund to relay.dao.org. 2 of 4 moved" |
| Old server down while moving | "Payments resume when 1 more member moves to relay.dao.org." |
| Moved | "Ops fund moved to relay.dao.org" · "Members who haven't moved yet see it in Zafe." **Done** |
| Asked by a member | Needs you row, then `J5` |
| Link problems | "This isn't a move link.", "This link is for a vault that isn't open on this computer.", and the `moveNotFound`, `moveExpired`, `moveStale`, `moveCancelled` sentences |
| Outage over 6 h | Strip: "Move Ops fund to {host}?" · "Still down after 6 hours..." **Move**, **Pick another server** |
| Unconfirmed, conflict, already moving, vault moved | The sentences in `L6` |

### 6.12 Sync status (`K3`, `L4`)

A popover from the sidebar footer. Heading ("Vault in sync", "First sync", "Syncing", or the
failure's title), one sentence, rows (Last synced, Block height, Zcash server, Server, Server
last reached, Down since, Tor), then only the repairs that apply: **Check now** / **Try
again**, **Restore vault on the server**, **Follow the server instead**, **Move to another
server** / **See the move**, **Zcash server**, **Tor settings**. Results print in the
popover. "Pull down on Home" is dropped from "Everything is up to date."

## 7. Alerts and feedback

| Surface | For | Rules | Frames |
|---|---|---|---|
| **Dialog** | What can't be undone; the password; one decision that arrives from outside (a member's server move) | Centred, scrim, 440 wide. Title is the question, buttons are the answers in words, safe one on the left with initial focus, destructive one red. Escape is the safe answer. Enter never triggers a destructive button. No dialog opens a dialog, except the password after a confirm. | `L1`, `L2`, `C3` |
| **Strip** | A condition of the whole vault that lasts | Under the toolbar on every page, one at a time, most severe first, no close button, gone when the condition ends. | `L3`, `D3` |
| **Needs you row** | Something waiting on this person | On Home (and Signers), counted in the sidebar, announced by a system notification. One verb per row. | `D1`, `D5`, `G2` |
| **Inline** | The result of a click; a field's problem; why something is disabled | On or beside the control, in words, until the next action. Buttons carry their own "Copied", "Saved", "Moving...". | `L6` |
| **Popover** | Help behind a "?", a short choice, a glance (status, vaults) | Anchored to its trigger, closes on Escape or outside click, never opens another popover. | `L5`, `K1`, `K3` |
| **System notification, tray, Dock** | When Zafe isn't in front | The app's existing texts. No amounts or addresses while locked or with Hide amounts on. One per event. | `L7` |

The app's sheet rule (AGENTS.md "Sheets") carries over unchanged, with new shapes: typing, a
list with live status, or more than one step is a **page** in the content pane (replace a
device `G3`, the server picker `J3`, a payment link `S5`, back up, recover); a few short
choices are a **menu**; what can't be undone is a **dialog**, the only surface allowed over
a page or popover; a quick pick or a piece of help is a **popover** on the control it came
from; one short field is edited **in place**.

Progress: a spinner in the button for under two seconds; a labelled bar where there is a
count ("Signatures 1 of 2", "Rebuilding your key: 1 of 2"); the sidebar footer and the
taskbar or Dock icon for a send. Empty states: one heading, one sentence, one button; art
only where the phone has it (`D2`).

### Mapping: every sheet, menu, confirm and notice

Confirms (`showAppConfirm`, 12 call sites; all stay dialogs, `L2`):

| Call site | Desktop |
|---|---|
| `desktop_window.dart:126` Keep running? | Dialog, Windows only |
| `unlock_gate.dart:23` Your seat is moving | Dialog before the password dialog |
| `sync_status_screen.dart:108` Follow the server's history? | Dialog from the status popover |
| `setup_screen.dart:144` Cancel / Leave this setup? | Dialog |
| `setup_screen.dart:172` Abandon this setup? | Dialog |
| `proposal_screen.dart:162` Cancel this payment? | Dialog (`L1`) |
| `recover_screen.dart:191` Start over? | Dialog |
| `signers_screen.dart:221` Stop helping | Dialog |
| `signers_screen.dart:275`, `:301` Help instead, Let X help | Dialog, primary not red |
| `vault_actions.dart:109` Remove vault | Dialog |
| New: Cancel this move? | Dialog (no confirm today) |
| New: Discard this recovery? ("It doesn't match") | Dialog (no confirm today) |
| New: Quit while a payment is sending? | Dialog |
| `desktop_secrets.dart:386` password | Dialog `C3`, button repeats the verb |
| `instance_lock.dart` already open | Small window `L8` |

Menus (`AppMenu`):

| Call site | Desktop |
|---|---|
| `settings_screen.dart:130` Lock app | Menu on the row (`J1b`) |
| `vault_actions.dart:48` vault actions | Right-click menu on a vault, and the "..." in Manage vaults |

Sheets (`showAppMobileSheet`, 14 call sites; none stays a sheet):

| Sheet | Desktop |
|---|---|
| Full address (`mobile_address_verify_sheet.dart`, 4 callers) | Gone: the address is on the page. Tooltip on shortened values in tables (`K4`). |
| Network fee info | Popover on the "?" |
| Checked on this computer | Popover on the "?" (`L5`) |
| Name this signer, Your name | Field in the Signers inspector (`G1`) |
| Rename vault | Inline edit in the switcher or Manage vaults; "Only on this computer. Created as "{name}"." |
| Vault switcher | Popover from the sidebar (`K1`) |
| Do you have your backup? | Popover on the link (`B1b`) |
| Pay from | Menu on the payment-link page (`S5`) |
| CSV errors (two callers) | On the rows, or a message in the page (`S2`, `S3`) |
| Message | A field in the recipient block, with the counter |
| Seat link QR | Inline in step 2 of the page (`G3`) |
| Notification primer | Not shown: the first-close question covers Windows, macOS asks itself, Linux notifies while open |
| Licences (`showLicensePage`) | A Settings sub-page |
| Server picker (a pushed page) | Sub-page of Settings (`J3`) |
| QR scanner pages | Replaced by Paste, Choose image and drop |

Notices (`NoticeCard`, `AppNoticeCards`, callouts):

| Notice | Desktop |
|---|---|
| Money left without approval | Needs you row, first; also a strip |
| Back up this vault | Needs you row |
| Update Zafe (newer entries) | Strip |
| Update ready (two forms) | Needs you row |
| Notifications are off | Not on desktop; Linux has the Settings line |
| Two moves found | Strip |
| Moving {vault} to {host} | Strip, **See the move** |
| App notices: move link, payment link expired, no vault yet, Zcash server switched, history not exported | Needs you rows with **Dismiss**; the export one also under its button |
| `MoveSuggestion` (6 h outage) | Strip |
| `PaymentsResumeLine` | Strip on the composer |
| Payment link callouts | On the payment-link page |
| Setup hints | Text in the setup pane |
| `SweepCard` | A well on the review (`F6`) |
| No screen lock note | Not on desktop: the app password always exists |
| Phone Needs you cards (4 kinds) | Needs you rows (6.5) |

## 8. State coverage

### 8.1 Every `ZafeErrorKind`

Messages are `zafeErrorMessage`'s, unchanged.

| Kind | Surface |
|---|---|
| `network`, `networkTimeout`, `tls`, `serverBehind`, `wrongNetwork`, `walletDatabase`, `torConnecting`, `torFailed` | Inline under the action that needed the network (`L6`); the matching strip if it lasts |
| `timeout` | Send failed state (`F3b`) |
| `verification` | The review's check row and pill (`F5`); in setup, the safety-check state (`B9`) |
| `insufficientFunds`, `fundsReserved`, `invalidInput`, `notReady` | Under the composer's summary or on the row (`S4`, `S2`) |
| `updateRequired` | Strip, and under any disabled signing button (`L3`, `L9`) |
| `relayOutdated`, `relayRolledBack`, `relayForked`, `logCopyInvalid`, `relayMembership`, `relayLostVault` | Strip and status popover with repairs (`L3`, `L4`) |
| `relayStorageFull`, `relayLogFull`, `relayFull` | Inline under the action (`L6`); `relayLogFull` adds **Move to another server...** |
| `tooManySeatMoves` | Signers row (`G2`) |
| `vaultNotOnRelay` | Setup gone (`B9`); elsewhere inline |
| `keygenIncomplete`, `inviteExpired`, `createTokenRefused` | Setup and join (`B9`) |
| `vaultMoved`, `moveInProgress`, `moveUnconfirmed`, `moveConflict` | Inline with the repair button (`L6`) |
| `membersMustUpdate`, `twoMoves` | Beside the disabled Move button (`J2` note); `twoMoves` also a strip |
| `moveNotFound`, `moveExpired`, `moveStale`, `moveCancelled` | Body of the move dialog (`J5` note) |
| `alreadySigned` | Beside Decline (`F5`) |
| `wrongPassword` | Under the password field (`C2`, `C3`) |
| `other` | "Something went wrong. Try again." with **Diagnostic report** (`L6`) |

### 8.2 Every `SyncFailureKind`

Each has a footer label, a strip and a popover (`L3`, `L4`): `offline`,
`lightwalletdUnreachable`, `relayUnreachable`, `tls`, `timeout`, `serverBehind`,
`wrongNetwork`, `walletDatabase`, `updateRequired`, `relayOutdated`, `relayRolledBack`,
`relayLostVault`, `relayForked`, `logCopyInvalid`, `relayMembership`, `torConnecting`,
`torFailed`, `other`. Footer labels are the app's `statusLabel`s, plus "Synced",
"Syncing...", "First sync..." and "Connecting...". Tor failed and Tor connecting take
priority; both servers unreachable is `offline`, as `homeSyncFailure` does today.

### 8.3 Stages

- `ProposalStage` (`open`, `approved`, `rejected`, `cancelled`, `sent`) and every flag
  (`needsReapproval`, `canApproveAgain`, `needsNewProposal`, `stillSendable`, `sentAnyway`,
  `invalidatedBy`, `oneTap`, expired): 6.7 and `F5`. One-tap blocked has no copy of its own
  in the app; it surfaces as needs re-approval.
- `SendStage` (`collecting`, `sent`, `failed`): `F3`, `F4`, `F3b`.
- `RecoveryStage` (`waiting`, `pending`, `repairing`, `done`): 6.3.
- Keygen: the app reads no keygen stage, only who it waits for (`keygenWaitingFor`); the
  setup states are in 6.2.
- Seat moves pending and kept, rebuilds: 6.10 and `G2`. Server moves: 6.11.

### 8.4 Desktop-only moments (`L9`)

| Moment | Behaviour |
|---|---|
| Locked mid-flow | The lock covers the window. A send keeps running. Unlocking returns to the same page, scroll and typed text. A draft payment lives in memory only. |
| Window closed while sending | Windows, macOS: hides and continues; the tray or Dock shows progress; a notification reports "payment sent" or "approve a payment again". Linux or Quit: the confirm; next launch the payment shows **Resume sending**. |
| Sleep or network loss mid-send | On wake the round continues or ends in "Not sent yet" with **Try again** and **Start over with other signers**. Nothing was sent. |
| Second launch | Focuses the first window and hands it any link. If it can't: "Zafe is already open" (`L8`). |
| Update required | Strip; signing buttons disabled with the sentence; reading still works. |
| Update ready | Needs you row; "Restarts after the payment is sent" during a send. |
| Notification while locked | No amounts. A click raises the lock screen, then opens the payment. |
| Link while locked or with no vault | Waits behind the lock; if unusable, a one-off notice. |
| Seat used on another device | The planned guard's row (`G2`); signing paused until the person chooses. |
| Whole-machine snapshot restored | Not designed here: the rules are in [nonce-rollback.md](nonce-rollback.md), which I did not read for this pass. `docs/desktop.md` records one visible effect: a 2-of-3 with a silent first-round member may cost one more approval, which shows as "Approve again" (`F5`). |

### 8.5 Worst-case data

| Data | Rule | Frame |
|---|---|---|
| Vault name of 48 characters | Two lines in the sidebar, wraps in the switcher, tooltip for the rest | `D5`, `K1` |
| Member names: long, Arabic, Korean, emoji, none | Wrap, key always whole and visible, no ellipsis, direction per run | `F7`, `G4` |
| Addresses with no break points | Grouped in fives, wrap inside wells and fields; never a horizontal scroll | `F1`, `F2`, `S2` |
| 20,999,999.99999999 ZEC, 0.00000001 ZEC | Every digit; size steps down before anything is cut | `F7`, `D5` |
| 10 and 12 members | Dots wrap to a second line past 12; "7 of 10 signers to send" | `D5`, `G4` |
| Many vaults | The switcher scrolls past eight | `K1` |
| 50 recipients | Table scrolls in its pane, totals pinned, filter field | `F2` |
| 512-byte memo, mixed scripts | Wraps in full on the payment; one line in tables | `F7` |

### 8.6 Access

- Keyboard only: every control reachable in visual order; F6 between regions; arrows inside
  tables and menus; visible ring (`A3`). No signing button takes initial focus.
- Screen readers: each region is a landmark (navigation, main, complementary). A table row
  reads as one sentence ("Needs your approval, 12.50 ZEC to u1k3v ... 6d8s0 a, 1 of 2
  approved, today 08:02"). Addresses read in their groups. Status changes announce politely
  ("Signatures 2 of 2"); errors announce at once. Icon buttons carry their label.
- High contrast (`A4`), 200 % (`A6`), reduced motion (the Sent art is a still, popovers
  appear without movement).
- Light and dark for every frame that differs.

## 8a. Components

| Component | Anatomy and size | States | Source | Frame |
|---|---|---|---|---|
| `DesktopFrame` | Toolbar row 48, sidebar 232 or rail 56, strip, content pane | Per OS; locked (no sidebar); no vault (no sidebar) | New | `A1` |
| Sidebar item | 32 high, radius 7, 18 px icon, label, count or dot | Rest, hover, selected (brand tint, solid icon), focus | New (replaces `desktop_nav.dart`) | `D1` |
| Vault switcher | 40 high row; popover 340 with 28 px emblems | Rest, hover, open, another vault needs you | New, uses `VaultEmblem`, `AppMenu` | `K1` |
| Button | 32 (40 decision, 28 small), radius 8 / 10 / 7; primary, secondary, outline, ghost, destructive, destructive outline, icon | Rest, hover, pressed, focus, disabled, busy, done | `AppButton`, `ActionButton` with new sizes | `A2` |
| Field | 32 or 40, 1 px border, grows for addresses | Rest, focus (2 px brand), invalid (2 px error, sentence under it), disabled | New desktop variant of `MobileTextField` | `A2`, `S2` |
| Segmented, switch, checkbox, stepper | 32 high; switch 36x20 | On, off, focus, disabled | `AppSegmented`, `AppSwitch`; stepper new | `A2` |
| Pill | 24 high: you, neutral, value, warning, error | Static | New | `A2`, `F5` |
| Table | Head 36, rows 44, group rows 36, right-aligned tabular amounts | Hover, selected, keyboard focus, loading skeleton, empty | New (`DesktopTable`) | `E1`, `A3`, `D4` |
| Key and value list | Label column 130 to 220, hairline rows | Static; values selectable | New | `F1` |
| Address block | Mono 14 / 22 in a well, groups of five, ends emphasised, **Copy** | Static; selectable | `FullAddressText` in a new well | `F1`, `R1` |
| Inspector | 360 wide, scrolling body, pinned footer | Per proposal state | New | `F1`, `F5` |
| Timeline | 18 px bullets, connector line | Done, current, failed | Existing model, new painter | `F1` |
| Needs you list | Card of rows: 32 px tile, title, detail, amount, buttons | Hover; one verb per row | New | `D1`, `D5`, `G2` |
| Strip | Full pane width under the toolbar: icon, bold cause, sentence, buttons | Neutral, warning, error | New | `L3` |
| Dialog | 440, radius 14, title, body, right-aligned buttons | Destructive or primary confirm; password variant | `showAppConfirm` API, new body | `L1`, `C3` |
| Popover and menu | Radius 12 / 10; menu rows 32 | Hover, selected, destructive item, shortcut hint | `AppMenu` (`RawMenuAnchor`) | `L5`, `K4`, `J1b` |
| Tooltip | Inverse fill, 14 px; mono for values | After 500 ms hover or on focus | New | `K4` |
| Setup stepper | Three numbered steps in the toolbar row | Done, current, to do | New | `B5` |
| Safety words | Four wells, 22 / 28 Space Grotesk, numbered | Waiting, shown | Existing data | `B6` |
| Search | 28 high field in the toolbar; 600 wide panel | Empty ("Search payments, signers, vaults and settings"), results, no result ("Nothing matches "x"") | New | `K2` |
| Status popover | Heading, sentence, rows, repair buttons | In sync, syncing, each failure | New, from `sync_status_screen.dart` | `K3`, `L4` |
| Signer tile, approval dots, emblem | 24 to 40 px | As phone | `SignerTile`, `ApprovalDots`, `VaultEmblem` | `G1` |

## 8b. State grid

Rows are screens; cells name the frame or section that shows the state. "n/a" gives the
reason.

| Screen | First run or empty | Loading or syncing | Stale or partial | Offline, Tor, server | Errors | Locked mid-flow | Worst-case data | Small window, 200 % |
|---|---|---|---|---|---|---|---|---|
| Welcome | `B1` | n/a: nothing loads | n/a | Reached only when an action needs it: `L6` | Bad link notice `L6` | n/a: no vault, no lock | n/a | Art panel hides under 940 effective; form centred |
| Create, join | Empty form `B3` | Button "Creating..." / "Joining..." | n/a | `L6` under the button | 6.1 table, `B9` | Typed text kept | Long names scroll in the field | Form 400 fits 560 high with More options scrolling |
| Setup | `B5` | Spinners per member, `B7` | Member list updates live | "Can't reach the server. Retrying..." `B9` | `B9` | Continues, same step `B9` | Member names wrap in the list | Columns stack under 940 effective |
| Restore, recover | `B10`, `B11` | "Decrypting...", stage line `B11` | Co-signer on old version `B11` | Stage line in warning colour | 6.3 tables | Continues; codes stay hidden until unlock | Names wrap per row | Columns stack |
| Lock | `C1` | "Unlocking..." | n/a | n/a: works offline | `C2` | n/a | n/a | Card is 300 wide; fits 400 high at 200 % |
| Home | `D2` | `D4`, footer "First sync..." | `D3` | `D3`, `L3`, `L4` | Strip or row; load failure `D4` note | `L9` | `D5` | `A5`, `A6` |
| Activity | `D2` (same block) | `D4` rows | Rows show at once from the saved copy; footer says "Syncing..." | Strip | `E2`, export failure `L6` | Filter text kept | `E1`, long memo one line | `E3`, narrow two-line rows `A6` |
| Payment | "Proposal not found" `F5` | "Checking on this computer..." `F5` | Votes arrive live; timeline grows | Strip; signing buttons give the inline sentence `L6` | `F5`, `F3b` | Send continues `L9` | `F7`, `F2` | `F8`, `F8b` |
| New payment | One empty row `S3` | Fee "..." then the value | "x ZEC more is still confirming." | `S4` strip; `L6` on Propose | `S2`, `S3`, `S4` | Draft kept in memory `L9` | 50 rows `S2` note, full addresses | `S6` |
| Receive | Address shows before the first sync | n/a | n/a | Works offline | `walletDatabase` strip | Returns to it | Address wraps in the well `R1` | QR 180 under 940 effective |
| Signers | n/a: a vault always has members | Backup states load with the log | Backup health may trail; it is the log's | Strip; approve gives `L6` | `G2` | Dialog-free page kept `G3` | `G4` | Inspector becomes a page |
| Settings | n/a | "Checking..." on Server | n/a | Tor row states; Server "Can't reach it" | `J7`, `J2` notes | Sub-page kept | Long vault name wraps in the section list | Section list becomes a menu button |
| Server move | `J2` | "Checking..." per picked server `J3` | Member rows update live `J4` | "Payments resume when..." `J4` note | 6.11 table | Move continues | Member names wrap `J4` | One column |
| Status popover | "First sync" | "Syncing" | "Last synced 2 h ago" | `L4` | `L4` | Closes on lock | n/a | Becomes a page in narrow |
| Vault switcher | One vault: just Add and Manage | Balances show "..." until read | Cached balances | Works offline | n/a | Closes on lock | `K1` (five vaults, long name) | Opens from the rail emblem |
| Search | Hint line, recent places | n/a: local index | n/a | Works offline | "Nothing matches "x"" | Closes on lock, text dropped | Results wrap two lines | 100 % wide in narrow |

Every frame exists in light and dark. High contrast: `A4`. Keyboard: `A3`. Screen reader:
8.6.

## 8c. New copy

Principle 7 holds except for these strings, which the app does not have today. Each needs
the user's eye before it ships.

| Where | New string |
|---|---|
| Home row | **Review**; "{who} · approved" |
| Activity | "Address, message, amount or Tx ID"; "No sent payments match "{text}""; **Clear filter**; **Export CSV...** |
| Payment pills | "Can't be signed", "Still sendable", "Does not match", "Approve again" (the phone has titles, not pills) |
| Payment | **Check again** (for "Couldn't check. Tap to retry."); **Copy Tx ID**; "In 6 days · block 3,612,960" |
| Sending | "Keep Zafe open. Closing the window keeps it running until this is sent." |
| Composer | "Recipients", "Summary", "Left in vault", "Fix the marked rows to continue.", "5 · 2 need fixing", "You approve it as you propose it. 1 more signer approves.", "Paste rows from a spreadsheet, or drop a CSV file: address, amount, memo", "Drop to add recipients", "Message, optional · encrypted" |
| Receive | "Money sent here arrives in {vault}. It needs 2 of 3 signers to leave."; **Save QR image...** |
| Signers | "Your label", "Named themself", "This computer" (seat column), **Replace a lost device...** |
| Setup | "Setting up {vault}", the step names, "Joined", **Copy link**; Linux: "Keep Zafe open until the vault is ready." |
| Recover | Step names "Send code", "Co-signers approve", "Check and save"; "Keep this window open while your co-signers approve." |
| Server | **Copy move link** (for Nudge); "While Zafe is running" (Notifications row) |
| Settings | "Text size"; Linux: "Zafe checks for payments only while it is open." |
| Confirms | "Cancel this move?", "Discard this recovery?", "Quit while a payment is sending?" with their bodies (`L2`) |
| Guard | "Your seat is in use on another device" and its sentence (`G2`) |
| Search | "Search", "Search never approves or sends" |
| Tray | "2 need you" |
| Everywhere | "device" for another person's phone; "this computer" for one's own |

## 8d. References

From [research-landscape.md](research-landscape.md) (sections 2.1, 3.1, 3.2, 6.6, 6.10,
6.11) and the Vizor source. No new pages were fetched for this pass, and I did not re-read
HIG, Fluent or libadwaita: the 48 px toolbar, 32 px controls and 44 px rows are choices
that sit inside those systems' usual ranges, not citations.

| Source | What it does | Taken or not |
|---|---|---|
| Safe{Wallet} web | Fixed 230 px sidebar with "New transaction" on top; history rows that open into "what" beside an "Audit log" timeline; an Export button | Sidebar with **New payment** on top; the review's left / inspector split; Export. Rows open a page instead of expanding in place, because a full unified address and a 50-row batch need the width. |
| Sparrow | Desk tool: left rail of places, menu bar with Hide Amounts and Lock, status bar; removed the tray on Linux | Receive as a place; Lock and Hide amounts at first level; sync status in the sidebar foot; no tray on Linux |
| Ledger Wallet | Sidebar client, minimum 1024x700 | The 1024x700 check size. Our minimum is lower (940x560) for 1366x768 laptops at 125 %. |
| Specter | Minimum width 1120 | Rejected: too wide for small laptops |
| Trezor Suite | One responsive UI down to 420 px | Rejected with the phone arrangement (question 1) |
| Signal, Trezor, Bitwarden | Ask once about running in the background; notifications that reveal little | The first-close question; no amounts while locked |
| Linear, 1Password 8 | One design on every OS with native window buttons; Mod+K | Section 2; search |
| Vizor (desktop) | 256 px sidebar, desktop tokens (body 14, inputs 46, buttons 44), fixed 1080x720 window, glass panels | A desktop token set (ours is denser); not the fixed window, not the glass |
| Frostsnap issue 711 | "The phone layout in a big window", "most pages open as bottom sheets" | The complaint this design answers |

## 9. Feasibility in Flutter 3.47

Read in the pinned sources unless marked "not verified".

| Need | How | Evidence |
|---|---|---|
| Hidden title bar, macOS | `windowManager.setTitleBarStyle(TitleBarStyle.hidden)` keeps the traffic lights and makes the content full-size | `window_manager-0.5.2/lib/src/window_manager.dart:565`; macOS `WindowManager.swift:379-401` |
| Hidden title bar, Windows | Same call; caption buttons from the package's `WindowCaptionButton`, drag with `DragToMoveArea` | `windows/window_manager.cpp:914-929`; `lib/src/widgets/` |
| Snap Layouts on hover over maximize | Not verified. If the hidden style loses it, keep the system title bar on Windows and put the toolbar under it, as on Linux. | |
| Linux | Keep the runner's header bar (`app/linux/runner/my_application.cc:35-47`). The plugin's hidden style only hides it or removes decorations (`linux/window_manager_plugin.cc:505-527`), which loses resize and tiling behaviour. | |
| Traffic-light position | The default inset fits a 48 px row. Moving them needs `macos_window_utils`; not needed. | Not verified on a Mac |
| `bitsdojo_window` | Not needed: it replaces the runner's window setup and would fight `window_manager`, which the app already uses for close, hide and size. | |
| macOS menus | `PlatformMenuBar` | `flutter/lib/src/widgets/platform_menu_bar.dart:426-439` (macOS only) |
| Windows, Linux menus | None in the window. | Decision |
| Taskbar or Dock progress, badge | `setProgressBar`, `setBadgeLabel` | `window_manager.dart:597`, `:656`; per-OS support not verified |
| Popovers, context menus | `RawMenuAnchor`, which `AppMenu` already uses; right-click through `onSecondaryTapUp` | `core/widgets/app_menu.dart` |
| Tables | `ListView.builder` rows with fixed column widths (not `DataTable`): sticky group heads, hover, selection, virtualisation | |
| Text selection | `SelectionArea` per detail pane | |
| Drag and drop | New plugin (`desktop_drop` or `super_drag_and_drop`) | Not a dependency |
| Save and open dialogs | `file_picker` (`saveFile`, `pickFiles`) | Already a dependency (`app/pubspec.yaml:11`) |
| QR from an image | One new bridge call that decodes in Rust (a pure-Rust decoder such as `rqrr`; crate not evaluated). `mobile_scanner` 7.4.2 has no Windows or Linux support. | research-desktop-ux.md finding 7 |
| Minimum size | `windowManager.setMinimumSize` | `window_manager.dart:425` |

**Reuse:** `AppButton` (hover and focus exist; add the 32 and 28 heights), `AppMenu`,
`AppSwitch`, `AppSegmented`, `ActionButton`, `CopyButton`, `ClipboardCountdown`,
`FullAddressText`, `SignerTile`, `ApprovalDots`, `VaultEmblem`, the proposal timeline model,
`AppIcon`, `showAppConfirm`'s API (new desktop body), every provider and all Rust calls.

**Build new:** `DesktopFrame`, `DesktopSidebar` (replaces `desktop_nav.dart`), `PaneRole`
pages (replaces `AppColumn` and `detail_pane.dart` on desktop), `DesktopTable`, `Inspector`,
`KeyValueList`, `Strip`, `NeedsYouList`, `AppPopover`, `AppDialog`, `PasswordDialog`,
`RecipientComposer`, `SetupStepper`, `SearchPalette`, `StatusPopover`, desktop text field
(32 px, bordered), the desktop token classes.

**Checks to extend:** `size_sweep_test.dart` gains 1280x800, 1024x700, 940x560 and 640x400
at 2.0 with the desktop frame; `check_typography.py` learns the desktop set;
`check_docs_sync.py` and the docs need the "device" labels; `check_theme_pairs.py` covers the
new role pairs.

### Order

1. Frame and tokens: remove `AppColumn` on desktop, `DesktopFrame`, sidebar, toolbar per OS,
   minimum size, desktop type and sizing sets. The app looks like a desktop app, with old
   pages inside the pane.
2. Lock card, password dialog, `AppDialog`, `AppPopover`, `Strip`; route every sheet through
   an adaptive helper so no bottom sheet can appear on desktop.
3. Home and Activity (`DesktopTable`, `NeedsYouList`).
4. Payment review and sending (the page signers judge the app by).
5. New payment composer, payment-link dialog.
6. Signers, replace a device.
7. Settings, server, move, backup.
8. Welcome, create, join, setup, restore, recover.
9. Search, context menus, shortcuts, drag and drop, macOS menu bar.
10. Rail and narrow arrangements, zoom, high contrast, screen-reader pass, docs.

Steps 1 and 2 remove what the user called out; each later step is one screen family and can
ship behind the previous one.

## 10. Open questions

Each has a recommendation.

1. **Window minimum.** `docs/desktop.md` says 400x600 with the phone layout below 720. This
   design never shows the phone layout on a computer. **Recommend 940x560**: it fits a
   1366x768 laptop at 125 % (about 1093x566 of work area), and one fewer arrangement to test.
2. **Linux frame.** System header bar plus our toolbar (two bars, 86 px), or draw our own.
   **Recommend the system bar**: custom frames break on KDE and tiling window managers.
3. **Home's payment rows open the review; no Approve or Decline on Home.** **Recommend
   yes.** "Send now" stays on Home, since that payment was already reviewed.
4. **Enter in the password dialog confirms the action**, including Approve. **Recommend
   yes**: typing the password is the deliberate act. Buttons outside that dialog still never
   take Enter.
5. **Three new confirms** (Cancel move, Discard recovery, Quit while sending) **and none for
   Decline**, which is one click on the phone too. I did not verify whether a decline can be
   changed afterwards; the phone offers no way. **Recommend the three confirms, and a fourth
   for Decline if it is final** ("Decline this payment?" · "You can't approve it afterwards."
   · **Keep reviewing**, **Decline**).
6. **Search in v1?** **Recommend yes, small**: payments and places first; signers and
   settings after.
7. **"Device" on every platform.** "Replace a lost device", "moving to a new device" would
   also change the phone's copy and the docs, since the other person's device is unknown.
   **Recommend yes**, in one change with `check_docs_sync.py`.
8. **Receive in the sidebar and New payment as the sidebar's button** (the phone has both on
   the balance card). **Recommend yes.**
9. **A desktop type set returns to `app_typography.dart`**, with 12 px for badge, keycap and
   network tag only. **Recommend yes.**
10. **Windows caption buttons.** Custom ones, if Snap Layouts survive; else the system title
    bar. **Recommend deciding on a Windows machine before step 1 ends.**
11. **Linked computer** (phase 2 in `docs/desktop.md`) is not designed here. It reuses this
    shell: the footer gains "Linked to {phone}", and decision buttons read "Approve on your
    phone". **Recommend designing it once the member app's step 4 is built.**
12. **Mockups.** They live in a scratchpad. **Recommend publishing the page as a private
    artifact or committing it under `docs/desktop/`** if it should outlive the session.
