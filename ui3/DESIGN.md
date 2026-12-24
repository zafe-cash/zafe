# Zafe vault UX, third pass (ui3)

Started 2026-12-23. Audit: `AUDIT.md`. Research: `RESEARCH.md`. Screens: `screens/`. Page: `index.html`.
Prototype code: `app/tool/screens/ui3_*.dart` (real widgets; nothing in `app/lib` is changed).

## 0. The rules this design stands on

| Fact | Value |
|---|---|
| Vault | k of n, 2 to 10 signers. **Transparent address: balance and payments are public.** |
| Approving | One tap, can't be withdrawn. The k-th approval sends, or starts the wait. |
| Decline | A vote. Once n − k + 1 decline, the payment is closed in Zafe: nobody can approve it there, a decliner included. Before that a decliner can approve instead. Other software could still finish it until it expires. |
| Policy | Off by default. Limit (any amount), period 1, 7 or 30 days, delay 1, 3 or 7 days stored, shown as 2, 4 or 8 days "after it is proposed" (the approval day plus the delay). |
| Over the limit | One day to approve from the proposal, then the delay. Goes out at proposal + 1 day + delay, whenever it was approved. Not approved in the first day: Zafe won't approve it any more. Expires 2 days after its date. |
| Who enforces | The network holds the wait. Signers' apps count the limit. k signers on other software can skip the limit. |
| Sent at the end | By any signer's phone, by itself. If none does: "Ready to send" until it expires. |
| Cancel, payment that waits | "Cancel payment", any signer, at any number of approvals, the proposer too. It asks for the network cancel; every signer's phone adds its signature by itself. The cancel needs k signatures and must be mined. Until then the payment can still go out. |
| Take back, payment that doesn't wait | The proposer, while nobody else approved. No network cancel exists for it until k approve. |
| Propose again | Spends the old payment's money when it can, so only one of the two can go out. The quote says whether it does. |
| While a payment is Cancelling | No "Propose again", and a new payment to the same address or needing its money is refused. One exception: the proposer of a waiting payment nobody else approved may propose again at once. |
| Policy change | Takes k. Stricter in every part: applies when approved. Looser, or off: applies on a date. Undoing a scheduled one takes k (propose the current policy again). One signer can't. |
| Signer change | Screens wait for core. See 5.6. |
| Dates | Payment dates run from the proposal. Every date is a block height turned into a day. |

## 1. What this is for

A group holds money together. The new vault adds one idea: **some payments wait, and while one waits
any signer can stop it.** A wait that nobody notices protects nothing, and a stop nobody trusts
won't be used. So the design job is not three feature screens; it is making *every member always
know what is about to happen to the money, when, and what they can do about it*, without adding
anything to a vault that never turns the policy on.

## 2 to 4. Criteria, approaches, early decisions

Moved to `HISTORY.md`. Chosen approach: Home is the queue (Needs you, In progress, Recent activity);
no queue tab.

## 5. The design

**Fixture, the same in every screen.** Vault "Grants", 2 of 3: You, Maya, Ravi (on other phones you
are Alex). Policy 50 ZEC in 7 days, out after 2 days. Balance 142.3748 ZEC. Tue, Dec 22, 10:00 Maya
proposes 80 ZEC "Q1 grants": approve by Wed, Dec 23; goes out Thu, Dec 24; expires Sat, Dec 26; it
holds one 100 ZEC coin, 42.3748 free. You approve Dec 22, 14:05. A cancel asked Dec 23, 14:20
confirms 14:31. A payment within the limit: Maya's 12.5 ZEC "Audit". Competing pair: your 30 ZEC
"Hosting" and Ravi's 15 ZEC. Counted toward the limit: 18.5 ZEC (Sent 15.5 on Dec 19, 3 on Dec 17).

**Sources.** The "From" columns name fields of `app/rust/src/api/vault_ops.rs` in `~/zafe-bonsai`
at commit 8e3104f. `P.` = `ProposalInfo` (from `list_proposals`), `B.` = `Balance`
(`vault_balance`), `R.` = `ReviewInfo` (`review_proposal`), `Q.` = `PaymentQuote`
(`quote_payment`), `Pol.` = `PolicyInfo` (`vault_policy`), `C.` = `PolicyChangeInfo`
(`Pol.changes`). Other labels: **app** = worked out in the app by the rule given; **elsewhere** =
not in this file (signer names from `SignerNames`, k and n from the vault's terms, the vault name,
sync state); **fixed** = fixed text; **NO SOURCE** = nothing supplies it today (listed in section 9).

**Exact words.** Where a table says "fixed" or names only part of a screen, the full text is the string in `app/tool/screens/ui3_payments.dart`, `ui3_policy.dart` and `ui3_parts.dart`, as rendered in `screens/`.

**Dates from heights.** `day(h)` = `B.tip_time_secs` + (h − `B.height`) × seconds per block, shown
as "Thu, Dec 24" in the phone's zone. The seconds per block are one app constant, `kBlockSeconds` = 25 in `core/formatting/chain_day.dart` (an app
constant today). The time of day is shown only in the last 24 hours ("today, around 14:00"); never
minutes for a future height. Times of things that happened (`P.steps[].at`, `P.created_at`) are
log times in seconds and show as "Dec 22, 14:05". When the server is behind, future dates get
"about".

### 5.1 The page of a payment or change

Top to bottom (`Hero2`, `NextLine`, `WaitRing`, `ToChip`, `Strip`, `Alert`, `Screen2`, `History` in
`app/tool/screens/ui3_parts2.dart`):

1. **Amount**, or the change in words. Struck through only when it can no longer go out
   (Cancelled, Not sent, Expired).
2. **Next**: a ring and one bold line, one grey line. The ring is the timeline's open node with its
   arc filled to the share of the wait (or of the approval day) that has passed; a plain icon when
   nothing is being waited for. Before k approvals the date reads "would go out". A stop is never
   stated before the network has it.
3. **Payee** as a one-line chip that opens the full address and never loses its end.
4. **History**: the shipped timeline, completed lines only, each with its time.
5. **Details** rows, then **at most one filled button**. Cancel is never the filled button.

Something that went wrong uses the filled card with the warning mark (`Alert`); information uses
the outline (`Strip`). A chevron appears only when the card can be tapped.

Rows every payment page can show:

| Line | From |
|---|---|
| Amount | `P.total_zat` |
| "To u1k3v8m .... f6d8s0a" | `P.payments[0].address`, shortened by the app |
| "Proposed by Maya / Dec 22, 10:00" | `P.author`, `P.created_at`; name elsewhere |
| "Approved by You / Dec 22, 14:05" | `P.steps` kind `Approved`: `author`, `at` |
| "Declined by Ravi / Dec 22, 12:30" | `P.steps` kind `Declined` |
| "Cancel asked by You / Dec 23, 14:20" | `P.steps` kind `CancelAsked` |
| "Taken back by You / Dec 22, 11:40" | `P.steps` kind `TakenBack` |
| "Sent / Dec 24, 10:02" | `P.steps` kind `Sent` |
| "Cancel confirmed / Dec 23, 14:31" | the line: `P.stage == Cancelled` with `P.spender.kind == ItsCancel`. Its time: `P.settled_time_secs` |
| Message "Q1 grants" | `P.payments[0].memo` |
| Holds "100 ZEC (80 + 20 change)" | `P.holds_zat`, `P.total_zat`, `R.change_zat` (the change is only in `review_proposal`; `holds − total` includes the fee) |
| Network fee "0.0001 ZEC" | `R.fee_zat` (0 when the review refuses: hide the row then) |
| Tx ID | `P.txid` (set in Sending and Sent only) |

### 5.2 States and their words

`P.stage` picks the page. The bridge's names map as: `Open` = Proposed, `Rejected` = Declined,
`NotApproved` = Not approved, `Stopped` = Taken back, `Waiting`, `Approved` = Ready to send,
`Cancelling`, `Cancelled`, `Lost` = Not sent, `Expired`, `Sending`, `Sent`. "Stopped" is never a
word on screen.

"Waits" below = `P.one_member_cancels` (the payment is past the limit). "Others" = signers not in
`P.approvals` (names elsewhere).

| Screen | When (fields) | Title | Next line: bold / grey | From | Buttons |
|---|---|---|---|---|---|
| `pay-collecting` | `Open`, `is_mine`, `my_vote == Approved`, waits | Proposed | Needs 1 more approval / By Wed, Dec 23. Would go out Thu, Dec 24. | `threshold − approvals.len()`; `day(approve_by_height)`; `day(sends_at_height)` | Cancel payment (ghost) |
| `pay-collecting-within` | same, doesn't wait | Proposed | Needs 1 more approval / Goes out when Maya or Ravi approves. | count as above; others | Take back (ghost), only while `approvals == [me]` |
| `pay-unapproved` | `Open`, `is_mine`, `my_vote == None` | Proposed | Not approved by you yet / Approve by Wed, Dec 23. | `my_vote`; `day(approve_by_height)` | **Approve** |
| `pay-declined-by-me` | `Open`, `my_vote == Rejected` | Proposed | Ravi can still approve it / By Wed, Dec 23. Would go out Thu, Dec 24. | others who haven't voted; heights as above | Cancel payment (quiet, when it waits); Approve instead (ghost) |
| `pay-declined` | `Rejected` | Declined | Declined by Ravi and you / Other software could still send it until Tue, Dec 29. | `rejections`; `day(expiry_height)` | none |
| `pay-not-approved` | `NotApproved` | Not approved | Not approved in time / Other software could still send it until Sat, Dec 26. | stage; `day(expiry_height)` | proposer: **Propose again**, with the note below; Cancel payment (ghost, when it waits) |
| `pay-taken-back` | `Stopped` | Taken back | Taken back by You / Other software could still send it until Tue, Dec 29. | step `TakenBack`.author; `day(expiry_height)` | proposer: Propose again (quiet) |
| `pay-waiting` | `Waiting` | Waiting | Goes out Thu, Dec 24 / Any signer can cancel. | `day(sends_at_height)`; fixed | Cancel payment (quiet, pinned) |
| `pay-cancel-confirm` | tap on Cancel payment | (dialog) | Cancel this payment? / Maya and Ravi see that you asked. It can still go out until the cancel confirms. | fixed; other signers elsewhere | Cancel payment (destructive), Keep it. Layout in 5.9 |
| `pay-cancel-failed` | `cancel_proposal` returned an error; stage still `Waiting` | Waiting | as `pay-waiting`, plus alert: The cancel wasn't sent / No connection. It still goes out Thu, Dec 24. | the call's `ZafeError`; `day(sends_at_height)` | **Try again** |
| `pay-cancelling-needs-phone` | `Cancelling`, `cancel_signers.len() < threshold` | Cancelling | Needs Maya's or Ravi's phone to open Zafe / Until then it can still go out Thu, Dec 24. | app: signers not in `cancel_signers` (list elsewhere); count = `threshold − cancel_signers.len()`, also `CancelResult.missing_signatures` right after the tap; `day(sends_at_height)` | Tell them (quiet, shares a line). If `is_mine` and `approvals == [me]`: note "Only one of the two can go out." and Propose again (ghost) |
| `pay-cancelling` | `Cancelling`, enough signatures | Cancelling | Not confirmed yet / It can still go out Thu, Dec 24. | stage; `day(sends_at_height)` | none |
| `pay-cancelled-by-me`, `pay-cancelled-by-other` | `Cancelled`, `canceller` set | Cancelled | It can't go out / Cancelled Dec 23, 14:31. | stage; `P.settled_time_secs` | Propose again (quiet): an ordinary new payment |
| `pay-cancelled-no-name` | `Cancelled`, `nobody_asked_to_cancel` | Cancelled | same, plus alert: Not cancelled from Zafe / Ask Maya and Ravi. | `nobody_asked_to_cancel`; names elsewhere | none |
| `pay-expired` | `Expired` | Expired | It can't go out / Expired Sat, Dec 26. | `day(expiry_height)` | Propose again (quiet) |
| `pay-pair-lost` | `Lost`, `spender.kind` is `Payment` or `CancelOfPayment` | Not sent | It can't go out / Ravi's 15 ZEC went out instead, Dec 22, 16:05. | `spender.id` looked up in `list_proposals` for author and amount. The time: `P.settled_time_secs` | **Propose again** |
| `pay-money-gone` | `Lost`, `spender.kind == Unknown` | Not sent | amount struck, alert: 100 ZEC left the vault outside Zafe / Dec 23, 14:31. Ask Maya and Ravi now. | `holds_zat`; the day from `unapproved_spends().mined_height` where `txid == spender.id`; names elsewhere. Opens the unapproved-spend alert | none |
| `pay-dropped` | dropped by a signer change | Not sent | It can't go out / Dropped when the signers changed, Dec 24. | **NO SOURCE** (waits for core's signer changes) | Propose again |
| `pay-ready` | `Approved` and `sends_at_height <= B.height` | Ready to send | Send before Sat, Dec 26 / Expires after that. | `day(expiry_height)` | **Send now** (`send_proposal`); Cancel payment (ghost) |
| `pay-sending` | `Sending` | Sending | On its way / Sent Dec 24, 10:02. Not confirmed yet. | step `Sent`.at | none |
| Sent | `Sent` | Sent | as shipped | `txid`, `tx_chain_facts(txid)` | as shipped |
| `pay-sent-anyway` | `sent_anyway` | Sent anyway | alert: 80 ZEC went out / The cancel was too late, or another app sent it. Ask Maya and Ravi. | `sent_anyway`, `total_zat`; names elsewhere | none |
| `pay-pair` | `Open`, `competes_with` not empty | Proposed | Needs 1 more approval / Only this or Ravi's 15 ZEC can go out. | `competes_with[0]` looked up in `list_proposals` | Take back (ghost) |

**Propose again.** The button calls `quote_payment` with the old payees when the page opens. If
`Q.replaces` contains this payment: note "Proposing again replaces this one." above it. If not:
"The old one can still go out until <`day(expiry_height)`>." While a payment is `Cancelling` the
button is absent, except in the proposer's case in the table.

**A new payment refused while one is cancelling** (`review-cancelling-first`): alert "Finish
cancelling the last payment first / It pays the same address and can still go out Thu, Dec 24.",
tappable, opens that payment; "Propose and approve" disabled. From: `Q.cancel_first`, the id of the blocking payment (the quote's other fields are then empty). Was: no typed fact
(`quote_payment` and `propose_payment` return only an error text). The app can find the cancelling
payment itself: a `list_proposals` entry in `Cancelling` with the same address.

Not stated on screen, to save words, and true: a cancel pays a fee and spends one coin; coins stay
held a few minutes after a cancel is mined.

### 5.3 Compose, Review and requests

**Compose** (`compose-within`, `compose-waits`, `compose-held`)

| Line | From |
|---|---|
| "142.3748 ZEC available" | `B.spendable_zat` |
| "An 80 ZEC payment holds 100 until Thu, Dec 24." | app: the `list_proposals` entry with the largest `holds_zat` among `Open`, `Waiting`, `Approved`, `Cancelling`; its `total_zat`, `holds_zat`, `day(sends_at_height)` |
| Pill "Waits until Thu, Dec 24" / "Over 50 ZEC in 7 days." | `Q.sends_at_height` (None = no pill); `Pol.now.limit_zat`, `period_days` |
| "Not enough ZEC" | amount > `B.spendable_zat` |

**Review** (`review-within`, `review-waits`, `review-pair`)

| Line | From |
|---|---|
| Strip "Waits until Thu, Dec 24 / Over 50 ZEC in 7 days. Any signer can cancel." | `Q.sends_at_height`; `Pol.now`; fixed |
| Row "Approve by / Wed, Dec 23" | `Q.approve_by_height` (after proposing, `P.approve_by_height`) |
| Row "Approvals / 2 of 3 signers" | elsewhere (k, n) |
| Row "Network fee" | `Q.fee_zat` |
| Strip "Only one can go out / If Ravi's 15 ZEC goes out first, this one is dropped." | `Q.competes_with[0]` looked up in `list_proposals`; shown only when not empty |
| Button "Propose and approve" | fixed; `propose_payment` |

**Request** (`requestScreen` in `ui3_payments.dart`; `request-within`, `request-waits`). Order: who
asks, amount, payee, first-payment line, memo, wait pill with one line, "Checked on this phone",
Details.

| Line | From |
|---|---|
| "Maya asks to send" | `P.author`; name elsewhere |
| Amount, payee, memo | `P.total_zat`, `P.payments[0]` |
| Whole address in groups + "First payment to this address" | app: no `Sent` entry in `list_proposals` pays this address. Hidden when this phone has no `Sent` entry at all (a new signer) |
| Pill "Waits until Thu, Dec 24" / "Over 50 ZEC in 7 days." | `R.waits`, `day(P.sends_at_height)`; `Pol.now` |
| "Checked on this phone" | `R.verified` |
| Details: fee, change, public payee | `R.fee_zat`, `R.change_zat`, `R.is_public` |
| Button **Approve** | `threshold − approvals.len() > 1`, or `R.waits` |
| Button **Approve and send** | mine would be the k-th and `!R.waits` |
| **Decline** (ghost) | `reject_proposal`, then the payment's page (`pay-declined-by-me`), not Home |

**Refused requests.** `R.refusal` picks the layout. Approve is disabled in all three; Decline stays.

| Screen | `R.refusal` | Shown | From |
|---|---|---|---|
| `request-dont` | `DontApprove` | Alert "Don't approve this / It isn't the payment shown. Tell Maya and Ravi." No "Checked" line. Cancel payment (quiet) when it waits | kind; names elsewhere; `P.one_member_cancels` |
| `request-cant-check` | `CantJudge` | Pill "This phone can't check it now" and one reason line: "Its clock and the server disagree." / "It hasn't seen this money yet." / "Update Zafe." / "It follows the older policy until <date>." | pill: kind. Reason line: `R.detail` (`Clock`, `UnknownMoney`, `NewerFormat`, `PolicyChanged`; `Other` reads "Try again in a few minutes."). `R.problem` is never shown |
| `request-over` | `Over` | Pill "Can't be approved" and "Ravi's 15 ZEC was approved first. Maya must propose this again." | pill: kind. The line: app, when `P.competes_with` names a payment in `Waiting`, `Approved`, `Sending` or `Sent`; `P.author`. The rival is `R.rival`. Other causes by `R.detail`: `OverTheLimit` "It is over the limit now.", `PolicyChanged` "The policy changed.", `TooLate` "Its time to approve has passed.", `Other` only who must propose again |

Policy requests use the same frame (5.5). Their second button is "Not now": no decline entry
exists for them.

### 5.4 Home and Activity

`ProtoHome` in `ui3_parts.dart`. Sections appear only when they have something.

| Line | From |
|---|---|
| "Grants" | elsewhere |
| "Synced" / "Offline" / "Server behind" | elsewhere (the app's sync state). "Server behind": app, `B.tip_time_secs` older than the phone's clock by more than a few blocks |
| Balance "142.3748 ZEC", four decimals | `B.total_zat` |
| "42.3748 free · 100 held until Thu, Dec 24" (shown when `held_zat > 0`) | `B.spendable_zat`, `B.held_zat`; the day: the latest `day(sends_at_height)` among entries with `holds_zat > 0`, or `day(expiry_height)` once that has passed (`home-ready`) |
| "42.3748 free · 100 set aside for your payment" (`home-collecting`) | same amounts; the holder is `Open` and `is_mine` |
| "2 of 3 signers to send" | elsewhere |
| **Needs you** card: "80 ZEC / Maya asks to send / To u1k3v8m .... f6d8s0a · "Q1 grants" / Waits until Thu, Dec 24" | `Open` and `my_vote == None`: `total_zat`, `author`, `payments[0]`, `day(sends_at_height)`. One button, **Review** |
| Needs you card, ready: "Ready to send … Send before Sat, Dec 26", **Send now** (`home-ready`) | `Approved` with `sends_at_height <= B.height`; `day(expiry_height)` |
| **In progress** row, collecting: "Needs 1 more approval / Q1 grants · by Wed, Dec 23, would go out Thu, Dec 24 / 80 ZEC" | `Open`, `my_vote != None`: count, memo, `day(approve_by_height)`, `day(sends_at_height)`, `total_zat` |
| In progress row, waiting: ring, "Goes out Thu, Dec 24 / Q1 grants / 80 ZEC" | `Waiting`: `day(sends_at_height)`; ring share = (`B.height` − height at `created_at`) over the wait, worked out by the app from times |
| In progress row, cancelling: "Cancelling / Q1 grants · can still go out Thu, Dec 24" | `Cancelling`; `day(sends_at_height)` |
| In progress row, policy: "Policy changes Thu, Dec 24 / Limit 200 ZEC, now 50" | `day(Pol.next_height)`, `Pol.next`, `Pol.now` |
| Notice "Ravi cancelled your payment / 80 ZEC to u1k3v8m .... f6d8s0a" (`home-cancelled-mine`) | `Cancelled`, `is_mine`, `canceller != me`; shown until opened (kept by the app) |
| Alert "No connection / Shown as of Dec 23, 14:05. Nothing can be approved or cancelled." (`home-offline`); New payment disabled | the app's sync failure (offline, a server not reachable, a timeout) and the time of the last sync in this session. After a cold start with no connection there is **NO SOURCE**: no stored overview |
| Recent row "Received / Dec 22, 06:10 / +25 ZEC" | `received_payments()`: `amount_zat`, `block_time_secs` |
| Recent row "Sent / Dec 19, 17:03 / 15.5 ZEC" | `Sent` entries: `total_zat`, `tx_chain_facts(txid).block_time_secs` |
| Recent row "Cancelled by Ravi / Q1 grants · Dec 23, 14:31 / 80 ZEC" | `canceller`, memo, `total_zat`; `settled_time_secs` |
| Server behind: dates read "about Thu, Dec 24" (`home-server-behind`) | app, as above |

Activity (`activity`): the In progress card, then "Last 7 days" and older, the same rows.

### 5.5 Policy

`ui3_policy.dart`. Reached from Settings, the vault's group.

| Screen | Line | From |
|---|---|---|
| `settings-on`, `settings-off` | Row "Spending policy / 50 ZEC in 7 days" or "Off" | `Pol.now` |
| `policy-off` | "Every payment goes out when 2 of 3 approve." and three points; **Set a policy** | k, n elsewhere; fixed |
| `policy-on` | Rule card "Up to 50 ZEC in 7 days / Goes out when 2 of 3 approve." | `Pol.now.limit_zat`, `period_days`; k, n elsewhere |
| | "Above that / Goes out 2 days after it is proposed. Needs its approvals in the first day. Any signer can cancel." | `Pol.now.delay_days + 1` |
| | "Counts toward the limit / 18.5 of 50 ZEC" | `Pol.counted_zat`, `Pol.now.limit_zat` |
| | "How it's enforced" (`policy-enforced`, four fixed points) | fixed; "2 of 3" elsewhere |
| | Change (quiet), Turn off (ghost) | editor; `propose_policy_change(None)` after the same review |
| `policy-set`, `policy-change-looser`, `policy-change-stricter` | Limit field; "Now 50 ZEC"; "Every" 1, 7, 30 days; "Over the limit, goes out after" 2, 4, 8 days; the rule card live | the typed values; `Pol.now` |
| | Strip, stricter: "Applies when 2 of 3 approve / Stricter, so it doesn't wait. Undoing it needs 2 of 3." | `quote_policy_change()` returned None |
| | Strip, looser: "Applies Thu, Dec 24 / If 2 of 3 approve by Wed, Dec 23. Looser, so it waits. Undoing it needs 2 of 3." | `day(quote_policy_change())`. "by Wed, Dec 23": `PolicyChangeQuote.approve_by_height` |
| | **Propose and approve** | `propose_policy_change` |
| `policy-pending` | Strip "Needs 1 more approval by Wed, Dec 23 / Limit 200 ZEC, now 50. Would apply Thu, Dec 24. Lapses if nobody approves." | `C.approvals`, k; `C.policy`, `Pol.now`; `day(C.starts_at_height)`. The by-date: `C.approve_by_height` |
| `policy-scheduled` | Strip with ring "Changes Thu, Dec 24 / Limit 200 ZEC, now 50. Approved by Maya and you." | `day(Pol.next_height)`, `Pol.next`; the accepted `C.approvals` |
| | "Cancel the change (2 of 3)" (ghost) | `propose_policy_change(Pol.now)`; it arrives on other phones as a stricter request |
| `home-policy-ask` | Needs you card "Maya asks to change the policy / Limit 200 ZEC, now 50", **Review** | a `C` with `!approved_by_me && !accepted`: `author`, `policy`, `Pol.now` |
| `policy-ask-looser`, `policy-ask-stricter`, `policy-ask-off` | "Maya asks to change the spending policy" | `C.author` |
| | Headline "Limit 50 → 200 ZEC" (the part that changes; two changed parts stack), or "No spending policy" | `Pol.now` against `C.policy` (None = off) |
| | "Still every 7 days, out after 2 days" / "Now 50 ZEC every 7 days, out after 2 days" | the unchanged parts of `Pol.now` |
| | Tag "Looser" (warning colour), "Stricter" (brand), "Off" (warning) | `C.starts_at_height` set = looser; `C.policy == None` = off; else stricter |
| | Strip "Would apply Thu, Dec 24 / Lapses if not approved by Wed, Dec 23." | `day(C.starts_at_height)`; `day(C.approve_by_height)` |
| | Strip, off: "Would apply Thu, Dec 24 / After that no payment waits, and none can be cancelled by one signer." | `day(C.starts_at_height)`; fixed |
| | Strip, stricter: "Applies when 2 of 3 approve" | `C.starts_at_height == None` |
| | History "Proposed by Maya / Dec 22, 10:00" | `C.author`, `C.created_at` |
| | History "Approved by Maya / Dec 22, 10:00" | `C.approvals[]`: `author`, `at` |
| | **Approve looser policy** / **Approve** / **Approve turning it off**; Not now | `approve_policy_change` |
| Recent activity | "Policy change not approved" for one that lapsed | `C.lapsed` (kept out of Needs you and In progress). The row itself is not built yet |

A policy change can't be started while a signer change is under way, and the reverse
(`replace-blocked`): the editor shows the alert "Signers are changing / The policy can change after
<date>." and a disabled button. From: NO SOURCE until signer changes are in the bridge.

Create (`create-off`, `create-on`) has one switch, "Spending policy", off by default, opening the
same three controls and the rule card. Join (`join`) shows the vault's name, "Maya invites you · 2
of 3 signers" and the rule card. Both read the vault's terms, elsewhere.

### 5.6 Signers (waits for core)

Drawn in `ui3/screens/5-signers` from `ui3_signers.dart`; not to be built yet. The rules the
drawings follow:

- Propose, the joiner joins by invite (3 days), words, new backups, approve (k). The money moves 2
  days after the first approval, to a new address.
- From approval: no new payments or approvals. Approved and waiting payments go out as planned.
  Half-approved ones are dropped (`pay-dropped`). What moves and what stays are shown as two
  numbers. A coin held by a waiting payment stays whole and its change moves later as late money
  (my reading of `member-changes.md`; confirm).
- The invite carries the vault's name, k of n, the policy and the proposer's name. The joiner
  shows as "Someone joined with Nina's invite" until this phone's words matched, and on other
  signers' phones as the name she gave with her short key on its own line.
- The joiner confirms words with the proposer; other signers confirm on their own phones. She sees
  only "Waiting for the signers to approve", then `nina-welcome`.
- Stopping an approved change is "Cancel the change (2 of 3)" (`change-cancel-ask`). A change nobody
  finished ends as `change-ended` and, for the joiner, `nina-ended`.
- Someone who left can't help move late money in Zafe today: "Your key still opens the old
  address. Keep your backup." Late money that can't be moved says so (`home-late-stuck`).
- Replace opens with "Has Ravi got his backup? / He can restore it on a new phone and nothing
  changes."

### 5.7 Words

Signer. Decline. **Cancel payment** = the network cancel of a payment that waits. **Take back** =
the proposer withdrawing a payment that doesn't wait, or a signer change nobody else signed.
"Cancel the change (2 of 3)" where stopping takes k. "Propose and approve". "Propose again".
"Approve", "Approve and send", "Approve looser policy", "Approve turning it off". "Not now" where
no decline exists. Dates "Thu, Dec 24"; past times "Dec 22, 14:05". No duration beside a date.
Names through `memberLabel`, so a name a signer gave itself carries its short key. No slide or hold
to approve.

### 5.8 Notifications

On a locked screen: no amount, payee, name or vault (Android public version, iOS hidden preview);
"Hide amounts" hides amounts after unlock too. The table on the page (`index.html#notify`) is the
spec. Some follow the chain: phones check in the background, so they can arrive late, and Home
repeats all of it. Each opens the item's page.

### 5.9 Motion, feedback and the cancel confirm

`motion/approve.gif`, `motion/cancel.gif` (`ui3_motion_test.dart`); the table on the page
(`index.html#motion`) is the spec. Feedback uses what the app has:
`PaymentFeedback.play(PaymentMoment.approve)` when the label becomes Approved, `ready` when a
payment becomes Ready to send, `sent` as today; one `HapticFeedback.lightImpact()` when a cancel is
broadcast; `AppHaptics.error()` if it loses. Nothing on the confirm tap, nothing on Home. For the
build: the Needs you card and the In progress row share one key in the keyed column so one child
changes (buttons fade 120 ms, then size 250 ms); the recording shows a cross-fade in place.

**Cancel confirm** (`CancelConfirmCard`, `showCancelConfirm` in `ui3_parts2.dart`). Our own dialog,
not `AppConfirm`, so the shared one is untouched. Same card, radius, insets and button styles as
`AppConfirmCard`, without the warning icon. A column: the title and body sit in a `Flexible`
`SingleChildScrollView`; the two buttons ("Cancel payment" destructive, "Keep it" ghost) come after
it, outside the scroll, so they are always in view and only the text scrolls. The body is one
line of names and one of fact; the amount and payee are on the page behind it. Checked at 360x640,
text 1.0 and 2.0, both themes (`checks/2-payment_pay-cancel-confirm_360_2x_*.jpg`).

## 6. Rounds

Moved to `HISTORY.md`. Review answers: `review/response-1.md`, `review/response-2.md`.

## 7. Open questions

1. Whether someone who left can help move late money (with the owner).
2. Whether money can be received at the new address during a signer change's wait.
3. The reminder the day before a payment goes out needs a second local alarm per waiting payment.
4. A reason on cancel or decline stays cut.
5. Ready to send shows as soon as the lock height has passed; a short grace before showing it would
   avoid a flash while a phone is already sending.

## 8. What `lib/` needs, in build order

1. Words and dates: `day(height)` from 5; "Propose and approve"; Declined; Proposed; Signers in
   Create and Join; Receive's public line; "How it's protected".
2. `WaitRing`, `NextLine`, `Strip`, `Alert`, `ToChip`, `CancelConfirmCard` in `core/widgets/mobile/`.
3. The payment page (`ProposalBody`): 5.1 and the table in 5.2, with Propose again reading the quote.
4. Compose, Review and the request (`PaymentRequestView`): 5.3.
5. Home and Activity: 5.4.
6. `/spending-policy` and its request, the Settings row, Create's switch, Join's rule: 5.5.
7. Notifications with public and private text: 5.8.
8. Signers: after core (5.6).

### 8a. Changes proposed to shared widgets

Each changes shipped screens outside this feature and needs the owner's yes.

| Widget | Change | Shipped screens it touches |
|---|---|---|
| `ZafeScreen` | pin the bottom only when `maxHeight >= pinBottomHeight × text scale`; opt-out flag for screens whose button is the point. Checked at 360x640 only: at 390x844 and 2.0 this rule still pins, so the threshold needs tuning on real sizes | every pushed screen at large text: Payment request, Review, New vault, Join, Back up, Receive, Vault server, Settings sub-pages |
| `ZafeScreen` | 24 px fade above the pinned block while the list can scroll | the same screens |
| `ZafeScreen` / `MobileTopNav.back` | title wraps to two lines above 1.3× text | every pushed screen ("Payment re…" today) |
| `AppButton` secondary | 1 px `border.medium` edge | every secondary button, both themes; in light it stops white-on-white (Receive on Home, Link a computer, Scan QR code, steppers) |
| `AppConfirm` | scroll the body only, keep both actions in view. The cancel confirm no longer depends on this: it has its own card (5.9) | every other confirm dialog at large text |
| `BalanceCard` | exact balance; second line wraps to two lines; card grows down, number stays | Home, for every vault: the idle card shows four decimals and is a little shorter than today |
| `NoticeCard` | title up to two lines | Home notices (Back up this vault, Update Zafe, …) |
| `PaymentCard` | payee as the one-line chip; next line inside the card | payment page, Review, Sent |
| `PaymentRequestView` | payee above the note slot; `ProposalRow`: amount under the text at large sizes | request screen, Home and Activity rows |
| `RequestCard` on Home | single Review button for payments, no Decline | Home, every vault |
| `SignerTag`, `SignerRow` | tag height follows text; key stays on one line or drops under | Signers, payment pages |
| `ReceivedRow` | "Received" wraps by word, never mid-word | Home and Activity rows at large text |
| Settings row | the value wraps under the label instead of an ellipsis | every Settings row with a value at large text |
| Home top bar | vault name keeps one line beside the sync label | Home, every vault, at large text |

Not proposed: safety words on two rows of two, the invite card's button spacing.

The ring is a 20-line painter in the prototype. `AppLoadingIcon` already paints an arc in the app's
stroke; the build should reuse it with a fixed sweep.

## 9. What has no source today

Against `vault_ops.rs` at 8e3104f. Everything else in section 5 has a field.

| Line on screen | Screens | What is missing |
|---|---|---|
| "Dropped when the signers changed, Dec 24" | `pay-dropped` | signer changes aren't in the bridge |
| "Signers are changing / The policy can change after <date>." | policy editor | the same |
| Home after a cold start with no connection ("Shown as of …") | `home-offline` | no stored overview. Built for a connection lost while the app is open. A stored copy was left out: the bridge's types have no stored form, so the app would keep a second copy of every field in step by hand. A cached overview from the bridge would fit better |

Signer screens (5.6) need, when core has them: my step in a change (words with each joiner, backup,
approved), who is ready, the move date before approval, the amounts that move and stay, late money
that can't be moved, the joiner's own view, a member's words that differed, and for each old
address how many of its signers are current.

## 10. As built in `app/lib` (payments, Home, policy)

Renders of the real screens: `ui3/lib-screens/` (same names as `ui3/screens/`; `_390` and
`_360_2x`). Where the build differs from the drawings:

- **Shared widgets are untouched** (8a waits for a yes), so: titles cut at 2.0 text
  ("Payment re…"); quiet buttons have no 1 px edge; no fade above pinned buttons; Review keeps
  the shipped payment card (its payee can lose its end at 2.0) with "Add another recipient" and
  "Import CSV" under it; Activity keeps its Export button and the section title "This week".
- **Large text.** On the payment page and request the buttons follow the content above 1.3×
  text; below that they are pinned. The drawings pin Cancel on the waiting page at every size.
- **Approve by** reads "tomorrow, around 10:00" or "today, around 10:00": it is always inside its
  last 24 hours, where the rule shows the hour. The drawings show the day.
- **Holds** shows the real change ("80 + 19.9999 change").
- **Pages with no drawing:** the take-back confirm ("Take back this payment? / Its money is free
  for other payments."), turning the policy off (the request layout with "Propose and approve"),
  a cancel the network refused ("The cancel wasn't sent / The network refused it." and Try
  again), a cancel that itself needs approvals ("A cancel is waiting for approvals", opens it),
  sweeps (no payee), several recipients.
- **Money that left outside Zafe** keeps the line "It can't go out" in the card, and its alert
  doesn't open anything: Home carries the unapproved-spend notice.
- **Cancelled** offers "Propose again" to every signer, as 5.2 says.
- **After a fresh review of the build:** the last decline needed asks first; a failed cancel or
  take back shows "The cancel wasn't sent" on every page and never ticks as done; cancelling a
  payment that didn't wait says it needs k approvals; "Approve instead" reads "Approve and send"
  when it would send; the request always shows its amount, even with Hide amounts on; Review
  enables "Propose and approve" only once the quote is in; lines name a count when more than one
  signer is needed; undoing a scheduled policy change reads "Keep 50 ZEC in 7 days / Stops the
  change set for <day>"; the Needs you card leads with the date; Create and Join say the vault is
  public; Create, Join and the rest of the phone say Signers.
- **Not built:** `pay-dropped` and the policy editor's "Signers are changing" (signer changes);
  Home after a cold start offline (section 9); notifications (step 7); signers (step 8).
