# Cold audit (2026-12-23)

Written before any outside research and before opening `renders2/NOTES.md`. Sources: the shipped
phone app in `app/lib/src` (rendered with its own `*_render_test.dart` files, copy read from the
screens), the 60 draft screens in `renders2/`, `spec.md` and `docs/bonsai-spec.md` (the second has
the one-member cancel of 2026-12-23), `crates/zafe-core/src/{payments,overview}.rs` and
`app/rust/src/api/vault_ops.rs`.

Severity: **A** = a person does the wrong thing with money or is told something false. **B** = a
person gets stuck or can't find the thing. **C** = friction, inconsistency, polish.

Walked as: Maya (creates a 2 of 3 with a policy), Ravi (joins by invite, never read anything),
"You" (approver who opens the app from a notification), a member whose phone was stolen, and a
member who saw a payment they don't recognise.

Evidence images: `audit/shipped-*.jpg`, `audit/draft-*.jpg`.

## 1. The shipped app

What works and must stay: one job per screen, the amount as hero, the timeline card with names,
"Checked on this phone", Needs you cards on Home with the action on the card, four tabs, Settings
with everything on the first level. The app already feels like one product.

| # | Sev | Finding | Evidence |
|---|---|---|---|
| S1 | B | A waiting payment's screen is titled **Waiting**, its timeline ends "Waiting out the delay / Sends soon", the note says "Zafe sends it by itself." and a ghost **Cancel payment** sits under it. No date anywhere on the screen, no word on who can cancel or what cancel does. (I first rated this A from `proposal_render_test.dart`, whose harness paints Cancel as a filled teal button with a check and the title "Approved". The shipped screen doesn't: `proposal_screen.dart:413` builds it as ghost. The render test misstates the shipped screen and should be fixed with it.) | `proposal_screen.dart:405-417,455-466`, `proposal_timeline.dart:82`, `proposal_render_test.dart:148-161` |
| S2 | A | Time is hedged everywhere: "Sends in about 24 hours", "Sends soon", "expires in about 2 days". The spec says show the date. A member can't plan a call around "about". | `proposal_status.dart:32-40,57-59` |
| S3 | A | Nobody is told **before proposing** that a payment will wait. Review says "Propose payment"; the proposer learns of a 2-day wait afterwards. `ReviewInfo.waits` exists for the approver and isn't shown either. | `send_screen.dart:757-811`, grep `waits` finds no UI use |
| S4 | A | The vault's balance and payments are public now (transparent address). Receive doesn't say so, though the spec requires it. "How it's protected" still says only signers see everything. | `receive_screen.dart`, `vault_protection_screen.dart:56-58` |
| S5 | B | A payment that is waiting isn't on Home. `needsMyAction` is false for it, so it is one row in Activity among sent ones. The one thing the delay exists for, noticing and stopping, has no surface. Nobody else is told a payment is in its delay unless they open Activity. | `proposal_status.dart:43-46`, `needs_you.dart:268` |
| S6 | B | The rule itself can't be seen anywhere in the app: no policy screen, no row in Settings, nothing in Create, nothing on the invite. A joiner agrees to a vault whose rule they never saw. | `settings_screen.dart`, `create_vault_screen.dart`, `join_vault_screen.dart:247` |
| S7 | B | Cancel has three different meanings behind one label "Cancel payment": take back (proposer alone), one-member cancel, and a k-approval cancellation that opens a second proposal. The confirm text is the only place that differs. After a k-cancel the user is sent to "the cancellation", a second payment object with its own approvals. | `proposal_screen.dart:134-160,428` |
| S8 | B | Home's balance shows the total; "X held for payments" is a small line. With a 2-day wait held money is the normal case, and Send says "Not enough" against a number Home never showed. | `home_screen.dart:892-898`, `send_screen.dart:512-541` |
| S9 | C | Two words for one role: Create, Setup and Join say **members**; Home, Signers, Review and Protection say **signers**. | `create_vault_screen.dart:182`, `signers_screen.dart:49` |
| S10 | C | Three words for one act: "Decline" (button), "Rejected" (title and status), "rejected" in "You rejected this payment". | `proposal_screen.dart:242,439`, `proposal_status.dart:71` |
| S11 | C | Screen titles are statuses ("Approved", "Awaiting votes", "Cancelling") so the same payment changes name as you look at it, and Home's "Send now" card calls a payment "Ready to send" when it was approved long ago. | `proposal_screen.dart:742-745` |
| S12 | C | "Approval window" on Create is jargon with a permanent consequence ("This can't be changed later") placed above the fold of a form a first-time creator can't judge. | `create_vault_screen.dart:221-251` |
| S13 | C | Signers has no way to do anything about a signer. The tab is a list plus "Link a computer". Losing a phone leads nowhere from here. | `signers_screen.dart` |
| S14 | C | "Cancelling: The funds are going back to the vault" describes a transaction; "Sent anyway: It was signed before it was cancelled" is the single most alarming state and reads like a log line. | `proposal_timeline.dart:58-69` |

## 2. The drafts in `renders2/`

Judged from the images alone.

### What is good
- **One sentence for the rule** (policy `07-on`). It reads the way a member would say it and the same
  sentence appears on the invite, in Create, in Settings and on the approver's screen. Keep the idea.
- **The date as a pill** ("Goes out Dec 24, 10:00") on compose, review, request and waiting. One
  element, same words, everywhere. This is the right answer to S2 and S3.
- **"142.3748 ZEC moves Dec 24"** on a signer change: says the consequence in money, not in keys.
- **Real widgets.** Nothing looks foreign to the app.
- Balance card with "to spend now / held until" answers S8.

### What is wrong

| # | Sev | Finding | Evidence |
|---|---|---|---|
| D1 | A | **Built on the old cancel.** "Any 2 of 3 can cancel it before then", "Ask to cancel", "You asked to cancel. 1 more before Dec 24", the Home card "Ravi asks to cancel · Let it go out / Cancel payment". All of this is gone under the 2026-12-23 rule, and with it a third of the over-limit flow. | `audit/draft-3-over-limit.jpg` rows 1-2 |
| D2 | A | **The sentence says the wrong thing.** "Over 50 ZEC a week, a payment goes out 2 days after it's proposed." (a) It reads as a per-payment size test: a member reads "payments over 50". The rule is a running total; a 5 ZEC payment waits if 48 already left. (b) "2 days after it's proposed" hides that the first day is the approval window: approve at hour 23 and it still goes out at hour 48; miss hour 24 and it never goes. (c) "a payment goes out" promises it will; it goes out only if k approve. | policy `07-on`, compare `spec.md` §6 Times |
| D3 | A | **The title "Large payments"** names a thing the vault doesn't have. The policy isn't about large payments; it's about total outflow. The create toggle "Make large payments wait" repeats it. | policy 02-18, new-vault 02-03 |
| D4 | A | **Waiting screen offers a quiet, full-width "Cancel payment"** as the only button, to every member, with no word on what it does or who is told. Under the new rule that button acts alone and at once. It needs to be findable and it needs a confirm that says exactly that. The draft's confirm sheet ("Needs 2 of 3 before…") is on the old rule. | over-limit 07, 09 |
| D5 | A | **"Approvals closed Dec 23" in orange** then "Propose again". The reader can't tell whether money moved. | over-limit 13 |
| D6 | A | **Signer change approval is "Approve and save backup"** with a words-check box above it that looks optional. Two different commitments (I verified Nina's words; I approve moving all the money) in one tap, and the checkbox can be ticked without doing anything. | signer-change 09 |
| D7 | B | **No path between screens.** Every image is an island. How does "You" get from the push to the waiting screen? Where is the waiting payment on Home after approving (06 shows it only as an Activity row "Approved")? How is the policy reached from Home? From a payment that says "Over 50 ZEC this week" can I open the rule? Nothing shows it. | whole set |
| D8 | B | **Policy editing by tapping words in a sentence.** Novel, hides that the pills are controls (no affordance but colour), and at 2.0 text the sentence takes the whole screen so the button and the consequences are below the fold. Struck-through old values inline ("Over ~~50 ZEC~~ 20 ZEC") read as a typo at a glance. | policy 03-11, `audit/draft-360-2x.jpg` |
| D9 | B | **"Ask signers"** as the button for every change. Ask them what? The proposer also approves by tapping it, which the label hides. | policy 03, signer 02 |
| D10 | B | **Signer change: one screen does add, remove, replace and threshold** behind "…" menus and a stepper. The commonest real need, "my co-signer lost their phone", is three levels down (Signers > Change signers > … > Replace Ravi > name sheet). | signer-change 02-05 |
| D11 | B | **"No payments until then"** is the largest cost of a signer change (the vault is frozen for the whole delay) and is a grey line. Home shows a disabled "New payment" with no reason next to it. | signer-change 05, 11 |
| D12 | B | **After the change**: "New vault address / Don't use the old one" full screen, then a Home card, then orange text on Receive. Three places, none says what happens to money sent to the old address. | signer-change 12-14 |
| D13 | B | **Joiner (Nina) is told "You replace Ravi"** and nothing about what she must do next or that her words will be checked by the approvers, one by one. Her side of the words check isn't drawn. | signer-change 07 |
| D14 | C | Screen titles truncate at 2.0 text ("Payment re…", "Large pay…", "Signer cha…"). | `audit/draft-360-2x.jpg` |
| D15 | C | The after-approve screen (05) is a full-screen "Approved" moment with a "Done" button: a dead end the shipped app deliberately removed (after approving it goes back). | over-limit 05 |
| D16 | C | "Holds 100.00 ZEC until then. 19.9999 comes back." Coin bookkeeping as the second line of a payment. True, and nobody's question at that moment. | over-limit 07 |
| D17 | C | "The network holds the wait. Each signer's Zafe checks the amount." is the honest enforcement note and is the smallest text on the screen, in words nobody can act on. | policy 07 |
| D18 | C | No empty, error or offline states; no notification text; nothing for the proposer who is told their payment was cancelled by someone. | whole set |
| D19 | C | Policy with 2 of 2: "Cancelling takes both signers". Now wrong (one member cancels) and the real caveat (it can fail with 2 of 2) is different. | policy 17 |

### What the drafts don't cover at all
- The cancelled-by-someone state from the proposer's side, and the alert when a payment is cancelled with no name (tracker item).
- "Sent anyway" for a waiting payment whose cancel lost the race.
- A member blocking every over-limit payment by cancelling (the stated cost of the new rule): how the others see it and what they can do.
- Changing the approval window, the period (1/7/30 days) in Create.
- Notifications.
- Restoring after a signer change; "Signers shows who has saved the new backup".
- Late money arriving at the old address.
- Policy change approver view for "turn off".

## 3. My view before reading anyone else's

1. The drafts designed **screens for three features**. The product needs **one model the member
   carries in their head**: a payment is *asked*, *approved*, sometimes *waits*, then *goes out*; at
   every point one line says what happens next and when, and what I can do. Policy and signer changes
   are the same object with a different subject.
2. The delay exists so people can notice and stop. So the waiting payment must be **on Home for every
   member**, with its date, and the stop must be one honest tap away, never the primary button.
3. The rule must be stated as a running total and in dates, and its limits (apps enforce the amount,
   the network enforces the wait, cancel can fail in n-of-n) said once, where the rule is set.
4. Everything said in "about N hours" becomes a date. How exact the time may honestly be (it is a block height, not a clock time) is a criterion to set after reading the code.

## 4. After the audit: how the shipped app was seen, and the earlier notes

**Seen end to end.** Ten shipped screens were pumped as they ship (the real widget, fake providers,
`app/tool/screens/ui3_shipped_render_test.dart`): Activity, Signers, Settings, Payment request,
Waiting, Select recipient, Receive, New vault, Join, How it's protected
(`audit/shipped-real-screens.jpg`). Home can't be pumped whole (its `initState` starts the live watch
and the sync), so Home is composed from its exported parts, as the repo's own `home_render_test`
does. Setup (invite, words), Backup, Sending and Sent were read in code and seen through the existing
render tests (`store`, `sending`, `sent_moment`, `welcome`, `protection`).

**`renders2/NOTES.md`, read after writing sections 1 to 3.** It records the earlier review as
quotes ("time is shown in bold but shouldn't amount be shown?", "better to show while setting up the
vault"). Where I agree: amount leads a payment; the rule is visible at creation and on the invite;
spendable isn't the Home hero; gold stays for received money. Where I disagree with the notes' own
choices: the sentence wording (D2), "Large payments" (D3), word-tapping as the editor (D8), one
screen for every kind of signer change (D10), and "Composed, not the shipped widget" for Settings,
Signers, Join, Receive and New vault, which can be pumped for real and are here.

Its open question 2 ("2 days after it's proposed is 24 h to approve plus a 1-day delay") is the
core of D2: the design chose to hide the two phases; I think the member has to see them.
