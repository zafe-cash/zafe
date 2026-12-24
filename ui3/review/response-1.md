# Response to review 1

One line per blocker and major. "Fixed" names the screens (`ui3/screens/<folder>/<name>`). Shared
causes were fixed once, by changing structure, and several findings point at the same change:

- **A. The page of a payment or change** now reads amount, then one "next" line with a ring that
  fills as the wait passes, then the payee as a one-line chip, then history. The timeline holds only
  what happened. (`Hero2`, `NextLine`, `WaitRing` in `app/tool/screens/ui3_parts2.dart`.)
- **B. Every "stopped" word is tied to what the network knows.** Stopped, Cancelling (two kinds),
  Cancelled, Not approved, Expired, Not sent, Sending and Sent are separate states with separate words.
- **C. Requests show the payee before the policy, the button says what the approval causes, and at
  large text the buttons come after the content** instead of sitting on top of it.
- **D. Home**: the request card only reviews, the balance line leads with what is free and wraps, the
  number doesn't move, In progress is a card that also holds policy and signer changes.
- **E. No duration is printed next to a date.** The rule says "2 days after it is proposed".
- **F. Signer changes follow `docs/member-changes.md`**: propose, join, words, backup, approve, with
  the leaver's and the joiner's sides drawn.

## Safety

| Finding | Result |
|---|---|
| B1 unknown spender shown as Cancelled | Fixed (B). `pay-money-gone`: title "Not sent", warning "A payment Zafe doesn't know spent its money", no "nothing left". `pay-cancelled-no-name` is only for this payment's own cancel. |
| B2 Cancelled before anything stops it | Fixed (B). Confirm states no outcome (`pay-cancel-confirm`). `pay-cancelling-needs-phone` (a 3 of 5 fixture, since in a 2 of 3 every honest approval already carries the cancel signature: "Needs 1 more signer's phone to open Zafe. Until then it can still go out"), `pay-cancelling` ("Until it confirms, it can still go out"), `pay-stopped` for a take-back ("Your approval works until Sat, Dec 26"), `pay-cancelled-*` only once mined ("It can't go out"). "Nothing left the vault" is gone everywhere. |
| B3 "Expired" after one day | Fixed (B). `pay-not-approved`: title "Not approved", "Your approval works until Sat, Dec 26 … Signed outside Zafe it could still go out", and "Propose again" replaces it ("Only one can go out"). `pay-expired` is the real expiry. |
| M1 wait called "1 day" | Fixed (E). Rule card, editors, Create, Join, plan screens. The editor's choices are 2, 4, 8 days after proposing. |
| M2 "Sent in the last 7 days" | Fixed. "Counts toward the limit" on `policy-on`, `-3of4`, `-pending`, `-scheduled`. Bridge need listed. |
| M3 held and free | Fixed (D). The line shows whenever free < total and leads with free: `home-collecting` ("100 set aside for your payment"), `home-waiting`, `home-ready` ("held until Sat, Dec 26"). Cancelling no longer says the money is free. The 12-minute and fee differences are not stated (fewer words); DESIGN.md records them. |
| M4 "Sent" with nothing on the network | Fixed (B). `pay-sending` until mined, with "Send again". Ready to send appears only some minutes after the lock (DESIGN.md §9). |
| M5 tick on a refused payment | Fixed (C). One refused layout, no tick, Approve disabled: `request-refused-again`, `-time`, `-mismatch`. |
| M6 weak-cancel line only for 2 of 2 | Fixed. Shown when k > (n+1)/2 with the vault's numbers: `policy-on-3of4`. |
| M7 policy request shows one number | Fixed. The request shows the whole new rule as the rule card and the whole old one in a line: `policy-ask-looser`, `-stricter`, `-off`; Home card and strips say "Up to 200 ZEC in 7 days". |
| M8 payee and terms under a pinned Approve at 2.0 | Fixed (C). Payee directly under the amount; buttons unpinned at large text on every screen but the two whose button is the point (`checks/*request*`, `*change-ask*`, `*policy-ask*`). Proposed change to `ZafeScreen`, listed in DESIGN.md §8a. |
| M9 dates on a lagging tip | Fixed. Dates come from the tip's block time (bridge fact). `home-server-behind`: "Server behind", dates prefixed "about". |
| M10 the leaver | Fixed (F). `leaver-home`, `leaver-page` ("One signer can't stop it", "Call it off (needs 2 of 3)"), `leaver-after`. |
| M11 no go-out date on a collecting row | Fixed. `home-collecting`: "by Wed, Dec 23, would go out Thu, Dec 24". |
| M12 new payee | Fixed. "First payment to this address" under the chip: `request-waits`. |
| M13 lock-screen notifications | Fixed. DESIGN.md §5.5 and the page: public text has no amount, payee, name or vault; the full text shows after unlock. |
| M14 missing notices | Fixed. Added: policy change scheduled, vault move scheduled (leaver included), ready to send. |

## Usability

| Finding | Result |
|---|---|
| B1 (major after their check) approve without seeing the payee | Fixed (C, D). Home card: "Maya asks to send", the address, one "Review" button, no Decline (`home-asked`). Address never loses its tail (`ToChip` wraps, no ellipsis). At 2.0 the payee is above the buttons. |
| B2 Decline looks like a stop | Fixed, differently from the proposal. Decline no longer commits from Home. After Decline you land on the payment's page, which says "Ravi can still approve it" and has "Cancel payment" (`pay-declined-by-me`). **Rejected:** a third "Cancel for everyone" on the request. A cancel before k approvals is only a log entry (safety B2), so on the request it would promise more than Decline while doing little more; the page says both truths in one place. |
| B3 cancel presented as final | Fixed (B), as safety B2. `pay-sent-anyway` now says why and what to ask ("Ask Maya and Ravi which app they approved with"). The confirm is two short sentences so both buttons fit at 2.0 (`checks/2-payment_pay-cancel-confirm`); making its actions fixed is a proposed change to `AppConfirm` (§8a). |
| B4 stranded deposits | Fixed in part (F). `receive-during` warns from the second approval ("This address changes Thu, Dec 24"); `receive-new` carries the warning in a strip above Share; `home-late-stuck` no longer names people who aren't there. The request says before approval when late money couldn't be moved (member-changes.md, "counts what would be left"): specified in DESIGN.md, not drawn. **Rejected:** blocking a removal while an old address holds money, and an "Old addresses" row. The first is a protocol rule the owner hasn't made; the second adds a permanent row for a rare state the late-money card already covers. |
| M1 "Zafe sends it by itself" | Fixed. Sentence removed; `pay-ready` covers the miss. |
| M2 dates don't add up, approvals carry no time | Fixed (E). Every history line has its time. |
| M3 rows don't say what the payment is | Fixed (D). Second line is the memo and the payee: `home-waiting`, `home-collecting`, `activity`. |
| M4 "100 held" for an 80 payment | Fixed. The page has a row "Holds: 100 ZEC until then"; compose says "An 80 ZEC payment holds 100 until Thu, Dec 24." **Rejected:** "20 comes back as change" on Home (a third number on the balance card). |
| M5 joiner's backup and "you're in" | Fixed (F). `nina-backup` ("Nobody can approve before you have"), `nina-ready`, `nina-home`. A stayer who didn't approve gets the shipped "Back up now" state on Receive before the new address shows (not redrawn). |
| M6 text at 200% | Fixed for what this design adds, at 360x640: balance line wraps (`BalanceX`), notices wrap (`Alert`), titles wrap to two lines, rows drop the amount under the text, the address never cuts. Remaining and shipped: signer key wrap, `SignerTag`. Each is a listed widget change (§8a). |
| M7 three kinds of stop | Fixed. One verb per power: "Cancel payment" (one signer), "Take back" (proposer, before others sign), "Call it off (needs 2 of 3)" and "Keep 50 ZEC (needs 2 of 3)" (k). "Waits like a payment" is gone. |
| M8 no take-back, no recovery from a mis-tap | Fixed where core allows. Signer change: "Take back" until others sign (exists in core). "They don't match" asks first (`change-words-confirm`); `change-words-differ` has "Take back and invite again". Policy: core has no take-back, so the editor and `policy-pending` say "It can't be taken back" and that it lapses. Core now lets a signer who declined approve, so `pay-declined-by-me` offers "Approve instead". |
| M9 competing payments | Fixed. The sum is on the screen ("18.5 counted + 15 + 30 is over 50"), "coin" is gone ("the same 100 ZEC"), the blocked request is the refused layout with "Maya has to propose it again". **Rejected:** "propose with a wait instead": the pair rule is the owner's decision and a second path doubles the review screen. |
| M10 no Home row for changes | Fixed (D). `home-changes`, `home-change-waiting`. |
| M12 Replace and Remove hidden | Fixed. Each signer row has the app's "more" mark (`signers`). |

## Craft

| Finding | Result |
|---|---|
| B1 Approve live before the content at 2.0 | Fixed (C). The "Next:" caption is gone (the steps are a list in the content); requests unpin at large text. |
| M1 twelve states, one screen | Fixed (A). |
| M2 strip repeats the open node | Fixed (A). No open node where a next line exists. |
| M3 "Cancelling" beside "Cancelled by You" | Fixed. History says "Cancel asked by You" until it is mined. |
| M4 orphaned "10:00" | Fixed. Titles carry the date only; "around 10:00" opens the body, joined with a no-break space. |
| M5 two strip components | Fixed. One set of metrics. Outline = what is next (`Strip`), filled with a warning mark = something went wrong (`Alert`), a chevron only when it can be tapped. |
| M6 balance number moves | Fixed (D). The card grows downward; the number stays (`motion/approve.gif`). Proposed change to `BalanceCard`. |
| M7 100 held against 80 | Fixed, as usability M4. I kept the payee on the Home row (usability M3) and put "Holds 100" on the page. |
| M8 In progress looks like history | Fixed (D). In progress is a card with the ring; history stays flat. |
| M9 the approval that moves money | Fixed (C). "Approve", "Approve and send", "Approve and start the wait"; all three fit at 360 px and 2.0. **Rejected:** replacing "Checked on this phone" and Details with the timeline on payment requests. That changes the shipped request for every vault; the label now carries the consequence. |
| M10 payee after the policy | Fixed (C). Who, amount, payee, memo, then the wait. |
| M11 pinned buttons cut content | Fixed. A 24 px fade above the pinned block; Review's buttons are pinned like every other decision. Proposed change to `ZafeScreen`. |
| M12 neutral button in light | Fixed. The quiet button gets a 1 px edge in both themes (`Quiet`); proposed for `AppButton` secondary. |
| M13 ellipsized new text | Fixed, as usability M6. |
| M14 cancel confirm at 2.0 | Fixed by cutting the body; fixed actions proposed for `AppConfirm`. |
| M15 Home after approving | Partly. The card fades out and the row fades in at the same place while the balance card grows and the number stays (`motion/approve.gif`). It is a sequenced cross-fade in place, not the one-keyed-child morph the review describes; that is specified in DESIGN.md §5.9 for the build and not recorded. |
| M16 haptics | Fixed in the spec: `PaymentMoment.approve` on Approved, nothing on the confirm tap, one light tap when the cancel is broadcast, `AppHaptics.error()` if it loses. |
| M17 nothing shows the wait passing | Fixed. The ring, from the timeline's own node, on the page and on the Home row. Never animated. |
| M18 where "in motion" lives | Fixed (D). A waiting signer change and a scheduled policy change are In progress rows. |

## Where the reviewers disagreed

- **Home card button.** Craft: keep "Approve" on payments. Usability: "Review". Chosen: Review. The
  tap opens the request, it never approved, and Decline from the card committed blind.
- **The Home row's second line.** Craft: "Holds 100 until then". Usability: memo and payee. Chosen:
  memo and payee, because two 80 ZEC rows must be told apart; the hold is on the page.
- **Timeline on the payment request.** Craft: show it. Usability: accept the shipped Details. Kept
  as shipped.
- **A reason on cancel.** Usability lowered it after reading the trade-off. Still cut.

## Minors taken along the way

Memo quoted on the card; "Not now" where no decline entry exists; "Last 7 days" in Activity; the
exact balance on Home (142.3748, was cut to 142.374); "Invite sent" removed; the accusing footnote
moved to "How it's enforced"; `home-queue-tab` moved out of `screens/`; the stepper on Replace is
behind "Change"; fixture numbers and memos made consistent.

Not taken: safety words on two rows of two and the invite buttons' centring (shipped widgets,
listed in §8a); the join banner (the invite-pasted state has none today).

## Checked after writing this, and corrected

- The first version of round 2 showed "needs another phone" in a 2 of 3 where it can't happen, said
  "cancelled" in a notification at the moment of asking, told every signer to back up before anyone
  could approve, and printed a move date before the first approval. All four are corrected in the
  screens and the page.
- Buttons that sit below the fold at 2.0 are now rendered scrolled to the end as well (`checks/*_end`).
