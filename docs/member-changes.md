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
   enters the room by itself. Each pair (old member, joiner) runs the four-word check: commit, then reveal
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
   payments that move every coin worth its fee to N's address and signs them; the others check and sign the
   same payments. An approval is one entry: the member's Bonsai key for `s` signs a statement (context
   `ZafeMembers1`: O's vault ID, the hash of N's description, the IDs of the payments) and every payment.
   It counts only whole. A vault with no coin worth moving has no payments, and the statement alone is the
   approval.
6. **Send.** With k approvals every app finishes the payments and sends them: at once without a policy, at
   the lock height with one. Nothing else has to be logged.
7. **Switch.** A change is done only through a set of payments that has k approvals **in the log**: when
   one of those payments is mined, or at once if the set has none. A mined transaction of a set with fewer
   approvals changes nothing, whoever logged it. The app offers the switch once such a payment is 30
   blocks deep; the member taps (`Desk::follow`), nothing switches in the background. Until then the phone
   keeps the old vault open, so that it sends the payments again after a reorganisation. A stayer who was away finds N's log key in O's log, sealed to it, and
   switches the same way. A leaver's app shows the vault as left.

## What an app checks before it signs the move

All of these, at the moment of signing, and again if another log entry got in first:

- its clock and the tip agree (as for payments)
- no other change is approved and still able to be mined
- N's set number was never used: `NextSet::review` (network, set, every stayer's key is the one logged
  ahead, no joiner uses a key any member announced, something changes)
- every joiner: this phone ran the four-word check with that joiner, its person confirmed the words, and
  the keys in `ChangeJoined` are the ones the words cover
- N's policy equals the policy this phone enforces now, and no looser one is scheduled
- ready: every joiner, this member if it stays, and at least k' members of N in all; each `ready`
  signature verifies under that member's key for `s'`
- this member's own next material is saved (the caller opened the desk with it) if it stays
- the payments: `check_move` (this vault's coins, every output to N's address, exact fee, with a policy the
  full delay, no coin worth moving left behind that was mined before this phone first saw the payments).
  Two kinds of coin may stay behind, and are late coins afterwards:
  - coins of a payment that has k signatures in the log, or whose cancel has, or whose cancel was asked
    for while someone besides its proposer had approved it: one of the two can be mined whatever the move
    says, and would take the rest of that move payment down with it. Such a cancel goes on and finishes.
    Any other payment that holds coins, or that looks over but can still be mined (taken back, declined,
    late, proposed again), is named by the move as replaced, and its coins move
  - when more than 64 coins are worth moving, all but the 64 largest. A move is one log entry, and 64 coins
    with their signatures fit one. A coin is worth moving when it is worth more than the fee to spend it
    plus the smallest output nodes relay

So **money moves only after at least k' members of N, all joiners among them, have proven they hold their
key for N and said their material is saved**, as judged by every honest signer.

## The log

| Entry | Author | Holds | Counts when |
|---|---|---|---|
| `ChangeProposed` | a stayer | leavers, number of joiners, k', `s'`, N's server, room, policy | `s'` is higher than any set proposed before; the result is a valid vault size |
| `ChangeJoined` | the proposer | joiners (identity, ML-KEM key, keys), log key hash, sealed log key per stayer, the proposer's signature over the change, N's description hash and the log key hash | number of joiners matches; `NextSet::review` passes; the signature checks; once per change |
| `ChangeReady` | any member | member key, signature | signature verifies under that member's `s'` key over the hash of N's description and the log key hash |
| `ChangeMove` | any member | payments, the payments they replace, the author's approval | change formed and not taken back; every output of every payment pays N; each payment named as replaced shares a coin with them; the approval is valid |
| `ChangeApproval` | any member | which payments, statement signature, payment signatures | statement and every payment signature verify; one per member per set of payments |
| `ChangeTakeBack` | the proposer | change | nobody else has signed a move |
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
proposed -> formed -> approved -> waiting (policy) -> sent -> done (a payment mined)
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

## What stops, and when

- Proposed or formed: nothing stops. Payments and policy changes go on.
- Someone besides the first signer signed the move: its coins are held like any payment's, so a new payment
  finds nothing to spend.
- Approved and able to be mined: apps refuse new payments, approvals of payments, policy changes and other
  member changes. They still sign a payment back to O that replaces the move (calling it off takes k).
- Done: apps refuse everything on O except cancelling a payment that still waits.

One member can never cancel a change. Before others sign, the proposer takes it back. After that it takes k
members, or it lapses when its payments expire.

**Can fewer than k members stop their own removal by repeating something cheap?** Row by row:

- *Proposed or formed.* Nothing stops, so there is nothing to abuse. Their own proposals don't exclude
  anyone's. They can't take another member's change back.
- *Holding coins with half-signed payments or a half-signed rival change.* The move names them as replaced
  and takes the coins. They can finish such a payment only with k signatures, which they don't have unless
  honest members signed it earlier; then that one payment can be mined first, the one move payment that
  shares its coins fails, and those coins are late coins. Nothing else fails.
- *Their own payment, cancelled by themselves.* Nobody else signed it, so it can't be mined and its coins
  move. While a move in the log takes its coins, apps don't sign its cancel in the background (see
  "Cancels during a change"), so the cancel never gets k signatures and the move goes out.
- *A payment logged after the move.* It isn't counted against that move, and once the move has k approvals
  apps don't sign its cancel until the move is late.
- *Payments two of them approved before the move was built, and their cancels.* Signatures given with
  approvals count, so they can ask for such a cancel and honest apps complete it: the log can't tell
  their payment from one an honest member approved, and that one could still go out. If the cancel is
  mined, the move payment that shares its coin fails; a few coins travel in one payment, so that is
  usually the whole move, and the members approve again. **This is the lever that is left** (see
  "Weaknesses").
- *Signing twice.* A member who signed one set of a change's payments signs another set that passes its
  checks: both pay the same new address.
- *Approved.* Calling off takes k signatures on a payment back to O. Fewer than k can propose it and nothing
  happens.
- *The spending policy.* A policy change takes k. Fewer than k can't make one, so they can't make approvers
  refuse over the policy.
- *A half-signed move of their own.* It holds coins like any half-signed payment, so two members can keep
  ordinary payments waiting for it. Without a policy it expires after a day; with one, after its approval
  window. They can log another. This is the same hold two members have with any payment, not a new one,
  and it never stops a change: another move replaces theirs.
- *Many small coins.* Anyone can send coins to the public address. Beyond 64 the move takes the largest
  and leaves the rest as late coins; it is never refused for their number.
- *Proposals in bulk.* Replay takes 20 proposals from one member in one vault and ignores the rest. So a
  vault of n members uses at most 20 × n set numbers, and every app logs its keys for them in entries of
  20 keys.

What remains for one member is delay, not a veto. Two members of a vault with k of 3 or more still have
the cancel of a payment they approved between them; see "Weaknesses that remain".

## Crashes and phones that are off

Every step reads the log, the room and files on the phone, and can be repeated.

| Step | If the phone stops | If a member is away |
|---|---|---|
| Propose | The log entry exists or not. N's log key is created once on disk before it is used | - |
| Words | Secret and the other's commitment are files written before anything is sent; a secret is never used after its reveal with another commitment | That pair has no words; that member can't approve. Others go on |
| Form | `ChangeJoined` exists or not. Creating N's mailbox again finds it there | Only the proposer can form. If it is gone, propose again |
| Ready | The signature is made again, the same statement | A stayer who is away isn't ready. The change needs k' ready, not all |
| Approve | Signatures are logged or not; signing again gives valid signatures for the same payments | k of n are enough |
| Send | Every app holds the finished payments and sends them at the height | Any one app is enough; after 2 days they expire and nothing moved |
| Switch | Decided again from the chain on every start | Away stayers switch when they return, from O's log |

## Races

- **Two changes.** Both can be proposed and formed, and each move replaces the other's payments: they share
  every coin. Once one has k approvals honest apps sign no other. If k members sign both anyway, or a
  server shows different logs to different members, the network mines whichever arrives first, per coin.
- **A payment.** An open payment that holds coins without being fully approved is named by the move as
  replaced, and they share those coins: one of them is mined. A fully approved payment, and a waiting one
  (any one member can send its cancel), keep their coins: the move leaves them out. What they leave at O
  is late coins.
- **A policy change.** N's policy is fixed when the change is proposed. An app approves only while that is
  exactly the policy it enforces and no other is scheduled, so after a policy change the member change has
  to be proposed again. While a change is approved, apps refuse to sign policy changes. If k members sign
  a move whose policy is older anyway, it still waited the full old delay, like any loosening.
- **A server move.** N's mailbox is created on the server O used when the change was proposed. An app
  takes part in a change only while that is still the vault's server, so a change open across a server
  move has to be proposed again, and no app connects to a server its member didn't choose.
- **A coin arriving during the move.** It is not in the payments. Apps that saw the payments before the
  coin was mined still sign. It stays at O: a late coin.

## People

- **A joiner who never finishes.** Never ready, so nobody can approve. The proposer takes the change back
  and proposes again. The room invite lasts 72 hours.
- **A joiner who loses the phone midway.** Before ready: as above. After ready: the backup made before
  `ready` restores N's material. With no backup: the others call the change off, or if the money has moved,
  replace that member with a new change in N.
- **A member who lost phone and backup.** Leaves in the change; if the person stays, they join again by
  invite as a new member with new keys.

## Rules changed after the second review (2026-12-24)

Nothing released reads these logs, so the rules were changed in place, without a gate:

- **Which addresses are ours.** Only a vault the group really moved to: a change that is done. A rival
  change's address is a stranger's address until then, and a payment to it counts toward the limit. Each
  phone keeps the list of changes it saw done (`moved-to.bin`) and reads the chain again when it grows.
- **Taken back means closed.** Replay ignores an approval logged after a `TakeBack`; one logged before it
  wins and the `TakeBack` is ignored. Every phone replays the same.
- **One member cancels a waiting payment for as long as it waits**, whatever a change says: also when the
  change is approved or done, and whether or not a move names the payment. Apps complete such a cancel as
  for any payment. If it is mined it takes one move payment down with it, and those coins are late coins.
  The next section lists the two cases where apps don't sign a cancel.
- **One set.** An app signs the set of payments that passes its checks and has the most approvals, the
  earliest in the log among equals, and builds a new one only if none passes. So a member who logs sets
  of their own doesn't split the others. A set it signed already is its last choice: if another set
  passes, it signs that one too. Signatures are never withdrawn, so each tap adds one approval to some set
  and a set reaches k after at most k taps on it; two sets with k approvals pay the same address and at
  most one of them spends a given coin. The amount a screen shows as moving is computed by the same rule
  (`Desk::tap`), and what is left behind is what sits at the old address outside those coins, before and
  after the move is mined.
- **Approved again.** A change whose approved payments lapsed is approved again once a later set has k
  approvals.
- **The same payments, logged again.** A `ChangeMove` with the payments of a known set adds its author's
  approval and the payments it names as replaced to that set, instead of being refused.
- **Set numbers across vaults.** A staying member's app logs `SetsUsed` in the new vault when the old log
  used higher numbers than the new vault knows, before it proposes, and refuses to approve a change whose
  number the old log already used. Replay takes `SetsUsed` only up to the description's `sets_limit`: the
  old vault's own limit plus 20 for each of its members, which is the most the old log could have used
  (20 proposals a member). The first vault's limit is its own set number, so nothing raises it there.
- **Who is a new member.** A new member's seed fingerprint may not be that of anyone in this or an earlier
  member set; otherwise it could count as holding an old key.
- **Whose replacement.** Cancelling approves an existing payment back to the vault only if it replaces
  exactly that payment and spends only its coins; anything else is ignored and a fresh one is built.
- **The guard on a late entry.** If another log entry gets in first, an approval of a change repeats every
  check, the payments included.
- **"Sending"** is shown only on the phone that handed the payment to the network; a `Sent` entry in the
  log stays a note.
- **A new member's phone** shows nothing as late coins before the first coin reached the new address, and
  treats a spend of the old address that pays only the vault's own addresses as part of the move.

## Rules changed after the third review (2026-12-24)

Also changed in place (`VAULT_EVENT` 15, `DESCRIPTOR` 3 and `CHANGE_MESSAGE` 1 never left this branch):

- **A new member takes the vault only from the proposer.** The proposer signs, with its identity key,
  the change ID, N's vault ID, the hash of N's description and the hash of N's log key
  (`vault::formed_message`). The signature is in `ChangeJoined` (replay refuses the entry without it) and
  in every `Formed` message. A new member's phone checks it against the proposer whose words its person
  confirmed, and ignores a `Formed` message that fails, whoever sent it. A staying member who sends the
  vault again forwards the same signature, so it can pass on only what the proposer described and the
  real log key. The server's create token isn't signed: the phone keeps it only from the proposer's own
  message, and otherwise has none (it then can't open a mailbox on a server that asks for one). Before this, any old member the phone had compared words with could hand it a vault of
  their own. Nothing else a new member takes comes from another member: `Keys` and `Ready` are its own
  messages, the words are per pair, and N's log is checked against the description.
- **Cancels during a change.** See the next section.
- **A set is judged as of its place in the log.** A payment logged after a set doesn't count against that
  set unless it has k approvals, so two members can't make later signers refuse a set by approving a new
  payment of their own. A cancel that others signed for still counts, whenever it came.
- **Proposals and set numbers are bounded** (the table above): 20 proposals a member, `SetsUsed` up to
  `sets_limit`, keys ahead logged 20 to an entry, one `ChangeKey` blob per sender and receiver.
- **Money that would be stuck is said.** `ChangeView.stuck_if_approved` is what stays at the old address
  when fewer than the old k members stay (0 otherwise), and `Overview.stuck` lists what sits at an
  earlier address that the current members can't move.

## Decided: members who left don't help (2026-12-24)

The owner's decision: nobody who left gets to move money, and a change that could strand money doesn't
start. "Could strand" means fewer than the old k members stay, so nothing at the old address can be moved
afterwards.

- **Blocked.** Proposing such a change is refused, and so is every approval of it (checked again if the
  log moved on before the approval got in), while a payment with k approvals in the log could still go
  out: not mined 30 blocks deep, its coins not spent 30 blocks deep by its cancel or anything else, and
  not past its expiry. Such a payment's change, or its cancel, would land at the old address. The error
  names the payments (`PayError::PaymentsInTheWay`, `ZafeErrorKind::PaymentsInTheWay` with the IDs,
  space separated, as its message; Dart `paymentsInTheWay`).
- **The way out.** Any one member cancels the payment; once the cancel is 30 blocks deep the change goes
  through (`a_waiting_payment_blocks_a_change_that_would_strand_its_money_until_it_is_cancelled`). Or
  wait until it is paid and 30 blocks deep.
- **Not blocked.** A change that keeps at least the old k members. A payment with fewer than k approvals,
  taken back, declined or expired: otherwise a member being removed, or two of them, could stop the
  change with payments of their own. k approvals need an honest member, so fewer than k members can't
  keep a change blocked, and that honest member can cancel.
- **Which wins.** A payment that gets its k-th approval before the change has k approvals wins: the next
  approval of the change is refused until the payment is out of the way. Once the change has k approvals,
  apps approve no payment, so the change wins
  (`once_a_change_is_approved_a_payment_gets_no_last_approval`).
- **What this doesn't cover.** A payment with fewer than k approvals in the log, one of them an honest
  member's, that k − 1 members complete in secret during the change. The log can't show it, and blocking
  on every payment someone approved would hand two members a veto. If it is mined before the move, the
  move payment sharing its coins fails; its change sits at the old address and is stuck if the rest of
  the move went through. Money sent to the old address later is stuck too. The overview says both:
  `late_coins_can_follow` and `stuck_if_approved` before, `Overview.stuck` after.

## Cancels during a change

The rule stays: one member cancels a payment that can still go out, and apps complete that cancel. A
cancel is a transaction that spends the payment's coins, so it also takes down a move payment that spends
them. Apps (`Facts::is_taken_by_a_move`) therefore don't sign a cancel, by tap or in the background, in
two cases, both only while a move in the log takes the payment's coins and can still be mined:

1. **Nobody but its proposer approved the payment, and nobody but its proposer wants the cancel.** Apps
   don't complete it in the background, and the proposer's own tap is refused. Another member's tap
   signs it, and then apps complete it. A dishonest proposer plus every other dishonest member is at
   most k − 1 signatures, so their payment can't go out and their cancel only serves to break the move.
   The proposer's own signature counts as an honest one, though: an honest proposer's payment can be
   completed in secret by k − 1 others. That is why the proof "nobody else approved, so it can't go out"
   doesn't hold, and why another member can always cancel it.
2. **The payment was logged after the move, the move has k approvals and isn't late.** Both wait the same
   time from when they were built, so the move can be mined first, and it spends the coins. Once the
   move has k approvals, apps approve no payment. Late means 30 blocks past the move's date without it
   being mined; then apps sign the cancel again.

A payment with k approvals in the log is never in either case: its cancel is always signed. So is the
cancel of a payment that others approved before the move was built.

What this costs: in case 1 an honest proposer can't stop their own unapproved payment alone while a move
takes its coins, and has to ask another member; in case 2 a payment an honest member approved after a move was logged can't be cancelled
between the move's approval and its date. In both, the payment goes out only if k − 1 members sign it in
secret, and the move usually spends the coins first.

Tested for 2 of 3 and 3 of 5 (`the_member_being_removed_cant_break_the_approved_move_with_one_cancel`,
`two_members_being_removed_cant_break_the_approved_move_with_cancels`,
`a_payment_logged_after_the_move_is_cancelled_again_once_the_move_is_late`,
`a_payment_that_can_go_out_is_cancelled_by_one_member_while_members_change`,
`while_a_move_takes_its_coins_an_unapproved_payment_is_cancelled_by_another_member`). What two members
still can do at 3 of 5 is in
`two_members_who_approved_a_payment_before_the_move_take_its_coins_out_with_a_cancel`.

## Amounts a screen may state

`overview::changes_of` gives, per change, `moving` (the coins the move takes, before its fee) and
`left_behind` (everything else at the old address), and `late_coins_can_follow`. Tested with a vault of
142.3748 ZEC and a waiting payment of 80 ZEC from a 100 ZEC coin (`tests/members.rs`):

- **The payment has k approvals.** 42.3748 ZEC moves, 100 ZEC stays. The payment goes out on its own date,
  which is never after the move's (the move was built later and waits as long), so the phones are still on
  the old vault and whichever opens first
  sends it, a leaver's too. Its change, just under 20 ZEC, lands at the old address as late coins. It is
  not moved by itself: a current member taps, and k of the old members among the current ones sign.
  If one member cancels the payment instead, the whole 100 ZEC comes back to the old address the same way.
  All of this is for a change that keeps at least the old k members; one that keeps fewer is refused
  while this payment can go out ("Decided").
- **The payment has fewer than k approvals.** All 142.3748 ZEC moves and the payment is replaced. If it
  reaches k approvals before the change does, the next approver's app refuses the old move and builds one
  without that coin: then the case above applies.
- **Fewer than k of the old members stay.** `late_coins_can_follow` is false. Whatever is or arrives at the
  old address, the payment's change included, can't be moved by the app.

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
| Up to k − 1 members or the server | Swap a joiner's key | The honest signer's own four-word check with the joiner covers the joiner's keys; commit before reveal gives one guess in 2^44 |
| Up to k − 1 members | Put the money behind keys nobody holds | Every joiner and at least k' of N signed `ready` with the very key in N's address |
| Up to k − 1 members | Change members silently | Every app replays `ChangeProposed`/`ChangeJoined` and shows the change; the move is in every member's history |
| Up to k − 1 members | Use the change to drop the spending policy or skip the delay | N's policy must equal the one in force; a move from a vault with a policy always waits the full delay |
| Up to k − 1 members | Replay an old almost-approved change later | Its payments expire, and with a policy they must be signed a full delay before their lock; its set number can't be proposed again |
| The member being removed | Propose waiting payments over every coin, again and again | With fewer than k signatures neither the payment nor its cancel can be mined; the move replaces them and takes the coins |
| k − 1 members holding one honest earlier approval | Finish that payment to break the move | Only the move payment sharing its coins fails; those coins are late coins. The rest moves |
| Anyone | Send hundreds of small coins so the move doesn't fit | The move takes the 64 largest coins; the rest are late coins |
| Proposer | Give members different log keys | The log key's hash is in the log; each member checks its key against it and reads N's first entry before `ready`. A stayer who is ready seals the key again to every stayer who isn't (`ChangeKey`, any staying member to another), and sends the new vault again to every joiner who isn't; a key is taken only if it matches the hash |
| Proposer | Describe another vault to a joiner | The joiner's `ready` then signs another vault ID and never counts; the joiner trusts the proposer only after its own words with the proposer match |
| Someone with the room invite | Join as a fake joiner | No member's words with the real person match; the proposer forms only with joiners whose words it confirmed |
| A member of O (they all hold the room invite) | Fill the room so the real joiner can't enter | The room has 64 places and every app compares with all of them, the proposer first. The proposer removes a stranger (`Desk::dismiss`), its app removes everyone not named once the change is formed, and renews the invite on every sync. A member who keeps at it is removed first, by a change without joiners, which needs no room |
| Leaver | Create N's mailbox first, or a vault with N's ID | N's label is a hash of the secret log key; N's vault ID is a hash of the proposal |
| Two members (fewer than k) | Keep a half-signed change of their own alive so no other can pass | A move replaces a rival's payments; only a change with k approvals stops others |
| One member | Cancel an old waiting payment to break the move | It can, for one payment of the move: the right to cancel a waiting payment comes first. A cancel needs k signatures; a signed or asked-for cancel keeps its coin out of moves built later; what a mined cancel breaks is moved afterwards as late coins |
| One member | Log an old mined transaction (a cancel, say) as a move, so apps think the vault moved | Replay takes a move only if every output pays the new vault, and a change is done only through a set with k approvals in the log |
| One member with a lying chain server | Show a move as mined | Without k approvals in the log nothing switches; with them, k members wanted it |
| One member | Name any payment as replaced by a move so nobody completes its cancel | Replay refuses a move that names a payment sharing no coin with it, and no move stops a cancel |
| One member | Log sets of payments of their own to split the approvals | Every app signs the passing set with the most approvals, earliest first |
| One member | Pay a rival change's address so it doesn't count toward the limit | An address is ours only once its change is done |
| One member | Approve a payment after its proposer took it back | Replay ignores approvals after a take-back |
| One member | Plant a payment to the vault that names two payments, so cancelling one kills the other | Cancelling reuses only a replacement of exactly that payment over its own coins |
| A stayer | Take the new mailbox's label before the proposer creates it | The mailbox exists before the key that names it is in the log |
| k − 1 members | Approve a change while the vault is empty, finish it after coins arrived | An app signs a move without payments only if nothing is worth moving at that moment; what arrives later is a late coin |
| One member | Propose changes in bulk to use up the keys logged ahead | Apps log more on every sync; only changes that keep a member who is away can be held up |
| Up to k − 1 members | Approve a change of an empty vault, then take what arrives | Without coins the approval is a signed statement and still takes k; late coins can only go to N |
| Server | Hide or reorder entries | As for payments: a phone's log copy can't be rolled back; hiding entries can delay, and combined with a dishonest member can let two changes be approved |

## Weaknesses that remain

- The app can only ask whether a backup was saved. `ready` proves the key, not the backup.
- A dishonest joiner can say ready and then never sign. That is a dishonest member of N, which the people
  who approved the change let in.
- If all honest signers are leavers they can't check that N's mailbox works. The keys are still proven.
- A change needs the proposer's phone until N is formed.
- A server working with one dishonest member can show different logs to different members and get two
  changes approved; coins can then end up split between both new addresses.
- A set number is used by every proposal. A member who proposes 20 changes uses up the keys a member who
  is away logged ahead; changes that keep that member wait until their app is opened.
- **With k of 3 or more, two members who approved each other's payment before a move was built can take
  the move down** by asking for the cancel, which honest apps complete: the log can't tell their payment
  from one an honest member approved, and such a cancel is always completed. The move lapses (a few
  coins travel in one payment), the money stays at the old address, the members approve again, and the
  two can repeat it with a new payment; with a policy every round waits the delay again. Tested as it
  is. Closing it means not completing a cancel that only the payment's own signers want while an
  approved move takes its coins, which weakens the cancel rule for a payment an honest member approved
  and others complete in secret. Not decided.
- While a move in the log takes its coins, the proposer of a payment nobody else approved can't cancel it
  alone; another member can. A member can log a move of their own to put a proposer in that position.
- One member proposes at most 20 changes in one vault, for good. A vault whose members each used theirs
  up can't change members any more. `SetsUsed` is bounded by what the old log could have used, not by
  what it did use.
- In a new member's phone the server's create token comes only from the proposer.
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
