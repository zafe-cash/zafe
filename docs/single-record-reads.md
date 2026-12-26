# Where the code reads one record of a payment

A transaction can have several records in the vault log: copies, and records with other labels
([log-records.md](log-records.md)). This lists every place that reads one of them, and whether a false or later
record can change the answer in a harmful way ("Right" means it can't).

- Found by reading at commit 00251f12 (2026-12-26). Line numbers are from that commit. P is
  `crates/zafe-core/src/payments.rs`, V is `vault.rs` and C is `changes.rs` beside it.
- "Gone" means the code went with the one rule for paying the same payee again (2026-12-27,
  [spec](bonsai-spec.md)): `Facts::earlier_to` and `may_pay_twice` read every record and the signatures of the transaction.
  "Fixed" rows name the commit.
- When a row is fixed, say so in the row, with the commit.

## payments.rs

| Line | What it reads | Kind | Verdict |
|---|---|---|---|
| 354 `is_approved_here`, 360 `stands`, 364 `still_counts` | one record's `approvers` | safety | Right when asked through `any`, as all callers in the `Ended` rule do |
| 368 `may_have_run_out` | one record's purpose, approvers | safety | Right, callers use `any` |
| 418 `ended_by_another` | `shown().live` for coins and expiry, all records for the rest | safety | Right. The ID covers coins and expiry |
| 459 `ran_out_unseen` | the same | safety | Right |
| 480 `count_what_was_approved_before` | a fully approved record | safety | Right |
| 517 `live_among` and 1002 `as_one` | all records, joined | safety | Right |
| 550 `shown` | picks one: approved, not taken back, true, most approvals, earliest | choice | Right for what to show and sign. It must never be used for whose payment it is |
| 657 `named_in`, 673 `replaced_by` | names in all records, only those that share a coin | safety | Right for a union. Too wide for "what people agreed to stop" (see below) |
| 683 `can_be_cancelled` | one record's cancel | safety | Right through `any` |
| 759 `status` | one record | both | Right for display. Planner uses go |
| 941 `view_on_any_clock` | `is_ignored` and `is_in_time` ask each record, then `as_one` joins | safety | Right. Only moves are ignored |
| 2995 `coin_to_take_back`, 3018 `others_holding` | the joined view (`live`) | action | Right. Coins come from the ID |
| 3096 `back_way_out` | `approvers` of the shown record | action | Right for money. If I approved a copy, it signs the shown one too |
| 1333 `meets_a_ready_cancel` | any record | safety | Right |
| 1783 `terms_before`, 1813 `waiting_before`, 1882 `competing`, 1914 `payments`, 1931 `proposed_again` (`.replaces`, `.author`) | one record | display | Right |
| 2000 `cancels_asked_of_others` | each record alone | safety | Right since 00251f12. Now `Facts::stops` |
| 2015 `being_cancelled_by_others` | each named payment, all records | planner | Right. Now `Facts::free_to_spend` |
| 2035 `was_never_agreed` | any record | planner | Right. Now on `Facts` |
| 2050 `cancelling`, 2060 `cancelling_before`, 2078 `is_worth_waiting_for` | any record | safety | Right, except the next line. **Gone** |
| 2088 `is_its_authors_first_today` | `shown().author`, `other.author` | safety and blocking | **Wrong.** A copy can change whose first cancel it is. **Gone** |
| 2117 `refused_here` | the shown record's status and payees | planner | Tolerable. **Gone** |
| 2161 `likeliest_first` | `shown.author`; the largest approval count of one record, not all approvers together | **safety** | **Wrong.** Review 15 finding 1. **Gone** |
| 2182 `with_a_free_coin` | drops a payment without a word | **safety** | **Wrong.** Review 15 finding 3. **Gone** |
| 2210 `draft_replacing` | shortens the list when it is too large | **safety** | **Wrong.** Silent. **Gone** |
| 2229 `naming_all_it_ends` | `shown().live` coins | planner | Right, but gives up silently. **Gone** |
| 2481 `paid_before`, 2492 `rivals` | `Ended`, cut at 8 | planner | `paid_before` is **gone**. `rivals` is still cut at 8 and fails safe: the payment waits |
| 2578 `plan_around` | cuts the list at 8 | **safety** | **Wrong.** Review 15 finding 1. **Gone**: nothing is cut off without a warning |
| 2844 `approve`, 2860 `approve_as`, 3605 `may_approve` | the shown record | safety | Right. This is the record the person sees and signs |
| 2881 `not_while_cancelling` | any record of others | safety | Right, inherits line 2088. **Gone** |
| 2906 `cancel`, 3112 `back_cancels`, 3137 `sign_cancel`, 3157 `stop`, 3219 `keep_cancel`, 3242 `log_cancel`, 3273 `log_kept_cancels` | the shown record's cancel | action | Right, but a cancel belongs to one record, so signatures can be spread over copies |
| 3036 `way_out_of` | `state.payment` for coins and expiry; `.purpose`, `.approvers` of the shown one | safety | Coins right. Choice too loose, next line |
| 3091 `says_it_stops` | checks only that the wanted names are included | safety | **Fixed** in 2fccc1b7 (was: extra names pass) |
| 3441 `keep_if_approved`, 3496 `finish` | one record's `approvals` | action | Right. k approvals on one record |
| 3511 `stopped_by` | names in all records, all that share a coin | action | Right |
| 3327 `decline_policy_change`, `.declined` at 3340 | a policy change, not a payment | none | Not affected |

## vault.rs

| Line | What it reads | Kind | Verdict |
|---|---|---|---|
| 730 `is_fully_approved` | one record's approvers. The root of most checks | safety | Right alone: k approvals must be on one record to be finished here. **But** signatures spread over copies also add up to k for other software, and it doesn't see that. The redesign counts signatures over all records |
| 742 `is_taken_back` | one record: `taken_back`, no other approver | safety | Right through `any`. 14-1 was a caller that asked one record |
| 705 `note_hold`, 734 `held_before` | one record's approvals and cancel | safety | Right by reading. It can miss approvals spread over copies, which delays and doesn't lose money |
| 1324 `add_record` | copies `declined` and `cancel_asked_by` to a new record | safety | Right |
| 1352 `can_be_taken_back` | all records and all `approved_by` | safety | Right |
| **1363 `agreed_to_stop`** | approvals of the **transaction**, names of **one** record | **safety** | **Fixed** in 2fccc1b7, below |
| 1386 `all_share_a_coin` | the first record's coins | safety | Right, the ID covers coins |
| 1394 `ask_to_cancel` | all records for "asked", one for the signature | safety | Right |
| 1457 `decline` | all records | safety | Right |
| 2047 `add_approval` | one record for the signature, the transaction for `approved_by` | safety | Right |
| 2144 `payment` | a second way to choose, without asking what is true | mixed | Right for coins, expiry and "is it known". **Wrong for `.purpose`** |
| 2156 `is_approved`, 2164 `is_declined`, 2168 `still_wants`, 2172 `can_send_cancel` | one record | mixed | Right for the record at hand |
| 2179 `payment_cancelled_by` | the first record whose cancel has this ID | display | Right |

**`agreed_to_stop`: a false label logged first passed, until 2fccc1b7.** It took any record of the stopping transaction that
names the payment. It then counts all approvals of that transaction logged later, on any record.

1. A cancel can be guessed: its coins and form are fixed. Mallory logs that same transaction first, and also names a
   payment of an approved change that shares a coin.
2. Honest members then log or join the true cancel, and k of them approve it.
3. Mallory's record is older, so it sees k later approvals. The function answers "agreed to stop the change".
4. `goes_home_instead` (C 302) believes it. The change shows as called off, though nobody meant that.

No money is lost. The change must be approved again. The existing seeded test doesn't find this, because its "lies
first" record always has an empty list of names (`tests/log_records/any_entry.rs` 414, `replaces: Vec::new()`).

Counting only that record's approvals isn't enough alone. If Mallory's record is first, honest phones may join that very record.
**Fix, both parts:** count only approvals of the record that carries the name, and let a phone back a stop
only if its names are exactly the ones the person asked for (`says_it_stops`, P 3091). Otherwise it logs its own record.

## changes.rs and two more

| Line | What it reads | Kind | Verdict |
|---|---|---|---|
| C 270 `fate`, 289 `is_called_off_by` | any move record of the spender | safety | Right |
| C 302 `goes_home_instead` | the shown purpose and `agreed_to_stop` | safety | **Fixed** in 2fccc1b7 through `agreed_to_stop` |
| C 378 `was_called_off` | the same | display | **Fixed** in 2fccc1b7 through `agreed_to_stop` |
| C 261, 358, 1955: `moves.approvers` | a set of payments, not a payment record | safety | Right |
| C 533 `may_still_land`, 569 `may_land` | any record, through `find` | safety | Right. The amount shown is display |
| C 2032 `sent_from_here`, 2568 `late_coins` | one record | display | Right |
| C 2116 `build_moves` | the shown record's ID and coins | safety | Right, the ID covers both |
| C 2589 `move_late_coins` | the shown record's purpose and status | action | Right. The check runs again before signing |
| C 851, 2436 `.declined`; C 1152, 1181, 1199, 1454 `.author` | a change, not a payment | none | Not affected |
| `address_left.rs` 17 `is_explained_by_the_log` | `state.payment(id).purpose` | warning | **Fixed** in 2fccc1b7: any record that is a move counts |
| `overview.rs` 245-308, 444; `app/rust/src/seen.rs` | one record | display | Right |
