# Fresh review 2

Written cold from `index.html`, `screens/`, `checks/` and `motion/`. Sections 1 to 4 were written before
DESIGN.md or anything in `review/` was opened. Section 5 was added after.

**Verdict: ready to build after the listed fixes.** 2 blockers, 11 majors (P1, P2, M1, M3 to M10), 22 minors, plus a copy list.
(Cold count was 2, 13, 22. Section 5 lowers M2 and M11 to minor and withdraws minors 3 and 14.)

What I viewed: the rendered page at 1440 and 390 wide in both theme settings; all 196 screen images
(98 dark, 98 light, side by side at full resolution); all 205 large-text checks (dark only, that is all
there is); both GIFs frame by frame.

---

## 1. The page

It does its main job. The six journeys say whose phone and what was tapped at every step, the flow map
is right, and I found no dead links or broken images. Problems:

- **P1 (major). "Light theme" changes only the phones.** The page stays dark, the 8 small-phone checks
  and both GIFs stay dark. There is no light render at 2.0 text at all, so half the product has no
  large-text evidence.
- **P2 (major). "Other states" captions drop the owner and the tap.** 44 screens sit there. Most captions
  are fragments: "Truly over.", "Add a signer.", "Remove one.", "Afterwards.", "Off.", "Its page.",
  "A cancel that lost." The intro promises "each caption says how you get there". About half do not.
- **P3 (minor). Two screens are on disk and not on the page:** `2-payment/compose-within` and
  `2-payment/review-within`. So proposing a payment under the limit, the most common thing anyone does,
  has no shown path. Only the approver's side (`request-within`) appears.
- **P4 (minor).** Sticky nav at 390 wide shows one cut link ("You propose a payment that h"). The flow map
  is clipped at 390 and has to be scrolled sideways.
- **P5 (minor).** Not shown and not said: what the creator sees between Create vault and the first Home,
  the unlock step, the payee picker, and where a notification lands when two things need you.

---

## 2. Screens

### Blockers

**B1. A policy change request leads with the old limit.**
`3-policy/policy-ask-looser`, `policy-ask-off`, `policy-ask-stricter`.
The biggest type says "New spending policy", which carries no information. Directly under it, the first
number is "Now up to 50 ZEC in 7 days, out after 2 days". That is the current rule, but under the word
"New" it reads as the proposal. The real change (200) is in a card below, in smaller type, in the same
layout as the unchanged rule. Nothing says looser or stricter. The button is a bare "Approve", the one
request where the label does not say what it causes. A rushed signer can approve quadrupling the limit,
or turning the policy off, believing it is 50.
Fix: make the change the headline, old to new: "Limit 50 → 200 ZEC in 7 days". Tag it "Looser" /
"Stricter" / "Off" in the warning colour for looser and off. Drop the "Now ..." line. Button: "Approve
looser limit", "Approve · policy off Thu, Dec 24".

**B2. "Cancel payment" means two different things, and the weak one looks finished.**
`2-payment/pay-collecting`, `pay-declined-by-me`, `pay-stopped`, against `pay-waiting`, `pay-cancelled-by-me`.
On a waiting payment, Cancel payment leads to Cancelling, then Cancelled and "It can't go out". On a
payment still collecting approvals the same button leads (for the proposer) to `pay-stopped`: title
"Stopped", amount struck through, an X, and then "Signed outside Zafe it could still go out". The strike
and the X are the same marks used on Cancelled and Expired where it truly cannot go out. So the page says
dead in pictures and alive in words, and offers no further action. For a signer who declined and then
taps Cancel payment (`pay-declined-by-me`), the resulting screen is not shown at all. This is the core
safety job, "stop a payment I don't recognise", and its end state before approval is either undefined or
a screen that looks safer than it is.
Fix: one of two. Either a pre-approval cancel is a real cancel (same Cancelling → Cancelled path), or it
gets a different verb everywhere ("Withdraw", "Take back", which the signer flow already uses), no strike
on the amount, and the real Cancel stays available on the Stopped/Declined/Not approved pages for as long
as "it could still go out" is true. Show the decliner's result screen.

### Majors

**M1. Three pages say the money could still go out and offer nothing.**
`pay-declined`, `pay-not-approved`, `pay-stopped`.
Headlines: "Maya's approval works until Tue, Dec 29" and "Your approval works until Sat, Dec 26". On a
page titled Declined / Not approved / Stopped, a headline about an approval that "works" reads as good
news. "Signed outside Zafe it could still go out" is an inside phrase and a scare with no next step.
Fix: headline is the state ("Not approved in time", "Declined by 2 of 3"). Second line, plain: "Until
Sat, Dec 26 it could still be sent with other software." Give Cancel (the real one) while that is true.

**M2. Home says 100 is held for an 80 payment and never says why.**
`1-home/home-collecting`, `home-waiting`, `home-ready`, `home-cancelling`, `2-payment/pay-waiting`
("Holds 100 ZEC until then"), `compose-held`.
"42.3748 free · 100 held until Thu, Dec 24" next to an 80 ZEC row. A treasurer will look for the missing
20. `review-same-money` adds "the same 100 ZEC", also unexplained.
Fix: say it once where the number first appears: "42.3748 free · 100 locked by the 80 ZEC payment until
Thu" and on the payment page "Locks 100 ZEC (80 + 20 change) until then". If the app can pick or split
coins so the lock equals the payment, do that instead.

**M3. Dates disagree with the stated rules.**
- Signer change: every plan and request says "moves 2 days after the first approval"
  (`replace`, `add`, `remove`, `change-ask`, `nina-ready`). The first approval is Dec 22, 14:05
  (`change-scheduled`) or 15:10 (`change-ask-last`). The screens then say "Vault moves Thu, Dec 24,
  around 10:00" and Home records "Dec 24, 10:02". That is 2 days after the proposal.
- `home-changes` shows the same change as "1 of 2 approved, by Wed, Dec 23", a deadline no signer screen
  mentions.
- "Approve and start the wait" (`request-waits`, `change-ask-last`): for a payment the wait started when
  it was proposed, so approving starts nothing. Approve at the last minute and under a day of wait is
  left. For the signer change the copy says the first approval starts it, and this is the second.
Fix: pick the clock for each kind, state it once, and make every date follow. Button: "Approve · goes out
Thu, Dec 24" / "Approve · vault moves Thu, Dec 24".
- `change-step-approve`: the page caption says "Now Approve is live, with the date". The screen has no
  date, only "2 days after the first approval". The first approver can be shown the date.

**M4. One story, different facts.**
- `5-signers/signers`: Ravi is "Backed up" and "Backups: 3 of 3 · Every signer has saved a backup".
  The journey is "Ravi lost his phone and has no backup".
- `1-home/activity` shows a second In progress payment (12.5, "Hosting · by Dec 29") and "Cancelled by
  Ravi · Rent · 40". `home-waiting`, the screen one tap before it, shows neither.
- The 12.5 payment is from Ravi with memo "Audit" on `home-both`, from Maya with "Audit" on
  `request-within` and `pay-declined`, and "Hosting" on `activity`.
- `nina-ready`: header "Needs 2 approvals", timeline already shows "Approved by Alex".
- `pay-cancelling-needs-phone`: a 3 of 5 vault with one approval in the timeline that "can still go out
  Thu, Dec 24". It is dated Dec 22 while the main cancel is Dec 23.
- "Counts toward the limit 18.5 of 50 ZEC" (`policy-on`): the only outgoing payment shown anywhere is 3.
- "First payment to this address" is on `request-waits` and missing on `request-more-needed` and
  `request-refused-time`, the same payment to the same address.
- Every payment in the design goes to the same address, so "First payment" can never be shown against a
  known payee.
- `checks/5-signers_replace`, `_add` (2.0 text) say "You, Maya and Nina each save one before anyone can
  approve". The 1.0 screens say "Nina saves one, and each signer who approves saves one first". Different
  rules. The checks are older than the screens.

**M5. A cancel that needs other people names nobody and offers nothing.**
`2-payment/pay-cancelling-needs-phone`.
"Needs 1 more signer's phone to open Zafe". Whose? There is no Share or Remind button. The person trying
to stop a payment is left looking at a spinner icon while "it can still go out". It also contradicts the
product line "any one signer can ask to cancel" for anyone who has not read "How it's enforced".
Fix: name who can help ("Maya, Ravi or Sam must open Zafe before Thu, Dec 24, 10:00"), add "Tell them"
(share sheet), and show the count as they come in.

**M6. An attack signal looks like a clock problem.**
`2-payment/request-refused-mismatch`.
"It doesn't match what is shown. Don't approve it anywhere." uses the same grey-teal pill, the same
icon and the same weight as "The server's time is off". The only action is Decline.
Fix: warning colour and triangle, headline "Don't approve this", one line why, and the actions that fit:
"Cancel payment" and "Tell Ravi and Maya".

**M7. Two payments that conflict: the screen explains arithmetic and still offers Propose.**
`2-payment/review-pair`, `review-same-money`, `request-refused-again`.
"This or Ravi's 15 ZEC. 18.5 counted + 15 + 30 is over 50 ZEC in 7 days. The other has to be proposed
again." Three numbers in a sentence, no result, and then a filled "Propose and approve". A person cannot
tell what they are choosing. Everywhere else "over the limit" means it waits; here it means one of them
dies, with no reason given for the difference.
Fix: lead with the outcome. "If Ravi's 15 ZEC is approved first, this one is dropped." Two buttons:
"Propose anyway" (plain) and "Wait for Ravi's". If the payment could instead go out with the wait, offer
that. Never show the sum as prose.

**M8. Money stuck at the old address, no next step.**
`5-signers/home-late-stuck`.
"0.5 ZEC at an old address can't be moved from here. It needs 2 of that address's 3 signers. Only you are
still in this vault." It ends there. `leaver-after` shows that leavers are told they "may be asked to
help", so the remedy exists.
Fix: name them and give the action: "Needs Maya or Ravi. Ask them to open Zafe" with a share button, and
open a page from the notice.

**M9. Large text: words break, text collides, values are cut.**
All at 360 by 640, text 2.0, in `checks/`.
- "Received" breaks as "Receive / d" in Recent activity on every Home (`1-home_home-*_2x_end`).
- On every pushed page whose title wraps to two lines, scrolled content shows through and collides with
  the title's second line: "Payment request" over "12.50", over "Q1 grants"; "Signer change" over the
  step list; "Spending policy", "Joining Grants" (`2-payment_request-*_2x_end`,
  `5-signers_change-*_2x_end`, `3-policy_policy-*_2x_end`).
- Signer rows: the key breaks into four lines, "c84d / 1e / ...e8d / 7", with the avatar adrift
  (`5-signers_signers_2x_end`, `signers-after`, `signer-menu`).
- The "Leaves" chip is clipped in half (`5-signers_replace_2x_dark`, `remove`).
- Cut with an ellipsis: the vault name "Gra…" beside "Server behind"; "50 ZEC in 7 da…" in Settings (the
  one exact value on that row); "How it's enforc…", "How it's protec…"; "Shown to the other si…".
- "New payment" stays small while "Receive" beside it doubles.
The page says "with no overflow" and "the date and the payee are never cut". True for those two, not for
the rest.
- No check exists for `change-words-confirm`. No light checks exist (P1).

**M10. Replace is the only remedy offered for a lost phone.**
`5-signers/signer-menu`, `replace`.
Replacing gives the vault a new address, freezes payments for up to two days and makes every payer update
their records. If the signer has a backup (the list says he does, M4) restoring on a new phone costs none
of that. The plan screen never asks.
Fix: first line on Replace: "Has Ravi got his backup? He can restore on a new phone and nothing
changes." with a link to how.

**M11. Light theme: controls on white cards lose their shape, and floating surfaces grow a slab.**
- `4-setup/create-off_light`, `create-on_light`: the − and + steppers have no fill. Only the disabled one
  shows as a button.
- `5-signers/invite_light`: "Share link" and "Copy" are bare text. In dark they are chips.
- Tab bar on every light Home, and the menu on `signer-menu_light`: a hard grey band sits under the
  surface where a soft shadow should be.
- `change-words_light`, `receive*_light`: black cards on the light page. If this is the app's existing
  look, keep it. If not, it reads as a theme bug.

### Minors

1. `home-server-behind`: "Server behind" is the same green as "Synced". It changes every date to "about".
   Use the warning colour and say what to do.
2. Home rows wrap as "Q1 grants · to / u1k3v8m .... f6d8s0a", leaving "to" alone on a line.
3. `home-ready`: the card's button is "Send now" but the page says cards only open the page.
   Either it sends (then say so in Decisions) or label it "Review".
4. `pay-cancelled-by-me`: the timeline shows "Cancelled by You · Dec 23, 14:20" (the time it was asked)
   while the header says it confirmed 14:31. Keep "Cancel asked 14:20" and add "Confirmed 14:31".
5. `pay-cancelled-by-me`: "Propose again" on a payment I cancelled because I did not want it.
6. `pay-cancelled-no-name`: the timeline has no cancel row at all.
7. `pay-money-gone`: 100 ZEC left the vault by a payment nobody's Zafe knows, under the calm title
   "Not sent". The chevron on the notice has no shown destination.
8. `pay-sending`: "Send again" is offered the moment it is sent. Show it only after a delay.
9. `pay-ready`: the ring is empty though the wait is over.
10. `pay-cancel-confirm`: the confirm does not say the cancel can fail, though the next screen does.
11. Filled against outlined "Propose again" differs between `pay-not-approved`/`pay-pair-lost` (filled)
    and `pay-expired`/`pay-cancelled-*` (outlined) for no visible reason.
12. `policy-on-3of4`: a loose grey sentence between two cards, "With 3 of 4, signers on other software
    can block a cancel." It belongs in "How it's enforced".
13. `policy-change-*`: "It can't be taken back", but `policy-scheduled` offers "Keep 50 ZEC (needs 2 of
    3)". One of them is wrong, or "taken back" needs to say "by you alone".
14. `policy-pending`: the proposer has no way to withdraw. Payments and signer changes both have one.
15. `remove`: button "Propose". Siblings are "Propose and invite" and "Propose and approve". Does this
    one approve?
16. `nina-home`: Recent activity is a bare header with nothing under it.
17. `leaver-after`: "Remove from this phone" sits under "Your key still counts at the old address". No
    warning that removing it gives up the rescue.
18. `leaver-home`: Ravi first hears when two have approved ("Maya and Alex approved replacing you").
    Nothing shows him the proposal. On `leaver-page` his own avatar is not the one the others see.
19. `receive*`: the QR is light modules on a dark card in both themes. Some scanners fail on inverted
    codes. The invite QR is the normal way round.

Motion (`approve.gif`, `cancel.gif`): both do what the table says. On Cancel, the Holds and Network fee
rows vanish as the title changes, so the page jumps shorter under the cross-fade.

---

## 3. Jobs

**Create a vault with a limit.** `create-off` → switch → `create-on` → Create vault. Obvious. One switch,
the rule written out under the controls. Nothing asked twice. Gap: nothing after the button is shown.

**Join.** `join` → Join vault → safety words. Obvious. The policy is shown before joining, which is
right. "relay.zafe.cash" on the first card means nothing to a joiner.

**Propose under the limit.** Not on the page (P3). The screens on disk are fine and identical to today.

**Propose over the limit.** Home → New payment → payee → `compose-waits` → `review-waits` →
`pay-collecting` → `home-collecting`. The best flow here. The wait appears as the amount crosses the
limit, the date is on the review before committing. Nothing to remove. Faults: M2 (100 set aside), and
"Finish & review" is an odd label.

**Approve as someone rushed.** Notification → `home-asked` → Review → `request-waits` → Approve → Home.
Two taps and an unlock. Payee, memo, "First payment to this address", the wait, then the button.
Good order. Faults: the button's claim (M3); "Checked on this phone" explains nothing; at 2.0 text the
button is below the fold (accepted and said). For a policy change the same speed is dangerous (B1).

**Stop a payment you don't recognise.**
- Already approved and waiting: Home row → `pay-waiting` → Cancel payment → confirm → unlock →
  `pay-cancelling` → `pay-cancelled-by-me`. Clear and honest. Keep.
- Still collecting: Review → Decline → `pay-declined-by-me` → Cancel payment → confirm → unlock → ?
  Two decisions and probably two unlocks to say one thing, and the end is not shown (B2). The page argues
  a cancel on the request "would promise more than it does", then offers the same cancel one screen
  later in the same state. Put "Decline and cancel" on the request, or explain on `pay-declined-by-me`
  what Cancel adds to Decline.
- In a 3 of 5 vault: M5.
- If the request is tampered: M6.

**Change the limit.** Settings → Spending policy → Change → type → Propose and approve →
`policy-pending` → other signer approves → `policy-scheduled` → Home row. Proposer's side is clear: the
editor says when it applies and that looser waits. Approver's side is B1. "Not now" is the only way to
say no, so a proposal nobody wants just sits until it lapses; fine, but say when it lapses on the request.

**Replace someone who lost a phone.**
- Proposer: Signers → ⋯ → Replace Ravi → `replace` → Propose and invite → `invite` → Done →
  `change-proposed` → (Nina joins) → `home-change-joined` → Review → words → backup → Approve →
  `change-scheduled` → `home-change-waiting` → `home-after-change` → `receive-new`. Long, but each step
  has one button and the list shows what is left. Asked once each: words, backup, approve. The plan
  screen is the strongest in the set. Faults: M10 (restore not offered), M3 (which clock), no date on the
  approve step.
- Approver: `home-change-ask` → Review → `change-ask` → the same three steps. Clear. The approver compares
  words with Nina separately from the proposer, which is right and is said on the invite.
- New person: `nina-join` → `nina-words` → `nina-backup` → `nina-ready` → `nina-home`. Clear, and she is
  never asked to judge anything she cannot. `nina-ready` miscounts (M4). `nina-home` tells her the
  balance is public only after she is in; `join` should say it.
- The one leaving: `leaver-home` → `leaver-page` → `leaver-after`. Honest ("One signer can't stop it").
  He learns late (minor 18) and can delete a key that still matters without a warning (minor 17).

Screens that could go: none of the journey screens. In "Other states", `pay-stopped`, `pay-declined` and
`pay-not-approved` are one page with three headlines and should be built as one.

---

## 4. Copy

Too many verbs for "undo": Cancel payment, Stopped, Take back, Call it off, Keep 50 ZEC, Keep it,
Decline, Not now, Leave. Use two: **Cancel** (stops it for everyone) and **Take back** (withdraws my own
proposal). "Not now" and "Leave" can stay.

| Where | Now | Shorter / clearer |
|---|---|---|
| compose | Finish & review | Review |
| request | Approve and start the wait | Approve · goes out Thu, Dec 24 |
| request | Checked on this phone | Matches what Maya signed (or drop it; keep Details) |
| request | This phone won't approve it | Can't approve |
| request-refused-time | It can't check the wait now. The server's time is off. | Can't check the date. Try again soon. |
| request-refused-mismatch | It doesn't match what is shown. Don't approve it anywhere. | Don't approve this. It isn't the payment shown. |
| request-refused-again | Only one of this and Ravi's 15 ZEC can go out, and Ravi's has 2 approvals. Maya has to propose it again. | Ravi's 15 ZEC was approved first. Maya must propose this again. |
| request-more-needed | Over 50 ZEC in 7 days. Needs 2 more by Wed, Dec 23. | Over the limit. 2 more approvals by Wed, Dec 23. |
| pay-collecting | By Wed, Dec 23, around 10:00. Then it would go out Thu, Dec 24. | Approve by Wed 10:00. Would go out Thu, Dec 24. |
| pay-waiting | Around 10:00, unless a signer cancels it. | Around 10:00. Any signer can cancel. |
| pay-waiting | Holds · 100 ZEC until then | Locks · 100 ZEC (80 + 20 change) |
| pay-cancelling | Until it confirms, it can still go out Thu, Dec 24. | Not confirmed. Can still go out Thu, Dec 24. |
| pay-cancelled | The cancel confirmed Dec 23, 14:31. / Its cancel confirmed ... | Cancelled Dec 23, 14:31. |
| pay-cancelled-no-name | No signer's Zafe asked for this. Ask Maya and Ravi who did. | Not cancelled from Zafe. Ask Maya and Ravi. |
| pay-not-approved | Your approval works until Sat, Dec 26 / It needed 2 by Wed, Dec 23. Zafe won't approve it now. Signed outside Zafe it could still go out. | Not approved in time / Other software could still send it until Sat, Dec 26. |
| pay-not-approved | The new one replaces this. Only one can go out. | Replaces this one. |
| pay-sent-anyway | It was signed outside Zafe, or the cancel was too late. Ask Maya and Ravi which app they approved with. | The cancel was too late, or other software sent it. Ask Maya and Ravi. |
| pay-money-gone | A payment Zafe doesn't know spent its money | 100 ZEC left the vault outside Zafe |
| pay-ready | No phone has sent it yet. After that it expires. | Not sent yet. Expires after that. |
| pay-cancelling-needs-phone | In this 3 of 5 vault a cancel needs 3 signers' apps. | Needs Maya, Ravi or Sam to open Zafe. |
| review-pair | 18.5 counted + 15 + 30 is over 50 ZEC in 7 days. | With Ravi's 15 ZEC this passes the limit. |
| review-same-money | Both would spend the same 100 ZEC. | Both need the same coins. |
| home-collecting | 100 set aside for your payment | 100 locked by your 80 ZEC payment |
| home-server-behind | Server behind | Server late · dates approximate |
| rule card (everywhere) | Goes out 2 days after it is proposed, unless a signer cancels it. Approve in the first day. | Goes out 2 days after it is proposed. Needs its approvals in the first day. Any signer can cancel. |
| policy editor | In any / Above it, goes out after | Every / Over the limit, wait |
| policy editor | A looser policy always waits. It can't be taken back. | Looser, so it waits. Undoing it needs 2 of 3. |
| policy-on | Counts toward the limit | Sent in the last 7 days |
| policy-pending | If nobody approves, it lapses. | Lapses Wed, Dec 23 if nobody approves. |
| policy-scheduled | Keep 50 ZEC (needs 2 of 3) | Cancel the change (2 of 3) |
| policy-ask | New spending policy / Now up to 50 ZEC in 7 days, out after 2 days | Limit 50 → 200 ZEC in 7 days |
| policy-on-3of4 | With 3 of 4, signers on other software can block a cancel. | Move into How it's enforced |
| policy-off | Time to notice a payment nobody expected. | Self-evident. Delete. |
| policy-enforced | Each Zafe adds up what left and won't approve past the limit without the wait. 2 signers on other software can skip it. | Zafe counts and enforces it. 2 signers using other software can skip it. |
| create | Payments past a limit wait, and any signer can cancel one. | Keep. |
| join | 2 of 3 signers · relay.zafe.cash | 2 of 3 signers |
| replace | The money moves 2 days after the first approval / From the second approval until it moves, nobody can pay from the vault. | Moves 2 days after the first approval / No payments between the second approval and the move. |
| change-ask | 142.3748 ZEC goes to the new address. After 2 approve, nobody can pay until it moves. | Everything moves to a new address. No payments once 2 approve. |
| change-scheduled, leaver-page | Call it off (needs 2 of 3) | Cancel the change (2 of 3) |
| change-step-approve | Ready: you and Nina. Maya hasn't saved hers. | You and Nina are ready. Maya isn't. |
| change-words-differ | This phone won't approve the change. Someone else may hold her invite. Tell Maya before she approves. | Someone else may hold Nina's invite. Tell Maya not to approve. |
| nina-words | Each signer compares four words with you, on a call or in person. If theirs differ, tap Leave. | Read these to each signer on a call. If they differ, leave. |
| nina-home | Since Dec 24. Its balance and payments are public. | Since Dec 24. Anyone with the address sees the balance. |
| leaver-after | Your key still counts at the old address: its signers may ask you to help move money sent there. | Keep Zafe: Maya or Alex may need you to move money sent to the old address. |
| home-late-stuck | It needs 2 of that address's 3 signers. Only you are still in this vault. | Needs you and Maya or Ravi. |
| receive-new | Stop using the old address. Money sent there needs 2 of its signers to move. | Stop using the old address. |
| notifications | Zafe: a signer asked to cancel a payment | Zafe: a cancel was asked |

Inside words to remove from screens: "signed outside Zafe", "other software", "counted", "holds",
"the same 100 ZEC", "server behind", "relay.zafe.cash" (to a joiner), "lapses".

---

## Keep

- **Home as the queue**: Needs you, In progress, Recent. The balance line that says what is free.
- **The In progress row**: ring, "Goes out Thu, Dec 24", amount. It answers the only question.
- **compose-waits**: the pill appearing as the amount crosses the limit, with "Over 50 ZEC in 7 days".
- **The request order**: who, amount, payee, memo, first-payment warning, wait, button.
- **The honest cancel**: Cancelling says "can still go out", Cancelled is the first place "It can't go
  out" appears, Sent anyway exists.
- **Cancel never filled on a page, filled magenta only inside its own confirm**, with "Keep it".
- **The plan screens** (`replace`, `add`, `remove`): three consequences before anything is proposed, and
  the orange line on 2 of 2.
- **The three-step signer request** with one live button at a time, and "They don't match" asking first.
- **Receive during a move** ("This address changes Thu, Dec 24. Ask payers to wait") and the disabled
  New payment with "No payments until Thu, Dec 24".
- **`leaver-page`**: "One signer can't stop it." **`pay-declined-by-me`**: "Ravi can still approve it."
- **"How it's enforced"**: says plainly what the app cannot guarantee.
- **The locked-screen notifications** that carry no amount, payee or name.

## Not checked

- Anything running: these are still images. No taps, no unlock, no keyboard, no scroll behaviour beyond
  the top and end shots.
- Contrast by measurement. By eye, grey secondary text on white cards in light is the weakest pairing.
- Large text in light, at sizes between 1.0 and 2.0, and on phones other than 360 by 640.
- Screen readers, right-to-left, haptics, sound, desktop.
- Whether the rules shown (which clock, what a pre-approval cancel does, what counts toward the limit)
  match what the protocol can do. I judged only whether the screens agree with each other.
- AUDIT.md, RESEARCH.md, `audit/`, `lowfi/`, `build_page.py`.

---

## 5. Against DESIGN.md and response-1.md

Read after everything above was written. "Accept" means I withdraw or lower the finding.

| Mine | Already answered? | Accept? |
|---|---|---|
| **B1** policy request leads with the old limit | Yes, as fixed. Response, safety M7: "the whole new rule as the rule card and the whole old one in a line". DESIGN §5.5 specifies exactly the layout I saw. | **No.** Both rules are on the screen, which was the first review's point. The order and weight are still wrong: the headline is empty, the first number is the old one, nothing says looser, and the button is bare. Stays a blocker. |
| **B2** two meanings of "Cancel payment" | Yes, on purpose. DESIGN §5 opening: "a proposer's take-back is only a log entry". §5.7: "Cancel payment for one signer's cancel and the proposer's own". Response, usability B2 rejects a cancel on the request because "a cancel before k approvals is only a log entry". §4's role table sends a decliner's Cancel to the same place, and §5.2 files it under `pay-stopped`. | **No.** The documents confirm the problem. A log entry and a network cancel share one label, and the reason given for keeping it off the request applies equally to the page one tap later. `pay-stopped` also breaks the design's own rule in §5.1, "Struck through only when it can no longer go out". Stays a blocker. Smallest fix: a second verb and no strike. |
| **M1** three pages that say it could still go out, no action | Yes, as designed. §5.2 lists Button "none" for Declined and Stopped. Response, safety B3. | **No.** The wording was chosen to be true, and it is. A true warning with no action and a headline that sounds like good news is still the wrong page. |
| **M2** 100 held for 80 | Yes. Response, usability M4 and craft M7: "Holds" row on the page, the sentence on compose, and "20 comes back as change" on Home rejected as a third number. | **Partly. Lowered to minor.** I accept no third number on the balance card. I still want the page row to say why (80 + 20 change): "Holds 100" beside "80.00" is the same puzzle one screen deeper. |
| **M3** dates against rules | Partly. §0: an over-limit payment goes out at proposal + 1 day + delay "whenever it was approved". That makes the payment dates right and makes "Approve and start the wait" (§5.3) wrong by the design's own rule. The response's last section says a move date "before the first approval" was corrected; the dates on the signer screens are still proposal + 2 days while the copy says first approval. §4's fixture still says "1 day's wait". | **No.** |
| **M4** one story, different facts | Claimed. Response: "fixture numbers and memos made consistent". §6 round 8: "fixture fixed". | **No.** The items I list are in the current images. Ravi's "Backed up" and the stale 2.0 checks are not mentioned anywhere. |
| **M5** cancel that needs other phones | Partly. §9 lists the missing fact and the intended line: "Needs Maya's or Ravi's phone to open Zafe". | **Partly.** The names are planned and waiting on the bridge; the screen should show the planned line now. No share or remind action is planned. Stays major for that. |
| **M6** tampered request looks like a clock problem | Yes, on purpose. Response, safety M5: "One refused layout". | **No.** One layout is right for "can't approve now". "Doesn't match what is shown" is a different class of event and the design already has the warning card for those (§5.1). |
| **M7** conflicting pair | Yes. Response, usability M9: the sum is shown on request, and "propose with a wait instead" is rejected as the owner's decision. §0 Pairs. | **Partly.** I accept the rule and drop my suggestion of a wait. The sentence is still unreadable and the outcome still is not the first thing said. Stays major on copy alone. |
| **M8** late money stuck | Partly. Response, usability B4: `home-late-stuck` "no longer names people who aren't there", and an Old addresses row is rejected. §9 lists the signer-set fact as needed. | **No.** I accept no extra row. Removing the names left the person with nothing to do. The former signers are known to the app. |
| **M9** large text | Partly. §6 "Remaining, minor, not fixed" and §8a list the signer key wrap, `SignerTag` clipping and two-line titles as shipped-widget changes awaiting the owner. | **Partly.** I accept those as known and owned. Not listed anywhere: "Receive / d", content colliding with a two-line title when scrolled (a side effect of the proposed title wrap itself), "50 ZEC in 7 da…", "Gra…", the small "New payment". The page's "no overflow" should be reworded. Stays major. Criterion 8 in §2 says "both themes" at 2.0; the checks are dark only. |
| **M10** restore before replace | No. | n/a. Stays. |
| **M11** light theme controls | Mostly. Response, craft M12 and §8a: a 1 px edge on `AppButton` secondary, naming steppers and white-on-white. | **Yes for the buttons. Lowered to minor**, on condition the owner approves that widget change. The slab under the tab bar and menu in light is not answered. |
| **P1** light toggle | No. §2 criterion 8 asks for both themes. | n/a |
| **P2** captions, **P3** orphans | No. §2 criterion 5 ("every screen has a drawn way in") is not met for the two orphan screens. | n/a |
| minor 3, "Send now" on the Home card | Yes. §5.4: it stays for Ready to send. | **Yes. Withdrawn.** It is the one card whose button is the action, and it says so. |
| minor 13, "It can't be taken back" | Yes. Response, usability M8: core has no take-back for a policy change; k can undo it. | **Partly.** Fact accepted. The sentence still contradicts the button on the next screen unless it says "by you alone". |
| minor 14, no withdraw on a pending policy change | Yes, same answer. | **Yes. Withdrawn.** |
| minor 18, leaver hears late | Partly. §5.8: the approved-and-waiting notice goes to everyone including the leaver. | **No.** That is still after k approved. He should see the proposal. |
| "Checked on this phone" (copy) | Yes. Response, craft M9: kept as shipped for every vault. | **Yes** for keeping the row. The words still say nothing; that is a shipped-copy change for the owner. |
| Verbs for undo (copy) | Yes. Response, usability M7: "one verb per power". | **Partly.** The idea is right and the execution has four phrases for two powers plus Cancel doing double duty (B2). |

Things the documents raise that I did not, and agree matter before building:

- DESIGN §7.3: a payment that is waiting when a signer change is approved keeps its coins and goes out,
  and what it leaves becomes late money. "No screen says this." It should be on `change-ask` when a
  waiting payment exists, because the approver is choosing that outcome.
- DESIGN §8a: eleven shared-widget changes need the owner's yes. Several findings above (M9, M11) are
  only closed if those are approved, so they are part of this decision, not a footnote to it.
- DESIGN §0 and §5 disagree about the cancel (one member alone against k signatures gathered as phones
  open). §5 says it supersedes §0. The product sentence on the page, "any one signer can ask to cancel",
  matches §5 only because of the word "ask". Home, Create and the policy page say "any signer can cancel".
