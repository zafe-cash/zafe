# Safety review 1: do the ui3 screens tell the truth?

Reviewed cold on 2026-12-23: `ui3/index.html`, the images in `ui3/screens/` and `ui3/checks/`, and the
render sources `app/tool/screens/ui3_*.dart` (for exact copy). Checked against the code in
`~/zafe-bonsai` at `ca00ba4`. Sections 1 to 4 were written before opening `DESIGN.md`, `AUDIT.md` or
`RESEARCH.md`. Section 6 marks what `DESIGN.md` already answers.

**Verdict: not ready to build.** The layout is sound and most dates are right, but three screens state
that money is safe ("Cancelled", "Expired", "Nothing left the vault") in cases where the code says it can
still leave or already has.

Counts: 3 blockers, 14 majors, 15 minors.

Paths: `core/` = `~/zafe-bonsai/crates/zafe-core/src/`, `bonsai/` = `~/zafe-bonsai/crates/zafe-bonsai/src/`,
`api/` = `~/zafe-bonsai/app/rust/src/api/`. Screens are `ui3/screens/<folder>/<name>_{light,dark}.jpg`.

## 0. Which rules I used

The two specs disagree, so the code decided.

| Rule | `docs/bonsai-spec.md` | `spec.md` on the branch | Code |
|---|---|---|---|
| Cancel a waiting payment | one member | k members | one member (`core/payments.rs:887-943`, `993-1020`) |
| What counts to the limit | earlier-logged open payments count | proposer-only ones don't | earlier-logged count (`bonsai/spending.rs:69-71`) |
| Period | 7 days | 1, 7 or 30 days | 1, 7 or 30 (`bonsai/rules.rs:46-72`) |
| Members (§7) | key differs = "new person" | key differs = refuse | not built; I used `spec.md` §7 |

`docs/bonsai-spec.md` says it stopped on 2026-12-22 yet holds decisions dated 2026-12-23. One of the two
files should be deleted (minor, process).

## 1. Blockers

### B1. "Cancelled. Nothing left the vault." is shown when the money was taken by an unknown transaction
- Screens: `2-payment/pay-cancelled-no-name`, and any Cancelled page whose cause the app never saw.
- Copy: "No signer asked for this in Zafe. Someone who can read this vault sent the cancel another way."
  and "Cancelled, Dec 23, 14:20. Nothing left the vault."
- Evidence: a payment whose coin was spent by *any* other transaction becomes `CoinsSpentElsewhere`
  (`core/payments.rs:180-181`, `bonsai/history.rs:259-266`), and that is shown as `Stage::Cancelled` (`core/overview.rs:110-112`).
  `lost_to` is set only when the spender is another logged payment (`core/overview.rs:174-191`). The app
  can tell a cancel from a theft: the spender is this payment's own cancel only if
  `payment_cancelled_by` matches (`core/vault.rs:882-889`, used at `core/overview.rs:282-289`); an
  unknown spender lands in `unapproved` (`core/overview.rs:290-293`). `PaymentView` carries neither fact.
  So when k signers on other software spend the coins somewhere else, this page says nothing left.
- Fix: show this page only when the spender is this payment's cancel. Otherwise the title is "Not sent"
  and the notice is "Its coins were spent by a payment Zafe doesn't know", linking to the unapproved-spend
  alert. Never print "Nothing left the vault" in that branch. Code needs a field: who spent the coin
  (own cancel, a logged payment, unknown).

### B2. "Cancelled" and "won't go out" are shown before anything stops the payment on the network
- Screens: `2-payment/pay-cancel-confirm` ("80 ZEC to … won't go out"), `pay-cancelled-by-me`,
  `pay-cancelled-by-other`, `1-home/home-cancelled-mine` ("Nothing left the vault"), and the page text
  "Any one signer can cancel a waiting payment, alone and at once."
- Evidence: there are three different things behind the one word.
  1. **Take back.** The proposer cancelling before anyone else approved only writes a log entry
     (`core/payments.rs:896-903`). No cancel transaction exists. The proposer's own signature is in the
     log and stays valid until expiry.
  2. **Cancel with fewer than k cancel signatures.** `stop` returns "stopped" when the payment simply
     isn't approved (`core/payments.rs:1019`), the stage becomes `Cancelled` at once
     (`core/overview.rs:105-112`), and the coins are counted as free again (`core/payments.rs:563-578`).
     The cancel transaction is sent only with k signatures (`core/vault.rs:875-880`,
     `core/payments.rs:1114-1123`). Other phones add theirs only when they next open, and only if
     someone other than the proposer approved (`core/payments.rs:945-971`).
  3. **Cancel that is mined.** Only this one is final.
  In cases 1 and 2 a holder of k−1 keys on other software can add signatures off the log and the payment
  goes out on its date. The honest signature it needs is already there. Example: 3 of 5, two stolen
  phones, one deceived approver. A third signer cancels; cancel signatures are 2 of 3; every phone shows
  "Cancelled. Nothing left the vault." The cancel is sent only when a fifth signer's phone next opens
  and adds its signature. If it doesn't open before Thursday, 80 ZEC leaves. If the only honest
  signature was the proposer's own, no phone ever adds one and it leaves regardless. `spec.md` §5 already requires the
  wording: "can still be sent until it expires. The app says so."
- Fix (words changed, not added):
  - Confirm body: "Stops 80 ZEC to u1k3v8m .... f6d8s0a. Maya and Ravi see that you cancelled it."
  - Until the cancel is mined or the payment expires, the title is "Cancelling" and the strip says what
    it waits for: "Confirming on the network" or "Needs Maya's or Dana's phone to open".
  - Case 1 and a cancel that can never reach k: title "Stopped", last step "Stopped by You. Approvals
    already given work until Sat, Dec 26."
  - "Nothing left the vault" only once the cancel is mined or the expiry height has passed.
  - Code needs: a stage for "cancel asked, not yet sendable", and the count of cancel signatures.

### B3. "Expired. Nothing left the vault." one day after proposing, with "Propose again" as the filled button
- Screen: `2-payment/pay-not-approved`. Copy: title "Expired", "Not approved in time. It needed 2
  approvals by Wed, Dec 23. Nothing left the vault.", primary "Propose again".
- Evidence: the code has no such state. A waiting payment is `Open` until its expiry height, which is
  lock + 2 days, Saturday in the example (`core/payments.rs:182-197`, `bonsai/rules.rs:123-137`).
  Replay accepts an approval at any time (`core/vault.rs:781-823`); only honest apps refuse a late one
  (`bonsai/check.rs:986-988`). So until Saturday the payment can still be completed by signers on other
  software and go out Thursday. If another signer approved it (k ≥ 3), its coins also stay held until
  Saturday (`bonsai/spending.rs:48-50`, `73-75`), though the page says it is over.
- Why it can cost money: the proposer's own approval holds the old payment's coins on their phone
  (`bonsai/spending.rs:73-75`), so "Propose again" builds the new payment from *other* coins. If the old
  one is then completed outside Zafe, both are mined and the payee is paid twice.
- In the fixture the button also fails: the old payment holds the 100 ZEC coin on the proposer's phone
  until Saturday, 42.3748 is free, and proposing 80 again answers "not enough". The double payment needs
  a vault with enough other coins.
- Fix: before the expiry height the title is "Not approved" and the last step reads "Needed 2 approvals
  by Wed, Dec 23. Your approval works until Sat, Dec 26." Keep "Propose again" as the one button, but
  make it replace the old payment: the new one spends a coin of the old one, so only one can ever be
  mined. Core has this (`replaces`, `core/payments.rs:730-742`) but uses it only when coins are short
  and the old one was taken back. "Cancel payment" is not the answer here: for the proposer it is a
  take-back, a log entry that spends nothing (`core/payments.rs:896-903`, see B2). Code needs: a derived "approvals closed" flag (tip > lock − delay), and the bridge must send
  the lock height for Open payments (`api/vault_ops.rs:215-224` sends 0).

## 2. Majors

### M1. The wait is called "1 day" where it is up to two
- Screens: `pay-waiting` and `pay-cancel-confirm` (step "Waiting 1 day"), `pay-ready` ("Waited 1 day"),
  `5-signers/change-scheduled` ("Waiting 1 day"), `5-signers/replace` ("moves after a 1-day wait"), the
  rule card on `3-policy/policy-on`, `4-setup/create-on`, `4-setup/join` ("Approve within 1 day. It goes
  out 1 day after that").
- Evidence: the lock is proposal + 24 h + delay, fixed when proposed (`bonsai/rules.rs:123-137`). It does
  not move when approvals arrive early. Approved one hour after proposing, a "1 day" payment waits 47
  hours; a 7-day one goes out 8 days after proposing.
- Fix: never print a duration next to a date. Step: "Waiting until Thu, Dec 24". Rule card: "Goes out 2
  days after it is proposed, unless a signer cancels it. Approve in the first day." (2, 4 or 8 for the
  three delays). Replace: "142.3748 ZEC moves 2 days after you propose".

### M2. "Sent in the last 7 days: 18.5 of 50 ZEC" is not the number the limit uses
- Screen: `3-policy/policy-on`, `policy-on-2of2`, `policy-pending`, `policy-scheduled`.
- Evidence (`bonsai/spending.rs:142-163`): the count leaves out payments that waited (the 80 ZEC in the
  example would not appear, though it was sent), and adds open payments that this member approved, that
  someone other than the proposer approved, or that were logged earlier. It differs per phone. No bridge
  call returns it without a draft payment (`api/vault_ops.rs:115-120`, `416-445`).
- Fix: label "Counts toward the limit", value "18.5 of 50 ZEC", and include open payments. If the bridge
  can't supply it, drop the row. Code needs the count in `PolicyInfo`.

### M3. "Held" and "free" are wrong in four cases
- Screens: `1-home/home-collecting`, `home-waiting`, `home-ready`, `2-payment/compose-held`,
  `pay-cancelling`.
- Evidence:
  1. `held` counts only payments someone other than the proposer approved
     (`bonsai/spending.rs:121-132`), but `free` on my phone also excludes coins of anything I approved,
     my own proposals included (`bonsai/spending.rs:73-75`, `107-119`), plus dust
     (`bonsai/payment.rs:778-791`). On `home-collecting` I proposed 80, the card shows 142.374 with no
     second line, and New payment then says "42.3748 available".
  2. "held until Thu, Dec 24" ends at the expiry height plus 30 blocks if nothing is mined, Saturday
     (`bonsai/spending.rs:48-50`).
  3. After a cancel is mined, the page says Cancelled while the coins stay held for 30 more blocks,
     about 12 minutes (`core/payments.rs:151-162`).
  4. A cancel spends one coin and pays a fee (`bonsai/payment.rs:749-762`), so "The 100 ZEC it held is
     free again" and "Nothing left the vault" are each off by the fee.
- Fix: show the line whenever free < total, and always lead with free: "42.3748 free · 100 held until
  Thu, Dec 24". For my own unapproved proposal: "42.3748 free · 100 set aside for your payment". After
  the lock passes: "held until Sat, Dec 26". Cancelling: "Its coins are free again in about 15 minutes."

### M4. "Sent" can be shown with nothing on the network
- Screens: the Sent row and page (shipped widgets reused on Home and Activity), `pay-ready`,
  `1-home/home-ready`.
- Evidence: `Stage::Sent` is set from a log entry any member can write once k approved
  (`core/vault.rs:699-706`, `core/overview.rs:114`). It needs no transaction. A member on other software
  can make every phone show Sent for money that hasn't moved. Honest phones still try to send on each
  sync (`core/payments.rs:423-470` doesn't read the flag), so the harm is the false word, and a payee
  told "sent". An honest broadcast that is dropped looks the same, then flips to Expired. In the other direction, "No phone sent it on Thu, Dec
  24" appears the block the lock ends, before any phone has tried (`core/payments.rs:186-192`).
- Fix: "Sent" only when mined (the app has `tx_chain_facts`). Before that: "Sending". Keep Send now
  available until mined. Show Ready to send only after some minutes past the lock.

### M5. "Checked on this phone" sits on a payment this phone refuses, and only one refusal has a screen
- Screen: `2-payment/request-blocked` shows "Can't be approved now" and, below it, the tick "Checked on
  this phone".
- Evidence: a held coin is a refusal (`bonsai/check.rs:359-372`), and the bridge then returns
  `verified: false` (`api/vault_ops.rs:518-529`). The tick must not render. Refusals with no screen,
  each reachable in normal use:
  - approvals closed for a waiting payment: `TooLateToSign` (`bonsai/check.rs:986-988`), see B3
  - the count changed since it was proposed, so it now needs a wait it doesn't have: `MustWait`
    (`bonsai/check.rs:961-968`). Happens when another payment is approved first, or the policy got
    stricter
  - the policy was turned off or its delay changed after proposing: `MustNotWait`, `TooLateToSign`,
    `WaitTooLong` (`bonsai/check.rs:977-991`)
  - the server's tip is over 30 minutes from the phone's clock, or its height doesn't fit the clock:
    `StaleTip` (`bonsai/check.rs:446-448`), `OffTheClock` (`core/payments.rs:274-276`)
  - a coin this phone hasn't seen yet: `UnknownCoin`
  - a real mismatch between what is shown and what is signed: `UnexpectedOutput`, `WrongFee`, `Burns`
- Fix: one refused layout. Pill "This phone won't approve it", one line with the reason in plain words,
  no tick, Approve disabled. Three reason groups are enough: "Has to be proposed again", "Can't check
  now: the server's time is off", "Doesn't match what is shown. Don't approve it elsewhere."

### M6. The "cancel is weaker" line appears for 2 of 2 only
- Screen: `3-policy/policy-on-2of2` ("With 2 of 2, a signer on other software can block a cancel.").
- Evidence: a cancel needs k cancel signatures (`core/vault.rs:875-880`). With m approvers holding
  theirs back it fails when n − m < k. One such approver breaks every k = n vault. k − 1 of them break
  every vault with k > (n + 1) / 2: 3 of 4, 4 of 6, 5 of 7. `spec.md` §6 names that threshold.
- Fix: show the line when k > (n + 1) / 2, with the vault's own numbers: "With 3 of 4, signers on other
  software can block a cancel."

### M7. A policy request shows one changed number, not the rule being approved
- Screens: `3-policy/policy-ask-looser` ("Limit 200 ZEC", "Now 50 ZEC in 7 days"), `policy-ask-stricter`,
  `3-policy/home-policy-ask` ("limit 200 ZEC, now 50"), `policy-pending`, `policy-scheduled`.
- Evidence: a change replaces all three values at once (`bonsai/rules.rs:74-79`, `157-163`, signed
  message `166-187`). A request that raises the limit and also cuts the period from 30 days to 1, or the delay
  from 7 days to 1, has no defined hero. "Limit 200 ZEC" would hide the larger change.
- Fix: the hero is always the whole new rule, "200 ZEC in 7 days, then 2 days' wait" (see M1 for the
  wait), and "Now" is the whole old one. Emphasise the parts that differ.

### M8. At large text the payee and the terms are below the pinned Approve
- Screens: `checks/2-payment_request-waits_360_2x_dark.jpg`, `checks/5-signers_change-ask_360_2x_dark.jpg`,
  `checks/1-home_home-waiting_360_2x_dark.jpg`.
- Evidence (the images): on the payment request, the address and "Checked on this phone" are off screen
  while Approve is live. On the signer change, only "Nina" is visible above Approve; who leaves, the
  amount, the date and the new k are below. On Home the money line reads "100 held until Thu, D…": the
  date and the free amount are both cut.
- Fix: at large text put the payee directly under the amount, above the wait pill. Let the balance
  card's second line wrap to two lines. For signer and policy requests, keep Approve disabled until the
  strip has been scrolled into view.

### M9. Dates come from a block count added to "now", so a lagging server shows too much time
- Screens: every "Goes out", "Approve by", "Applies", "Vault moves" date.
- Evidence: the app turns heights into time as (height − tip) × 25 s (`proposal_status.dart:11-14`).
  Signing refuses a stale tip, but display does not. A server one day behind shows Thursday's payment as
  going out Friday, which is one day more to cancel than exists. Separately, the times in the timeline
  ("Proposed by Maya, Dec 22, 10:00", "Cancelled by Ravi, Dec 23, 14:20") are whatever the author's
  phone wrote (`core/vault.rs:196-239`, the `at` fields); a modified client can write any time.
- Fix: anchor dates on the tip's own block time (`bonsai/chain.rs:19-22`). When the tip isn't fresh,
  replace "Synced" with "Server behind" and prefix dates with "about". No change to timeline copy, but
  never compute a deadline from an `at` time.

### M10. Nothing is designed for the signer who is being removed
- Screens: none. Journey 6 shows the proposer, the approver and the newcomer.
- Evidence (`spec.md` §7): the leaver is a member until the money moves, then loses the mailbox. With a
  policy there is a wait in which they are the person most likely to know the change is wrong ("Ravi
  lost his phone" is the proposer's word; the safety words prove who holds the invite, not that Ravi
  agreed). One member can't cancel a change, so they must reach k − 1 others in time.
- Fix: two states on the leaver's phone. Needs you card: "Maya asks to remove you · vault moves Thu, Dec
  24", opening the same change page with "Ask to cancel the change" instead of Approve. Afterwards a
  Home notice: "You left Grants on Dec 24. The old address still needs 2 of you, Maya and the others."

### M11. An open waiting payment shows its approval deadline but not the date it could leave
- Screens: `1-home/home-collecting` ("1 of 2 approved · Approve by Wed, Dec 23"), `1-home/activity`.
- Evidence: a server that withholds one approval from one phone (`spec.md` §6, "A server that hides log
  entries") leaves that phone at "1 of 2" while the payment waits and then leaves. One signature plus
  the date is everything that phone can know, and the date is fixed from the start
  (`bonsai/rules.rs:123-137`).
- Fix: detail line "Approve by Wed, Dec 23 · would go out Thu, Dec 24". Same words as the payment's
  page.

### M12. Nothing at the moment of approval says the payee is new
- Screens: `2-payment/request-waits`, `request-within`.
- Evidence: the request shows "To u1k3v8m .... f6d8s0a" (7 + 7 characters) and the proposer's memo in
  quotes. An approver who knows the payee recognises neither a swapped address nor a first payment. The
  wallet already knows every address it has paid (`core/overview.rs:295-311`).
- Fix: under the address, only when true: "First payment to this address". Nothing when it was paid
  before.

### M13. Notifications put the amount, the payee, the vault's name and co-signers' names on the lock screen
- Source: `DESIGN.md` §5.5 (read after the findings above; notifications are not drawn on the page).
- Copy: "Grants: payment needs your approval / Maya proposed 80 ZEC to u1k3…", "Cancelled by Ravi",
  "Grants has a new address".
- Evidence: the app has a "Hide amounts" switch (`3-policy/settings-on`) and receipts never carry the
  vault name or members (`AGENTS.md`, "Receipts"). A locked phone on a table tells whoever sees it that
  its owner co-signs a vault with at least 80 ZEC, and with whom.
- Fix: lock-screen text without amount, payee or names: "Zafe: a payment needs you", "Zafe: a payment
  goes out Thu, Dec 24. Any signer can cancel it." Full text after unlock (Android private visibility
  with a public version; iOS hidden previews). "Hide amounts" also hides them in notifications.

### M14. Nobody is told when a looser policy or a signer change starts its wait, or when a payment needs sending
- Source: `DESIGN.md` §5.5. The table notifies a proposed change, and a payment's k-th approval.
- Evidence: "turn the policy off, then drain" is the attack the policy delay exists for (`spec.md` §6,
  Changing the policy), and a signer change hands the vault to a new key set. Both wait exactly so
  non-approvers can object, and neither has an "approved, takes effect Thu" notice. "Ready to send"
  needs a tap within two days or the payment expires (`bonsai/rules.rs:14`), and has no notice either.
- Fix: three rows, same pattern as the waiting payment: "Policy changes Thu, Dec 24", "Vault moves Thu,
  Dec 24" (to everyone, the leaver included), "A payment is ready to send, before Sat, Dec 26".

## 3. Minors

1. `1-home/home-asked`: the card's detail is the proposer's memo, unquoted, followed by app text ("Q1
   grants · waits until Thu, Dec 24"). A memo like "approved by Ravi" reads as status
   (`needs_you.dart:90-104`). Fix: quote the memo, as the request page does.
2. `pay-waiting`: "Zafe sends it by itself." A phone has to wake (`spec.md` §6). Fix: delete the
   sentence; `pay-ready` covers the miss.
3. `pay-ready`, `home-ready`: "send by Sat, Dec 26" ends around 10:00 on Saturday, not at the end of the
   day. Fix: "send before Sat, Dec 26, 10:00".
4. `pay-ready` offers "Cancel payment" after the lock. It races every phone's send. Fix: keep it, and
   have Cancelling say "It may already be going out."
5. `review-pair`, `review-same-coin`, `pay-pair`, `request-blocked`: "The one approved first goes out."
   It is the one mined first. And in a 2 of 2 neither can be approved: each proposer's phone holds its
   own payment's coin, so it refuses the other's (`bonsai/spending.rs:73-75`,
   `bonsai/check.rs:184-189`, `359-372`; traced, not run). "Ravi's was approved first" is then false.
   Fix: "Only one of them can go out." and, when blocked by my own payment, "Take yours back to approve
   this one."
6. `pay-pair-lost`: "Proposed again now, it waits until Fri, Dec 25" doesn't fit the Dec 22 timestamps
   (it would be Thursday). Compute it from a live quote or drop it.
7. `pay-sent-anyway`: "The cancel didn't confirm before the payment went out" is also shown for a
   taken-back or declined payment (`core/overview.rs:216-217`) and for a cancel that could never be
   sent. Fix: "It was signed outside Zafe or the cancel was too late."
8. New strings print bare names ("Ravi cancelled your payment", "Only this or Ravi's 15 ZEC", "Maya and
   Ravi see that you cancelled it"). A self-given name must carry its short key (`member_label.dart`).
   Build them with `memberLabel` and check the 360 px width.
9. `policy-ask-*`, `home-policy-ask`: "Decline" has no log entry behind it for policy changes
   (`core/vault.rs:179-240`). Fix: label it "Not now", or add the event.
10. `policy-pending`: a looser change that isn't approved in 24 h disappears from the list without a
    word (`core/overview.rs:141-156`); a stricter one stays open for ever. This answers the page's open
    question. Fix: one Recent activity row, "Policy change not approved".
11. `policy-scheduled`: "Changes Thu, Dec 24" is per phone. A phone that first sees the approvals late
    enforces the old policy for one full delay from then (`bonsai/rules.rs:370-391`). Use the bridge's
    `next_height`, never the change's own height.
12. `review-waits`, `review-pair`: Review shows a quote; `pay` plans again up to three times before
    proposing and approving (`core/payments.rs:755-769`), so what is approved can differ (a wait
    appears, a rival appears). The payment's page then shows the truth; add a one-line notice there when
    it differs from Review.
13. `pay-collecting`: "Approved by You" is assumed. The proposer's approval can fail after the proposal
    is logged (`core/payments.rs:808-811`). State needed: "Proposed by You", then an Approve button.
14. `5-signers/receive-new`: after a change the new address is withheld until this phone has saved the
    new backup (`core/payments.rs:372-382`). Receive needs the "Back up first" state for members who
    didn't approve.
15. `3-policy/policy-enforced`: "Signers who all use other software can skip it" reads as all of them.
   k is enough (`spec.md` §6, Who enforces what). Fix, with the vault's number: "2 signers on other
   software can skip it."

## 4. States the code can produce, and where they are shown

| State (code) | Screen | Note |
|---|---|---|
| Open, mine, only I approved | `pay-collecting`, `pay-pair` | |
| Open, mine, my approval failed | none | minor 13 |
| Open, theirs, no vote from me | `request-waits`, `request-within` | |
| Open, I declined | `pay-declined-by-me` | |
| Open, I approved, more needed (k ≥ 3) | none | same layout as collecting; low risk |
| Open, approvals closed (tip > lock − delay) | `pay-not-approved`, wrongly as Expired | **B3** |
| Open, this phone refuses it | `request-blocked` for one reason | **M5** |
| Open, two payments each hold the other's coin | none | minor 5 |
| Declined by n − k + 1 (`Stage::Declined`) | none | **missing**: it can still be approved and sent (`core/payments.rs:1223-1230`); `spec.md` §5 wants that said |
| Taken back by proposer | shown as Cancelled | **B2** |
| Cancel asked, not sendable yet | shown as Cancelled | **B2**, missing |
| Cancelling, cancel broadcast | `pay-cancelling` | |
| Cancelled, cancel mined, named | `pay-cancelled-by-me`, `-by-other`, `home-cancelled-mine` | |
| Coins spent by this payment's cancel, nobody asked | `pay-cancelled-no-name` | |
| Coins spent by an unknown transaction | `pay-cancelled-no-name`, wrongly | **B1** |
| Coins spent by another logged payment (`lost_to`) | `pay-pair-lost` | |
| Cancelled by a k-approval payment to ourselves (`Cancelled::Replaced`, payments that don't wait) | none in ui3 | shipped screens, kept (see section 6) |
| Waiting | `pay-waiting`, `home-waiting`, `activity` | |
| Approved, lock passed, unsent | `pay-ready`, `home-ready` | |
| Sent by log entry only | shipped Sent | **M4** |
| Sent, then dropped, then Expired | none | **missing** |
| Sent anyway | `pay-sent-anyway` | minor 7 |
| Expired after Ready to send | none | minor: needs "Not sent in time" |
| Policy: off, on, set at creation | `policy-off`, `policy-on`, `create-on` | |
| Policy: looser change pending | `policy-pending`, `policy-ask-looser`, `-off` | |
| Policy: looser change lapsed | none | minor 10 |
| Policy: stricter change pending | `policy-ask-stricter` | never lapses |
| Policy: scheduled | `policy-scheduled` | per phone, minor 11 |
| Policy: approval refused (`StartsTooSoon`, `StaleTip`, `bonsai/rules.rs:293-321`) | none | minor: reuse the M5 layout |
| Two policy changes proposed on the same rule | none | the loser vanishes (`core/vault.rs:851-855`) |
| Phone offline or tip stale | none ("Synced" on every Home) | **M9** |
| Server's height off the clock | none | **M5** |
| Lost the race at the log (`NoLongerFine`, approve after cancel) | none | button error is enough |
| Not enough because of holds | `compose-held` | |
| Crosses a network upgrade | none | `spec.md` §6 wants "the date from which it can be proposed" |
| Leaver during and after a signer change | none | **M10** |
| Address withheld until backup | none | minor 14 |

## 5. Attacks on people: what is on screen at the decision

| Attack | What the design shows | Enough? |
|---|---|---|
| Rushed or deceived approver | Amount, proposer, wait date, short address, memo, one filled Approve. Home's Approve opens the request, it doesn't approve (`needs_you.dart:278-283`) | Mostly. Missing: new-payee line (M12); payee off screen at large text (M8); the tick on a refused payment (M5) |
| Look-alike address | 7 + 7 characters, "Full address" one tap away | Not for a swapped address of a known payee: M12 |
| Member naming themselves as someone else | Tile and name. The app already drops duplicate names and shows a self-given name with its key (`api/vault_log.rs:93-101`, `member_label.dart`) | Yes, if the new strings use `memberLabel` (minor 8) |
| Fake invite | Vault name, k of n, server, the rule, "Join only if you expected this invite", then words | Yes. Everything on `join` before the words is the invite's own claim; the server name is the useful tell and is shown |
| Attacker with k − 1 phones | Nothing distinguishes it, and nothing can at the request. After it: the wait and cancel | **No**: B2 and B3 are exactly this attacker. M6 for which vaults can't cancel |
| One member who keeps cancelling | Name of the canceller, and one line: the others can remove them | Yes. Honest about the cost. Note a cancel before k approvals is free for them (a log entry, `core/vault.rs:610-629`) |
| Fake "new address" message | `receive-new` and `home-after-change`: "Don't use the old address", new since a date | For members, yes. Payers can't be protected by the app. The removed signer plus one old signer can move late money anywhere; "needs 2 of its old signers" says so without naming the risk |
| Lock-screen notifications | Not drawn on the page | See section 6 |

Section 4 of the brief, per screen:

| Action | Thing authorised shown before the button? |
|---|---|
| Approve payment (`request-waits`) | Yes at 1.0 text. No at 2.0 (M8) |
| Cancel payment (`pay-cancel-confirm`) | Yes: amount and address in the confirm. The promise is too strong (B2) |
| Approve policy change (`policy-ask-*`) | Partly: one field, not the rule (M7). The date is prominent |
| Propose policy change (`policy-change-*`) | Yes: the rule in words updates above the button |
| Approve signer change (`change-ask*`) | Names, k, amount and date: yes at 1.0. The joiner's key is a tile only; the words step binds it. No at 2.0 (M8) |
| Propose signer change (`replace`, `add`, `remove`) | Yes. `remove` carries the 2 of 2 warning |

## 6. What DESIGN.md already answers

Read after sections 0 to 5 were written. Screens and `DESIGN.md` disagree in one place (M2).

| Finding | Answered? | Where, and what is left |
|---|---|---|
| B1 unknown spender shown as Cancelled | No | §9 asks for a flag on "a cancel sent without a Cancel entry". That is the benign half. The unknown-transaction half isn't mentioned |
| B2 Cancelled before anything is on chain | No | §0 says "Shown as Cancelling until the cancel is mined" and criterion 3 says the stop "never claims to be guaranteed", but the confirm says "won't go out" and take-back and under-signed cancels go straight to Cancelled in code. §5.4 keeps "Until then it can still be sent" only for payments that don't wait |
| B3 Expired after one day | No | §0 states "Not approved in 24 h: it can't be any more" as a fact. It is true of honest apps only. §9 lists `approve_by_height` as a bridge need |
| M1 "1 day" | No | §0 has the right rule ("proposal + 1 day + delay, whenever it was approved"); the copy doesn't follow it |
| M2 the count's label | Mostly | §5.3 and round 5 say "Counted in the last 7 days" and name the bridge need. The rendered screen still says "Sent in the last 7 days" (`ui3_policy.dart:174`), and §5.3's definition leaves out earlier-logged open payments |
| M3 held and free | Partly | Date added to the held line; two-line card is in §8.4. The four cases aren't |
| M4 Sent without a transaction | No | |
| M5 tick on a refused payment; other refusals | No | |
| M6 which vaults can't cancel | No | §5.3 keys the line on k = n. §0 says "with more, or in k = n" but the screen rule drops "with more" |
| M7 whole rule as the hero | No | §5.3: "the new value as the hero" |
| M8 large text | Partly | The balance card's cut line is listed as known and assigned to `lib`. The payee under a live Approve isn't |
| M9 dates on a lagging tip | No | Open question 6 covers drift, not a tip that is behind |
| M10 the leaver | No | Open question 7 is self-replacement only |
| M11 go-out date on a collecting row | No | |
| M12 new payee | No | |
| M13 lock screen | No | §5.5 gives the texts and doesn't consider visibility |
| M14 missing notices | No | |
| Minor 10 lapsing policy change | Asked | Open question 2. Code answers it: looser lapses silently, stricter never |
| Minor 11 per-phone policy date | Yes | §5.3 uses `next` and `next_height` |
| Invite clock for a signer change | Asked | Open question 9 |
| `Cancelled::Replaced` (k-approval cancel) | Yes | §5.4 keeps the shipped text: "cancelling needs 2 approvals too. Until then it can still be sent" |
| "Declined" stage | Partly | §5.4 renames it; §0 knows it can still be sent; no screen says so |
| One member cancelling everything | Yes | Open question 8, and the line on `pay-cancelled-by-other` |
| Other minors (1 to 9, 12 to 15) | No | |

## 7. Not checked

- No build, no device, no screen reader. I read the 74 screens as source strings (`find screens -name '*_dark.jpg'`) plus 22 images (18 at
  normal size, 4 at 2.0 text); the rest I did not open as images.
- `AUDIT.md` and `RESEARCH.md` were not read.
- Member changes are not built, so journey 6 was judged against `spec.md` §7 only.
- The shipped Sent, Declined and k-approval cancel screens were not rendered here; M4 and the Declined
  row rest on the code, not on an image.
- `bonsai/check.rs` was read for the time, hold and limit rules (lines 180-200, 355-376, 436-450,
  505-535, 925-1000), not end to end. `approve.rs`, `payment.rs` beyond `balance` and `propose_cancel`,
  `chain_access.rs` and the relay were not read.
- No test was run to reproduce B1 to B3; each is traced through the cited lines.
- My first six contact sheets (`a.jpg` to `f.jpg`) went into the shared scratchpad root before I moved
  to `scratchpad/safety1/`. They may have overwritten files of the same name from another session.
