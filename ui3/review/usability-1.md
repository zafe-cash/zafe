# Usability review 1: ui3 (payments that wait, spending policy, changing signers)

Reviewer came in without DESIGN.md, AUDIT.md or RESEARCH.md. Part 7 was added after reading DESIGN.md. The findings in parts 2 to 5 were not edited afterwards; the few corrections made to this file later (coverage numbers, this header, one severity) are listed at the end of part 7.

## Verdict

The payment page and the dated strip are good and should survive. The design is not ready to build: "Decline" looks like it stops a payment and doesn't, the cancel is promised as final when the design itself shows it failing, a signer change can strand deposits with no way out, and the payee is the weakest thing on the screens where people approve.

Counts, final (after DESIGN.md and one check in the app's code, see part 7): **3 blockers, 12 majors, 15 minors.** As first written, cold: 4 blockers, 13 majors, 14 minors. B1 below was written as a blocker and is now a major; M11 and M13 are now minors.

## 1. How I looked

- Opened `index.html` at 1440 x 900 and 390 x 844 in a named browser session. At phone width the page has no horizontal scroll and the phones render one per row.
- Viewed all 74 dark screens in `screens/` at full size (780 x 1688), one by one.
- Viewed 10 of the 74 small-phone checks at 2.0x at full size and the other 64 as contact sheets (330 px wide each, text still readable). Viewed 1 of the 9 checks at 1.0x.
- Viewed both motion GIFs as frame sheets (2 frames a second).
- Measured contrast on 23 text samples (dark and light) from the JPEGs.

Limits are in part 6. One to state here: I read the page's text, captions included, before I opened the images, so the per-screen read below is not fully cold. Where a screen only made sense with its caption, the table says "caption needed".

## 2. Each screen: what I thought, what I'd tap, how you get in and out

"In" and "out" mean what the screens themselves show. "Not shown" means no screen or control in the set leads there or shows what comes next.

### Home and Activity

| Screen | What I thought it meant, what I'd tap | In | Out |
|---|---|---|---|
| `1-home/home-idle` | A vault with 142.374 ZEC, 2 of 3 must sign. I'd tap New payment. Four tab icons with no labels: I guessed home, history, people, settings. | App open | New payment, Receive, tabs |
| `1-home/home-collecting` | Something for 80 ZEC has 1 of 2 approvals. "Approve by Wed, Dec 23" read as an instruction to me, though I already approved. No payee or note on the row. | After proposing | Row to the payment page |
| `1-home/home-asked` | "80 ZEC, Maya": I read it as 80 ZEC **to** Maya. I'd tap Approve on the card. Caption needed to learn Maya is the proposer. | Notification | Approve, Decline, card |
| `1-home/home-waiting` | 80 ZEC leaves Thursday. "100 held" for an 80 payment made me think a second payment exists. | After 2nd approval | Row |
| `1-home/home-both` | One request, one waiting payment. "12.5 ZEC, Ravi, Audit": again reads as paid to Ravi. | n/a | Card, row |
| `1-home/home-ready` | A payment is late and I must send it. Clear. I'd tap Send now. | Wait ended, no phone on | Send now |
| `1-home/home-cancelled-mine` | Ravi stopped my payment, nothing left. Clear. I'd tap the notice. | Ravi cancels | Notice. How the notice goes away: not shown |
| `1-home/home-queue-tab` | Rejected variant. "2 in the queue" tells me nothing about dates. Agree with rejecting it. | n/a | n/a |
| `1-home/activity` | Open items, then history. "Hosting · expires Dec 29" versus "Approve by" on Home: two words for one thing. "Cancelled by Ravi, Dec 21" sits above "Received, Dec 22". "This week" contains Dec 17 (last week). | Tab | Rows (targets not shown) |

### Payment

| Screen | What I thought, what I'd tap | In | Out |
|---|---|---|---|
| `2-payment/compose-waits` | Typing 80 makes it wait until Thursday. The pill is clear, the line under it is not ("With this, more than 50 ZEC leaves in 7 days"). | Recipient step (not shown) | Finish & review |
| `2-payment/compose-within` | Normal amount entry. | Same | Same |
| `2-payment/compose-held` | I have 142 but can only use 42 because "100 more is held for a payment". The payment is 80. I don't know where the other 20 is. | New payment while one waits | Back only |
| `2-payment/review-waits` | Clear: it waits, anyone can cancel. "Approve by ... around 10:00" is a second date I have to relate to the first. Cancel is cut off at the bottom of the frame. | Compose | Propose and approve, Cancel |
| `2-payment/review-within` | As shipped. | Compose | Same |
| `2-payment/review-pair` | Two payments compete. I can't check "together they pass 50": 30 + 15 is 45. Caption needed (18.5 already sent). | Compose | Propose anyway, Cancel. No way to choose "let mine wait" |
| `2-payment/review-same-coin` | "Both need the same coin in the vault": I don't know what a coin is here. | Compose | Same |
| `2-payment/pay-collecting` | My payment needs one more approval by Wednesday, then waits to Thursday. Clear. | After proposing; Home row | Cancel payment, back |
| `2-payment/pay-waiting` | Goes out Thursday unless cancelled. Clear and the best screen in the set. "Waiting 1 day" contradicts Dec 22 to Dec 24. | Home row; after approving | Cancel payment |
| `2-payment/pay-ready` | Nobody's phone sent it; send by Saturday. Clear. | Home card | Send now, Cancel payment |
| `2-payment/pay-cancel-confirm` | Clear question, clear buttons. Says it "won't go out" as a fact. | Cancel payment | Cancel payment, Keep it |
| `2-payment/pay-cancelling` | It is being cancelled. The timeline already says "Cancelled by You". Nothing says it can still fail. | Confirm, then unlock (not shown) | Back only |
| `2-payment/pay-cancelled-by-me` | Done, nothing left. "Propose again" offered to the person who just stopped it. | Cancelling | Propose again |
| `2-payment/pay-cancelled-by-other` | Ravi stopped mine. The footnote reads as "if Ravi is a problem, remove him". No reason from Ravi. | Home notice | Propose again |
| `2-payment/pay-cancelled-no-name` | Something cancelled it and it wasn't a signer's app. I don't know who "someone who can read this vault" is or what to do. | Not shown | Propose again |
| `2-payment/pay-sent-anyway` | I cancelled 22 minutes before and it went out anyway. Told to "check with the other signers". Check what? | Not shown | None |
| `2-payment/pay-not-approved` | Expired, nothing left. Clear. | Not shown (no Home notice for it) | Propose again |
| `2-payment/pay-declined-by-me` | I said no, and it is still waiting for Ravi. So my no didn't stop it. Cancel payment is here. No way to change my vote. | Not shown (Home after Decline is not shown) | Cancel payment |
| `2-payment/pay-pair` | Mine or Ravi's. Fine. | After proposing | Cancel payment |
| `2-payment/pay-pair-lost` | Ravi's went, mine didn't. Tells me what proposing again costs (waits to Dec 25). Good. | Not shown | Propose again |
| `2-payment/request-waits` | Maya wants 80 ZEC sent to an address. Approve or Decline. "Checked on this phone": checked what? Nothing says I could stop it later. | Home card, notification | Approve, Decline, address row, Details |
| `2-payment/request-within` | Same without the wait. | Home card | Same |
| `2-payment/request-blocked` | "Can't be approved now": I'd wait and try later. Wrong: it can never be approved. | Not shown (does the Home card still say Approve?) | Decline only |

### Policy and setup

| Screen | What I thought, what I'd tap | In | Out |
|---|---|---|---|
| `3-policy/settings-on`, `settings-off` | Policy lives in the vault's group, value in the row. Clear. | Tab | Row |
| `3-policy/policy-off` | Explains the feature in three lines. Clear. The third line's subtitle doesn't belong to it. | Settings | Set a policy |
| `3-policy/policy-set` | Three controls and the rule in words. "Counted over" took a second read. | Set a policy | Propose and approve |
| `3-policy/policy-on` | The rule, how much is used, how it's enforced. Clear. "Approve within 1 day" is a number I never set. | Settings | Change, Turn off (its screen not shown), How it's enforced |
| `3-policy/policy-on-2of2` | Same plus a warning I only half understand. | Settings | Same |
| `3-policy/policy-enforced` | Honest. Three limits of the feature. The cross icon on "A cancel can fail" reads as an error. | How it's enforced | Close |
| `3-policy/policy-change-looser` | Raising the limit applies Thursday. Clear. | Change | Propose and approve |
| `3-policy/policy-change-stricter` | Lowering applies at once. Clear. | Change | Same |
| `3-policy/policy-pending` | My change needs one more approval. I can't take it back; Change and Turn off are gone. | After proposing | Back only |
| `3-policy/home-policy-ask` | Maya wants the limit at 200. Card says Review (the payment card says Approve). | Notification | Review, Decline |
| `3-policy/policy-ask-looser`, `-stricter`, `-off` | Clear. "none can be cancelled by one signer" on the off case is the right warning. | Home card | Approve, Decline |
| `3-policy/policy-scheduled` | Limit changes Thursday. "Ask to keep the current policy": ask whom? Does it need approvals? | Settings. No Home row shown | That link (target not shown) |
| `4-setup/create-off` | New vault form. Spending policy is a bare switch with no hint what it is. | Not shown | Create vault |
| `4-setup/create-on` | The three controls. Fine. | Switch | Create vault |
| `4-setup/join` | I'm joining Grants, 2 of 3, and here is its rule. "relay.zafe.cash" means nothing to me. No names of who is in it. | Invite link | Join vault |

### Signers

| Screen | What I thought, what I'd tap | In | Out |
|---|---|---|---|
| `5-signers/signers` | Three people, all backed up. To replace Ravi I'd look for a button; only "Add a signer" is offered. Rows have no chevron. | Tab | Add a signer, Link a computer, rows (not signalled) |
| `5-signers/signer-menu` | Rename, Replace Ravi, Remove Ravi. Clear once found. | Tap a row | Three items |
| `5-signers/replace` | Says what will happen before I commit: new address, money moves after a day, new backups. Good. Why can I change "Approvals needed" here? | Menu | Propose and invite Nina |
| `5-signers/add`, `remove` | Same plan. The 2 of 2 warning is clear and well placed. | Add a signer; menu | Propose and invite; Propose and approve |
| `5-signers/invite` | Send this to Nina only. Clear. | Replace, Add | Done |
| `5-signers/change-proposed` | Waiting for Nina. Show invite, Take back. Clear. "Invite sent" claims something the app can't know. | Done | Show invite, Take back |
| `5-signers/nina-join` | (As Nina) I replace Ravi in Grants. I don't know who invited me or who the others are. | Invite link | Join vault |
| `5-signers/nina-waiting` | My four words; signers will check them with me. "If theirs differ, stop": stop how? Leave? I'm not asked to back anything up. | Join | Leave. What I see when I'm in: not shown |
| `5-signers/change-ask-proposer` | My own change, Nina joined, now Approve. "Decline" on my own proposal is odd. "Nobody can pay from the vault until then" reads as: frozen from now. | Not shown (no Home row for a change still collecting) | Approve, Decline |
| `5-signers/change-words` | Compare words on a call. Clear. One tap on "They don't match" and I'm out. | Approve | They match, They don't match |
| `5-signers/change-words-differ` | I declined. I should tell the others. There is no button at all, and I am the proposer. | They don't match | None |
| `5-signers/change-scheduled` | Vault moves Thursday, no payments until then. "Ask to cancel the change": by myself, or a vote? | After approvals | That link (target not shown) |
| `5-signers/home-change-ask`, `change-ask`, `-remove`, `-no-policy` | Maya wants a signer change. Clear. | Notification | Review, Decline; Approve, Decline |
| `5-signers/home-change-waiting` | No payments until Thursday, New payment greyed, and the reason is on screen. Receive is still live. | After approvals | Notice, Receive |
| `5-signers/home-after-change` | New address, tell payers. Clear. | Move done | Notice to Receive |
| `5-signers/receive`, `receive-new` | Address, QR, and the plain line that the balance is public. Good. | Home | Share, Copy |
| `5-signers/signers-after` | Nina has no backup. The explanation is a paragraph about "margin". Nothing to tap to fix it. | Tab | Not shown |
| `5-signers/home-late-money` | 0.5 ZEC went to the old address; I can move it. Clear. | Deposit to old address | Move it here (target not shown) |
| `5-signers/home-late-stuck` | 0.5 ZEC is stuck. "Ask Ravi or Dana": Ravi lost his phone, and I don't know who Dana is. | Same | Notice (target not shown) |

### Screens and states nothing leads to, or that lead nowhere

- **No way in shown:** the recipient step; Home after you decline; a Home row for a policy change or signer change that is still collecting approvals or already scheduled (only the approver's card and the frozen-vault notice exist); a Home notice for an expired payment, a "sent anyway" payment, a payment that lost to another, and a cancel with no name; the Home card for a request that is blocked.
- **No way out shown:** `change-words-differ` (no control), `pay-sent-anyway` (no control), `policy-pending` (back only, for the proposer), `request-blocked` (Decline only), `compose-held` (disabled button, no link to the payment that holds the money), `home-late-stuck`.
- **Targets not shown:** Ask to keep the current policy, Ask to cancel the change, Take back, Leave, Turn off (the proposer's side), Move it here, Rename, the notice on `home-change-waiting`, tapping Nina's "No backup".
- **People with no screens:** Ravi, the signer being replaced or removed (is he told? can he cancel the change during the wait?); Nina after the move (her Home, her backup); Maya or Ravi when a payment they did not approve starts its wait.
- **Not designed at all:** every notification's text. The page says they are system UI. For the fourth persona the notification is the first screen.
- **Not shown:** what happens to a payment that is already waiting when a signer change freezes the vault.

## 3. Walkthrough as four people

### A. Co-founder, not technical, approves twice a month

1. Notification (not designed). Unknown what it says. The page's flow diagram sends it to the request screen; the journey caption says Home. Two different first screens.
2. `home-asked`. Notices the card: yes, it is the only coloured heading. Understands it: no. "80 ZEC / Maya / Q1 grants" reads as a payment to Maya. Approve is on the card. This person taps it. They have approved 80 ZEC to an address they never saw. **Blocker 1.**
3. If they tap the card body instead, `request-waits` is clear, and Approve then returns them to Home with the row under In progress (motion sheet). Good feedback: button turns to "Approved", then Home shows "Goes out Thu, Dec 24".
4. What comes next: Home says it. They don't learn they could still cancel unless they open the row. Acceptable.
5. With large text (2.0x) the request screen pins Approve above the address; the first view has amount and wait but no payee, and where the address does show its last characters are cut ("f6…"). Same blocker.

### B. Treasurer, careful, proposes most payments

1. `home-idle` to New payment: fine. Recipient step is not in the set.
2. `compose-waits`: notices the pill as the amount crosses 50 (good). Wants to know how much room is left before typing. Not on this screen; it is three taps away in Settings.
3. `review-waits`: two dates. "Waits until Thu, Dec 24" and "Approve by Wed, Dec 23, around 10:00". The policy says the wait is 1 day. Proposed Dec 22, out Dec 24. A careful person sees 2 days and asks which is true. **Major 2.**
4. `pay-collecting`, `home-collecting`: clear. No way to nudge Maya or Ravi; fine if they get a notification, which I can't see.
5. Next payment while the first waits: `compose-held`. Vault shows 142.374, one 80 ZEC payment is waiting, and 60 is "Not enough ZEC" because "100 more is held". Dead end with no explanation and no link to the thing holding it. **Major 4.**
6. Two small payments in a week: `review-pair`. Told only one can go out. Can't verify the sum on screen, can't pick "let this one wait instead". Proposes anyway and maybe loses the race; then `pay-pair-lost` and a new proposal that now waits. A lot of ceremony for 30 ZEC. **Major 9.**
7. Payment cancelled by Ravi: `home-cancelled-mine`, `pay-cancelled-by-other`. Knows who, not why. Has to phone Ravi. The footnote suggests removing him.
8. Wants to change the limit: `policy-change-looser` is clear. After proposing, `policy-pending` offers no way to withdraw a typo (limit 2000 instead of 200). **Major 8.**
9. Replacing Ravi: on `signers` the only visible button is "Add a signer". Tapping a person's row is not signalled. **Major 12.**

### C. Nina, just invited to replace a signer

1. Gets a link over chat. `nina-join`: vault name, "You replace Ravi", the rule. Doesn't know who sent it from this screen, who else is in the vault, or how much is in it. Told to join only if she expected it: good.
2. `nina-waiting`: four words, and "each signer who approves checks these with you". Who will call? No names until one has already approved. "If theirs differ, stop": the only control is Leave; it isn't named in the sentence.
3. She waits up to two days. The strip gives both dates: good.
4. After Thursday: nothing shown. `signers-after` (someone else's phone) shows her as "No backup", so she was never made to save one, while every other signer had to before approving. If her phone dies that week the vault is one loss from locked. **Major 5.**
5. She never sees a line saying the vault's balance is public, which the Receive screen tells everyone else.

### D. Signer, at night, notification about a large payment they don't recognise

1. Notification: not designed. I can't tell whether it names the amount, the proposer, or says anything about stopping it.
2. `home-asked` or `request-waits`. They don't recognise it. Options: Approve, Decline. They tap Decline. Nothing on either screen says Decline is only their vote.
3. What happened: unknown to them. Home after Decline isn't shown. `pay-declined-by-me` shows the truth: "Waiting for 1 more approval, Ravi". If Ravi's phone is the one that's compromised, or Ravi approves half asleep, it goes ahead. The real stop, **Cancel payment**, is on the payment's page, which they reach only if they go looking in In progress. **Blocker 2.**
4. Suppose they do find Cancel. `pay-cancel-confirm` says the payment "won't go out". `pay-cancelling` says "a few minutes". They go back to sleep. The design's own `pay-sent-anyway` shows a cancel made at 09:40 losing to a send at 10:02, and `policy-enforced` says a cancel can fail. They were told it was stopped. **Blocker 3.**
5. If it went out: `pay-sent-anyway` says "Check with the other signers". No next step, no way in from Home shown.
6. If the payment was already approved by two others while they slept, their first sight is a "wait started" notification (not designed) and the Home row. That path works, if the notification exists and says "you can cancel until Thu 10:00".

## 4. Findings

### Blockers

**B1. You can approve a payment without seeing who is paid.**
- `1-home/home-asked`, `1-home/home-both`, `checks/2-payment_request-waits_360_2x_dark`, every payment page at 2.0x.
- The Home card shows amount, proposer's name, note and wait, then Approve. No payee. The name sits where a payee would be, so "80 ZEC / Maya" reads as "to Maya". The policy and signer cards on the same Home say **Review**; only the money card lets you commit from Home. At 2.0x the request screen pins Approve over the content with the address below the fold, and the address is cut to "u1k3v8m .... f6…" on every payment page and to "To u1k3v8m ....…" on the request.
- Hurts A and D. This is the classic way a shared wallet is drained: a co-signer rubber-stamps.
- Fix: the card says "Maya asks to send" above the amount and "To u1k3v8m…f6d8s0a" under it, and its button is Review, like the other two. Never truncate the tail of an address: wrap it to two lines. At large text, put the address above the wait pill or don't pin Approve until the address has been on screen.
- Principles: error prevention; consistency (three request cards, two behaviours); WCAG 1.4.4 Resize Text (content lost at 200%).

**B2. Decline looks like it stops a payment. It doesn't, and the thing that does is somewhere else.**
- `2-payment/request-waits`, `2-payment/pay-declined-by-me`, `1-home/home-asked`.
- The request offers Approve and Decline. After Decline the payment still waits for another approval. Cancel payment, which one signer can use alone, exists only on the payment's page. Nothing on the request says either fact, and Home after Decline isn't drawn.
- Hurts D most: the person the whole feature exists for.
- Fix: on the request, under the buttons: "Decline is your vote. Ravi can still approve it." Add a third, quiet action on the request itself: "Cancel for everyone". After Decline, land on the payment's page (not Home) so they see "Waiting for 1 more approval, Ravi" and the Cancel button.
- Principles: match between system and the real world ("decline" means "no" to most people); visibility of system status.

**B3. The cancel is presented as final before it is, and when it fails there is nothing to do.**
- `2-payment/pay-cancel-confirm` ("won't go out"), `2-payment/pay-cancelling` (timeline already says "Cancelled by You"), `2-payment/pay-sent-anyway`, `3-policy/policy-enforced` ("A cancel can fail"), `checks/2-payment_pay-cancel-confirm_360_2x_dark`.
- The confirm states an outcome the system can't promise. Cancelling gives "a few minutes" with no risk. Sent anyway shows 22 minutes not being enough, then says "Check with the other signers". At 2.0x the confirm shows only the destructive button; "Keep it" is not in view.
- Hurts D and anyone cancelling a wrong address: they stop chasing the problem when they should be on the phone.
- Fix: confirm says "Stops 80 ZEC to u1k3v8m…f6d8s0a once the network confirms it." Cancelling says "Not final yet" and, when the send time is under an hour away, "It goes out at 10:00 if this hasn't confirmed." The timeline entry is "Cancel sent by You" until confirmed. Sent anyway gets the reason in plain words and an action: who approved, a "Remove a signer" link if someone's software blocked it, and the Tx ID. Make the dialog scroll or stack so both buttons are visible at 200%.
- Principles: visibility of system status; help users recognise, diagnose and recover from errors; error prevention.

**B4. A signer change can strand money, and the design walks people into it.**
- `5-signers/home-change-waiting`, `5-signers/receive`, `5-signers/home-late-stuck`, `5-signers/receive-new`.
- For the whole wait, Receive stays live and (as drawn) still hands out the address that dies on Thursday, with no warning. After the move, money sent to the old address needs 2 of the old signers. In the headline scenario Ravi has lost his phone and has no backup, so "old signers" means you and Maya only; once one more change happens it is stuck, and `home-late-stuck` says "Ask Ravi or Dana to help move it" with no screen for what Ravi or Dana would do. Dana appears nowhere else.
- Hurts the treasurer and whoever pays the vault on a schedule.
- Fix: from the second approval, Receive shows the new address (it is known once Nina has joined) with "Use from Thu, Dec 24", or shows the old one with "Stops working Thu, Dec 24". Keep a permanent "Old addresses" row under Receive with the balance at each and a Move button. Don't let a signer be removed while an old address they are needed for holds money, or say so on the plan screen. Give the removed signer a screen.
- Principles: error prevention; recovery from errors.

### Majors

**M1. "Zafe sends it by itself" is not true as written.**
- `2-payment/pay-waiting` versus `2-payment/pay-ready` ("No phone sent it on Thu, Dec 24. After Sat, Dec 26 it expires.").
- A proposer reads "by itself", closes the app, and the payee is unpaid two days later.
- Fix: "The first signer's phone that opens Zafe after 10:00 sends it. If none does by Sat, Dec 26 it expires."

**M2. The dates don't add up to the rule, and approvals carry no time.**
- `2-payment/review-waits`, `pay-waiting` ("Waiting 1 day", proposed Dec 22 10:00, out Dec 24 10:00), `3-policy/policy-on` ("Approve within 1 day. It goes out 1 day after that"), page intro ("waits 1, 3 or 7 days after it is approved").
- Three descriptions: 1 day after approval; 1 day after the approval deadline; "Waiting 1 day" on a 2-day gap. The approval window is a second number nobody set (the editor has only "Counted over" and "Wait above the limit"). Timeline rows "Approved by Maya / You" have no time, so no one can check.
- Hurts the treasurer; also D, who needs to know exactly how long they have.
- Fix: one sentence everywhere: "Goes out Thu, Dec 24, 10:00 (2 days after it was proposed)". Timestamps on approvals. If the approval window always equals the wait, say "1 day to approve, then 1 day wait"; if it's fixed, say so in the editor.

**M3. Rows don't say what the payment is.**
- `1-home/home-collecting`, `home-waiting`, `1-home/activity`.
- In progress rows show status, approvers and amount. No payee, no note. Two 80 ZEC payments look the same. Activity's "Sent / 3 ZEC" is the same.
- Hurts the treasurer (many open items) and D (which one is the odd one?).
- Fix: second line is note or short address: "Q1 grants · to u1k3…s0a". Status and date stay as the title.
- Principle: recognition rather than recall.

**M4. "100 held" for an 80 ZEC payment, with no explanation and no way through.**
- `1-home/home-waiting`, `2-payment/compose-held`, `pay-cancelling`.
- Fix: say what is true in user terms: "80 goes out Thu, Dec 24. 20 comes back as change then. 42.3748 free now." On `compose-held`, link the line to the payment that holds it. Better, split deposits so a payment only ties up what it sends.

**M5. The new signer is never asked to back up, and has no "you're in" state.**
- `5-signers/nina-waiting`, `5-signers/signers-after` (Nina: "No backup"), `5-signers/replace` ("Every signer saves a new backup. Each does it before they approve").
- Fix: Nina saves her backup before her words screen, or as the first thing after the move with a Needs you card. Show her Home after the move. On `signers-after`, the "No backup" row should offer "Remind Nina".

**M6. Text at 200% loses the content the design depends on.**
- `checks/1-home_home-both_360_2x_dark` and every Home at 2.0x: "100 held until Thu, D…", "All of it moves Thu, D…", "2 of 3 signers to …". The page argues the date is in the balance card so it stays in the first screenful on a small phone; at large text the date is the part that is cut.
- Notices: "Ravi cancelled…", "No payments …", "The vault has …", "0.5 ZEC at an …". Strip title: "No signer aske…". Sheet title: "How it's enfor…". Chip: "Leaves" clipped. Signer keys wrap to three lines. Signer request: the first view shows "Nina" with "replaces Ravi" under the pinned footer.
- "New payment" does not grow with the text size while "Receive" next to it does; the selected chip in the policy editor does the same.
- The page says three things cut off and all are in shipped widgets. I count nine places, four of them new in this design.
- Fix: wrap, never ellipsize, anything carrying a date, a name, an amount or an address.
- Principle: WCAG 1.4.4 Resize Text.

**M7. Three kinds of "stop" with three different powers and near-identical words.**
- Payment: "Cancel payment" (one signer, alone). Policy change waiting: "Ask to keep the current policy" (`3-policy/policy-scheduled`). Signer change waiting: "Ask to cancel the change" (`5-signers/change-scheduled`). Unapproved signer change: "Take back". Own signer change after Nina joined: "Decline" (`change-ask-proposer`).
- `policy-change-looser` says a looser policy "waits like a payment over the limit", and `replace` says a signer change "waits like a payment past the limit". A payment that waits can be cancelled by one signer. "Ask" says otherwise. I can't tell which is true, and neither target is drawn. If one signer can cancel a signer change, the signer being removed can veto their own removal; if not, the "like a payment" line is wrong.
- Fix: decide, then use one verb per power. One signer alone: "Cancel". Needs approvals: "Propose to keep 50 ZEC (needs 2 of 3)". Proposer withdrawing their own: "Take back", everywhere.

**M8. A proposer can't take back a policy change, and can't recover from a mistaken tap on a signer change.**
- `3-policy/policy-pending`: no action. `5-signers/change-words-differ`: no action, and one mis-tap on "They don't match" declines for good. `2-payment/pay-declined-by-me`: no way to change a vote.
- Fix: Take back on `policy-pending`. A confirm on "They don't match" ("Decline this change?"). On `change-words-differ`: "Take back and invite again" for the proposer, "Tell Maya" (share sheet) for others.
- Principle: user control and freedom.

**M9. Competing payments: the message can't be checked, the approver's screen misleads, and there is no choice.**
- `2-payment/review-pair`, `review-same-coin`, `request-blocked`.
- "Together they pass 50 ZEC in 7 days": the screen shows 30 and 15. "Can't be approved now" implies later; it means never. "Coin" is an inside word. The proposer can't choose to let theirs wait instead.
- Fix: show the sum ("18.5 sent + 15 + 30 = 63.5 of 50"). Blocked request: "Can't go out. Ravi's 15 ZEC was approved first. Maya has to propose it again." with Decline renamed "Dismiss". Offer "Propose with a 1-day wait instead".

**M10. Nobody but the approvers can see a policy or signer change coming on Home.**
- Only `home-policy-ask` / `home-change-ask` (needs you) and `home-change-waiting` (frozen) exist. A looser limit that is scheduled, or a change still collecting approvals, has no Home row; `policy-scheduled` is only in Settings.
- Hurts the third signer who didn't approve: the limit quadruples on Thursday and their Home is unchanged.
- Fix: In progress rows for both: "Limit 200 ZEC from Thu, Dec 24" and "Nina replaces Ravi · 1 of 2 approved".

**M11. The first screen of the night scenario doesn't exist.**
- Notifications are "shown as text only" and I found no text. The flow diagram and caption disagree on where it lands.
- Fix: write the four that matter (asked to approve; wait started; cancelled; sent anyway) with amount, proposer, date and the verb: "Maya, Ravi approved 80 ZEC. Goes out Thu 10:00. Open to cancel." Land on the item's page, not Home.

**M12. Replace and Remove are hidden behind an unsignalled tap.**
- `5-signers/signers`: rows have no chevron or menu mark; the visible buttons are Add a signer and Link a computer.
- Someone whose colleague lost a phone will tap Add a signer and end with 2 of 4 and the lost key still in the vault.
- Fix: a "⋯" or chevron on each row; or on `add`, a line "Replacing someone? Tap their name instead."

**M13. One signer can stop every waiting payment, and the proposer gets no reason.**
- `2-payment/pay-cancelled-by-other`, `1-home/home-cancelled-mine`.
- The canceller isn't asked why, so the proposer must call them; the footnote ("If one keeps doing it, the others can remove them in Signers") reads as an accusation on what is usually a helpful act.
- Fix: one optional line on the cancel confirm ("Why? Wrong address"), shown on the notice. Move the removal line to "How it's enforced".

### Minors

1. `2-payment/request-waits`: "Checked on this phone" doesn't say what was checked. Say it or drop it.
2. `2-payment/request-waits`: the timeline is under Details; the policy and signer requests show it open. Same page pattern, two behaviours.
3. `1-home/home-collecting` and `activity`: "Approve by Wed, Dec 23" versus "expires Dec 29" for the same thing.
4. `1-home/activity`: "This week" holds Dec 17; "Cancelled by Ravi, Dec 21" is above "Received, Dec 22".
5. Balance is 142.374 on Home and 142.3748 everywhere else. That's truncated, not rounded, and the product wants exact values.
6. Amounts switch form: "80" (compose, Home), "80.00" (pages), "12.5" / "12.50".
7. Sample data disagrees with itself: "18.5 of 50 sent" against one 3 ZEC Sent row; Hosting is 12.5 in Activity and 30 on the pair screens; the 12.5 compose shows note "Q1 grants", its review says "Audit". These make it hard to trust any number on the page.
8. `4-setup/create-off`: "Spending policy" switch with no hint. One line: "Make large payments wait".
9. `4-setup/join`, `nina-join`: "relay.zafe.cash" on the invite; the joiner can't judge it.
10. `5-signers/replace`: an "Approvals needed" stepper on a replace invites an accidental threshold change. Move it behind "Change approvals needed".
11. `5-signers/change-ask*`: "Nobody can pay from the vault until then" sits in a "would" strip and reads as already frozen. The plan screen says it starts at the second approval.
12. `5-signers/change-proposed`: "Invite sent". The app made a link; it can't know it was sent.
13. `2-payment/pay-cancelled-by-me`: "Propose again" is the main button for the person who just cancelled, possibly for a wrong address. It should open compose with the address editable, and say so.
14. Tab bar: four icons, no labels; the clock-with-arrow for Activity and the gear and people are guessable, but the vault icon top-left and the green bar at the top-right edge aren't. (Shipped app, noted only.)

Contrast: the 23 samples I measured were all above 5.7:1 (lowest: white on the light-theme New payment button). No contrast finding.

## 5. Copy

Lines that are unclear, wordy, self-evident or use inside words, with a replacement.

| Screen | Now | Problem | Instead |
|---|---|---|---|
| compose-waits | "With this, more than 50 ZEC leaves in 7 days." | Wordy | "Over 50 ZEC in 7 days." |
| compose | "Finish & review" | "Finish" adds nothing | "Review" |
| review-waits | "More than 50 ZEC would leave in 7 days. Any signer can cancel it while it waits." | Wordy | "Over 50 ZEC in 7 days. Any signer can cancel until then." |
| review, pages | "Approve by Wed, Dec 23, around 10:00" | "around" isn't an exact value | "Approve by Wed, Dec 23, 10:00" |
| pay-collecting | "Then it waits until Thu, Dec 24." | "waits until" hides what happens | "Then goes out Thu, Dec 24, 10:00." |
| home-collecting | "Approve by Wed, Dec 23" | Reads as an order to someone who approved | "Maya or Ravi, by Wed, Dec 23" |
| activity | "Hosting · expires Dec 29" | Second word for "approve by" | "Hosting · approve by Dec 29" |
| home-asked | "Maya" under the amount | Reads as payee | "Maya asks to send" above the amount |
| home-waiting | "100 held until Thu, Dec 24 · 42.3748 free" | 100 is not the payment | "80 goes out Thu, Dec 24 · 42.3748 free" |
| compose-held | "100 more is held for a payment until Thu, Dec 24." | Same | "An 80 ZEC payment holds 100 until Thu, Dec 24." (tappable) |
| pay-waiting | "Unless a signer cancels it. Zafe sends it by itself." | Second sentence untrue | "Any signer can cancel before then. The first phone to open Zafe after 10:00 sends it." |
| pay-waiting | "Waiting 1 day / Over 50 ZEC in 7 days" | Wrong length | "Waits until Thu, Dec 24, 10:00" |
| request-waits | "More than 50 ZEC in 7 days. Approve by Wed, Dec 23, around 10:00." | Two facts, one grey line | "Over the 50 ZEC limit. Approve by Wed, Dec 23, 10:00." |
| request-waits | "Checked on this phone" | Checked what | "Amount and address checked on this phone" or remove |
| pay-cancel-confirm | "80 ZEC to u1k3v8m .... f6d8s0a won't go out. Maya and Ravi see that you cancelled it. It can be proposed again." | Promises; third sentence self-evident | "Stops 80 ZEC to u1k3v8m…f6d8s0a once the network confirms. Maya and Ravi will see it was you." |
| pay-cancelling | "Confirming on the network, a few minutes. The 100 ZEC it held is free again after that." | Sounds done | "Not final yet. Confirms in a few minutes, then 100 ZEC is free." |
| pay-cancelling timeline | "Cancelled by You" | Not yet | "Cancel sent by You" |
| pay-cancelled-by-other | "Any signer can cancel a payment while it waits. If one keeps doing it, the others can remove them in Signers." | Accusing | "Any signer can cancel a waiting payment." |
| pay-sent-anyway | "The cancel didn't confirm before the payment went out. Check with the other signers." | No cause, no action | "Your cancel lost. 80 ZEC left at 10:02. Ask Maya and Ravi which app they approved with." |
| pay-cancelled-no-name | "No signer asked for this in Zafe" / "Someone who can read this vault sent the cancel another way." | Inside words | "Cancelled outside Zafe" / "No signer's Zafe sent this. Ask Maya and Ravi who did." |
| review-pair | "Only this or Ravi's 15 ZEC can go out" / "Together they pass 50 ZEC in 7 days. The one approved first goes out. The other has to be proposed again." | Sum can't be checked | "18.5 sent + Ravi's 15 + this 30 is over 50. The first one approved goes out. The other must be proposed again." |
| review-same-coin | "Both need the same coin in the vault." | "coin" | "Both would spend the same 100 ZEC deposit." |
| request-blocked | "Can't be approved now" | "now" is false | "Can't go out" |
| policy-on | "Above that" / "Approve within 1 day. It goes out 1 day after that, unless a signer cancels it." | "after that" is ambiguous | "Over that: 1 day to approve, then 1 day wait. Any signer can cancel." |
| policy-set | "Counted over" | Odd | "Per" (chips: day, 7 days, 30 days) |
| policy-set | "Wait above the limit" | Fine but long | "Wait" |
| policy-off | "Setting or changing it takes 2 of 3" / "Every payment still needs 2 approvals." | Subtitle unrelated | Drop the subtitle |
| policy-change-looser | "Looser than now, so it waits like a payment over the limit. The current policy holds until then." | Wordy | "A higher limit waits 1 day. Until then: 50 ZEC." |
| policy-pending | "You asked: limit 200 ZEC, now 50. If approved by Wed, Dec 23 it applies Thu, Dec 24." | Dense | "Limit 200 ZEC (now 50). Needs Maya or Ravi by Wed, Dec 23. Applies Thu, Dec 24." |
| policy-scheduled | "Ask to keep the current policy" | Ask whom | "Cancel this change" or "Propose to keep 50 ZEC" |
| policy-enforced | "Signers who all use other software can skip it." | Hard to parse | "If every approver uses other software, the limit isn't checked." |
| policy-enforced | "It works when the signers approved in Zafe. Approvers on other software can hold back their part, and then a cancelled payment still goes out." | "their part" | "A cancel needs the approvers' apps to help. Zafe always does. Other software may not, and then the payment goes out." |
| nina-waiting | "Each signer who approves checks these with you, on a call or in person. If theirs differ, stop." | "stop" isn't a button | "Maya and [name] will call you to compare these. If theirs differ, tap Leave." |
| replace | "A change of signers waits like a payment past the limit. From the second approval until it moves, nobody can pay from the vault." | Long | "After 2 approve, the vault is locked for 1 day, then moves." |
| change-ask | "142.3748 ZEC goes to a new address. Nobody can pay from the vault until then." | Reads as frozen now | "After 2 approve: no payments until it moves." |
| change-ask-proposer | "Decline" | Own proposal | "Take back" |
| change-proposed | "Invite sent" | Unknown | "Invite made" |
| change-scheduled | "Ask to cancel the change" | As above | "Cancel the change" or "Propose to cancel" |
| signers-after | "1 signer hasn't saved a backup yet. The vault keeps working if up to 1 signer loses their device, but each loss without a backup uses up that margin." | "margin" | "Nina hasn't saved a backup. If her phone and one more are lost, the money is lost." |
| receive-new | "New since Dec 24. Don't use the old address. Money sent there needs 2 of its old signers to move." | "its old signers" | "New since Dec 24. Money sent to the old address may be stuck." |
| home-late-money | "Needs 2 signers who were in the vault before Dec 24" | Makes me work out who | "You and Maya can move it" |
| home-late-stuck | "It needs 2 of that address's signers and only you are still in this vault. Ask Ravi or Dana to help move it." | Names with no path | "Needs you and Ravi or Dana, who left the vault." plus a button that makes a request they can open |
| activity | "This week" | Holds last week | "Last 7 days" |

Lines to keep as they are: "Goes out Thu, Dec 24" / "Approved by Maya and you"; "Ravi cancelled your payment" / "Nothing left the vault."; "Keep it"; "Propose and approve"; "Time to notice a payment nobody expected."; "Anyone with this address can see the vault's balance and payments."; "Every signer must approve every payment. One phone lost without a backup locks the vault."; "none can be cancelled by one signer".

## 6. What works: keep these

1. **The payment page** (`pay-waiting`, `pay-collecting`, `pay-ready`): amount and address, one outlined strip with what happens next and the date, who did what, one quiet action. I understood each state in one read. The strip saying "would" before approvals decide it is a real help.
2. **Review says the consequence before you commit, and the button says what it does.** "Waits until Thu, Dec 24" on review and "Propose and approve" on the button; the same on the signer plan ("The vault gets a new address / 142.3748 ZEC moves after a 1-day wait / Every signer saves a new backup").
3. **The cancel confirm's shape and the named notice.** "Cancel this payment?" with "Cancel payment" and "Keep it" avoids the Cancel/Cancel trap, names the payment and who will see it. "Ravi cancelled your payment. Nothing left the vault." on Home is exactly right.
4. **Honesty about limits.** "How it's enforced", the 2 of 2 warning, "Sent anyway" existing at all, the public-balance line on Receive, the old-address warning. Most wallets hide these. (B3 is about the confirm contradicting them, not about removing them.)
5. **Home as the queue**: Needs you, then In progress, then Recent activity, with the frozen-vault state explaining why New payment is grey. The rejected "2 in the queue" row shows why this is better. Also keep: looser changes wait and stricter ones don't, said in one line; the policy as two cases in words that update under the controls; the joiner seeing the rule before joining.

## 6a. Not checked

- Not a cold read in the strict sense: I saw every caption before the images.
- Light theme: 2 of 74 screens at full size (`home-waiting`, `pay-waiting`), plus contrast samples from them. The rest not viewed.
- The 1.0x small-phone checks: 1 of 9 viewed.
- 64 of the 74 checks at 2.0x were read from contact sheets, not full size.
- The page's own controls: I did not use the theme switch or click a phone to enlarge it. I opened the image files directly.
- Motion: frame sheets only; I did not judge timing or feel. Haptics can't be judged from a page.
- Whether the cancel dialog scrolls at 2.0x (a still can't tell me), and anything else interactive: these are images, not a prototype.
- Target sizes: not measured. Nothing looked under 44 pt at 1.0x.
- Contrast figures come from JPEG pixels (peak text colour against the most common background colour), so they are estimates.
- Screen readers, a real device, right-to-left, desktop: not checked (the page says the same).
- Whether the protocol really behaves as the copy says (who can cancel what, when the vault freezes, what "held" means). I only report where screens contradict each other.
- The shipped screens the page reuses (recipient step, unlock, backup flow): not in the set.
- `lowfi/` and `audit/` images: not opened.

## 7. After reading DESIGN.md

Written after parts 1 to 6. "Accept" means I'd drop or lower the finding.

### What DESIGN.md answers

| Finding | What DESIGN.md says | Accept? |
|---|---|---|
| B1 approve without the payee | Home cards carry the action "as shipped" (5.1, approach C). The payment card's Approve is today's behaviour; only the wait text is added. | **No.** Being shipped doesn't make it safe, and this design raises the stakes: the card is now the door to large payments. The design's own policy and signer cards say Review. The proposal notification (5.5) does name the payee, but as "u1k3…", a prefix only, which verifies nothing. |
| B2 Decline doesn't stop it | Deliberate. Section 0: decline is a vote. Section 4's role table: not voted yet gets "Approve, Decline. Nothing else on the request: same two buttons as every request." Cancel appears on the page after any vote. | **No.** The table proves the designer knows the two "no"s differ and chose to keep the stronger one off the request for symmetry. Consistency is the wrong thing to protect on the one screen where a suspicious signer decides. At least say "Ravi can still approve it" and land on the page after Decline (5.2 sends them to Home). |
| B3 cancel promised as final | Criterion 3: "The stop is honest ... It never claims to be guaranteed." Section 0 spells out when it fails. But 5.4 fixes the confirm's words as a waiting payment "won't go out". | **No.** The design fails its own criterion 3 on the confirm. Criterion 4 ("never a promise that a payment 'goes out'") is also broken by "Goes out Thu, Dec 24" and "Zafe sends it by itself"; I think "Goes out ... unless a signer cancels it" is fine, so I'd fix the criterion, not the strip. |
| B4 stranded deposits | Open question 5 names the stuck case and says "nothing here draws that" (stale: `home-late-stuck` is drawn). Section 0: the old address "still works for whoever holds k old keys". Receive during the wait: not mentioned. | **No.** Known and left open. The live Receive button during the wait isn't considered anywhere. |
| M1 "sends it by itself" | Section 0: "By any member's phone, by itself. If none does: Ready to send for 2 days, then it expires." | **No.** The fact is known; the screen copy drops the condition. |
| M2 dates don't add up | Section 0: "24 h to approve from the proposal, then the delay. Goes out at proposal + 1 day + delay, whenever it was approved." So the screens' dates are right and the rule is fixed-time. | **Partly.** I accept the arithmetic. The words are still wrong in three places: the page intro ("after it is approved"), "Waiting 1 day" on a payment approved on day one (it waits up to two), and "Approve within 1 day" shown as if it were part of the policy the group set. Approval times are still missing. "Around 10:00": accepted, it is a block height; I withdraw the copy rows that remove "around". |
| M4 "100 held" | Section 4 fixture: "It holds one 100 ZEC coin: 42.3748 free." | **No.** Explained to the reader of the spec, not to the user. |
| M5 new signer's backup | Map 5.2: "Invite link ► Join ► words ► backup ► Home". `signers-after` is meant to show "who has saved the new backup". | **Partly.** Good that a backup step is intended for joiners. But the drawn joiner flow goes Join to the waiting screen with no backup, and `signers-after` shows the joiner as the one without. Either she is asked and skipped it (then say so on her phone) or she was never asked. Still major until her side is drawn. |
| M6 large text | "Remaining, minor, not fixed (shipped widgets)": titles, `SignerTag`, key wrap, `BalanceCard`'s second line, `NoticeCard`'s title. 5.3 lists "`BalanceCard.heldText` to 2 lines" as a `lib` need. | **Partly.** Titles and key wrap: accept as minor. The balance line and notice titles carry this design's dates and names, so they are not minor, and the fix (two lines) is already known; the checks should show it. Not listed at all: address tails cut on every payment page, and "Keep it" out of view on the confirm. |
| M7 three kinds of stop | Section 0: a scheduled policy change "k can cancel it before then. One member can't." A signer change: "One member can't cancel it." 5.3: "Ask to keep the current policy (it proposes the current policy again and takes k)". Also 5.4: "Cancel payment for every kind of cancel", including a within-limit payment where a cancel "takes k approvals". | **Partly.** The rule is clear, and it removes my worry that a leaving signer could veto. The copy then misleads in the other direction: "waits like a payment over the limit" (policy editor, signer plan) tells people one signer can stop it. And "Cancel payment" now covers three powers (alone; take back; needs k). Drop "like a payment", put "needs 2 of 3" in the link text. |
| M8 no take-back | Round 4 and open question 2: core has no take-back for a policy change; whether it lapses is unspecified. Open question 1: "Take back" on a signer change is drawn but may not exist. | **Partly.** A protocol limit, fairly flagged. Then `policy-pending` must say so: "Can't be taken back. Lapses Wed, Dec 23 if nobody approves." and the editor should warn before the button. `change-words-differ` having no action, and no confirm on "They don't match", are not addressed. |
| M9 competing payments | Section 0 "Pairs (decided ...)": only one of the two can ever be sent, nobody waits. Round 5 fixed the numbers (18.5 counted + 15 + 30). | **Partly.** The rule is a product decision; accepted. The sum still isn't on the screen, "coin" is still an inside word, and "Can't be approved now" is still wrong. |
| M10 no Home row for changes | 5.3: `change-scheduled` is "Reached: In progress row"; `policy-pending`, `-scheduled`: "the row, a card". | **Partly.** Intended, not drawn. Criterion 5 ("every screen has a drawn way in") isn't met for these, nor for `pay-sent-anyway` and `pay-cancelled-no-name` ("Activity, alert": the alert notices are in the build list, not in the screens). `pay-not-approved` via Activity: accepted. |
| M11 notifications | 5.5 has the full table. "Maya proposed 80 ZEC to u1k3…. It would wait until Thu, Dec 24." and, when the wait starts, to everyone: "Not expecting it? Any signer can cancel it." Plus a reminder the day before for 3 and 7 day waits. | **Yes, mostly. Lowered to minor.** The wait-start text is exactly what persona D needs. What remains: put the table on the page; give the address head and tail; land the wait-start one on the payment's page; and note the design's own caveat that a phone that is off hears nothing. |
| M13 no reason on cancel | Open question 3: considered and cut ("a typing step at the worst moment"). | **Yes. Lowered to minor.** A fair trade. The tone of the footnote on `pay-cancelled-by-other` still stands. |
| Minor 7 (18.5 against one 3 ZEC row) | 5.3 says the label is "Counted in the last 7 days" (not "sent", because approved-but-unsent payments count). | The screens (`policy-on`, `policy-pending`, `policy-scheduled`, `policy-on-2of2`) still say "Sent in the last 7 days". The render is behind the spec. |
| Minor 10 stepper on Replace | Deliberate: "a stepper prefilled with today's number". | No change; still an easy slip on the heaviest action. |
| Minor 2 (Details closed on the payment request) | Shipped screen. | Accept. |
| Tapping "You" on Signers | Open question 7: not drawn. | Agreed it is open. |

### Not answered anywhere in DESIGN.md

M3 (rows don't name the payment), M12 (Replace and Remove behind an unsignalled tap), "Decline" on your own signer change, Receive staying live during the wait, a removed signer's view, what happens to a waiting payment when a signer change freezes the vault, "Can't be approved now", "Checked on this phone".

### DESIGN.md's criteria, scored against the screens

| Criterion | Result |
|---|---|
| 1 Next and when | Pass on the pages. Fail at large text, where the date is the part cut. |
| 2 Nobody misses a wait | Pass on paper (notification table, Home row). Not shown on the page. |
| 3 The stop is honest | Fail: "won't go out"; "Cancelled by You" while cancelling. "One tap away" also fails for someone who hasn't voted: Cancel is not on the request. |
| 4 Rules read as what happens to me | Mostly pass. "Counted over", "coin", "held" don't. |
| 5 Reachable | Fail: see the list at the end of part 2. |
| 6 One object | Mostly pass. Breaks: Approve on one card and Review on two; timeline hidden on one request and open on two; five verbs for stopping. |
| 7 Nothing for those who don't use it | Pass, as far as the no-policy screens show. |
| 8 Real | Pass for 1.0x. At 2.0x see M6. |
| 9 Plain multisig | Pass. |


### Checked in the app's code afterwards: what the Home card's Approve does

No still can show this, so I read `app/lib/src/features/home/needs_you.dart` (lines 274 to 290). On a payment card, **Approve opens the request screen** (`openProposal`); it does not approve. Only "Send now" acts from the card, after an unlock. **Decline on the card does decline at once** (`declinesProvider.decline`), without opening anything.

So B1 as written overstates the first half. Corrected:

- **B1 is a major, not a blocker.** What stands: the card reads as "80 ZEC to Maya"; its button says Approve but reviews, while the two new cards say Review for the same thing; at 2.0x the request screen pins Approve above the address, which is below the fold, and cuts the address tail on every payment page. For someone on large text that last part is still "approve without seeing the payee". Walkthrough A step 2 is wrong where it says they "have approved"; they land on the request.
- **B2 gets worse.** Decline is the one decision that does commit from Home, with nothing seen, and it is the one that looks like a stop and isn't.

### Fixes I'd now word differently

- **B2:** "Cancel for everyone" on the request is only true for a payment that waits. A payment within the limit can be taken back only by its proposer and otherwise needs k (section 0). On those, the line is just "Decline is your vote. Ravi can still approve it."
- **M1:** my replacement ("the first phone that opens Zafe") invents a mechanism. Section 0 says a signer's phone sends it by itself. The honest version: "A signer's phone sends it. If none is on by Sat, Dec 26, it expires."
- **B4:** Receive during the wait is not drawn. I said "as drawn" it hands out the old address; what is drawn is only that the Receive button stays live on `home-change-waiting`. The finding is that the state is missing and the button invites it.
- **M6, one more case:** `checks/5-signers_home-change-ask_360_2x_dark` (viewed late): the card's detail is cut to "· vault moves Th…".

### Counts after DESIGN.md and the code check

**3 blockers** (B2, B3, B4), **12 majors** (B1, M1 to M10, M12), **15 minors** (the 14 listed less minor 2, which I accept as shipped, plus M11 and M13).

### What was corrected in this file after part 7 was first written

The header note and the verdict's counts and wording; the coverage numbers in parts 1 and 6a (74 screens, not 73; 10 checks at full size, not 15; the unused page controls); this section. Findings, walkthroughs and the copy table in parts 2 to 5 are as first written, including the parts this section corrects.
