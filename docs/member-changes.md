# Changing members

Design for replacing, adding and removing members and changing k ([spec.md](../spec.md) §7). Built in
`zafe-bonsai` (`members`, `check_move`), `zafe-core` (`vault` replay, `changes`, `join`), the CLI
(`zafe members ...`) and the bridge (`app/rust/src/api/members.rs`). Tests: `crates/zafe-core/tests/members.rs`,
`scripts/members-e2e.sh`.

Words used here: **O** is the vault today (set `s`, k of n). **N** is the vault after the change (set `s'`,
k' of n'). A **stayer** is in both, a **leaver** only in O, a **joiner** only in N. The **proposer** is the
stayer who starts the change.

## What the network enforces, and what it doesn't

A change is nothing more on chain than payments from O's address to N's address. The network checks k
signatures of O's keys and the lock time. Everything else here is checked by members' apps: that the address
is N's, who N's members are, that they are ready. One honest app among the k signers is enough for each
check. k members on other software can send the money anywhere, as they always could.

## Steps

1. **Propose** (proposer, O's log: `ChangeProposed`). Who leaves, how many join, the new k. The entry also
   fixes the set number `s'`, the server N will use and the spending policy N starts with. N's vault ID is
   the first 16 bytes of the entry's hash with O's vault ID, so nobody picks it. If someone joins, the
   proposer opens a **room**: a server mailbox with its own invite.
2. **Join** (only if someone joins). The joiner opens the invite and enters the room. Each old member's app
   enters the room by itself. Each pair (old member, joiner) runs the six-word check: commit, then reveal
   only after the other's commitment is on disk. The words of a pair cover both identities, both encryption
   keys, the joiner's keys for `s'` and later sets, and the change. The joiner sends its keys to the
   proposer.
3. **Form** (proposer, O's log: `ChangeJoined`). Once the proposer's person has confirmed the words with
   every joiner, the entry names the joiners with their keys. From it every old member's app computes the
   same description of N: stayers with the key each **logged ahead** for `s'`, joiners as named, k', the
   policy, every earlier ZIP 48 policy of the vault. The entry also holds the hash of N's log key and the
   key itself sealed to each stayer (X25519 and ML-KEM). Leavers see ciphertext. N's mailbox label is a
   hash of the log key, so a leaver can't take the mailbox first. The proposer creates N's mailbox with N's
   first log entry **before** it logs `ChangeJoined` (the server's restore call, which takes the whole
   member list, so stayers who are away needn't join): until then nobody else knows the key, so no stayer
   can take the label either. If the log changed in between so that N would come out differently, the
   entry is refused and the proposer starts over with a new key. Then it sends N's description and log
   key to each joiner, sealed.
4. **Get ready** (every member of N who takes part). The app checks N's description (its own key is in it
   and is the one its seed derives), reads N's first log entry from the server and compares, and hands the
   new material to the caller to **save and back up**. Only then it signs `ready`: its Bonsai key for `s'`
   signs the hash of N's description (members, keys, k', policy, the hash of O's description) and the log
   key hash under context `ZafeReady1`. A stayer logs it in O's
   log. A joiner sends it through the room and any old member logs it (`ChangeReady`).
5. **Approve** (k members of O, O's log: `ChangeMove`, `ChangeApproval`). The first approver builds the
   payments that move every coin worth its fee to N's address ("The move" says in what shape) and signs
   them; the others check and sign the same payments. An approval is one entry: the member's Bonsai key for `s` signs a statement (context
   `ZafeMembers1`: O's vault ID, the hash of N's description, the IDs of the payments) and every payment.
   It counts only whole. A vault with no coin worth moving has no payments, and the statement alone is the
   approval.
6. **Send.** With k approvals every app finishes the payments and sends them: at once without a policy, at
   the lock height with one. Nothing else has to be logged.
7. **Switch.** A change is done only through a set of payments that has k approvals **in the log**: when
   one of those payments is mined, at once if the set has none, or at the set's date when every one of its
   coins was spent by something else ("The move"). A mined transaction of a set with fewer approvals
   changes nothing, whoever logged it. The app offers the switch once such a payment is 30
   blocks deep; the member taps (`Desk::follow`), nothing switches in the background. Until then the phone
   keeps the old vault open, so that it sends the payments again after a reorganisation. A stayer who was away finds N's log key in O's log, sealed to it, and
   switches the same way. A leaver's app shows the vault as left.

## What an app checks before it signs the move

All of these, at the moment of signing, and again if another log entry got in first:

- the height isn't ahead of its line and the time agrees (as for payments; [spec](../spec.md#the-height))
- no other change is approved and still able to be mined
- N's set number was never used: `NextSet::review` (network, set, every stayer's key is the one logged
  ahead, no joiner uses a key any member announced, something changes)
- every joiner: this phone ran the word check with that joiner, its person confirmed the words, and
  the keys in `ChangeJoined` are the ones the words cover
- N's policy equals the policy this phone enforces now, and no looser one is scheduled
- ready: every joiner, this member if it stays, and at least k' members of N in all; each `ready`
  signature verifies under that member's key for `s'`
- this member's own next material is saved (the caller opened the desk with it) if it stays
- the payments: `check_move_on` (this vault's coins, every output to N's address, exact fee, the expiry
  the rules give, with a policy the full delay) in the shape "The move" describes, and nothing left or
  pending where the remaining members couldn't move it ("Money the remaining members couldn't move").
  When enough old members stay, these coins may stay behind and are late money afterwards:
  - coins of a payment that has k signatures in the log, or whose cancel has, or whose cancel was asked
    for while someone besides its proposer had approved it. Any other payment that holds coins, or that
    looks over but can still be mined (taken back, declined, late, proposed again), is named by the move
    as replaced, and its coins move
  - when more than 64 coins are worth moving, all but the 64 largest. A coin is worth moving when it is
    worth more than the fee to spend it plus the smallest output nodes relay
  - coins that arrived after the set was built or after this phone first saw it

So **money moves only after at least k' members of N, all joiners among them, have proven they hold their
key for N and said their material is saved**, as judged by every honest signer.

### A history that isn't read to the end

A change can leave money where the members who stay can't move it, so an app has to know every coin. **It
previews, proposes and approves a change only when it has read the vault's transactions up to the server's
height** (`ChainView::unread`, checked in `Facts::may_change` and again in `check_move_on`, also for an empty
vault). Otherwise it answers `ChainError::StillReading` with both heights, and the way out is to wait or to
pick another Zcash server. With no server at all it says that.

- A block that arrives between the two calls refuses nobody: an app asks for the height once and reads up to
  exactly that block.
- A read that fails is tried once more at once, unless it timed out.
- Looking at a change, declining it, taking it back and calling it off need none of this.

## The log

| Entry | Author | Holds | Counts when |
|---|---|---|---|
| `ChangeProposed` | a stayer | leavers, number of joiners, k', `s'`, N's server, room, policy | `s'` is higher than any set proposed before; the result is a valid vault size |
| `ChangeJoined` | the proposer | joiners (identity, ML-KEM key, keys), log key hash, sealed log key per stayer, the proposer's signature over the change, N's description hash and the log key hash | number of joiners matches; `NextSet::review` passes; the signature checks; once per change |
| `ChangeReady` | any member | member key, signature | signature verifies under that member's `s'` key over the hash of N's description and the log key hash |
| `ChangeMove` | any member | payments, the payments they replace, the author's approval | change formed and not taken back; every output of every payment pays N; each payment named as replaced shares a coin with them; the approval is valid; nothing logged before stands in its way ([log-records.md](log-records.md)) |
| `ChangeApproval` | any member | which payments, statement signature, payment signatures | statement and every payment signature verify; one per member per set of payments |
| `ChangeTakeBack` | the proposer | change | nobody else has signed a move |
| `ChangeDecline` | any member of O, leavers too | change | the change isn't taken back; one per member, until that member approves |
| `ChangeKey` | a staying member | N's log key sealed to other staying members | author and receivers stay; the change is formed; one sealed key per sender and receiver (the first counts, an entry that adds none is ignored) |
| `SetsUsed` | any member | a set number | higher than the numbers used so far and no higher than the description's `sets_limit` |

Signatures on payments are ordinary ZIP 48 signatures (context `ZcashT`) by O's keys. Two statements are
new: `ready` (`ZafeReady1`, by keys of N) and the approval (`ZafeMembers1`, by keys of O). Neither context
can be valid for a payment.

N's first log entry is `Created` with N's description, which names the hash of O's description
(`previous`). Only for such a description the entry needs the author's signature alone: readers compare the
description with the one they derived or were given, never with the log's word.

A change is **approved** when one set of its payments has valid approvals of k members. Replay knows no
more. A move without a policy expires a day after it was built, so a half-signed one frees its coins then;
with a policy the approval window of every waiting payment applies. Whether it happened is read from the chain:

```
proposed -> formed -> approved -> waiting (policy) -> sent -> done (a payment mined, or every coin taken)
    |          |          |
    |          |          +-> called off (k members send a coin of each payment back to O) / lapsed (expired)
    |          +-> taken back
    +-> taken back
```

Several changes can be proposed side by side: each takes its own set number, so one member can't block a
change by proposing another, and nobody but the proposer can take one back. A move names the payments of a
rival change that hold its coins as replaced, so a rival with fewer than k approvals stops nobody. Honest
apps refuse to approve a change only while another is fully approved and can still be mined.

**Set numbers** differ from the earlier spec, which used one up only when someone besides the proposer
approved. Then two members could void everyone else's change forever by signing a change of their own
first. Here every proposal takes the next number. The cost: proposals use up the 20 keys each member logged
ahead. Every app logs more whenever fewer than 20 are left above the highest number proposed, so only a
stayer who is away can run out, and a change that doesn't keep that member still passes.

**Declining is information, never a veto.** Any member of O can log that they object, from the proposal on,
with `ChangeDecline`; a policy change has `PolicyDecline`. It blocks, ends and delays nothing, and doesn't
count toward calling a change off. The view lists who declined and when, so a signer sees it before
approving.

- It names the change by its ID, a hash over this vault's description hash and the terms (a policy change's
  hash covers the vault, the policy it replaces, the rules and the start). A change is formed once, so its
  ID has one new vault. The same terms proposed again get another set number and so another ID; a decline
  stays with the first. It holds for every set of payments of its change. The author is whoever signed the
  log entry.
- An approval by the same member replaces it. Nobody else's entry removes it.
- It never takes an approval back. While the member's approval stands, `Desk::decline_change` logs nothing
  and answers `ApprovalStands`: the proposer can still take the change back while nobody else approved, and
  k members can still call it off. An entry that a changed app logs anyway isn't shown. Once the move that
  the member approved is over (expired or called off), that approval is worth nothing and they can decline.
- One per member per change; replay ignores a repeat (`AlreadyDeclined`), so repeating it grows nothing
  that phones keep, and the server's share of the log per member bounds the entries.
- The time is the author's claim. Others are told by the same empty push as for every entry. A server can
  hold the entry back like any other; the warnings about hidden activity and missing news are what covers
  that, nothing more.

## The move

How the coins travel depends on one question: after the change, do at least k of O's members stay? If
they do, anything left at O's address can be moved later ("late money"). If they don't, it can't, ever.

**At least k of O's members stay.**

- The move is **one payment per coin**, each with one output to N. A set is up to 64 of them, the largest
  coins first. 64 coins with one signature each fit one log entry: 544,708 bytes for a 2 of 3 and 600,708
  for a 10 of 10, against a limit of 983,040. Fees are 0.7 to 1.1% higher than with merged payments
  (1,280,000 against 1,266,000 zatoshis for 64 coins of a 2 of 3). N's address gets one coin per coin
  moved.
- An approval signs every payment of the set, also one whose coin is already spent; the signature is then
  simply never used. So **a set stays signable after it lost a coin** and still reaches k.
- An app signs only a set that is one payment per coin (`MoveTerms.one_coin_each`), whoever built it. A
  set that merges coins would lose them all to one cancel.
- An app signs a set only while at least a quarter of a day of signing time is left
  (`LEAST_SIGNING_BLOCKS`, 864 blocks, six hours): before the set expires, or with a policy before the
  last block that leaves the full delay. A set built by an app has a day, so it is signed in its first
  18 hours. A member who logs sets that are about to run out gets no signature on them. What one member
  can still cost: the taps made on a set of theirs that had six hours or more left and that the others
  didn't finish in that time.
- A set is judged as of its place in the log: a payment logged after it counts against it only with k
  approvals, and a cancel asked after it doesn't count. A coin that arrived after the set was built, or
  after this phone first saw it, may stay out. An app signs an existing set that passes before it builds
  one (`Desk::pick`: most approvals, earliest first, one it already signed last).
- Two sets of one change may share payments: a payment for the same coin built at the same height is the
  same transaction, and a signature given through one set counts for the other.
- The change is **done** when a payment of a set with k approvals is mined. It is also done when every
  coin of such a set was spent by something else, with that spend's signatures checked
  ([a proven spend](bonsai-spec.md#what-the-zcash-server-says-and-what-the-app-proves)), 30 blocks deep, and the set's date has passed (at once
  without a policy), as long as the height fits this phone's line
  (`Clock::is_sure`; nothing mined proves the date in this case): the k members approved the change, and the coins that were taken away follow as late
  money. It is not done that way if k members called it off.

**Fewer than k of O's members stay.**

- The move is **one transaction** with as many of the largest coins as fit (`most_coins_at_once`: 18 for
  a 2 of 3, 12 for a 3 of 5, 3 for a 10 of 10). It moves or it doesn't; a cancel that takes one of its
  coins takes the whole move down, and nothing is left where nobody can reach it.
- Such a set is checked against the chain as it is at the moment of each signature, with no allowance for
  when the phone first saw it.
- "Money the remaining members couldn't move" below says what else must hold.

In both cases a vault with no coin worth moving changes members by the signed statement alone, and with a
policy every payment of a move waits the full delay.

## What a new member's phone knows

- **Their name** (`join::say_my_name`) leaves the phone only once its person confirmed the words with the
  proposer. It then goes sealed, once, to the proposer, and after the change is formed to the members the
  proposer's signed description names, the leavers too. Nobody needs it earlier: the proposer sent the
  invite and knows whom to call, and the others ask the proposer. Anyone else in the room never gets it, and
  a member's phone drops a name from someone it hasn't confirmed and the change doesn't name. It is a claim:
  the first one is kept, and the app shows it with the short key.
- **Payments from before the change.** A member who stays has the old log and the chain, so an address paid
  then stays known (`Overview.paid_before`, mined payments only). A new member's phone has neither the old
  log nor a way to check one: the chain hides shielded payees, and one member's word isn't enough, because
  a dishonest proposer could call their own address "paid before". It says it doesn't know
  (`knows_earlier_payments`). k signatures over a list would do; not built.

## Odds of faking the words

Someone in the middle needs one pair on the joiner's side and one pair on an honest member's side that show
the same words. The words aren't guessed once: whoever controls who is in the room can run many pairs with
each phone and wait for two that match.

- A dishonest proposer working with the server can show the joiner N false members and an honest member M
  false joiners. One of the N x M combinations matches with a chance of at most N x M / 2^66 (six words of
  11 bits).
- A phone starts at most 256 pairs with people the change doesn't name (`pairs::MOST_PAIRS`). They are
  counted from the pins on disk, so restarts and polling add none. So N x M is at most 2^16, and the chance
  about **2^-50** for one honest member in one change. The named ones add at most ten.
- Without a dishonest proposer the joiner's fixed point is the proposer: at most 256 / 2^66 = 2^-58.
- A member can propose 20 changes for good, so one dishonest proposer gets about 2^-45.7 in a vault's life,
  if the joiner accepts 20 invites.
- Without the ceiling, both screens left open for a day with the room refilled at every poll came to about
  2^-25 with six words. Four words with the ceiling give 2^-28. Neither is enough alone.

A small ceiling would do with four words, but whoever holds the invite could use it up. Someone who only has
the link fills at most the room's 64 places unless the proposer removes them, so in practice only the server
reaches 256. The apps warn from 21 pairs on and say when no more can compare.

Creating a vault stays at four words: every phone pins one member list and reveals once, so there is one
guess in 2^44. Linking a computer is the same: one phone per code.

## Cancels

**Any one member can cancel a payment that can still go out, always.** Apps sign a cancel when a member
taps it, and complete every cancel someone asked for, whatever a change says and whoever asked. There is
no case in which an app refuses, and none in which it holds back: a payment its proposer made afterwards
doesn't count as a correction that makes the cancel unnecessary. Paying again waits for the cancel
instead (`PayError::CancelFirst`, which names the payment), and works from the block that mines it.

A cancel spends the largest coin of the payment and returns it as one coin, so it takes that coin away
from a move:

- At least k of O's members stay: one payment of the move fails, the others go out, and the coin the
  cancel returned follows as late money. If cancels take every coin, the change is still done at its date.
  Members who are leaving can't stop it.
- Fewer stay: the move fails as a whole and the members approve again. See "What members who are leaving
  can still do".

## Money the remaining members couldn't move

The owner decided (2026-12-24): members who left never help to move money, and a change that could strand
money doesn't start.

One rule, checked when a change is proposed and at every signature of it (again if the log moved on
before the signature got in), from the chain and the log, for **the current address** when the change
cuts it off: fewer than its k members would stay.

1. **Nothing worth moving stays.** The move must take every coin worth moving that is 30 blocks deep.
2. **Nothing can still land there.** One function lists it (`Facts::may_land`), from the log and from
   the chain: a payment with k approvals that can still go out; a payment whose cancel was asked; any
   payment that is mined, or whose coins were spent by anything, less than 30 blocks ago, whatever the
   log says about it (a cancel or a payment finished in secret shows only on the chain); and any coin at
   the address less than 30 blocks deep that one of our own transactions paid.

What isn't counted, so that nobody can hold a change up for good:

- A payment with fewer than k approvals and no cancel asked. The move takes its coins.
- Coins less than 30 blocks deep that came from outside. Someone can send one at any moment.
- Small money: what would stay may be up to **1% of what moves**. To hold a change up from outside,
  someone has to give the vault more than 1% of its balance, and it then moves with the rest.

**Money at an earlier address warns and doesn't block** (the owner's decision, 2026-12-24: "warn, then
allow"). The example put to the owner: 100 ZEC in the vault, 2 ZEC later sent to its first address,
Ravi's signature needed to move it, and Ravi is the one being removed. If that blocked, Ravi could block
his own removal for good. So the change goes ahead and every signer is told first: the preview and the
change list each earlier address this change cuts off, with the amount there (`stuck_at_earlier`; the
bridge's `stuck_at_old_addresses` and `stuck_at_old_zat`), apart from what would be stuck at the current
address. The approval carries the amount its person saw (`Desk::approve_change_seeing`, bridge
`approve_member_change_seeing`); if more is there now, it is refused with the new amount
(`PayError::StuckAtOldAddresses`, `ZafeErrorKind::StuckAmountChanged`) and the person looks again. A
payment still waiting in an earlier vault's log is treated the same way and doesn't block: a member who
is leaving could log one there again and again, so blocking on it would not be bounded. Its coins are in
the amount shown.

When the rule fails the app refuses with what is in the way (`PayError::PaymentsInTheWay(InTheWay)`), a
list of items, each with a kind, the payment or address, an amount, a state and, when waiting is all that
is left, the block from which it no longer counts:

| Kind | State | Way out |
|---|---|---|
| `Payment` | `CanGoOut`: it has k approvals | cancel it (any one member), or wait until it is paid |
| `Payment` | `BeingCancelled`: its cancel was asked | wait; apps complete the cancel |
| `Payment` | `Settling`: mined or spent, not yet 30 blocks deep | wait until `clear_at` |
| `TooManyCoins` | `CombineCoins`: more than fits one transaction | combine coins, then wait 30 blocks |

The bridge gives the same list before proposing (`preview_member_change`, with `everyone_must_approve`,
`late_coins_can_follow`, `stuck_if_approved_zat` and the wait) and on every open change
(`MemberChangeInfo.blockers`). The error is `ZafeErrorKind::PaymentsInTheWay`; its message is the payment
IDs separated by spaces. Waits are given in blocks and in seconds at 25 seconds a block (`BLOCK_SECS`).

**Combining coins.** `Desk::combine_coins` proposes payments from the vault to its own address, each
taking as many free coins as fit one transaction and returning one coin. They are ordinary payments to
ourselves: k approvals, no wait (a payment to the vault's own address never waits, with or without a
policy), outputs checked to be the vault's own, coins held like any payment's. So they open nothing: fewer
than k members can propose them but not send them, a move replaces an unapproved one, and an approved one
is pending for 30 blocks like any payment. One round turns c coins into c divided by that number, rounded
up: 64 coins take one round for a 2 of 3 (18 at a time) or a 3 of 5 (12), three for a 10 of 10 (3 at a
time); 200 coins take one, two and four rounds.

What still can't be moved, and is reported and not prevented: money at an earlier address that the
change cuts off, money sent to an old address after the change by someone outside, and coins under the
1% bound. `ChangeView.late_coins_can_follow` and
`stuck_if_approved` say it before, `Overview.stuck` and `LateCoinsInfo.is_stuck` after.

## A new member before the change is done

A new member's phone holds the new vault from the moment it is formed, days before anyone approves. It is
not a member of the old vault and can't read its log, so it learns the rest in two ways:

- **From the chain** (`Desk::is_in_effect`, bridge `seat_in_effect`): the new address holds a coin that a
  transaction spending an old address paid (that takes k signatures of old keys), or any coin that is 30
  blocks deep. The second is for a vault that changed members while empty: there is no move to see, and
  once money sits at the new address there is nothing left to protect by hiding it. Until then the phone
  should show "not a signer yet" and not offer the address. A phone that switched from the old vault
  itself is always in effect.
- **From the room** (`join::what_the_room_says`, bridge `join_room_says`): each old member's app posts one
  signed note when it sees the change done, or over (taken back, or the vault changed members another
  way). Only notes from members of the new vault as the proposer signed it count, the proposer's too;
  anyone else in the room is ignored. The phone gets who said which, and `is_done` once as many of them
  as the new k said done (all the others, if the new vault needs every member). For an empty vault this
  is the sign to wait for.

What can be faked: the server can withhold room notes, so the phone goes on waiting; it can't forge them.
One dishonest old member can say "over" for a change that goes ahead, or "done" for one that doesn't; the
phone shows who said it, and "done" counts only with enough of them. One dishonest member, or anyone
else, can send a coin to the new address before the change is approved; 30 blocks later the phone shows
the vault as in effect, with that coin in it. A change that is done without any
coin moving (an empty vault, or every coin taken by cancels) shows on the chain only when the first money
arrives; the room is the only earlier sign. A lapsed change says nothing, because it can still be approved
again.

## After the switch: the old vault stays open

A payment of the old vault can still be waiting when the phones switch: one that held its coin out of the
move, or one proposed after the move was built, whose date is then later than the move's. So the switch
doesn't close the old vault:

- Every sync of the new vault opens the old one too while any payment there can still go out
  (`Desk::resend_earlier`): it completes cancels, sends what is due and sends a move again after a
  reorganisation.
- Any one member who holds a key there cancels such a payment from the new vault's desk (`Desk::cancel`
  with the old payment's ID), and the others' apps complete it. Members who left keep their old desk and
  do the same.
- The overview lists these payments with the new vault's (`PaymentView.is_at_an_earlier_address`; the
  bridge gives their IDs through `payments_at_the_old_address`), with their date and their cancel.

Only the vault just before the current one is kept open like this.

## What stops, and when

- Proposed or formed: nothing stops. Payments and policy changes go on.
- Approved and able to be mined, or approved and waiting for its date: apps refuse new payments,
  approvals of payments, policy changes and other member changes. They still sign cancels, and a payment
  back to O that replaces the move (calling it off takes k; with one payment per coin that is one payment
  back per `most_coins_at_once` coins, all signed in one tap, against the approved set that can still
  move, also after a lapse and a second approval).
- Done: apps refuse everything on O except cancelling a payment that still waits.

One member can never cancel a change. Before others sign, the proposer takes it back. After that it takes
k members, or it lapses when its payments expire unmined.

**Which wins, a payment or the change?** A payment that gets its k-th approval before the change has k
approvals wins: with enough old members staying the move leaves its coin out, otherwise the next approval
of the change is refused until the payment is out of the way. Once the change has k approvals, apps
approve no payment.

## What members who are leaving can still do

**At least k of O's members stay: nothing that stops the change.**

- *Payments of their own, with or without each other's approval.* Fewer than k signatures can't be mined.
  The move takes the coins.
- *Cancelling them.* Completed, as every cancel. Each takes one coin out of the move; the change is done
  through the other coins, or at its date if none is left, and the coin follows as late money (tested
  with one leaver, with two, and with a cancel for every coin).
- *A payment and a cancel after every tap of an honest member.* The set stays signable, so the third
  honest tap approves it (tested with a payment and a cancel after every tap).
- *Sets of their own.* An app signs a set only if it passes; among passing sets the one with the most
  approvals. A set that leaves out older coins doesn't pass.
- *Many proposals.* 20 per member and vault; the rest is ignored.
- *Many small coins from outside.* Beyond 64 the move takes the largest; the rest is late money.

**Fewer than k stay: one leaver can hold the change up, and nothing is stranded.** This is where the two
decisions meet: a cancel is always completed, and a change that could strand money is refused.

Example, tested (`one_leaver_holds_up_a_change_that_keeps_too_few_old_members_and_strands_nothing`): a 3
of 4 that removes two members, so two of the old three-needed stay. The member being removed proposes a
payment and asks for its cancel. While that cancel is pending the others' approvals are refused; their
apps complete the cancel, and 30 blocks later (about 13 minutes at 25 seconds a block) they can approve. If the leaver does the
same again after the third approval, the one transaction of the move loses a coin and the change lapses:
three more taps. In the test each round cost the leaver five log entries and the vault two cancel fees;
over three rounds the others tapped nine times and the money never left the old address. With a policy each round can also
wait out the delay before it fails. The leaver can go on as long as they are a member.

This is accepted, because there is a way out: **first remove the member who stalls, alone.** Removing one
member of a vault with more members than k keeps at least k of the old members, and such a change can't
be stopped by the member it removes (above). Then make the change that was wanted; nobody is left to
stall it. Tested with a 3 of 5 where three are to leave and one of them stalls
(`the_others_remove_a_member_who_stalls_alone_and_then_finish`). When the vault has exactly k members,
every member can refuse any change anyway, so there is nothing to protect.

## Crashes and phones that are off

Every step reads the log, the room and files on the phone, and can be repeated. A refresh costs three
requests while a joiner is still wanted (log, who is in the room, its messages) and one once every joiner
is ready; the joiner's own step costs two. If the server is too busy to answer, the app says so and keeps
what it showed before.

| Step | If the phone stops | If a member is away |
|---|---|---|
| Propose | The log entry exists or not. N's log key is created once on disk before it is used | - |
| Words | Secret and the other's commitment are files written before anything is sent; a secret is never used after its reveal with another commitment | That pair has no words, and both phones say it started but didn't finish; that member can't approve. Others go on. After 256 unnamed pairs a phone starts no more: take the change back and propose it again |
| Form | `ChangeJoined` exists or not. Creating N's mailbox again finds it there | Only the proposer can form. If it is gone, propose again |
| Ready | The signature is made again, the same statement | A stayer who is away isn't ready. The change needs k' ready, not all |
| Approve | Signatures are logged or not; signing again gives valid signatures for the same payments | k of n are enough |
| Send | Every app holds the finished payments and sends them at the height | Any one app is enough; after 2 days they expire and nothing moved |
| Switch | Decided again from the chain on every start | Away stayers switch when they return, from O's log |

## Races

- **Two changes.** Both can be proposed and formed, and each move replaces the other's payments: they share
  every coin. Once one has k approvals honest apps sign no other. If k members sign both anyway, or a
  server shows different logs to different members, the network mines whichever arrives first, per coin.
- **A payment.** See "Which wins" above. A payment with k approvals keeps its coins: the move leaves them
  out, and what it leaves at O (its change, or the coin its cancel returns) is late money, or blocks the
  change when too few old members stay.
- **A policy change.** N's policy is fixed when the change is proposed. An app approves only while that is
  exactly the policy it enforces and no other is scheduled, so after a policy change the member change has
  to be proposed again. While a change is approved, apps refuse to sign policy changes.
- **A server move.** N's mailbox is created on the server O used when the change was proposed. An app
  takes part in a change only while that is still the vault's server.
- **A coin arriving during the move.** Enough old members stay: it is not in the payments, apps still
  sign, and it is late money. Too few stay: once it is 30 blocks deep and over the 1% bound, the next
  signer refuses the set and builds one that takes it; those who signed before sign again.

## People

- **A joiner who never finishes.** Never ready, so nobody can approve. The proposer takes the change back
  and proposes again. The room invite lasts 72 hours.
- **A joiner who loses the phone midway.** Before ready: as above. After ready: the backup made before
  `ready` restores N's material. With no backup: the others call the change off, or if the money has moved,
  replace that member with a new change in N.
- **A member who lost phone and backup.** Leaves in the change; if the person stays, they join again by
  invite as a new member with new keys.

## Other rules

- **Which addresses are ours.** Only a vault the group really moved to: a change that is done. A rival
  change's address is a stranger's until then, and a payment to it counts toward the limit. Each phone
  keeps the list of changes it saw done (`moved-to.bin`) and reads the chain again when it grows.
- **Taken back means closed.** Replay ignores an approval logged after a `TakeBack`; one logged before it
  wins and the `TakeBack` is ignored.
- **Approved again.** A change whose approved payments lapsed is approved again once a later set has k
  approvals.
- **The same payments, logged again.** A `ChangeMove` with exactly the payments of a known set adds its
  author's approval and the payments it names as replaced to that set. One with the same transaction IDs
  and other contents is another set. See [log-records.md](log-records.md) for what a record is and which
  one counts.
- **Set numbers.** Every proposal takes the next set number. Replay takes 20 proposals from one member in
  one vault (`PayError::TooManyProposals`, checked before a room is made) and `SetsUsed` only up to the
  description's `sets_limit`: the old vault's limit plus 20 for each of its members, the most the old log
  could have used, not what it did use. Apps log keys ahead 20 to an entry, and one `ChangeKey` blob
  counts per sender and receiver.
- **Who is a new member.** A new member's seed fingerprint may not be that of anyone in this or an earlier
  member set; otherwise it could count as holding an old key.
- **A new member takes the vault only from the proposer.** The proposer signs the change ID, N's vault
  ID, the hash of N's description and the hash of N's log key (`vault::formed_message`). The signature is
  in `ChangeJoined` (replay refuses the entry without it) and in every `Formed` message; a new member's
  phone ignores a message without it, whoever sent it. The server's create token isn't signed, but it
  travels under the post-quantum seal like the log key: the phone keeps it only from the proposer's own message.
- **Whose replacement.** Cancelling approves an existing payment back to the vault only if it replaces
  exactly that payment and spends only its coins.
- **The guard on a late entry.** If another log entry gets in first, an approval of a change repeats every
  check, the payments and the stranding rule included, and the typed refusal comes back as it is.
- **An expiry the rules don't allow.** Apps sign a move only with the expiry the rules give (`WrongExpiry`)
  and ignore a logged payment whose expiry is further away than any rule allows (`Live::is_possible`).
  Replay knows no block height, so it can't refuse such an entry; it holds nothing and stops nothing.
- **"Sending"** is shown only on the phone that handed the payment to the network.
- **What a screen is told about a change** (`overview::ChangeView`): how many join, the wait in blocks,
  whether the switch is possible yet and from which block (`can_follow`, `follows_at`), whether a lapsed
  change was called off, whether this phone put it away (`Desk::put_away`, a note on this phone only), and
  an action that is what the app will really do: nothing for a rival once another change is approved or
  done, save and back up while this phone lacks the new vault, approve again for a lapsed change whose new
  member's words this phone confirmed. A new member's `join_step` may be called at any time, also after
  the vault formed, so that a signer who compares late still can.
- **Refusals name their reason**: `PolicyChanged` (proposed under another policy) is separate from
  `PolicyChangePending` (a policy change is scheduled); `WordsNotConfirmed` carries the member's key.
- **Late money** says whether this phone holds a key of the old address (`can_sign`) and the payment
  already asked to move it (`move_payment`).
- **A new member's phone** shows nothing as late money before the first coin reached the new address, and
  treats a spend of the old address that pays only the vault's own addresses as part of the move.

## Amounts a screen may state

`overview::changes_of` gives, per change, `moving` (the coins the move takes, before its fee) and
`left_behind` (everything else at the old address), and `late_coins_can_follow`. Tested with a vault of
142.3748 ZEC and a waiting payment of 80 ZEC from a 100 ZEC coin (`tests/members.rs`):

- **The payment has k approvals.** 42.3748 ZEC moves, 100 ZEC stays. The payment goes out on its own date.
  That is before the move's when the payment was proposed first, and after it when the payment was
  proposed after the move was built; then the phones have switched, and they send it, or cancel it, from
  the old vault they keep open ("After the switch: the old vault stays open"). A leaver's app sends it too. Its change, just under 20 ZEC, lands at the old address as late coins. It is
  not moved by itself: a current member taps, and k of the old members among the current ones sign.
  If one member cancels the payment instead, the whole 100 ZEC comes back to the old address the same way.
  All of this is for a change that keeps at least the old k members.
- **The payment has fewer than k approvals.** All 142.3748 ZEC moves and the payment is replaced. If it
  reaches k approvals before the change does, the next approver's app refuses the old move and builds one
  without that coin: then the case above applies.
- **Fewer than k of the old members stay.** `late_coins_can_follow` is false. The change is refused while
  the payment can go out or its cancel is pending; what arrives at the old address after the change can't
  be moved by the app.

So "42.3748 ZEC moves. 100 ZEC stays for the payment going out on its date" is true exactly while the
payment (or its cancel) has k signatures in the log. "Its 20 ZEC change moves later" is true only when
`late_coins_can_follow` is true, and then only after a tap and k signatures; it is a little under 20 ZEC.
"After this, money sent to the old address can't be moved" is true only when `late_coins_can_follow` is
false; otherwise the current members can move it.

## After the switch: a reorganisation

A phone keeps a finished move for a day after it was mined (`KEEP_SENT_BLOCKS`), also when it first saw
the move already mined. After the switch every sync of the new vault calls `resend_earlier` with the old
vault's material and files: if the move is no longer in the chain it is sent again. A day after it was
mined the file is dropped and the call does nothing. The app's sync and the CLI's `sync` do this; a
reorganisation deeper than a day is not covered.

## The old address

From the first change the old address is retired. Coins that arrive there later, or stayed behind, are
**late coins**. A current member proposes a payment from the old address in the current vault's log; it can
only pay the current address (`Intent::FromOldAddress`), is signed with the old keys of current members,
needs the old vault's k, and never waits. N's description holds every earlier policy so that all of N's
members replay such entries alike. If fewer than k of the old members are current members, late coins stay
where they are: the app says so before the change is approved, and counts what would be left.

The app can't stop k holders of old keys on other software from spending what arrives at an old address.

## Backups and material

- While a change is pending a stayer's material holds N's material inside (`next`). After the switch the
  material is N's and holds O's inside (`before`), so one file opens every earlier log key.
- `ready` is signed only by a desk that was opened with material that already holds `next`, and the app
  calls it after the backup is saved.
- An older backup file works while the server has O's log: the sealed log key in `ChangeJoined` is opened
  with the identity seed.
- The address of N is shown, as for any vault, after that member's backup is noted in N's log.

## History

The app shows one vault. A stayer's history is read from the chain for every address the vault had, and
labelled from the logs it holds: N's, and O's copy through `before`. The payments of a change show as
"members changed". A joiner sees the old addresses' transactions without labels, and its app raises no
alert for spends from before the first coin reached N.

## Threats

| Attacker | Attempt | What stops it |
|---|---|---|
| Leaver or removed member | Cancel the change alone | No one-member cancel exists for a move; take-back is the proposer's and only before others sign |
| Leaver | Read N's log | New mailbox (not a member on the server), new log key sealed only to stayers and joiners |
| Leaver | Block the change by proposing others | Proposals don't exclude each other; only approval does, and that takes k |
| Leaver with old keys, fewer than k | Spend late coins at the old address | Needs k of O's keys |
| Up to k − 1 members | Send the money to an address of theirs | The honest signer derives N's address itself from the log; `check_move` refuses any other output |
| Up to k − 1 members | Swap a stayer's key in N | The honest signer takes each stayer's key from what that stayer logged ahead and signed |
| Up to k − 1 members or the server | Swap a joiner's key | The honest signer's own six-word check with the joiner covers the joiner's keys; about 2^-50 per change ([the sum](#odds-of-faking-the-words)) |
| Up to k − 1 members | Put the money behind keys nobody holds | Every joiner and at least k' of N signed `ready` with the very key in N's address |
| Up to k − 1 members | Change members silently | Every app replays `ChangeProposed`/`ChangeJoined` and shows the change; the move is in every member's history |
| Up to k − 1 members | Use the change to drop the spending policy or skip the delay | N's policy must equal the one in force; a move from a vault with a policy always waits the full delay |
| Up to k − 1 members | Replay an old almost-approved change later | Its payments expire, and with a policy they must be signed a full delay before their lock; its set number can't be proposed again |
| The member being removed | Propose waiting payments over every coin, again and again | With fewer than k signatures the payment can't be mined; the move replaces it and takes the coins |
| k − 1 members holding one honest earlier approval | Finish that payment to break the move | Enough old members stay: only the payment for that coin fails, and what the payment leaves is late money. Too few stay: the move fails as a whole and is approved again |
| Anyone | Send hundreds of small coins so the move doesn't fit | The move takes the 64 largest coins; the rest are late coins |
| Proposer | Give members different log keys | The log key's hash is in the log; each member checks its key against it and reads N's first entry before `ready`. A stayer who is ready seals the key again to every stayer who isn't (`ChangeKey`, any staying member to another), and sends the new vault again to every joiner who isn't; a key is taken only if it matches the hash |
| Proposer | Describe another vault to a joiner | The joiner's `ready` then signs another vault ID and never counts; the joiner trusts the proposer only after its own words with the proposer match |
| Someone with the room invite | Join as a fake joiner | No member's words with the real person match; the proposer forms only with joiners whose words it confirmed |
| A member of O (they all hold the room invite) | Fill the room so the real joiner can't enter | The room has 64 places and every app compares with all of them, the proposer first. The proposer removes a stranger (`Desk::dismiss`), its app removes everyone not named once the change is formed, and renews the invite on every sync. A member who keeps at it is removed first, by a change without joiners, which needs no room |
| Leaver | Create N's mailbox first, or a vault with N's ID | N's label is a hash of the secret log key; N's vault ID is a hash of the proposal |
| Two members (fewer than k) | Keep a half-signed change of their own alive so no other can pass | A move replaces a rival's payments; only a change with k approvals stops others |
| One member | Cancel a payment to break the move | The cancel is always completed. Enough old members stay: it takes one coin, the change is done through the others or at its date, the coin follows as late money. Too few stay: the move fails as a whole and nothing is stranded; a leaver can repeat it ("What members who are leaving can still do") |
| One member | Log an old mined transaction (a cancel, say) as a move, so apps think the vault moved | Replay takes a move only if every output pays the new vault, and a change is done only through a set with k approvals in the log |
| One member with a lying chain server | Show a move as mined | Without k approvals in the log nothing switches; with them, k members wanted it |
| One member | Log a move, with any expiry, so nobody completes a cancel | No move stops a cancel |
| One member | Log a set that leaves coins out, when too few old members stay | Apps check such a set against the chain as it is when they sign; it doesn't pass |
| Up to k − 1 members | Strand money at an address the remaining members can't move from | The stranding rule, at proposal and every signature, for every address the vault had |
| One member | Log sets of payments of their own to split the approvals | Every app signs the passing set with the most approvals, earliest first |
| One member | Pay a rival change's address so it doesn't count toward the limit | An address is ours only once its change is done |
| One member | Approve a payment after its proposer took it back | Replay ignores approvals after a take-back |
| One member | Plant a payment to the vault that names two payments, so cancelling one kills the other | Cancelling reuses only a replacement of exactly that payment over its own coins |
| A stayer | Take the new mailbox's label before the proposer creates it | The mailbox exists before the key that names it is in the log |
| k − 1 members | Approve a change while the vault is empty, finish it after coins arrived | An app signs a move without payments only if nothing is worth moving at that moment; what arrives later is a late coin |
| One member | Propose changes in bulk to use up the keys logged ahead | Apps log more on every sync; only changes that keep a member who is away can be held up |
| Up to k − 1 members | Approve a change of an empty vault, then take what arrives | Without coins the approval is a signed statement and still takes k; late coins can only go to N |
| Zcash server | Give its height but no transactions, so a deposit is left behind | No app previews, proposes or approves before it has read up to that height |
| Zcash server | Answer, but leave a deposit out | Nothing; see "Weaknesses that remain" |
| Server | Hide or reorder entries | As for payments: a phone's log copy can't be rolled back; hiding entries can delay, and combined with a dishonest member can let two changes be approved |

## Weaknesses that remain

- **A Zcash server that answers but leaves a deposit out, or gives a height that is a little too low, looks
  complete.** In a change that keeps fewer than k old members that deposit is left where it needs a member who
  left. Every one of the k approvers has to read from such a server. Comparing the coins with a second server
  would find it, but isn't built: "Confirm height" asks a second server for its height only and tells it nothing
  about the vault. To compare coins, that server would get the vault's addresses, and with them its whole
  history and who asks. Signers who use different Zcash servers cover each other: one honest server among
  the k approvers is enough.
- The app can only ask whether a backup was saved. `ready` proves the key, not the backup.
- A dishonest joiner can say ready and then never sign. That is a dishonest member of N, which the people
  who approved the change let in.
- If all honest signers are leavers they can't check that N's mailbox works. The keys are still proven.
- A change needs the proposer's phone until N is formed.
- A server working with one dishonest member can show different logs to different members and get two
  changes approved; coins can then end up split between both new addresses.
- A set number is used by every proposal. A member who proposes 20 changes uses up the keys a member who
  is away logged ahead; changes that keep that member wait until their app is opened.
- **When fewer than k old members stay, one member who is leaving can hold the change up** by proposing
  payments and asking for their cancels. Nothing is stranded, and the others first remove that member
  alone ("What members who are leaving can still do").
- A payment's change comes back as up to four coins, and a cancel built by other software may split its
  coin in four as well, so a vault's coins multiply with use.
- Money at an earlier address that a change cuts off is stuck after it; the signers are warned with the
  amount and the change goes ahead (decided 2026-12-24).
- Only the vault just before the current one stays open after a switch. A payment still waiting two
  vaults back isn't synced or cancellable from the app.
- A new member's phone takes any coin 30 blocks deep at the new address as the sign that the vault is in
  effect, and anyone can send one.
- The second way a change is done rests on the server's height when nothing is mined. A height above the
  phone's line never counts ([spec](../spec.md#the-height)). Regtest has no line, so there it isn't checked.
- A change done because every coin of its approved set was taken moves no coin by itself: the members
  move the late money afterwards, with k taps and no delay.
- One member proposes at most 20 changes in one vault, for good. A vault whose members each used theirs
  up can't change members any more. `SetsUsed` is bounded by what the old log could have used, not by
  what it did use, and one entry may jump to the bound.
- **Everything a new member's phone believes before the change is done rests on the proposer alone:**
  the invite (name, size, policy, who the proposer is), the one pair of words its person confirms (the
  other pairs are shown but not asked for), and the new vault and its address. A dishonest proposer can
  hand it a vault of its own. Its `ready` then signs another vault than the one in the log and never counts, so no
  money moves there, but the phone shows that address until the person notices. Holding the address back
  until a second old member's words are confirmed would close it; it adds a confirmation on the new
  member's phone and a change to the join call and its screen, so it isn't built.
- In a new member's phone the server's create token comes only from the proposer.
- Not given to the app: the last day of a room invite, and a name the new member chose for itself (the
  others see a short key until they label it).
- Late coins need k of the old vault's members among the current ones. Replace three of a 3 of 5 and what
  arrives at the old address later can't be moved by the app.
- If k members sign a move without logging their approvals and send it themselves, the money is at the new
  address but apps don't switch until the approvals are in the log.
- A move without payments has no end date: it can be completed later, though each honest signer checks
  the vault is still empty when it signs.
- A member who restores a backup in the middle of a change with new members has lost its word checks and
  can't redo them (the new member's phone pinned the old commitment). That member can't approve this
  change; with nobody new it just gets ready again.
- A phone holds one pending new vault at a time. Getting ready for a second change replaces the first on
  that phone, and it then can't approve the first without saving it again. Its seat in the first is not
  lost: if the first change happens, the phone, or a restored backup that holds only the second, follows
  from the old log, where the first vault's key is sealed to it (tested).
- A stayer who was away while the vault also moved server can't follow by itself: the app says to ask a
  member for the vault (`PayError::AskAMember`). Nothing hands the material over yet.
- A move carries at most 64 coins. The rest follow as late coins, 64 at a time.
- An empty vault switches at once, even with a policy: there is nothing for a delay to hold back.
