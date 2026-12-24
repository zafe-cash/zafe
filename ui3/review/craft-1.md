# Craft review 1: interface and interaction

Reviewed cold on 2026-12-23. `DESIGN.md`, `AUDIT.md` and `RESEARCH.md` were not opened until every finding below was written. Section 10 was added afterwards and changes nothing above it.

## 1. Verdict

Competent and honest, not yet memorable, and not safe to build as drawn. The information design is sound. The screens are too alike, nothing shows a wait passing, the motion is three unrelated things happening at once, and at 360×640 with 2.0 text the signer-change, policy and over-limit payment requests offer Approve before you can see what you are approving.

Counts: 1 blocker, 18 majors, 14 minors.

## 2. What I looked at

- Shipped personality: `app/lib/src/core/theme` (type roles, spacing 4/8/12/16/24/32, radii), `core/widgets` (`AppButton` press 0.96 in 90 ms, `ActionButton` done-hold 650 ms, `AnimatedKeyedColumn` 250 ms `easeOutCubic`), `core/feedback` (`AppHaptics`, `PaymentFeedback`), `ZafeScreen` (pinned bottom rule), `sent_art.dart`, and the shipped sheets in `ui3/audit/shipped-*.jpg`.
- All 74 screens in dark at 1:1 (two per sheet) and all 74 in light at 66%.
- Both motion clips, frame by frame around each change (20 fps, 82 and 60 frames).
- All 74 large-text checks (360×640, 2.0) on reduced sheets, two at full size, and two of the nine at 1.0.

Positions are in pixels of the 780 px wide exports. Halve them for logical pixels. I measured these from pixel values: the number shift in M6, the card and button edges in M11 and M12, the balance card and row icon edges in m1, the button edges in m6 and the shift in m9. Every other position was read by eye at 1:1 and is good to about 4 px.

## 3. What must be kept

- Home as the queue, in the order have, needs me, in motion, happened.
- The request screen as a centred hero and the detail page as left-aligned cards. This is the one place two screens that should feel different do.
- Buttons that say what they do: "Propose and approve", "Propose and invite Nina", "Send now", "Keep it".
- "Review" on the Home card for policy and signer changes, where "Approve" stays for payments.
- Cancel is never the filled teal button. The confirm names the payment and who will see it.
- Leaves → Joins built from the two real identicons (`change-ask_*`). It is the best new image in the set and it is free.
- The policy rule as two cases in one card (`policy-on_*`).
- "Would" until approvals decide it. The struck amount for anything that will not go out.
- No gold on anything new. No new art. Every surface is a shipped widget.
- The joiner's waiting page (`nina-waiting_*`). It says "Needs 2 approvals by Wed, Dec 23", which is the wording the payment pages should use too.

## 4. What the eye does

| Screen group | First | Second | Third | Is that what matters |
| --- | --- | --- | --- | --- |
| Home, something waiting (`home-waiting`) | Balance | New payment (the only filled teal) | "In progress" row | Partly. The date is in a 14 px grey line under the number and in a row that looks like history. |
| Home, asked (`home-asked`) | Balance | New payment | "Needs you" (teal heading, tonal button) | Acceptable. The card is the only teal text and reads as the task. |
| Enter amount (`compose-waits`) | 80 ZEC | Wait pill | Finish & review | Yes. |
| Review (`review-waits`) | 80.00 | Address box | Strip | The address box outweighs the strip. Button position moves with content. |
| Payment request (`request-waits`) | 80.00 | Wait pill | Approve | The recipient is fourth. Three centred items float in a void below it. |
| Payment page (`pay-waiting`) | 80.00 | Address box and its button | Strip | No. The date and Cancel are third and last. |
| Policy (`policy-on`) | "Up to 50 ZEC in 7 days" | "Above that" | 18.5 of 50 | Yes. Lower half is empty, which is fine. |
| Policy editor (`policy-change-looser`) | Selected chips | Summary card | Propose and approve | The limit field, the value being changed, is the quietest thing on screen (16 px in a 60 px field). |
| Signer ask (`change-ask`) | Avatars | "Nina replaces Ravi" | Approve | Yes at 390×844. Not at 360×640 2.0 (B1). |
| Signer plan (`replace`) | Ravi card | Stepper | Three point rows | Yes. |
| Receive after move (`receive-new`) | QR | Address | Share | The old-address warning is one of two grey centred paragraphs of equal weight. |

## 5. Findings

Each has the file (both themes unless one is named), what I saw, and a fix.

### Blocker

**B1. At 360×640 with 2.0 text, Approve is live before the thing being approved has been on screen.**
Files: `checks/5-signers_change-ask_360_2x_dark.jpg`, `…change-ask-proposer…`, `…change-ask-remove…`, `checks/3-policy_policy-ask-looser…`, `…policy-ask-off…`, `…policy-ask-stricter…`, `checks/2-payment_request-waits…`, `…request-blocked…`. Not `request-within`: there the recipient and memo are above the button.
Saw: the signer change reads "Nina", then the pinned caption "Next: compare safety words with Nina, then save a new backup.", then Approve. "replaces Ravi", "Vault would move Thu, Dec 24", the 142.3748 ZEC and the timeline are under the pinned block, which starts at about y 790 of 1280 and so holds 38% of the screen. The over-limit payment request cuts its own sentence at "Approve by Wed," and the recipient is below the button. The policy asks cut their strip at or before its title.
The page says of this size: "no overflow. At 2.0 content scrolls under the pinned button, as it does in the app today." Both halves are true. The screens are `ZafeScreen` with the buttons in `bottom:` (`ui3_signers.dart:284` and `:490`), the content is a `ListView`, and everything can be reached by scrolling. My objection is what the first view shows. On the heaviest action a vault has, the first view is a name and a live Approve, and this design made it worse than the shipped request by putting a three-line caption in the pinned block (`approveDecline(note: …)`).
Fix:
1. Take the "Next: …" caption out of `bottom:`. It is content. Put it after the timeline. This is inside the new code and changes nothing shipped. It alone brings "Nina replaces Ravi" and the top of the strip back above the buttons.
2. Reorder the payment request so the recipient comes before the policy (M10).
3. Then decide with the owner whether request screens should unpin at large text. `ZafeScreen` already unpins below `pinBottomHeight` (360). A flag on the request screens that makes the test `box.maxHeight >= pinBottomHeight * textScaler.scale(1)` would put Approve after the content at 2.0 on this phone. Scope it to screens whose bottom is Approve and Decline. `pay-waiting` should keep "Cancel payment" pinned, because there the button is the point. This changes a shipped request screen, so it needs a yes.
4. Re-render the eight and check that the title, the consequence and the recipient are above the first button.

### Major

**M1. Twelve payment states are one screen with a different word in the title.**
Files: every `2-payment/pay-*`.
Saw: title (28 px), hero card with amount and a bordered address box holding a filled "Full address" button, an outlined strip, the timeline card, the details card, a button. "Waiting" (money leaves by itself tomorrow) and "Proposed" (nothing happens unless someone acts) differ by one word and one sentence. The address box is the heaviest block after the amount: it has the only border inside a card and the only button above the fold. The strip, which carries everything new, is third. Two outlined rounded boxes sit 28 px apart (address at y 413 to 543, strip at y 601 to 779).
Fix: subtract. On the payment page use the address chip the request screen already has (`To u1k3v8m …. f6d8s0a ›`, one line, opens the full address). That removes one border, one button and about 60 logical px. Move the strip into the hero card directly under the amount, at `AppSpacing.sm`, so the top of every payment page reads amount, then what happens next, then the recipient. States then differ in the first screenful.

**M2. The strip repeats the open node of the timeline.**
Files: `pay-waiting` ("Goes out Thu, Dec 24…" and "Waiting 1 day"), `pay-collecting` ("Approve by Wed…" and "Waiting for 1 more approval"), `pay-ready` ("Send by Sat" and "Ready to send"), `change-proposed` ("Waiting for Nina to join" twice, word for word, 386 px apart), `change-scheduled`, `policy-ask-*`.
Saw: two components answer "what is next" on every page.
Fix: the timeline is history, so it holds completed nodes only. When a strip is shown, drop the open node. Saves about 56 logical px a page. Section 7 gives the strip the ring the node had.

**M3. "Cancelling" and "Cancelled by You" on the same screen.**
File: `pay-cancelling`.
Saw: strip title "Cancelling", last node "Cancelled by You" in bold with a pending ring.
Fix: goes away with M2. If the node stays, it reads "Cancelling".

**M4. "10:00" orphaned on its own line.**
Files: `pay-collecting`, `pay-declined-by-me`, `policy-ask-looser`, `policy-ask-off`, `change-ask`, `change-ask-proposer`, `change-ask-remove`, `change-scheduled`, and the "Approve by" row of `review-waits`.
Saw: strip titles of the form "Vault would move Thu, Dec 24, around 10:00" break before the time at 390 wide. Nine screens carry a lone "10:00".
Fix: the title is the date only ("Goes out Thu, Dec 24"). "Around 10:00" opens the body line. Join "around" and the time with a no-break space wherever they stay together.

**M5. Two almost identical components for "strip".**
Files: `pay-sent-anyway`, `pay-cancelled-no-name`, `change-words-differ`, `home-cancelled-mine`, `home-late-stuck`, `home-change-waiting`, against every clock strip.
Saw: the next strip has its title at x 126 and body lines 40 px apart. The warning notice has its title at x 136 and body lines 34 px apart. In dark both are outlined. In light the notice is a filled white card and the strip is a transparent outline. On Home a notice with a chevron is tappable. On a page an identical outline is not.
Fix: one set of metrics (title inset 63 logical, body 14/20). Then one rule in both themes: outline means static "next", filled surface with a chevron means tappable.

**M6. The balance number moves when the held line appears.**
Files: `home-idle` against `home-waiting`, `home-both`, `home-ready`, `home-change-waiting`.
Saw: the top of the digits is at y 403 idle and y 359 with the line. That is 44 px, 22 logical. The card keeps its height and the content is bottom-aligned, so the hero figure of the app jumps whenever a payment starts or stops waiting. The clip shows it as a one-frame cut.
Fix: anchor the number. Let the card grow down by `AppSpacing.md` (24) with `AnimatedSize`, 250 ms, `Curves.easeOutCubic`, top-aligned. The line fades in over the last 120 ms.

**M7. The hero says 100 held and the row under it says 80.**
Files: `home-waiting`, `home-both`, `compose-held`, `pay-cancelling`.
Saw: "100 held until Thu, Dec 24 · 42.3748 free" above "Goes out Thu, Dec 24 … 80 ZEC". Home never says why the two differ. `home-both` adds a 12.5 ZEC row, which makes three figures that do not add up.
Fix: let the row carry the link. Its second line becomes "Holds 100 until then" in place of "Approved by Maya and you", which is on the page one tap away. Lead the hero line with what can be spent: "42.3748 free · 100 held until Thu, Dec 24".

**M8. A payment about to leave has the weight of last week's history.**
Files: `home-waiting`, `home-collecting`, `home-both`.
Saw: "In progress" and "Recent activity" share a heading style, a 40 px icon circle, a row height and an amount style. 80 ZEC leaving tomorrow sits 96 px above "Sent 3 ZEC" and looks the same. The Activity tab puts In progress in a surface card (`activity_dark.jpg`). Home does not.
Fix: on Home, card the In progress section with the same surface and the same 24 inset as the Needs you card. Give its row the progress ring from section 7 as the leading icon. History stays flat.

**M9. The approval that moves money looks like the one that does not.**
Files: `request-within`, `request-waits`.
Saw: Maya proposed, so yours is the second of two. On `request-within` your tap sends 12.5 ZEC now. On `request-waits` it starts the one-day clock. Both say "Approve". Neither shows how many have approved. The policy and signer requests show the timeline. The payment request hides it behind "Details".
Fix: label by consequence, as the review screen already does. "Approve" when more approvals are needed. "Approve and send" when yours completes it within the limit. "Approve and start the wait" when yours completes it past the limit. `AppButton` already wraps its label in `FittedBox(scaleDown)`. Show the timeline on payment requests as on the other two, in place of the floating "Checked on this phone" and "Details" stack.

**M10. On the payment request the recipient comes after the policy, then the screen falls apart.**
File: `request-waits`.
Saw: avatar, "Maya asks to send", 80.00, pill (y 530 to 600), two centred lines of policy (y 620 to 700), recipient chip (y 725 to 795), memo (y 850), "Checked on this phone" (y 1000), "Details" (y 1160), then about 150 logical px of nothing before Approve. The address is the one thing a person must verify and it is fourth. Below it are three centred singletons 75 to 80 logical px apart.
Fix: order is who, amount, to, memo, then the wait pill with one line. When you are the last approver, drop "Approve by Wed, Dec 23, around 10:00": you are approving now.

**M11. Pinned buttons cut through content with no edge.**
Files: `pay-waiting` (the details card runs straight into the button at y 1564 with no background between them), `pay-ready` (Send now covers the Message card, and at 2.0 it covers the second line of the strip's own title), `create-off` and `create-on` (the button meets the policy card at y 1564 the same way and cuts the words "Above that"), `review-waits` ("Cancel" starts at y 1674 of 1688 and is clipped by the edge).
Saw: `ZafeScreen` is a `ListView` above a pinned block with nothing between them. Short shipped screens hide this. The new pages are longer and hit it on most states. On the review screens the buttons are inline, so the primary sits at y 1205, 1450 or 1555 by content length.
Fix: a 24 px bottom fade above the pinned block, the mirror of `MobileTopScrollFade`, shown only while the list can scroll further. Pin the review screen's two buttons like every other decision screen.

**M12. In light, the neutral button is a card.**
Files: `pay-waiting_light`, `pay-cancelled-*_light`, `policy-on_light`, `change-proposed_light`, `signers_light`.
Saw: white fill, no border, on a near-white page. On `pay-waiting_light` there is no edge between the white details card and the white "Cancel payment" button. The pixel column at x 60 is one unbroken white run from the card to the bottom of the button at y 1664. They are one block. This is the only action on the screen the feature exists for.
Fix: give the neutral variant in light the 1 px border the back chip already has, or the pale teal tonal fill the Home card's Approve uses. One token change.

**M13. New text is ellipsized at 2.0 exactly where it matters.**
Files: `checks/1-home_home-both_360_2x_dark.jpg` and `…home-waiting…` ("100 held until Thu, D…"), `…home-ready…` ("100 held for a payme…"), `…home-cancelled-mine…` ("Ravi cancelled…"), `checks/2-payment_pay-cancelled-no-name…` ("No signer aske…"), `checks/5-signers_home-change-waiting…` ("All of it moves Thu, D…" and "No payments …"), `…home-after-change…` ("The vault has …"), `…home-late-stuck…` ("0.5 ZEC at an …"), `checks/2-payment_request-within…` (the chip loses the end of the address: "To u1k3v8m ....…").
Saw: the date in the held line, the titles of five notices and the tail of the recipient are cut. The page files these under shipped widgets. The strings are new.
Fix: notice titles get `maxLines: 2`. The held line wraps to two lines. The chip keeps the last six characters and shortens the gap.

**M14. The cancel confirm at 2.0 shows only the destructive button.**
File: `checks/2-payment_pay-cancel-confirm_360_2x_dark.jpg`.
Saw: title, eight lines of body, the magenta "Cancel payment", then the edge. "Keep it" is below the fold of a dialog that gives no sign it scrolls (`AppConfirm` wraps everything in one `SingleChildScrollView`).
Fix: scroll the body only and keep both actions fixed inside the dialog. Cut the body to its exact values: "80 ZEC to u1k3v8m …. f6d8s0a won't go out. Maya and Ravi see that you cancelled it." "It can be proposed again" is the next screen's button.

**M15. After approving, Home does three unrelated things in about 200 ms.**
File: `motion/approve.gif`, frames 37 to 50.
Saw: the request cross-fades to Home with the Needs you card still present for nine frames (about 450 ms). Then in one frame the card's content is gone and its space is still open, and the held line appears with the number 22 px higher. In the next frame the "In progress" heading is there without its row. In the next the row is half drawn under "Recent activity". The card does not become the row. One 80 ZEC vanishes and another appears.
Fix: section 6, moment 2.

**M16. The haptic spec ignores the app's own vocabulary and uses half its error signal for cancel.**
File: `index.html`, "How it moves" table.
Saw: "Medium, once" on Approved and "Heavy, once, on confirm" for cancel. The app ships `PaymentFeedback` with `approve` (one tap), `ready` (two, 120 ms apart), `sent` (three) and `failed`, each with a sound. `approve` and `ready` are defined and called nowhere in `lib`. `heavyImpact` appears only in `AppHaptics.error()`, as heavy, 90 ms, heavy. A single heavy on tapping the destructive button is half an error, and it fires before the unlock and before anything is cancelled. Apple's guidance: "Use system-provided haptic patterns according to their documented meanings" and "build a clear, causal relationship between each haptic and the action that causes it" ([Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics)).
Fix: section 6. In short: `PaymentMoment.approve` on Approved, nothing on the cancel confirm tap, one light tap when the cancel is broadcast, `AppHaptics.error()` if it loses.

**M17. Nothing on screen shows the wait passing.**
Files: `pay-waiting`, `home-waiting`, `change-scheduled`, `policy-scheduled`.
Saw: a date in text and a clock glyph. Nothing on any screen shows whether the wait began an hour ago or ends in an hour. The purpose stated on the page is that a wait nobody notices protects nothing.
Fix: section 7, move 1.

**M18. Where "in motion" lives depends on the kind of thing.**
Files: `home-waiting` (In progress row and hero line), `home-change-waiting` (notice strip, hero line, disabled button, no row), `policy-scheduled` (no Home state drawn).
Saw: the page says the three things are one pattern and Home is the list of them. A waiting signer change is a notice, which is the component used for things that already happened ("Ravi cancelled your payment").
Fix: all three are In progress rows ("Nina replaces Ravi · moves Thu, Dec 24", "Limit 200 ZEC · applies Thu, Dec 24"). Notices are for what happened. The disabled New payment stays.

### Minor

- **m1. Three left edges on Home.** Balance card and buttons at 16, headings and the Needs you card at 24, row icons at 28 (`home-asked_dark.jpg`: x 32 and x 56 measured, x 48 by eye). Bring the card to 16 or everything below the buttons to 24.
- **m2. Centred footnotes on left-aligned pages.** `pay-cancelled-by-other`, `pay-pair-lost`, `change-ask`. Left-align at 16 on detail pages. Keep centring for the request hero.
- **m3. Labels that wrap beside short values.** "Approvals needed" (`review-*`), "Sent in the last 7 days" (`policy-on`). Let the label take the free width.
- **m4. The leaving avatar disappears in light.** `change-ask_light`: pale mint dots on a pale tile at reduced opacity. Keep it at full strength. The word "Leaves" does the work.
- **m5. Safety words wrap three and one.** `change-words`, `nina-waiting`. Two rows of two reads aloud better.
- **m6. Invite buttons are off centre.** `invite_dark.jpg`: 27 logical px from the card's left edge to "Share link", 46 from "Copy" to its right edge (card x 32 to 748, buttons x 86 and x 459 to 655).
- **m7. A stepper that cannot step.** `remove`: both − and + are disabled. Show "2" as a value.
- **m8. "Approve by" addressed to people who cannot approve.** `pay-collecting` (you already did), `pay-declined-by-me` (you declined). Use the joiner page's wording: "Needs 1 more approval by Wed, Dec 23".
- **m9. The amount step jumps 74 px when the pill appears.** `compose-waits` against `compose-within`: "Sending to" moves from y 497 to y 645. Section 6, moment 4.
- **m10. `home-ready` breaks a date across lines.** "send by Sat, / Dec 26". Put the deadline first, or use a no-break space.
- **m11. `policy-ask-off` sub-line runs edge to edge** (x 40 to 740 of 780) under a centred hero. Hold it to the hero's 24 inset.
- **m12. `policy-change-*`: the limit is typed at 16 px** in a field 60 px tall while everything else on the screen is larger. Use the `amount` role (18) in the field.
- **m13. Cancel has two weights.** Ghost text on Proposed and Ready, surface button on Waiting. Defensible, since on Waiting it is the point of the screen. With M12 fixed, keep it.
- **m14. Join lost its picture.** The shipped Join opens with the doorway banner (`OnboardingBanner('join_doorway')`, `audit/shipped-real-screens.jpg`). `4-setup/join` and `5-signers/nina-join` have none. If these are the same screen after an invite is pasted, keep the banner above the vault card. I did not confirm which state they draw.

## 6. Interaction, moment by moment

Values are the app's own where one exists. "Reduced" means `MediaQuery.disableAnimationsOf(context)`.

### 1. Approving

- Finger: one tap on the pinned Approve, then the system unlock.
- Now: press scales to 0.96 in 90 ms, spinner, "Approved" held 650 ms, back to Home.
- Verdict: correct. The unlock is the deliberate act. A slide or a hold on top of it would add friction and no safety.
- Change: the label states the consequence (M9). Nothing fires on press. At the frame the label becomes "Approved", call `PaymentFeedback.play(PaymentMoment.approve)`, the one tap and sound the app already has. No medium impact.
- Reduced: unchanged. The press scale and label swap are feedback, not travel.

### 2. The last approval, and a wait starting

- Finger: the same tap. What differs is what it causes, so the response must differ.
- Within the limit: the last approval sends. Go to the shipped sending screen and its `PaymentMoment.sent`. Do not return to Home with a row that says "Sent".
- Past the limit: return to Home and make one object change state instead of three.
  1. 0 ms: the Needs you card's Decline and Approve row fades out. 120 ms, `Curves.easeOut`.
  2. 120 ms: the card's surface, avatar and "80 ZEC" stay where they are. The heading above cross-fades from "Needs you" to "In progress" in the heading's own colour. The second line cross-fades to the row's text. The card shrinks to row height with `AnimatedSize`, 250 ms, `Curves.easeOutCubic`. The avatar cross-fades to the ring.
  3. 120 ms, in parallel: the balance card grows by 24 and the held line fades in (M6). The number does not move.
  4. Total 370 ms. Nothing leaves and nothing arrives.
- Haptic: none on Home. The approve tap already fired.
- Reduced: all three are a single 120 ms cross-fade with no size change.
- Engineering: give the Needs you card and the In progress row one key in the `AnimatedKeyedColumn`, so it is one child changing and not a leave plus an enter.
- This covers the case where the approved card was the only one. When other cards remain (`home-both`), the heading cannot change and the card would have to cross a section. Then use the plain version: the card leaves through the keyed column's own exit (250 ms), and 120 ms later the new row enters the In progress card the same way. Step 3 and the reduced rule still apply.

### 3. Watching it run

- Finger: nothing. This is glanced at, daily, by every signer.
- Now: static text.
- Change: the ring in section 7, move 1. It is recomputed on build, on resume and once a minute while visible. It never animates on its own. No countdown in seconds, no pulse.
- When the app is open as the wait ends: the ring closes, the row's text cross-fades to "Sent" (180 ms, `Curves.easeOutCubic`), and `PaymentMoment.sent` plays. If the phone had to send it, the shipped sending screen takes over.
- Reduced: identical. Nothing travels.

### 4. The amount passing the limit

- Finger: a digit.
- Now: the pill fades and grows in 180 ms with a selection click.
- Change: keep 180 ms `Curves.easeOutCubic`, and animate the gap as well as the pill (`AnimatedSize`, top-aligned) so "Sending to" slides the 74 px. Remove the selection click. The digit already ticks (`AppHaptics.digit`), and two haptics on one key press do not read as two causes.
- Reduced: the pill fades over 120 ms, the gap opens with no animation.

### 5. Cancelling

- Finger: tap "Cancel payment" at the bottom, tap the magenta button in the middle of the screen, unlock. Three deliberate acts in two places, so a double tap cannot go through. Keep exactly this.
- Rejected: hold to cancel. Cancel is the time-critical action and the unlock already gates it.
- Now: the confirm cross-fades in over about 150 ms. On confirming, the dialog fades out while the title, strip and bottom button change underneath, so for two frames "Waiting" and "Cancelling" are printed over each other.
- Change: dialog out first (120 ms, `Curves.easeIn`). Then the title and strip cross-fade (180 ms, `Curves.easeOutCubic`) and the bottom button fades out over the same 180 ms. When the network confirms and the page is open, the strike draws across the amount left to right in 240 ms `Curves.easeOutCubic` while the amount goes to the 0.55 alpha `ZafeDetail` already uses. It is drawn once and only on a live change, never on opening an already cancelled payment.
- Haptic: none on the confirm tap. One `HapticFeedback.lightImpact()` at the frame the strip says "Cancelling", because that is when something happened. Light is the weight the app already uses for copy and for money received. Medium is taken: the app's only medium is the hide-amounts toggle. If the owner wants cancel to have its own signal with a sound, add a `cancelled` case to `PaymentMoment`, not a bare impact. If the cancel loses (`pay-sent-anyway`) and the app is open, `AppHaptics.error()`.
- Reduced: cross-fades stay. The strike appears complete.

### 6. A signer joining

- Finger: nothing on the proposer's phone. The join is a remote event.
- Now: stills only. `change-proposed` becomes `change-ask-proposer`: the strip changes, a "Nina joined" node appears, and the buttons change from "Show invite" and "Take back" to "Approve" and "Decline".
- Change, if the page is open: the node enters through `AnimatedKeyedColumn` (250 ms, already built). The strip cross-fades (180 ms). The bottom block cross-fades (180 ms) and takes no taps for 300 ms after the swap, so a finger heading for "Take back" cannot land on "Decline". One `HapticFeedback.lightImpact()`, the weight of the shipped `received`.
- On Nina's phone (`nina-waiting`): each approval turns the open node into a check with the 160 ms scale `ActionButton` uses for its tick.
- Reduced: cross-fade only.

### 7. The vault moving

- Finger: nothing. It happens by itself at the hour, almost never with the app open.
- Now: `home-change-waiting` to `home-after-change`. A notice, a history row, the button enabled again.
- Verdict: no celebration. The right feeling is that nothing was lost. The balance does not move by a pixel, the In progress row (M18) becomes a history row, and New payment returns to teal through the button's own 120 ms colour change.
- What is missing is on Receive. `receive-new` shows the new QR with the old-address warning as one of two grey centred paragraphs. Until the notice is dismissed, show that sentence in the outlined strip above the Share button. That is where someone copies the address.
- Reduced: unchanged.

### Opportunities kept

| # | Where | Today | Purpose | Frequency | Motion |
| --- | --- | --- | --- | --- | --- |
| 1 | Home after the approval that starts a wait | Card vanishes, row and line pop | Spatial consistency | Occasional | Moment 2: 120 ms fade, then 250 ms `easeOutCubic` size, one keyed child |
| 2 | Balance card held line | One-frame jump of the number | Preventing a jarring change | Occasional | `AnimatedSize` 250 ms `easeOutCubic`, number anchored |
| 3 | Payment page on a confirmed cancel | Instant swap | State indication | Rare | Strike drawn in 240 ms `easeOutCubic`, alpha to 0.55 |
| 4 | Cancel confirm to Cancelling | Overlapping cross-fades | Preventing a jarring change | Rare | Dialog out 120 ms, then content 180 ms |
| 5 | Amount step pill | Pill animates, content below jumps | Preventing a jarring change | Occasional | `AnimatedSize` 180 ms on the gap |
| 6 | Signer change page when the signer joins | Not specified | State indication | Rare | Keyed column 250 ms, strip and buttons 180 ms, 300 ms tap guard |

### Considered and rejected

- Slide or hold to approve. The unlock is the confirmation. A second gesture is decoration.
- Hold to cancel. It slows the one action that races a clock.
- A ticking countdown or a pulsing waiting row. Seen daily by every signer. Motion on something you are reading is noise.
- A moment when the vault moves. Nobody is watching, and the honest message is that nothing changed.
- Stagger on Home lists, a counting balance, animated tab changes. Daily surfaces.
- The selection click on the wait pill. Two haptics for one key press.
- A haptic on Home when the row appears. No finger caused it.

## 7. The moves

1. **Draw the wait as the ring the timeline already has.** The open node is a 20 px teal ring. Make its arc the elapsed share of the wait, from 12 o'clock, same stroke and colour, on the payment page and as the leading icon of the Home row. Recomputed, never animated. It turns a date into something you can read at a glance, and it is the one thing in the set a person would remember. Same ring for a scheduled policy change and a signer change. For "Approve by", the arc is the share of the approval window used.
2. **Make states differ by removing things.** Address as the one-line chip, strip inside the hero, no open node (M1, M2). The Waiting page becomes amount, date with its ring, recipient, history, Cancel.
3. **One object changes state.** The Needs you card becomes the In progress row (moment 2). The balance never moves (M6). The amount is struck in front of you when a cancel lands (moment 5).
4. **Every approval says what it causes, and shows the recipient first.** Three labels and one reorder (M9, M10), with the bottom pinned only when the content fits (B1).
5. **Use the feedback the app already owns.** `PaymentMoment.approve`, `ready` for "Ready to send", `sent`, `failed`, `AppHaptics.error()`, and one light tap for a broadcast cancel. Drop the medium and the heavy from the page's table.

No product comparison is made. The two Apple pages I tried for payment authorisation did not return their text, and I will not name products from memory.

## 8. Delete

- The open timeline node wherever a strip exists.
- The bordered address box and its filled button on payment pages.
- "around 10:00" from every title.
- "Approve by …" on the request when you are the last approver, and on pages where you cannot approve.
- "It can be proposed again." in the cancel confirm.
- The "Next: …" caption from the pinned block.
- The floating "Checked on this phone" and "Details" stack, once the timeline shows on payment requests. Keep the check as a timeline line.
- The notice form for a waiting signer change.
- "Approved by Maya and you" on the Home row.
- The selection click on the pill, the medium impact on Approved and the heavy impact on cancel.
- `home-queue-tab_*` from `screens/1-home/`. It is the rejected option and sits among the real ones.

## 9. Not checked

- Anything on a device: touch feel, real haptics, sound, scroll physics, the unlock step (neither clip shows it), page transitions (the page says they are shortened).
- Easing. The clips are 20 fps, so curves cannot be judged, only order and duration to ±50 ms.
- Seven of the nine small-phone checks at 1.0, and any small-phone check in light (none exist). The 2.0 checks were read on reduced sheets, so fine alignment at that size is unjudged.
- `index.html` as a rendered page. I read its text and opened its images directly.
- `renders/`, `renders2/`, `lowfi/`, the draft sheets in `audit/` and the files in `app/assets/illustrations`. Of the shipped app I saw the three `audit/shipped-*.jpg` sheets, which include the create and join art, and the code.
- Screen readers, right-to-left, landscape, desktop.
- Whether the copy is true to the protocol. This review takes every sentence on the screens as fact.
- `AUDIT.md` and `RESEARCH.md` were never opened.

## 10. After reading DESIGN.md

Written after everything above. After reading DESIGN.md I made one more pass over sections 1 to 9 to correct counts, replace by-eye numbers with measured ones, finish the 2.0 sweep, narrow B1 and make the haptics agree. No finding was added, dropped or re-ranked because of what DESIGN.md says, except m14, which came from the art check.

| Finding | DESIGN.md | Status |
| --- | --- | --- |
| B1 Approve live before the content at 2.0 | Criterion 8 claims 360×640 at 2.0. §5.3 puts the caption "above the button" on purpose. §6 "Remaining" lists cut titles, `SignerTag`, a wrapping key, the balance line and notice titles. Nothing about what the first view shows. | Not answered |
| M1 States look the same | Criterion 6 wants the three kinds of object alike. It says nothing about the states of one object. | Not answered. The likeness across kinds is deliberate and I keep it. |
| M2 Strip repeats the open node | §5.1 makes both deliberate: the strip is "Next", and the timeline "now ends in the present step". Round 1 added the strip because the date "lived in a 14 px timeline line". | Known, kept on purpose. I still say drop the node. |
| M3 "Cancelling" beside "Cancelled by You" | Nothing. | Not answered |
| M4 Orphaned "10:00" | §5.4 fixes the wording ("around 10:00 where a member plans by it"). Open question 6 may drop the hour. The line break is not mentioned. | Not answered |
| M5 Two strip components | Round 5 chose "the app's warning card, not the calm strip" for alarms. | Partly. The split is deliberate. The different metrics, the light and dark mismatch and the tappable look are not addressed. |
| M6 Balance number jumps | §8 item 4 only lets `heldText` run to two lines. | Not answered |
| M7 100 held against 80 | §4 explains it in the fixture ("It holds one 100 ZEC coin"). No screen says it. | Not answered |
| M8 In progress looks like history | §3 C: "Mitigated: it is absent when empty, and rows not cards." | Decided the other way. I disagree: Activity already cards it, and the cost is one surface. |
| M9 The last approval | §0 knows "the k-th approval sends". §4: "same two buttons as every request". | Decided the other way for the label. The missing approval count on payment requests is not addressed. |
| M10 Recipient after the policy | Nothing. `PaymentRequestView.note` is the slot used, which fixes the pill above the recipient. | Not answered |
| M11 Pinned buttons cut content | Round 2 removed a review row because "review's button fell below the fold". | Not answered |
| M12 Neutral button in light | Round 3 found "nothing else theme-specific". | Not answered |
| M13 Ellipsized new text | §5.3 Home: "`BalanceCard.heldText` to 2 lines (it cuts at 2.0 text today)". §6 lists the `NoticeCard` title. Round 6 shortened titles. | Answered as work for `lib`. The renders still show the cuts. |
| M14 Cancel confirm at 2.0 | Nothing. | Not answered |
| M15 Home after approve | §5.6 specifies `AnimatedSize` 250 ms and the keyed column. The clip does not show that result. | Specified, not achieved |
| M16 Haptics | §5.6 marks both haptics "new". `PaymentFeedback` is not mentioned. | Not answered |
| M17 Nothing shows the wait passing | Criterion 1 bans "soon" and "about N days". Approach D (a calendar) was rejected as a new kind of screen. | Not answered. The ring keeps the exact date and reuses the node, so it breaks neither. |
| M18 Where "in motion" lives | §5.3 says `change-scheduled` is reached from an "In progress row". `home-change-waiting` draws a notice and no row. | DESIGN.md agrees in words and the render disagrees |
| m8 "Approve by" wording | Deliberate copy in §5.3. | Decided the other way |
| m9 Amount step jump | §5.6 animates the pill ("fade + size, 180 ms"). The content below is not mentioned. | Partly |
| m13 Two weights for Cancel | §5.3: ghost on `pay-collecting`, "secondary, never filled" on `pay-waiting`. | Answered, deliberate |
| m1 to m7, m10 to m12 | Nothing. | Not answered |
| Moment 5, the strike on a confirmed cancel | §5.6 already has "Cancelling ▸ Cancelled: strip cross-fades; the amount strikes through, 220 ms, none". | Answered. Mine adds the direction, the once-only rule and the dialog ordering. `cancel.gif` stops at Cancelling, so it is not shown. |
| Reduced motion | §5.6: "With 'reduce motion' the sizes change without animation." | Answered in one line. The page omits it. |
| `home-queue-tab` in `screens/1-home` | It is approach B, kept as evidence (round 0). | Deliberate. I would still move it to `lowfi/`. |

Two things DESIGN.md says that change how to read my findings:

- "Checked on this phone" and "Details" are the shipped `PaymentRequestView`. Replacing that stack with the timeline (M9, section 8) changes a shipped screen for every vault, including ones with no policy. That runs against criterion 7 and needs the owner's yes.
- The amount step, the review screen, the confirm dialog, the safety-words card and the invite card are shipped widgets with new strings in them. M11, M14, m5 and m6 are faults in those widgets that the new, longer content exposes. They are still faults on these screens.

Where my own fixes bend the brief, so the owner can say no:

- The ring (move 1) is the timeline's open node drawn as an arc. It needs a small painter. It is not new art, but it is a new drawn element.
- M9 changes the words on Approve. Net copy goes down because a sentence leaves the request, but two labels get longer.
- The pin rule in B1 step 3, the neutral button border in M12, the bottom fade in M11 and the fixed actions in M14 change shipped widgets on every phone, not only in vaults with a policy.
- M8 puts a card on Home where DESIGN.md chose rows.
