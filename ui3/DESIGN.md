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
| While a payment is Cancelling | A new payment to the same address or needing its money waits until the cancel confirms, one block or so. "Propose again" is there but off, says so, and comes on by itself. |
| Money a signer change cuts off | Warn, then allow (owner, 2026-12-24). The amount and the old address are on the plan and the change page before each signer approves; the approval carries the amount that was on screen. |
| A payment still open at the old address after a switch | Nobody can approve it any more. One already approved still goes out, by itself. Cancel works as before. |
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
| "You approved / Dec 22, 14:05", "Approved by Maya" | `P.steps` kind `Approved`: `author`, `at`. My own steps always start with "You": proposed, approved, declined, asked to cancel, took it back |
| "Declined by Ravi / Dec 22, 12:30" | `P.steps` kind `Declined` |
| "You asked to cancel / Dec 23, 14:20" | `P.steps` kind `CancelAsked` |
| "You took it back / Dec 22, 11:40" | `P.steps` kind `TakenBack` |
| "Sent / Dec 24, 10:02" | `P.steps` kind `Sent` |
| "Cancel confirmed / Dec 23, 14:31" | the line: `P.stage == Cancelled` with `P.spender.kind == ItsCancel`. Its time: `P.settled_time_secs` |
| Message "Q1 grants" | `P.payments[0].memo` |
| Also locked "19.9999 ZEC, until it's sent", or "until the cancel confirms" while cancelling | `R.change_zat`, shown while `P.holds_zat > P.total_zat` |
| "Its approvals work in other wallet software until Sat, Dec 26." (Declined, Not approved, Taken back; only with approvals) | `P.approvals`, `day(expiry_height)` |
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
| `pay-collecting` | `Open`, `is_mine`, `my_vote == Approved`, waits | Proposed | Needs 1 more approval / By Wed, Dec 23. Would go out Thu, Dec 24. | `threshold − approvals.len()`; `day(approve_by_height)`; `day(sends_at_height)` | Tell them (quiet, shares a line without amounts); Cancel payment (ghost) |
| `pay-collecting-within` | same, doesn't wait | Proposed | Needs 1 more approval / Goes out when Maya or Ravi approves. | count as above; others | Tell them (quiet); Take back (ghost), only while `approvals == [me]` |
| `pay-unapproved` | `Open`, `is_mine`, `my_vote == None` | Proposed | Not approved by you yet / Approve by Wed, Dec 23. | `my_vote`; `day(approve_by_height)` | **Approve** |
| `pay-declined-by-me` | `Open`, `my_vote == Rejected` | Proposed | Ravi can still approve it / By Wed, Dec 23. Would go out Thu, Dec 24. | others who haven't voted; heights as above | Cancel payment (quiet, when it waits); Approve instead (ghost) |
| `pay-declined` | `Rejected` | Declined | Declined by Ravi and you / Zafe won't send it. | `rejections`; `day(expiry_height)` | none |
| `pay-not-approved` | `NotApproved` | Not approved | Not approved in time / Zafe won't send it. | stage; `day(expiry_height)` | proposer: **Propose again**, with the note below; Cancel payment (ghost, when it waits) |
| `pay-taken-back` | `Stopped` | Taken back | You took it back / Zafe won't send it. | step `TakenBack`.author; `day(expiry_height)` | proposer: Propose again (quiet) |
| `pay-waiting` | `Waiting` | Waiting | Goes out Thu, Dec 24 / Any signer can cancel. | `day(sends_at_height)`; fixed | Cancel payment (quiet, pinned) |
| `pay-cancel-confirm` | tap on Cancel payment | (dialog) | Cancel this payment? / Maya and Ravi see that you asked. It can still go out until the cancel confirms. | fixed; other signers elsewhere | Cancel payment (destructive), Keep it. Layout in 5.9 |
| `pay-cancel-failed` | `cancel_proposal` returned an error; stage still `Waiting` | Waiting | as `pay-waiting`, plus alert: The cancel hasn't gone through / the cause, that the payment still goes out Thu, Dec 24, and who else can stop it. | the call's `ZafeError`; `day(sends_at_height)` | **Try again** |
| `pay-cancelling-needs-phone` | `Cancelling`, `cancel_signers.len() < threshold` | Cancelling | Waiting for Maya's or Ravi's phone / It signs by itself, usually within 15 minutes. It can still go out Thu, Dec 24. | app: signers not in `cancel_signers` (list elsewhere); count = `threshold − cancel_signers.len()`, also `CancelResult.missing_signatures` right after the tap; `day(sends_at_height)` | Note "Tell them only if it takes longer." and Tell them (quiet, shares a line). If `is_mine`: the note adds "You can propose it again once the cancel confirms." and Propose again, off |
| `pay-cancelling` | `Cancelling`, enough signatures | Cancelling | Not confirmed yet / It can still go out Thu, Dec 24. | stage; `day(sends_at_height)` | none; `is_mine`: Propose again, off, with "You can propose it again once the cancel confirms, usually within a minute or two." |
| `pay-cancelled-by-me`, `pay-cancelled-by-other` | `Cancelled`, `canceller` set | Cancelled | It can't go out / Cancelled Dec 23, 14:31. | stage; `P.settled_time_secs` | Propose again (quiet): an ordinary new payment |
| `pay-cancelled-no-name` | `Cancelled`, `nobody_asked_to_cancel` | Cancelled | same, plus alert: Not cancelled from Zafe / Ask Maya and Ravi. | `nobody_asked_to_cancel`; names elsewhere | none |
| `pay-expired` | `Expired` | Expired | It can't go out / Expired Sat, Dec 26. | `day(expiry_height)` | Propose again (quiet) |
| `pay-pair-lost` | `Lost`, `spender.kind` is `Payment` or `CancelOfPayment` | Not sent | It can't go out / Ravi's 15 ZEC went out instead, Dec 22, 16:05. | `spender.id` looked up in `list_proposals` for author and amount. The time: `P.settled_time_secs` | **Propose again** |
| `pay-money-gone` | `Lost`, `spender.kind == Unknown` | Not sent | amount struck, alert: 100 ZEC left the vault outside Zafe / Dec 23, 14:31. Ask Maya and Ravi now. | `holds_zat`; the day from `unapproved_spends().mined_height` where `txid == spender.id`; names elsewhere. Opens the unapproved-spend alert | none |
| `pay-dropped` | dropped by a signer change | Not sent | It can't go out / Dropped when the signers changed, Dec 24. | `spender.kind` is `MemberChange` | Propose again |
| `pay-ready` | `Approved` and `sends_at_height <= B.height` | Ready to send | It hasn't gone out yet / Any signer can send it before Sat, Dec 26. | `day(expiry_height)` | **Send now** (`send_proposal`); Cancel payment (ghost) |
| `pay-sending` | `Sending` | Sending | On its way / Sent Dec 24, 10:02. Not confirmed yet. | step `Sent`.at | none |
| Sent | `Sent` | Sent | as shipped | `txid`, `tx_chain_facts(txid)` | as shipped |
| `pay-sent-anyway` | `sent_anyway` | Sent anyway | alert: 80 ZEC went out / The cancel was too late, or another app sent it. Ask Maya and Ravi. | `sent_anyway`, `total_zat`; names elsewhere | none |
| `pay-old-open` | `Open`, id in `payments_at_the_old_address` | Proposed | Can't be approved any more / The vault moved to a new address before it had its approvals. | the call | `is_mine`: **Propose again**; Cancel payment (quiet, when it waits) |
| `pay-old-waiting`, `pay-old-cancelling` | waiting, approved or cancelling, same | as at this address | as at this address, plus "It pays from the old address." and, waiting, "Any signer from before the change can cancel." | the call | Cancel payment (quiet) |
| `pay-again-waits` | a closed payment, `Q.cancel_first` set | its own | its own, plus which cancel it waits for and "You can propose again once that confirms." | `Q.cancel_first` looked up in `list_proposals` | Propose again, off until the quote changes (asked again on every new block and stage) |
| `request-moving` | `Open`, a signer change holds the money | Pill "Can't be approved now" | The vault is moving to a new address. | `M.stage` | Approve off; Decline and Cancel payment as always |
| `pay-pair` | `Open`, `competes_with` not empty | Proposed | Needs 1 more approval / Only this or Ravi's 15 ZEC can go out. | `competes_with[0]` looked up in `list_proposals` | Take back (ghost) |

**Propose again.** The button calls `quote_payment` with the old payees when the page opens. If
`Q.replaces` contains this payment: note "Proposing again replaces this one." above it. If not:
"The old one can still go out until <`day(expiry_height)`>." While a cancel is on its way the
button is off and says what it waits for.

**A new payment while one is cancelling** (`review-cancelling-first`): card "Waiting for a cancel to
confirm / The payment being cancelled pays the same address. That usually takes a minute or two. You can
propose this right after.", tappable, opens that payment; "Propose and approve" is off. The app asks for
the quote again every 10 seconds and the button comes on by itself. From: `Q.cancel_first`. A refusal that
arrives only at the tap (`propose_payment`) ends in the same card.

Not stated on screen, to save words, and true: a cancel pays a fee and spends one coin; coins stay
held a few minutes after a cancel is mined.

### 5.3 Compose, Review and requests

**Compose** (`compose-within`, `compose-waits`, `compose-held`)

| Line | From |
|---|---|
| "142.3748 ZEC available" | `B.spendable_zat` |
| "The rest is locked by the 80 ZEC payment until Thu, Dec 24.", or "The rest is locked by other payments." when one payment doesn't explain all of it | app: the `list_proposals` entry with the largest `holds_zat` among `Open`, `Waiting`, `Approved`, `Cancelling`; its `total_zat`, `day(sends_at_height)`; `B.held_zat` |
| Under an empty address field, "Paid before": up to three addresses with the last message, "Paid 2 times, last Fri, Dec 18"; a tap fills the field | app: `Sent` entries of `list_proposals` without `sent_anyway`, exact address, newest first. Never the vault's own address, a received payment or an unsent one |
| Pill "Waits until Thu, Dec 24" / "Over 50 ZEC in 7 days." | `Q.sends_at_height` (None = no pill); `Pol.now.limit_zat`, `period_days` |
| "Not enough ZEC" | amount > `B.spendable_zat` |

**Review** (`review-within`, `review-waits`, `review-pair`): the facts, then "Add another recipient". Importing a CSV is on the recipient step. No Cancel button: the back arrow leaves, and "Cancel" stays the word that stops money.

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
| Whole address in groups + "First payment to this address" | app: no `Sent` entry in `list_proposals` pays this payee (`check_payees`: the same receiver in another encoding counts as paid), `sent_anyway` aside. Hidden when this phone has no `Sent` entry at all (a new signer) |
| "Paid 6 times, last Fri, Dec 18" when it isn't the first and there is one recipient | app: as "Paid before", exactly this address |
| Alert card "Looks like an address paid before, but it's a different one", both addresses' ends with what differs underlined, and who to call. Replaces the first-payment line; also on compose, Review and the page of an open or waiting payment. Never blocks | `check_payees` (`spec.md` "Lookalike addresses"); words in `payee_words.dart` |
| Pill "Waits until Thu, Dec 24" / "Over 50 ZEC in 7 days." | `R.waits`, `day(P.sends_at_height)`; `Pol.now` |
| "Checked on this phone" | `R.verified` |
| Details: fee, change, public payee | `R.fee_zat`, `R.change_zat`, `R.is_public` |
| Button **Approve** | `threshold − approvals.len() > 1`, or `R.waits` |
| Button **Approve and send** | mine would be the k-th and `!R.waits` |
| **Decline** (quiet) | `reject_proposal`, then the payment's page (`pay-declined-by-me`), not Home |
| **Cancel payment** (ghost), only when it waits; also on a refused request | `P.one_member_cancels`; the same confirm as on its page. The network cancel works before k approvals |
| Note "Decline is only your vote. A confirmed cancel stops it for everyone.", or without a cancel "If you decline, Ravi can still approve it." | `P.one_member_cancels`; who hasn't voted. No note when my decline closes it |

The address is always whole on a request, at every text size: lookalike addresses match the first and
last groups. At large text Approve and Decline stay pinned below it, so the decision is in view.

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
| First of all, a filled red card "80 TAZ was sent without approval in Zafe / Dec 23, 14:31. Call Maya and Ravi now." (`home-unapproved`), opening its page: when, block, Tx ID, and the payment it displaced. No amount or payee until core sends them; no promise of a remedy | `unapproved_spends`; the time: `tx_chain_facts(txid).block_time_secs` |
| "Grants" | elsewhere |
| "Synced" / "Offline" / "Server behind"; the bar beside it has the colour of the word | elsewhere (the app's sync state). "Server behind": app, `B.tip_time_secs` older than the phone's clock by more than a few blocks |
| Balance "142.3748 ZEC", four decimals | `B.total_zat` |
| "Only 42.3748 free until Thu, Dec 24" (shown when `held_zat > 0`) | `B.spendable_zat`; the day: the latest `day(sends_at_height)` among entries with `holds_zat > 0`, or `day(expiry_height)` once that has passed (`home-ready`) |
| "Only 42.3748 free while your payment waits" (`home-collecting`); "for about 9 min" while a cancel settles | same; the holder is `Open` and `is_mine` |
| "2 of 3 signers to send" | elsewhere |
| **Needs you** card: "80 ZEC / Maya asks to send / To u1k3v8m .... f6d8s0a · "Q1 grants" / Waits until Thu, Dec 24" | `Open` and `my_vote == None`: `total_zat`, `author`, `payments[0]`, `day(sends_at_height)`. One button, **Review** |
| Needs you card, ready: "Ready to send / Any signer can send it before Sat, Dec 26", **Send now** (`home-ready`) | `Approved` with `sends_at_height <= B.height`; `day(expiry_height)` |
| **In progress** row, collecting: "Needs 1 more approval / Q1 grants · by Wed, Dec 23, would go out Thu, Dec 24 / 80 ZEC" | `Open`, `my_vote != None`: count, memo, `day(approve_by_height)`, `day(sends_at_height)`, `total_zat` |
| In progress row, waiting: ring, "Goes out Thu, Dec 24 / Q1 grants / 80 ZEC" | `Waiting`: `day(sends_at_height)`; ring share = (`B.height` − height at `created_at`) over the wait, worked out by the app from times |
| In progress row, cancelling: "Cancelling / Q1 grants · can still go out Thu, Dec 24" | `Cancelling`; `day(sends_at_height)` |
| In progress row, policy: "Policy changes Thu, Dec 24 / Limit 50 → 200 ZEC" | `day(Pol.next_height)`, `Pol.next`, `Pol.now` |
| Notice "Ravi cancelled your payment / 80 ZEC to u1k3v8m .... f6d8s0a" (`home-cancelled-mine`) | `Cancelled`, `is_mine`, `canceller != me`; shown until opened (kept by the app) |
| Alert "No connection / Shown as of Dec 23, 14:05. Nothing can be approved or cancelled." (`home-offline`); New payment disabled | the app's sync failure (offline, a server not reachable, a timeout) and the time of the last sync in this session. After a cold start with no connection there is **NO SOURCE**: no stored overview |
| Recent row "Received / Dec 22, 06:10 / +25 ZEC" | `received_payments()`: `amount_zat`, `block_time_secs` |
| Recent row "Sent / To u1k3v8m...f6d8s0a / Dec 19, 17:03 / 15.5 ZEC"; the message in place of the address when there is one | `Sent` entries: `payments`, `total_zat`, `tx_chain_facts(txid).block_time_secs` |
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
| `policy-pending` | Strip "Needs 1 more approval by Wed, Dec 23 / Limit 50 → 200 ZEC. Would apply Thu, Dec 24. Lapses if nobody approves." | `C.approvals`, k; `C.policy`, `Pol.now`; `day(C.starts_at_height)`. The by-date: `C.approve_by_height` |
| `policy-scheduled` | Strip with ring "Changes Thu, Dec 24 / Limit 50 → 200 ZEC. Approved by Maya and you." | `day(Pol.next_height)`, `Pol.next`; the accepted `C.approvals` |
| | "Cancel the change (2 of 3)" (ghost) | `propose_policy_change(Pol.now)`; it arrives on other phones as a stricter request |
| `home-policy-ask` | Needs you card "Maya asks to change the policy / Limit 50 → 200 ZEC", **Review** | a `C` with `!approved_by_me && !accepted`: `author`, `policy`, `Pol.now` |
| `policy-ask-looser`, `policy-ask-stricter`, `policy-ask-off` | "Maya asks to change the spending policy" | `C.author` |
| | Headline "Limit 50 → 200 ZEC" (the part that changes; two changed parts stack), or "No spending policy" | `Pol.now` against `C.policy` (None = off) |
| | "Still every 7 days, out after 2 days" / "Was 50 ZEC every 7 days, out after 2 days" | the unchanged parts of `Pol.now` |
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

Create says why its button is off ("Name the vault first."), puts "Unsent payments expire after"
under More options with "A payment nobody finishes is dropped after this. This can't be changed later.",
and shows "Anyone with the address can see the balance and payments." before the policy. Create (`create-off`, `create-on`) has one switch, "Spending policy", off by default, opening the
same three controls and the rule card. Join (`join`) shows the vault's name, "Maya invites you · 2
of 3 signers" and the rule card. Both read the vault's terms, elsewhere.

### 5.6 Signers

Built from `app/rust/src/api/members.rs` (`M.` = `MemberChangeInfo` from `member_changes`). The
bridge names the one thing this phone should do next (`M.action`); the screens never work that out
themselves. Words and buttons come from `features/signers/change_model.dart`.

**Rules the screens state.** A change is proposed, the newcomer joins with an invite, each signer
compares four words with the newcomer, each staying signer saves a new backup, k of the old signers
approve (the one who leaves is asked too), the money moves to a new address, and each phone
switches with one tap once the bridge says it can (`M.can_follow`). Signers who left never help
afterwards. Any signer can always cancel a payment, also during a change. A change that keeps fewer
than the old k signers is refused while something is in the way; the bridge lists it
(`M.blockers`, and `preview_member_change` before proposing) and the screens show each item with
its one way out. Several changes can be open side by side; once one is approved the bridge gives
the others nothing to do.

**Ways in.** Signers tab ▸ a signer's row ▸ Replace / Remove; Signers tab ▸ Add a signer. Every
later step is reached from the Home card (when it needs this signer), the Home "In progress" row
(when it doesn't) or the Signers tab's card for the change; all open the change page. Ended changes
(taken back, cancelled, not finished, done) are rows in Activity and Home's recent activity. After
the move, Home's strip opens the page too. Receive warns on an address being replaced and demotes
its Share button. The newcomer starts from Join a vault with the invite.

| Side | State (`M.stage`, `M.action`) | Reached from | The screen says | The one action |
|---|---|---|---|---|
| Proposer | planning | Signers ▸ row menu or Add a signer | who leaves and joins, the "k of n to send" stepper, new address, "moves <`P.wait_secs`> after k of n approve"; from the preview: every signer must approve, money at an old address this change cuts off (`P.stuck_at_old`: amount, address, how many of its signers stay; **Move it first** or **Open its move** when `L.can_sign` or `L.move_payment` for that address), later money can't be moved, each blocker | **Propose** / **Propose and invite** (unlock first; off while a blocker stands) |
| Proposer | `waitingForJoiners`, `waitForJoiners` | invite screen ▸ Done; later the change card | "Waiting for 1 to join. Send the invite only to them." | **Show invite** (kept on the phone, else rebuilt from the log); Take back |
| Signer | `waitForJoiners`, nobody left to join | change page | "Waiting for safety words" | none |
| Signer | `compareWords` | Home card "Someone joined" ▸ change page | the newcomer's key, tag "Not compared" | **Compare safety words** ▸ words screen: "ask for the words beside <my key>"; **They match** (unlock) / They differ |
| Signer | They differ | words screen | proposer before the change is formed: removes the stranger; anyone else: "Don't approve. Tell <proposer>: only they can take this change back." | OK |
| Staying signer | `saveAndBackUp` | change page | "Save your new backup. The vault gets new keys." | **Back up now** (Back up flow, then ready is signed) |
| Signer | `waitForOthers` | change page / Home row | "Needs 1 more approval" or "Waiting for 1 more to save a backup", what moves, approve-by day | none; proposer: Take back while `M.can_take_back` |
| Signer | `approve` | Home card ▸ change page | "Moves when k of n approve", `M.moving_zat` "about 2 days later" / "at once" (`M.wait_secs`), `M.left_behind_zat` stays, approve-by day; alerts: money at an old address as on the plan, stuck amount, later money can't be moved, every signer must approve | **Approve** (unlock), with the amount on screen. If more gets stuck by then: "The amount changed: 3.5 ZEC gets stuck. Approve again if that is all right." and nothing is signed |
| Signer | `approve`, `M.blockers` not empty | the same | "Can't be approved yet", one alert per blocker: an approved payment (open it: cancel or wait), a payment being cancelled or settling (wait, with the day it clears), too many coins (**Combine coins**: k approvals, no wait); when fewer than k stay: "If a signer who is leaving keeps holding this up, remove that signer alone first." | the blocker's own |
| Leaver | `compareWords` / `approve` / `waitForOthers` | same cards | the same, headline "You leave" / "A new signer replaces you", "You would no longer be a signer. It can go ahead without you." (the second part when enough others are left), no backup step | the same action, quiet |
| Signer | the first ask of a step (`compareWords`, `saveAndBackUp`, `approve`) | the page | "Zafe asks again when another signer acts, or on the last day." | **Not now** (ghost): kept on this phone, nothing is logged. The Home card becomes an In progress row until then |
| Signer | `lapsed` / `calledOff` | Home card or row, Signers card | "Not finished: nothing moved. Its approval ran out of time." / "Cancelled: nothing moved. The signers cancelled it." | **Hide**; Approve again (quiet) when `M.action` says so |
| Signer | `approved` / `waiting` | Home row, Home strip, Signers card | "Vault moves <day>" (or "Approved"), what moves, no new payments | Cancel the change (k of n): opens the cancelling payment |
| Staying signer | `done`, `follow` | Home card and strip | "The vault moved to a new address. You can pay again from <`M.follows_at_height`>." until `M.can_follow`, then "Switch to pay again." New payment is off | **Switch to the new address** (unlock) |
| Leaver | `done`, `left` | Home, in place of the balance and its buttons; Signers card | "You left Grants. Your key still opens the old address. Keep your backup." | Remove from this phone (quiet; the dialog says it deletes the key). Home keeps the tasks still theirs, such as payments. Money at an earlier address is not shown once the vault moved: core refuses the move there, and signers who stay see it after they switch |
| Signer | `takenBack` | Activity row | "Taken back. Nothing moved." | Hide |
| Newcomer | invite opened | Join a vault | vault, k of n, server, "Invited by <key>", the spending policy | **Join vault** |
| Newcomer | waiting | joining screen | "Your safety words show once <key>, who invited you, has Zafe open." | Leave |
| Newcomer | words | joining screen | the words with the inviter, large; a row per other signer with that pair's words | **They match** (kept and sent on every poll) / Leave |
| Newcomer | a key in the room says over | joining screen, Home | "<key> says this change is over. Ask the signer who invited you." (a claim: one note can be false) | They match stays; Leave |
| Newcomer | material received | the joining screen goes to Home; Home card | "Save your backup to finish joining" | **Back up now**, then ready is sent |
| Newcomer | seat not in effect (`seat_in_effect` false and the room hasn't said done) | Home strip "The change of signers isn't done yet" ▸ Safety words; Receive; New payment; the policy | "You become one when the change of signers is done"; no New payment, no Receive, no address, no signer actions; every signer's pair of words; the phone keeps answering word checks while Home is open | none |
| Newcomer | the seat couldn't be checked (no connection, never seen in effect here) | the same places | "Couldn't check if you are a signer yet" | **Try again**. Once seen in effect the phone remembers it, so a working vault never falls back to this |
| Newcomer | seat in effect | Home; one notice if the app was closed | the vault as every signer sees it | none |
| Anyone current | late money, `L.can_sign` | Home card | "<amount> is at an old address. k of the signers who stayed can move it here." | **Move it here** (unlock, working state, opens the payment made) |
| Anyone current | late money, `L.move_payment` set | Home card | "Its move is waiting for approvals." | Review (opens it) |
| Anyone current | late money, not `L.can_sign` | Home strip | "Signers who were in the vault before the change can move it here." | none |
| Anyone current | late money, stuck | Home alert | "<amount> at an old address can't be moved. It needs k of its signers. Only m stayed." | none |

**From the first run on a device (2026-12-24).**

- While a change waits for someone to join or for words, Home, the change page and the words page
  ask again every 4 seconds (`ChangeWatch`); nothing else polls.
- "Waiting for the new signer's phone" replaces "Waiting for safety words": it is shown when the
  newcomer joined but this phone has no words for them yet.
- Once the move's date has passed and it isn't mined, the page and Home say "The vault is moving".
- Between the move and the switch Home's headline is the amount "At the new address"
  (`M.moving_zat`), under the card "The vault moved to a new address".
- Under the words, once they match, the app asks for a name for the newcomer if it has none. A name
  someone gave themselves always shows with its short key.
- The switch ends on Home of the new vault with a card "Signers changed: <who>. The vault has a new
  address. Give it to whoever pays you." (**Show the new address** / Got it), and Activity keeps a
  "Signers changed" row.
- Status says "Server behind" whenever Home does, with the newest block's time.

**Changed from the drawings** (`ui3/screens/5-signers`), because core differs:

- No "Name for the new signer" before proposing: there is no key to name until someone joins.
- Words are compared before anything is approved. They are per pair: the newcomer's screen lists
  every signer's pair, and its one button confirms the proposer's.
- "They differ" removes the stranger only for the proposer and only before the change is formed.
- The wait is `wait_secs` from the bridge ("about 2 days later"); the date shows once approved.
- `change-ask-strands` is replaced: money at an old address never blocks. The page says how much gets
  stuck and where, offers to move it when that is possible, and lets the signer approve.
- The signer who leaves is asked to compare words and approve like the others.
- The switch to the new address is a tap, offered when the bridge allows it.
- A new signer's phone shows no working vault until its seat is in effect.

**Not built.** The invite's last day and the newcomer's own name
(`CORE-NEEDS.md`).

### 5.7 Words

Signer. Decline. **Cancel payment** = the network cancel of a payment that waits. **Take back** =
the proposer withdrawing a payment that doesn't wait, or a signer change nobody else signed. "You took
it back", "You approved": never "by You". **Hide** = put an ended change out of sight on this phone.
Cancelled, not "called off". Money is "locked", with a day it comes free; never "held" or "change".
The size of a vault that changes reads "To send: 2 of 3 → 2 of 2"; a limit "Limit 50 → 200 ZEC";
what ends reads "Was …", never "Now …".
"Cancel the change (2 of 3)" where stopping takes k. "Propose and approve". "Propose again".
"Approve", "Approve and send", "Approve looser policy", "Approve turning it off". "Not now" where
no decline exists. Dates "Thu, Dec 24"; past times "Dec 22, 14:05". No duration beside a date.
Names through `memberLabel`, so a name a signer gave itself carries its short key. No slide or hold
to approve.

### 5.8 Notifications

The rules are one pure function, `itemsNow` in `app/lib/src/notifications/notices.dart`; this table is
their spec. A phone posts only the first text below, which is safe on a locked screen: no amount, payee,
name or vault, whatever the phone's lock-screen setting. (The plugin can't give Android a separate public
version, so there is no fuller line after unlock.) A computer shows the full line, without amounts when
"Hide amounts" is on. Each step of an item is told once, goes away when it is over or was seen in the
unlocked app, and opens the item's page in its vault.

| What happened | Who is interrupted | Says | Why |
|---|---|---|---|
| A payment asks | who hasn't voted | A payment needs your approval | It waits for them |
| Less than 4 hours are left to approve it | who hasn't voted | A payment needs your approval soon. Time to approve ends today, around 10:00. | Once. Quietly replaces the first if that came within the hour |
| Its wait started | who hasn't approved it | A payment goes out Thu, Dec 24. Any signer can cancel it. | The wait exists for them. The second sentence only where one signer can cancel |
| It goes out within a day | the same | A payment goes out soon, Thu, Dec 24 | Last chance. Only if the first was at least a day ago or never came; otherwise it quietly replaces it |
| Someone cancels it | everyone but the canceller; nobody if the proposer took it back | A signer cancelled a payment. It can still go out until that confirms. | Somebody saw something wrong |
| The cancel confirms | nobody new | replaces the line above, silently | Nothing left to do |
| Cancelled, and no signer asked | everyone | A payment was cancelled, but no signer asked for it | Keys may be in the wrong hands |
| Sent after a cancel or decline | everyone | A cancelled payment went out anyway | Same |
| Unapproved payment, with the history read | everyone, also on a first look | `kUnapprovedLocked` | Same |
| Money left while the history can't be checked | everyone, not on a first look | Money left a vault. Open Zafe to check it. | True from the chain alone; whether it was approved isn't known, so it isn't said. Goes away once the history is read |
| The history couldn't be checked for 3 days this phone was online | everyone, once | Zafe can't check a vault. Open Zafe to see why. | Silence would look like no news. Opens Status |
| Sent | the proposer; a signer who hadn't approved and never heard of the wait | A payment was sent | They wait for it; the other should know it happened |
| Approved, due, and this phone couldn't send | the proposer | A payment is approved but not sent | It expires in two days |
| Declined, out of time, or its money was spent | the proposer | A payment was declined / ran out of time / was not sent | Only they would propose again |
| A policy change asks | who hasn't approved it | A policy change needs your approval | It waits for them |
| It is approved | the same | A spending policy changes Thu, Dec 24 | They may want to object. In force later: app only |
| A signer change needs a step | that signer | Compare safety words / needs your new backup / needs your approval | It waits for them |
| It is approved | who hasn't approved it | A vault moves to a new address Thu, Dec 24 | All the money moves. Covers the address being replaced |
| The vault moved | each signer who can switch | A vault has a new address | The old one shouldn't be handed out |
| A signer left | that signer | You are no longer a signer of a vault. Keep your backup. | Their backup still matters |
| It ran out of time | the proposer | A signer change ran out of time | Only they would propose again |
| Money at an old address | who can sign for it, if nothing moves it yet | Money arrived at an old address | It stays there until someone acts |
| Money received | everyone | Money received | People wait for it |
| Setup or joining | that phone | Compare safety words / Your new vault is ready | It waits for them |
| The change that lets a new signer in is done | the newcomer | You are now a signer. The change of signers is done. | They were told to wait. Not posted when they saw it in the app |

Only in the app: votes and the approval count, sending before it is mined, a payment or change taken
back, a signer change cancelled, steps others owe, blocked changes, stuck money, a policy change coming
into force after it was announced.

Payments received, the last day of a wait, a confirmed cancel, sent and moved happen on the chain, where
no server push follows. Phones find them in the 15-minute background check, so they can come late.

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
3. (Settled: the day-before notice comes from the background check, no alarm. 5.8.)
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
7. Notifications: built, 5.8.
8. Signers: after core (5.6).

### 8a. Shared phone widgets (approved, built)

Phone only. The computer app is unchanged: each change sits behind `isDesktopPlatform` or in a
phone-only branch, and the desktop render images are byte-identical.

| Widget | Built |
|---|---|
| `ZafeScreen` | the bottom block is pinned only at text up to 1.3× and when the screen has room; above that the buttons follow the content |
| `ZafeScreen` | a 24 px fade above the pinned block while the list has more below |
| `ZafeScreen` | the title wraps to two lines above 1.3× text |
| `AppButton` secondary | 1 px `border.medium` edge |
| `AppConfirm` | the body scrolls; both actions stay in view |
| `BalanceCard` | replaced by `HomeBalanceCard` (exact balance, held line wraps, card grows down); the old class is gone |
| `NoticeCard` | title up to two lines |
| `SignerTag`, `SignerRow` | the tag grows with its text; the short key stays on one line; at large text the tag sits under the name |
| `ReceivedRow` | at large text the amount sits under the text, so "Received" never breaks mid-word |
| `MobileListRow` (Settings rows) | the value drops under the label whenever it doesn't fit whole, and wraps there |
| Home's two buttons | stacked at large text, so both labels keep their size |
| In progress rows | the amount sits on the second line, so the first line has the full width |
| Activity | at large text Export moves from the title bar to a button above the list; section titles grow with text |
| Join | at large text Scan and Paste sit under the invite field |

Skipped, with the reason:

- `PaymentCard` (payee as a one-line chip, next line inside): the payment page and Review use
  `PaymentHero` with `PayeeChip`. Sent and Received keep `PaymentCard`, whose chip now stacks
  when narrow.
- `PaymentRequestView` and `ProposalRow`, `RequestCard` with one button: already built with the
  payment screens (section 10).
- Home top bar: the vault name already keeps one line beside the sync label.

Not proposed: safety words on two rows of two, the invite card's button spacing.

## 9. What has no source today

Against `vault_ops.rs` at 8e3104f. Everything else in section 5 has a field.

| Line on screen | Screens | What is missing |
|---|---|---|
| "Signers are changing / The policy can change after <date>." | policy editor | not built; core refuses the change meanwhile |
| Home after a cold start with no connection ("Shown as of …") | `home-offline` | no stored overview. Built for a connection lost while the app is open. A stored copy was left out: the bridge's types have no stored form, so the app would keep a second copy of every field in step by hand. A cached overview from the bridge would fit better |

Signer screens (5.6) need, when core has them: my step in a change (words with each joiner, backup,
approved), who is ready, the move date before approval, the amounts that move and stay, late money
that can't be moved, the joiner's own view, a member's words that differed, and for each old
address how many of its signers are current.

## 10. As built in `app/lib` (payments, Home, policy)

Renders of the real screens: `ui3/lib-screens/` (same names as `ui3/screens/`; `_390` and
`_360_2x`). Where the build differs from the drawings:

- **Shared widgets** are built as 8a lists. Activity keeps "This week".
- **Large text.** Above 1.3× text every pushed screen lets its buttons follow the content, except a
  request, which keeps Approve and Decline pinned.
- **Approve by** reads "tomorrow, around 10:00" or "today, around 10:00": it is always inside its
  last 24 hours, where the rule shows the hour. The drawings show the day.
- **Pages with no drawing:** the take-back confirm ("Take back this payment? / Its money is free
  for other payments."), turning the policy off (the request layout with "Propose and approve"),
  a cancel that didn't get out (`cancel_words.dart`: the cause is sorted in Rust, `NotSentBecause`), a cancel that itself needs approvals ("A cancel is waiting for approvals", opens it),
  sweeps (no payee), several recipients.
- **Money that left outside Zafe** keeps the line "It can't go out" in the card, and its alert
  doesn't open anything: Home carries the unapproved-spend notice.
- **Cancelled** offers "Propose again" to every signer, as 5.2 says.
- **After a fresh review of the build:** the last decline needed asks first; a failed cancel or
  take back shows "The cancel hasn't gone through" on every page and never ticks as done; cancelling a
  payment that didn't wait says it needs k approvals; "Approve instead" reads "Approve and send"
  when it would send; the request always shows its amount, even with Hide amounts on; Review
  enables "Propose and approve" only once the quote is in; lines name a count when more than one
  signer is needed; undoing a scheduled policy change reads "Keep 50 ZEC in 7 days / Stops the
  change set for <day>"; the Needs you card leads with the date; Create and Join say the vault is
  public; Create, Join and the rest of the phone say Signers.
- **Second review, built:** a declined payment that waits offers Cancel payment and its proposer
  Propose again; a batch says "Includes a first payment to an address" and its chip no longer
  opens only the first address; the held line says until when.
- **A fresh critic's 25 findings (2026-12-24), built** except: the address on a request is never shortened;
  the free amount reads "Only 42.3748 free until <day>", since "42.3748 free until Thu" says the free
  money goes away on Thursday; "Cancel the change (2 of 3)" stays (5.7).
- **No backup** (`no-backup`): Restore offers "I don't have a backup", which says how another signer
  replaces you and what stays lost.
- **Status in sync** offers "Check now", quiet. **Receive** dims the code and quiets Share while the
  address shouldn't be given out.
- **Not built:** the policy editor's "Signers are changing" (signer changes);
  Home after a cold start offline (section 9); signers (step 8).
