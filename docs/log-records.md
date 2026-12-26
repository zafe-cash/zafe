# Records in the vault log

How the app tells apart what members logged. It replaces the rules that looked a payment up by its
transaction ID and then replaced it, refused it as a repeat or shared it between two uses. Every review
from the fourth to the eighth found a hole next to one of those rules.

## Why a transaction ID isn't enough

A transaction ID covers the coins a transaction spends, its outputs, its height and its wait. It doesn't
cover what else a log entry says: the value of each coin, the keys and scripts, the data that opens a
shielded output, the names of the payees, what the entry is for, its cancel. So:

- Anyone in the vault can log a transaction under its real ID with false details.
- Most transactions of ours are predictable (a cancel, a move, combined coins), so that entry can come
  before the honest one.
- One transaction can be logged for two uses: as a payment to an address and as a move to it.

A signature does cover the coin values. An approval given to a true record isn't valid for a false one.

## Invariants

1. **A record is never replaced or removed.** Every valid entry adds one. What was logged before can't
   make a valid entry invalid.
2. **A record is named by everything in it.** For a payment that includes its place in the log and so
   its author; for a payment of a move, the change and the whole PCZT; for a set of moves, its records.
   The transaction ID only says which records spend and pay the same.
3. **Consent names a record.** An approval names one record and is checked against that record only.
   So does taking back, and only by the record's author, only for a payment to someone else, and only
   while nobody else has logged or approved the same transaction. A payment back to ourselves, a payment
   from an earlier address and a move can't be taken back.
4. **A stop applies to the transaction.** A cancel someone asked for and a decline count for every
   record of the transaction, those logged later too. A cancel's signature belongs to one record's
   cancel. A move of a change with k approvals is stopped only by a cancel that reaches the chain:
   asking for one, by logging the move again as a payment, doesn't make a phone drop the move.
5. **Safety reads the union.** For the limit, for coins held and for what a move must leave alone, a
   transaction is one thing: the largest amount any possible record gives, and every signature valid for
   any of them. A record is possible when its coins exist with the values it states.
6. **Every phone acts on the same record.** That is the one with k approvals; otherwise the first in
   the log that is true, which means the app's own checks find nothing false in it or its cancel, and
   that its author didn't take back. Nothing logged later comes before it.
7. **What stops others takes consent.** A transaction that spent a change's coins ends the change only when
   k approvals of it came after a record that names the change's payment, so each of those members' phones
   had read it. A name added later ends nothing.

Replay never decides which record is true: it reads no chain. It keeps the records and the stops. `Facts`
picks, with the coins of the chain (`Facts::shown`).

**Two accessors, two uses.** `shown`/`shown_payments` give one record as a `LoggedPayment`: for what a phone
shows, approves, declines and sends. `every_record`/`every_payment` give an `EveryRecord`: for every rule
that keeps money safe. Its records can be asked only together (`any`, `find`, `payees`), so such a rule can't
pick one. Review 14: "given up" read the shown record. A copy logged after a payment was taken back hid that, the next
payment no longer replaced it, and the payee could be paid twice (`tests/repeats.rs`). Without a chain (a cancel from the log alone), the
record with the most approvals is taken, then the first.

Why 6 holds together: an honest phone signs only the first true record, and all phones see the same log
and the same coins. k approvals include one from an honest member, so a record with k approvals is a true
one. A dishonest member can log a true copy first; then everybody approves that copy, and the same money
goes to the same people.

**Taking back can't delay anybody.** Only payments to someone else can be taken back, so a true copy of a
move, a call-off, a cancel or combined coins stays, and approvals of it stay. For a payment that an honest
member proposes: a true copy logged and taken back before it is passed over, and once the honest record is
in the log no copy can be taken back, wherever that entry lands. The member's own approval is written after
their record, so it always finds a record that stays. The price: another member can keep an author from
taking a payment back by logging it too, as they could already by approving it. A proposer can still take
back a whole change that nobody else has approved; anybody who stays can propose it again.

**Phones at different heights act on the same record.** All records of a transaction spend the same coins.
A phone that doesn't know a coin yet, or lost it in a reorganisation, finds none of them true and signs
none. A phone that knows the coins gives the same answer as every other phone that knows them: what depends
on the height (too old, too early, expired, held) says nothing about a record and is left out of the
choice. So two phones never approve two records of one transaction. Two heights can give two transactions
(two calls to end a change, a block apart); the second phone joins the one in the log.

## Each rule, and what it follows from

For each: can one more record of the same transaction (a) weaken a true one, (b) block an honest member?

| Rule | Reads | (a) | (b) |
|---|---|---|---|
| `VaultState::add_payment` | nothing about earlier records (1) | no | no |
| `add_move` | the set by its contents (2); adds records, then approves | no | no: a false set is another set |
| `add_approval`, `approve_change` | the named record (3) | no | no |
| `Decline`, asking for a cancel | the transaction (4) | no | only what one member may do anyway |
| `ChangeDecline`, `PolicyDecline` | the change's ID; shown, read by no rule | no | no |
| `TakeBack` | the author's own payment, before anyone else logs or approves it (3) | no | no |
| `Facts::live`: limit, held coins, `rivals` | the union (5) | no: more only counts more | no: a false record isn't possible |
| `status`, the list, `competing` | the shown record (6) | no | no |
| `given_up`, `given_up_to`, `cancelling`, `cancelling_before`, `refused_here`, `Facts::ended`, `approved_before`, `may_land`, `meets_a_ready_cancel` | every record (`EveryRecord`): one that was taken back, approved here or cancelled is enough; payees come from the records found true, or from all if none is | no | no: a false record adds no payee while a true one is there |
| `cancels_asked_of_others` (a cancel that others must sign, or that was agreed) | one and the same record: to ourselves, its own approvals, the names in it | no: calling a waiting payment a cancel gives a record without approvals (review 15) | no |
| `proposed_again` | the shown record, and only if it is true | no | no |
| `still_replaced`, what a payment replaces | every record's names that share a coin | no: they conflict on the chain | no: a name that shares none is dropped |
| `may_still_land`, `blocker_of`, `in_the_way`, `busy`, `may_act` | the shown record (6) | no: k approvals make it the shown one | only through the one-member cancel |
| Judging a set as of its place (`AsOf`) | records logged before it, then the union | no | no |
| Leaving out a change's own sets | records of that change's moves, not their IDs | no | no |
| `fate`, `was_called_off` | the shown record, and names logged before k approvals (6, 7) | no: relogging a mined cancel or adding a name ends nothing | no: a way out is joined only if a record says what it stops |
| `way_out_of`, `coin_to_take_back`, `others_holding`, late and combined coins | the shown record (6) and the union (5) | no | no |
| `keep_approved`, sending | records with k approvals of their own; the file is the finished transaction. A cancel deletes it unless it is also a move with k approvals | no: a cancel others can sign goes out first | no: one nobody can sign deletes nothing of a move |
| `relay_move::droppable` | entries only; an approval or a cancel is never dropped | no | no |

In zafe-bonsai an equal transaction ID means "the same transaction, whatever a record says about it":
`period_total`, `held_coins`, `check_padding` and `order_of` leave the transaction in question out of
what it competes with. They get one `Live` for each transaction. Its order is that of its first possible
record.

A move and a payment that are the same transaction are both kept. The payment is listed, has its cancel
and counts toward the limit; the move counts for the change with the approvals given to the change.

Every place in the code that reads one record, with a verdict: [single-record-reads.md](single-record-reads.md).

## Special cases that are gone

- Using an ID again only after a payment or a taken-back entry (`goes_home`, `is_free_again`).
- A move that takes a payment's place in the log, and refusing one that belongs to another change
  (`is_a_move`, `repeats`).
- Payments shared between sets, signed one by one and rolled back (`shared`, `before`).
- A cancel known by its transaction ID in the list of checked cancels.
- "Called off" by an entry nobody approved.

## Bounds

- An entry costs a fixed number of checks. An approval is checked against one record. Records of one
  transaction are found through an index.
- Which record is true is decided only for a transaction with more than one, once a visit.
- There is no count of records that a member could use up for others. What one member can store is the
  server's rule: at most half the log. Replay and the checks grow with it linearly.
- A stop is copied to the records of its transaction once (a decline, once for each member).

## The chain's history

Anyone can send the vault transactions, so the history has no upper bound that we choose. A phone reads
it so that size only takes time:

- **From the block where vaults begin** on the network, whatever anyone says
  ([Where the history starts](bonsai-spec.md#where-the-history-starts)).
- **By ranges of blocks.** A range that is too large (`MOST_RANGE_BYTES`) or that the server doesn't
  answer is halved. One block always fits.
- **What is kept is small.** Each transaction is read when it arrives and only what the vault needs of it
  is kept: its coins, amounts and heights. Memory grows with the number of transactions, not with
  their bytes.
- **A spend needs its signatures.** They are checked when the transaction arrives, and the verdict is kept with it
  in the sealed copy ([what the app proves](bonsai-spec.md#what-the-zcash-server-says-and-what-the-app-proves)).
  Blocks with a spend that isn't proven are read again at each visit.
- **Progress is saved.** The next visit goes on where the last one stopped.
- **The old copy stays.** When new blocks can't be read, or don't add up, the phone uses its copy and the
  server's height. It then knows the history only up to `read_to`: a payment whose expiry is later than
  that is never called expired, so its coins stay held and it counts toward the limit, and no change of
  members is proposed or approved ([Two heights](bonsai-spec.md#two-heights)).
- **The full check runs beside it.** Once a day, and after a change of server, the phone reads the whole
  history again into a second list, at most `CHECK_BYTES` a visit, and takes it when it is complete and
  adds up. Until then the copy is used. A vault with an ordinary history is checked in one visit, as
  before.
- **A check that doesn't end is said.** `ChainView::unchecked` is set at once when a check stops (the server
  fails, or its answers don't add up, which also starts the check again), and in any case when the last
  complete check is three days old. It carries the time of that check. The app keeps working from its copy
  and must show it with the way out, another server. A server can't hide it: only a complete check that adds
  up clears it.
- **A new phone** has no copy. It reads everything before it shows a balance or signs, range by range,
  and goes on after an interruption. After `FIRST_BYTES` it stops with `StillReading` (block reached, block
  wanted), so that the app can show it, and the next visit goes on.

What a stranger can still do is make phones download. By the fee rule (1,000 zatoshis for each logical
action) shielded actions are the cheapest bytes, about 3.2 KB each: 256 MB costs about 0.8 ZEC and a new
phone downloads it once. A phone with a copy downloads new blocks once, and at most `CHECK_BYTES` more a
visit.

## The property test

`crates/zafe-core/tests/log_records/any_entry.rs`. One dishonest member logs entries of the kinds that name
a payment, in random order, under IDs already used and under the IDs that honest phones will use next,
with changed coin values and bytes, and takes back what they can. Honest phones act at different heights.
`Model::broken` is the invariants in a few lines: no payment that an honest member cancelled in time is
mined, no more than the limit leaves without a wait, no honest tap is refused, a change by k honest
members completes, a change called off by k doesn't, and honest phones agree.

The random runs log a lie before the truth only sometimes. So each story in which the next transaction can be
guessed also has runs where every guess is logged first with something false in it (coin values that keep the
sum, since the ID covers the fee; a false payee when there is one coin), and those must meet the truth.

It doesn't put an entry between an honest phone's reading of the log and its writing, so the rule for
taking back is tested on its own
(`a_copy_of_someones_payment_cant_be_logged_and_taken_back_against_them`).

One case needs a second approval. When too few old members stay, a cancel that phones can sign makes the
whole move lapse (member-changes.md); the test then requires that approving again completes the change.

Every test has fixed seeds. For more of them:

```bash
ZAFE_LOG_SEEDS=50 ZAFE_LOG_FIRST_SEED=100 cargo test -p zafe-core --test members any_entry -- --nocapture
```

It also declines changes, for dishonest and honest members. It doesn't log policy changes, names, or a
member's keys and joins: those entries name no payment.
