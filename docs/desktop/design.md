# Zafe desktop: design

Approved by the user on 2026-12-07 ("looks good, build it out"). Mockups:
[mockups/index.html](mockups/index.html) (34 real 1280×800 windows, two phone boards plus the keeper's moods;
open it in a browser, the lock screen is interactive, a button switches light and dark).
The rejected first attempt and its state coverage: [design-v1.md](design-v1.md).

## What made the difference

The first desktop build and the first set of mockups were rejected as "the phone app in a big
window", then as "a CRM", "cluttered", "a fusion of phone and desktop", "a cheap version where
we are just making things work on desktop". What turned it around, in the user's words and
ours:

1. **Design the desktop as its own product, not a reflow.** Filling a wide window by putting
   panes side by side (list + detail + inspector) reads as clutter. One focus at a time,
   centred, with room around it, reads as premium.
2. **Keep what makes the phone feel premium**: big amounts in Space Grotesk, soft cards,
   signer tiles, the art. Tables with columns, count badges and dense rows made it a CRM.
3. **Use the art at window size.** The welcome vault fills the window; the key shards and the
   coin slot span it. The phone's art sitting in a small box on a big screen looked cheap.
4. **Desktop alerts are their own thing.** Centred dialogs with art and buttons on the right
   (Esc and Enter work), a quiet strip for problems that affect everyone, errors on the line
   that caused them. Never a phone bottom sheet.
5. **Delight comes from character, not decoration.** The lock screen's keeper is the logo
   itself, brought to life with its own parts. Three attempts failed first: a jaw that ate
   dots (no personality), a cute pet wearing the logo ("a pet wearing the Zafe logo shirt"),
   and a monster with stuck-on googly eyes ("forced and weird, doesn't compose"). What worked:
   one personality (a serious little vault keeper that swallows secrets) and **only the
   logo's own shapes** (eye slots cut into the top bar, the diagonal as the mouth, the strokes
   as sliding bolts, teeth notched from the strokes in their own colours).
6. **Polish is motion and timing**: eased gaze, uneven blinks, anticipation before big
   moves, a gulp with a small jolt, idle glances, a yawn before dozing, reduced motion
   respected.
7. **I make the mockups, an agent builds them.** Visual direction is iterated by rendering
   and looking (agent-browser screenshots, every frame, both themes), never delegated.

## Principles

- One Zafe design on Windows, Linux and macOS; only the window frame follows the OS (caption
  buttons on Windows and Linux, traffic lights on macOS). Flutter draws everything else.
- The phone is untouched. Every desktop widget sits behind `isDesktopPlatform`
  (AGENTS.md "Desktop").
- One focus per screen. Nothing is placed side by side to use space.
- No count badges anywhere. "Needs you" lives on Home.
- Exact values, minimal copy, the same labels as the phone wherever the meaning is the same.
- Keyboard: Ctrl 1-4 the sidebar, Ctrl N new payment, Ctrl L lock, Ctrl F search (Cmd on macOS), each in its
  tooltip or field; arrows move
  between what waits on Home, Enter opens, Esc goes back. **No key decides for others**:
  nothing approves, declines, cancels or sends from a shortcut. Ctrl Enter presses the main button of
  the New payment page only, and the password still asks. Focus starts on the page's title, the
  ring is visible, and the decision button is last in the Tab order. A dialog that destroys
  something has no default button and says no Enter; Esc is the safe way out. Enter confirms
  dialogs that destroy nothing, and the password dialog, which names the act in exact values.

## Tokens (from the mockup's CSS; map to the app's theme tokens, never new hex values in widgets)

| Role | Light | Dark |
|---|---|---|
| Window | `#F1F5F5` | `#0B100F` |
| Surface | `#FFFFFF` | `#141A19` |
| Surface 2 | `#E9EFEE` | `#1B2221` |
| Line | `#DCE3E2` | `#252D2C` |
| Ink / secondary / muted | `#131818` / `#3C4645` / `#6F7A79` | `#F1F5F5` / `#C4CCCB` / `#8C9897` |
| Brand / pressed | `#00736C` / `#00605A` | `#2FC3B6` / `#47B9B0` |
| Deep (logo tile, hero) | `#004A46` | `#063F3B` |
| Logo strokes | top `#D9F5F2`, bottom `#51DDD2` | same |
| ZEC gold / glow | `#9A6A00` / `#F4B728` | `#E8B84A` / `#F4B728` |
| Destructive | `#A82571` | `#E273AC` |

- Type: Space Grotesk 500/600 for titles and amounts (balance 64, review amount 52, composer
  amount 46, Needs-you amount 34, page title 26), DM Sans 400/500/600 body at 14 (13 for
  meta), JetBrains Mono for addresses grouped in eights with a 0.35em word gap.
- Radii: window content cards 20, hero 24, dialogs 22, buttons 12 (large 14), inputs 14,
  sidebar 16, tiles 8 to 15 by size.
- Shadows: cards `0 1px 2px rgba(9,14,14,.06), 0 8px 24px rgba(9,14,14,.06)`; raised
  (hero, documents, dialogs) `0 2px 6px rgba(9,14,14,.08), 0 24px 64px rgba(9,14,14,.16)`.
- Spacing: page content max 880 (review document 720, composer 640, settings 720), page
  padding 54 top and 40 sides, 60 bottom.

## Shell

- **Sidebar**: one floating panel, 232 wide, inset 10 from the window edges, radius 16.
  Top: the vault switcher (logo tile, vault name, "2 of 3 · Shielded", chevrons). Nav: Home,
  Activity, Signers, Settings, 40 high, icon + label; the current one is a window-coloured
  pill with a hairline. When an update is ready, one quiet line above the sync state:
  "Relaunch to update", dimmed with what it waits for while something is under way. No Home
  card, toast, notification or badge. Bottom: sync state ("Synced", or "Server not answering" in gold) and
  a lock button. No counts.
- **While away**: the check runs for every vault, linked ones too, and a linked computer's notice says
  what to do on the phone. A settled notice is taken away (Linux and macOS one by one; Windows only
  once none is left, since an app without a package identity can't remove one). While something needs
  the person the tray icon (Windows, Linux) and the dock icon (macOS) carry a plain dot. The lock
  screen adds "Something needs you" and nothing more, with a switch in Settings; at launch, before
  the store opens, it says "Something was waiting for you".
- **New payment**: in the page header on Activity (beside Export) and Signers, at the foot of Home;
  "Draft a payment" on a linked computer. Nothing floats over a page.
- **Pushed screens** (review, composer, receive): one solid back chip with the page's name at the top left
  of the content, the sidebar stays, and actions live in a frosted bottom bar. At large text the bar's
  note moves to the end of the page (it must be seen before approving), so the bar keeps to its buttons.
- **Text can be selected** on payment, received and Receive pages; an address copies without its spaces.
- **An empty page** is a `DeskArtScene` with one title, one line and one button (`DeskNothingHere`).
  A payment, change or server that isn't here any more says so the same way, never as bare text.
- **Lists of choices and facts** (vaults, servers, licenses, linked computers, protection) are
  Settings' grouped cards, 720 wide, under a back chip (`DeskColumnPage`, `DeskGroup`, `DeskRow`).
- **A button that stands alone** has an outline. A borderless one only sits beside an outlined or
  filled button; alone it looks like indented text.
- **Say a problem once**: the strip across the top leads to Status, so Status itself doesn't show it.
- Window: default 1200×780, minimum 940×560 (no phone layout on a computer). Remove the
  560 px `AppColumn` wrapper for desktop (`app.dart:71`, `:360`).

## Screens (frame numbers from the mockups)

1. **Welcome**: welcome vault art fills the window from the left, fading into the window
   colour by 58 %; it is the phone's animated `WelcomeArt` (the wheel turns, the arc
   blooms; a click on the door turns it again); the panel on the right: logo, "A vault your whole team holds.", the
   three facts, Create a vault / Join with an invite, "I'm already in a vault".
2. **Dialogs**: centred, 480 wide, art crop on top when the phone has art for it, title,
   body, buttons right (secondary then primary), Esc and Enter. Backdrop: 28 % ink with a
   6 px blur.
3. **Locked**: the keeper (below), "Zafe is locked", password field, Unlock. On Windows and
   Linux the field is the sealed-store password; on macOS Touch ID with the field as
   fallback.
4. **Home** (replaced 2026-12-25): the vault itself, wall to wall. The door fills the scene on
   deep teal; on it the balance, then **one thing that matters now** as a raised card, the rest
   as one-line rows under it (the soonest first, at most three before **See all** at 940 × 560, more in a taller window), and recent
   activity, New payment and Receive at the foot. A request says who asks, how much and by
   when; a wait shows the time dial and Cancel for everyone; nothing to do says so. Wider
   windows give the art and the margins, never the column (580 px).
   `desk_home.dart`, `desk_scene.dart`, `desk_ask.dart`, `desk_waiting.dart`.
5. **Activity** (replaced 2026-12-25): what waits first (**In progress**, the ones that need you
   on top with a gold dot), then what happened **Since you looked** (only when the last look was
   on an earlier day), then day groups. Rows and titles are the phone's own, payments from before
   a signer change and past changes included; money that left without approval is marked in the
   destructive colour. The filter (All, Needs you, Sent, Received) says what is missing when it is
   empty. Export. No columns, no counts. `desk_activity.dart`, `last_look_provider.dart`.
6. **A payment** (replaced 2026-12-25): one document in every state, from request to sent. In
   reading order: who asks, the amount, the full address in eights with "First payment to this
   address" or "Paid 2 times" directly under it, one strip saying what happens next, the
   message, the check, the history, the facts. All of that to the strip, and the buttons, fit
   at 940x560 without scrolling. The time dial is the only thing larger than 40 px beside the
   amount, once per page and only for time. What must be read before approving is counted: the
   button says **See the rest** until it was on screen. A payment Zafe refuses stops vouching:
   the amount and address go grey, the check and "paid before" go, the reason comes first.
   Bottom bar: Cancel for everyone, Decline, Approve last. A cancel question names its payment
   (amount, address, message), from Home too.
   `desk_payment.dart`, `desk_document.dart`.
7. **Creating keys**: steps at the top, the key shards flying together at window scale over
   light rays that cover the window, members as chips with a pulse while waiting.
8. **Scan**: a webcam dialog (live view, scanning frame, camera picker) with Paste link and
   Choose an image. Used for invites, recovery and payment requests.
9. **New payment**: one page, address, amount, message. Before proposing it says when it goes
   out and why (with the sum when only the sum is over the limit), what is held with it, the
   fee and how many must approve. The button is **Propose and approve**. Several payments are a list
   of rows; a row opens in place to the full address and its fields, and the total is always in the
   bottom bar. What was typed is a draft in memory (`payment_drafts.dart`, one per vault): leaving
   keeps it, Home shows "Draft · 5 recipients", Discard or proposing drops it, quitting loses it.
10. **Sent**: the coin slot art across the top of the window, "80.00 ZEC is on its way", who
    approved, Done.
11. **Receive**: a large QR with the logo in the centre, the full address, Copy address,
    Save QR image, Request an amount. While the address is being replaced, after it was, and for
    whoever left: why comes first, the QR fades, copying is no longer the main button and nothing
    can be requested. Someone who isn't a signer yet sees no address.
12. **Signers** (replaced 2026-12-25): a scene. The stones that hold up the coin across the top,
    then the rule as the title ("Any 2 of these 3 can send"), a live change if there is one, and
    the signers as cards standing side by side: face, name, key, and only what is wrong ("No
    backup", "Last seen Nov 12"). A card opens Rename, Replace, Remove; the last card is Add a
    signer. More than four signers become compact cards with full names. Backups, then the linked
    computers. `desk_signers.dart`.
13. **Settings**: grouped cards on one page: Privacy (Tor first), This computer, the vault.
14. **Safety words**: large word cards that fill the page, centred, two by two for four words
    and three by two for six (two columns in the joiner's panel). Creating a vault, members
    confirm as chips. In a signer change each pair has its own words: the signer sees the cards
    with one person; the joiner sees one row of words per signer beside that signer's key. A mismatch is kept on this
    computer, marks the change until the words are compared again, and leads back to it.
15. **Irreversible confirm**: warning icon, one consequence, Keep it (Esc) and the
    destructive action in its own colour.
16. **Server down**: an amber strip under the window top, the sidebar saying the same,
    reading still works, blocked actions explain themselves inline. A server that is only busy
    keeps what was shown: the sidebar and Status say it, and a signer change says it above what
    it asks.
16b. **Transactions not shown**: a quiet last line in Activity opens a dialog with the reason,
    the days and the blocks. `desk_set_aside.dart`.
16c. **Dialogs taller than the window** open on their title and show a scroll bar; the password
    field comes into view with the first key typed.

17. **Create a vault** (onboarding keeps the Welcome composition: the step's art fills the left
    60 % of the window, the form sits in a 440 px panel on the right): name, your name,
    members and signatures steppers, Create vault, More options.
18. **Join**: invite field with Paste and Scan, the vault it opens as a card (name, rule,
    inviter, server), your name, Join <vault>.
19. **Restore**: drop the backup file anywhere (or paste text), the 12 words as a numbered
    3×4 grid that autocompletes, Restore vault. Says it moves the seat.
20. **First-run password**: the welcome scene (`DeskWelcomeScene`: vault art, the keeper, "A vault your whole team holds.") with "First, protect Zafe on this computer", two fields and a
    live "Matches · N characters" line under the title; once set, only the right column
    changes to the welcome's actions. It is the first screen a new desktop user sees.
21. **Back up**: steps Words · Check · Save, the 12 words in the same grid, I saved them, Copy
    words.
22. **Recover your seat**: the seat link with Copy, one row per co-signer with their four
    words and Words match, waiting rows pulse; the 2-of-3 and 3-day rule under it.
23. **Status**: Tor, the vault server and the Zcash server as cards with what each last said;
    only the button that helps with what is wrong, and a quiet Diagnostic report (it holds the block
    numbers). Tor off has no dot.
24. **Received** as a smaller document; the **viewing key** opens blurred in a dialog with
    what it reveals, Close (Esc), Reveal and copy.

25. **Status: the security chip** (approved 2026-12-08): a fourth Status card
    says where signing secrets live; not set up, it offers **Secure this computer**.
26. **Secure this computer**: one dialog, one sentence of why, Windows asks once.
27. **In a virtual machine**: create, join, restore and recover stop before anything is made;
    the way forward is the linked computer.
28. **Decline after a restart**: Decline is off and the bar says why in one line.

29. **Your seat is on another device** (approved 2026-12-08): a Needs-you card when this device
    sees an entry signed with its key that it didn't make; signing pauses, reading doesn't. **Use
    this computer** / **Remove from this computer**.

30–34 and P1–P2. **Linked computer** (proposed 2026-12-08): link by QR on the computer with the
    new `link_window` art (a window into the vault, not the join door), four words checked on
    the phone, Home in view mode ("Approve on your phone", **Draft a payment**), **Send to
    phone** as a ZIP 321 QR, and Unlinked. Phone: Signers › Linked computer (none / linked),
    the link confirmation, the words check, and two Needs-you cards (a draft from your
    computer; a computer you didn't link).

35. **Spending limit** (2026-12-25): the same document. The rule as a headline, what is
    counted, How it's enforced as a dialog. A change shows old and new ("Limit 50 → 200 ZEC"),
    says when it starts, and asks for approval with a button that names the direction.
    `desk_limit.dart`.

36. **Changing signers** (2026-12-25): one scene. Art across the top, the signers standing on it
    with Stays / Leaves / Joins under each face, who asked, what changes, then one strip that says
    what happens next. The art changes with the state: the open doorway while someone joins, the
    seal for the new backup, the key and vault to approve, the shut vault window while it waits,
    the stones once it moved, an empty ledger when it ended; the same doorway without its light
    for whoever left, and the window without its light while something is in the way. Money that
    gets stuck comes before the calm strip and before Approve. "Before it can be approved" is
    apart from "Know this first". The bar always says how to say no. More than five signers: the
    ones who stay are drawn together and named in full under **Will control the money**.
    `desk_change.dart`, `desk_change_plan.dart`, `desk_change_words.dart`, `desk_seats.dart`,
    `desk_join_change.dart`.

37. **After setup and in Settings** (2026-12-28): the backup prompt and no backup use
    the split page; password change is one narrow column; Vaults, Server and its move, Zcash
    server, How it's protected, Linked computers, Diagnostic report and licenses use the grouped
    cards; Payment request and Not approved here use the document. `desk_group.dart`, `desk_move.dart`,
    `desk_vault_server.dart`, `desk_zcash_server.dart`, `desk_relay_picker.dart`,
    `desk_payment_request.dart`, `desk_unapproved.dart`, `desk_linked_computers.dart`,
    `desk_licenses.dart`.

Every state each screen must handle (errors, sync failures, stages, worst-case data, access)
is listed in [design-v1.md](design-v1.md) §8; build them in this look.

## The keeper (lock screen)

The logo, 184 px, on its own: a tile `#004A46` radius 28, the top stroke `#D9F5F2` and the
bottom stroke `#51DDD2` (paths from `tool/brand/svg/icon.svg`). Nothing is added that is not
made of these parts.

- **Eyes**: two slots cut into the top stroke (a mask), centred at x 44 and 57, y 27.1 of the
  100-unit icon. Shapes: closed (thin arc), open (5.2×6.2 pill), wide (5.8×7.2), squint
  (5.6×2.6), happy (upturned arc), flat (5.6×2.2), yawn (line). A mint `#9EF4EC` glint sits
  inside open and wide eyes and moves with the gaze.
- **Mouth**: the diagonal. Opening slides the top stroke right and the bottom stroke left by
  up to 7.5 units (`open` 0 to 1.35), revealing a throat `#021A18` clipped to the mark and
  three teeth notched from each stroke's diagonal edge in that stroke's colour (shown above
  `open` 0.25).
- **Moods**: logo (rest) · dozing (closed) · curious (squint, then wide) · watching (open,
  eased gaze toward the cursor) · hungry (field focused: wide, looking at the field, open
  0.45) · gulp (each character: open 0.8, the character flies in, snap shut, closed eyes, a
  jolt, a mint lump runs along the bottom bar) · giggling (clicked: happy eyes, bolts rattle)
  · unimpressed (wrong password: spits the characters out, flat eyes, a "no" shake, the field
  shakes too) · unlocked (squint, then happy, open 1.35, a hop).
- **Life**: breathing (scale 1.5 % over 4.2 s), blinks every 2.6 to 6.2 s with a 25 % chance
  of a double blink, idle glances after 4.5 s, a yawn and doze after 9 s idle, the plain logo
  again after 32 s. Fast typing keeps the mouth open and munching.
- **Motion**: bolts slide with `cubic-bezier(.5,0,.2,1.25)` in 220 ms; gaze eases at 18 % per
  frame; a contact shadow squashes with the jolt.
- **Reduced motion**: state changes only, no flying characters, no breathing, no hops.
- The mockup's JS (`keeper`, `pose`, the event handlers) is the reference behaviour.

## Build order

1. Shell: remove the `AppColumn` wrapper on desktop, the sidebar, the
   window minimum, the pushed-screen header and bottom bar.
2. Lock screen with the keeper (a `CustomPainter` or an animated SVG-path widget; the paths
   and numbers above), and the password dialog in the same language.
3. Home, Activity, Review, New payment, Sent, Receive.
4. Signers, Settings, dialogs, the strip, inline errors.
5. Onboarding: Welcome, safety words, creating keys, restore, recover, webcam scan.
6. Every state from design-v1 §8, both themes, 200 % text, keyboard-only.

Each step: live screenshots on the regtest test bed next to the mockup frame, and the phone
check (all phone renders pixel-identical to `main`).
