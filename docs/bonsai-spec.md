# Zafe vault on Bonsai: specification

**Moved.** The current version is `spec.md` on the `bonsai` branch (worktree `~/zafe-bonsai`). This copy
stopped on 2026-12-22.

Draft 2, 2026-12-22. Nothing here is built. It replaces a longer draft from the same day, which had
grown envelopes, heirs, call scripts and yearly checks that a multisig doesn't need.

**The product doesn't change:** members share a vault, someone proposes a payment, k of n approve, it
is sent. FROST signing underneath is replaced by a ZIP 48 post-quantum multisig, and a spending policy
is added. Anything not mentioned here stays as in [spec.md](../spec.md).

Tests behind this: [bonsai-multisig.md](bonsai-multisig.md). Trade-offs against FROST:
[bonsai-vs-frost.md](bonsai-vs-frost.md).

## 1. What a member notices

| | |
|---|---|
| Approving | One tap, any time. No rounds and no phones online together |
| Balance | Public. Anyone you pay, or who has the address, can see the vault's balance and payments. Receive says so |
| Replacing a member | The money moves to a new address. Name, history and policy stay |
| Backup | The same encrypted file, saved again when members change |
| Spending policy | New and optional |

## 2. Keys

- 2 to 10 members, k from 2 to n. One key per member. k = n shows today's warning.
- A member's seed is 64 random bytes per vault, as identity seeds are today. It never leaves the phone
  except in the backup.
- The key for the vault's `s`-th set of members is the ZIP 48 key at account `s`, index 0, regular mode:
  `m_pq / 48' / coin_type' / s' / 133273' / 0' / (0', [01, 00])`.
- ZIP 48 forbids using one account's key in two policies. `s` is used up
  once someone other than its proposer approves a change of members. One change can be open at a time.
- Each app logs its public keys for the next 20 values of `s` ahead of time, so an offline member doesn't
  hold up a change. Later top-ups are signed with the member's current Bonsai key.

## 3. Creating a vault

Today's flow: create, invite, join, compare safety words, done. What differs:

- The key generation rounds go. Each app sends one public key, sealed to the other members.
- The words also cover every member's keys (§2), k, n and the policy, by adding their hash to each
  member's commitment before anything is revealed.
- Each app builds the ZIP 48 policy itself, checks it as ZIP 48 requires, and compares the full policy
  hash with the others.
- ZIP 48 doesn't allow showing the address until the member has confirmed k and n and has a backup of the
  policy. So "Back up" comes before Receive, on that member's phone only. Nobody waits for anyone else's
  backup.

## 4. Backup

The existing encrypted file, new version: seed (keys and app identity), log key, every ZIP 48 policy the
vault has had, vault log copy, server. One file and one
password restore everything. A lost phone means restoring the file on a new one. The vault and address
stay the same.

Approving a change of members saves the new file first, so the money never sits behind keys nobody has
backed up. An older file still works while the server is up: the old log ends with a pointer to the new
one, sealed to each member who stays (§7). If the server hides that, the phone still sees on the chain
that the money left for an address it doesn't know, and Receive warns. An empty vault that changed members
leaves no such trace. Without the server the file opens only the old address, so Home
shows today's "Back up this vault" until each member has saved again. Signers shows who has.

A member who lost both phone and backup is replaced (§7). More than n − k such losses lose the money.

## 5. Payments

1. **Propose.** The app builds a v7 PCZT with the vault's coins, payees, change to the same address, the
   exact ZIP 317 fee, and an expiry of 3 days or the vault's setting.
2. **Check.** Every app checks it on its own before signing, and refuses otherwise:
   - this network, v7, the current branch ID, no other transparent inputs, no Sapling or Orchard part,
     no real Ironwood spends
   - every input is this vault's coin, with its exact script and key origins
   - every output is a payee as shown or change to this vault; shielded outputs are recomputed from
     their contents, so the payee can really open them
   - the exact fee, and `zip233_amount` of zero, so nothing is burned
   - lock time, sequence and expiry as in §6
   - no coin held by another live payment, unless this one replaces it
3. **Approve.** The app signs each input with context `ZcashT` and logs the signatures, 7,812 bytes per
   coin. An approval can't be withdrawn, as the app says today. It counts only if the signature of
   every coin verifies.
4. **Send.** The app that adds the k-th approval combines the first k valid ones in
   log order and sends. Nobody is asked after that. Any member's app
   can do it if that one fails.

**Coins.** A payment holds its coins while someone other than its proposer has approved it and it can
still be mined. A payment that replaces others must spend a coin of each, so only one can happen.

**Payments that ended early.** A payment that was taken back, declined by enough members, or not approved
within 24 hours can still be finished by other software until it expires. In Zafe it is closed: nobody can
approve it, not even a member who declined it. Its coins can be spent again.

**Paying the same payee again** (`Facts::earlier_to`). Every phone makes one list from its own view of the log: payments
to one of these payees that have at least one signature, were given up or are being cancelled, and can still go out.
A signature counts wherever it was logged, so a copy or another label takes nothing off the list. Two payments that spend
the same coin can't both be mined.

- The proposer's app adds a coin of each payment on the list, where it fits (`Desk::draft_spending`): a coin that is free, and no
  extra wait. After a mined cancel it doesn't take one that another open payment spends, or two ordinary bills would collide. The payments of one signer can't push another's to the back (`each_signer_in_turn`). After 8 that
  don't fit it stops looking.
- Every phone, the proposer's and each approver's, asks its own list what this payment does not rule out
  (`Facts::may_pay_twice`). If anything is left it says so before the tap, in one sentence: the latest one
  that another member signed, "and N more", with **Wait** and **Pay anyway**. The answer is read again from the newest log
  when the approval is posted, once. After **Pay anyway** nothing asks again.
- It warns and never refuses. An approval is final: nothing asks an earlier approver again. So a payment that is given
  up after the new one got its k approvals isn't covered.
- An open payment to the same payee that nobody gave up is an ordinary second bill. It isn't on the list.

Whoever signed an ended payment can approve a new one that spends its coin, whether the new one names it or not
(`Facts::all_it_ends`). An approval still counts after the payment it replaced has expired. A payment to somebody else
takes no coin for this.

**Coins of open payments.** A new payment avoids coins that any open payment spends, if the others are enough.
Otherwise two members proposing at the same moment would pick the same coin, and one payment would fail.

A payment is at most 300,000 bytes. Beyond that the app first joins coins with a payment to itself.
Change is split into up to 4 coins, so one waiting payment doesn't tie up the whole balance.

A declined payment that someone already approved can still be sent until it expires. The app says so.

## 6. Spending policy

Optional, off by default, set at creation or later under Settings.

**"Payments over 50 ZEC a week wait 1 day after approval closes."** Two values: a **limit** per 7 days,
from 0 to any amount, and a **delay** of 1, 3 or 7 days. It isn't an allowance one person can spend
alone, as on Safe or Squads: every payment still needs k approvals, and the wording must not suggest
otherwise.

### Who enforces what

- **The network enforces the delay.** The payment's `lock_time` is signed, and nodes refuse the
  transaction until that block. Tested on testnet: refused one block early, mined in the first block
  allowed.
- **Members' apps enforce the limit.** The chain can't see it. Each app adds up the week itself and
  refuses to sign a payment over the limit unless it has the delay. One honest app among the k signers is
  enough. k members using other software can ignore it. The app must not claim more than this.

### Counting

The count is what left the vault without a delay in the last period (3,456, 24,192 or 103,680 blocks), plus
this payment, plus every payment without a delay that can still be mined and that either was logged before
this one or has the approval of someone other than its proposer, declined or not. If the total is over the limit, this payment waits.

- Counting only fully approved payments would let one member collect a different approver for each of
  several payments and finish them all at once.
- Counting earlier payments even when only their proposer approved them closes the last gap: with k = 2 a
  dishonest member could otherwise finish one open payment of each honest member at once. Of any payments
  sent together, the last one logged has an honest signer who counted all the others.
- **Only one can go out.** (Decided 2026-12-23.) So that an open payment can't make everyone else wait, a
  new payment that passes the limit only because of open ones spends a coin of each of them, the largest
  first, up to 8. The network then accepts only one of the two, and the other has to be proposed again. It
  waits only if that isn't enough. A member's own open payments count in full instead.
- Of payments that share a coin, only the largest counts. Payments back to the vault don't count.
- A server that hides log entries from some members can still make them count too little. The chain shows
  it afterwards, and the unapproved-spend alert covers it.

### Times

`T` is the tip when proposed, `A` the time to approve, always 24 hours, `D` the delay, in 25 s blocks. So
a 1-day delay goes out 2 days after the proposal.

| | Within the limit | Over it |
|---|---|---|
| `lock_time` | 0 | `T + A + D` |
| Input sequence | `0xFFFFFFFF` | `0xFFFFFFFE` on every input |
| Expiry | `T +` the vault's window | `lock_time +` 2 days |

- An app signs an over-limit payment only while `lock_time ≥ its own tip + D`, so the full delay is still
  ahead of every signature. The tip has to be within 30 minutes of the phone's clock.
- With `0xFFFFFFFF` everywhere the lock is ignored, so apps check the sequence.
- Neither height may cross a network upgrade the app knows of: signatures stop working there. The app
  then shows the date from which it can be proposed.
- The app shows the date it goes out, not the length of the delay.

### Where the history starts

Every phone reads the vault's transactions from the block at which the network first takes these vaults: NU8,
3,685,000 on mainnet and 4,726,000 on testnet (`Chain::first_vault_height`). No vault can hold money before it.
The vault itself says nothing about its start. A start height in the invite would be a claim by the creator, or
by the Zcash server used that day, and one that is too late hides the first deposits from everyone for good.

It costs little: servers look transactions up by address, so an empty stretch adds nothing to the answer.

### What the Zcash server says, and what the app proves

The app has no copy of the chain. What a server says about it falls into three groups:

| The server says | What the app does |
|---|---|
| One of the vault's coins was spent | It checks the signatures of every input against the vaults that own the coins (`Verdict::on`, the same check as for our own finished payments). Only then is it a spend (`ProvenSpend`) |
| A payment k signers signed is mined | It can't tell a mined one from a signed one. A payment it calls sent that isn't yet: the payee waits, and it can still go out later. A **cancel** it calls mined that isn't: the cancelled payment can still go out, so what replaces it must not be able to go out beside it (next section) |
| Money arrived, or nothing did | It can't check that. It never uses an invented coin in a way that costs money: the network refuses such a payment |

**A spend that isn't proven** (`History.unproven`) is told to the person and does nothing else. It ends no
payment, frees no coin, doesn't count to the limit, finishes no change of signers and what it pays the vault isn't
money. The balance still has the coins it claims to spend. There are two kinds:

- **Not signed**: a signature is missing or false. The server invented it.
- **Can't tell**: it also spends a coin the app doesn't know, so the signed digest can't be rebuilt, or it spends
  what another unproven transaction paid. Zafe never makes such payments. Signers who made one with other
  software see it here on every server.

The blocks of unproven spends are asked for again at each read (20 at most), so one that was a lie goes away with
the first honest answer, also when it is older than the 100 blocks that are always read again. The proof is kept in
the sealed copy as "these coins, with these values, of this vault", and only counts while the known coins are the
same.

A transaction that carries the vault's own script but spends a coin the server never showed is still an error
(`HiddenCoin`): that server leaves out a deposit, so the app goes on with what it knew.

**A deposit that is left out** can't take a payment out of the count. One with k approvals, or approved by this
phone, counts to the limit and holds its coins until it is mined, its coins are proven spent, or it is over for good
(`Facts::stands`). Payments others only proposed still need coins the app can see, or one signer could hold any
coin with made-up ones.

**An invented deposit** can't be proven false without the whole chain. What it can do: raise the balance; make a
payment that spends it fail at the network; and show a new member's vault as in effect once it is 30 blocks deep
(anyone could do that with a real coin). It ends or frees nothing, and it is gone with the server: the whole history is read again when
the server changes. A deposit hidden from a phone without the earlier logs can keep it from
telling about old coins until an honest server shows it.

### A payment that ended because another was mined

A server can keep a cancel (or a move to new signers) to itself, show it as mined, and later send the payment
that was cancelled. (Review 12a: it could send that one and the one made in its place, 16 ZEC for 8 under a limit
of 10.) Two layers answer this.

**1. By construction** (`spending::Ended`, `Facts::ended`). A payment that lost its coins to another transaction
may still go out until two servers confirm what took its coins, whoever signed it. Past its expiry (+ 30 blocks) it
counts to the limit no more; the rest is under "A payment that ran out while a server hid it". A coin that one
of its own coins became (what the cancel or the move paid, and change from that) exists only if it did *not* go
out. So a transaction that spends such a coin can never be mined beside it: the network refuses one of the two.

- **Same payee**: a new payment to a payee the ended one pays spends such a coin where it fits, or the phone warns.
  It doesn't matter which of the two was proposed first. Payees are compared by what their addresses decode to
  (`PayeeId`; in the app `PayeeKey`), never as text: one payee can be written in several ways.
- **The limit**: the ended payment still counts for its period, unless the new one spends such a coin. Then only the
  larger of the two counts. It never counts beside what took its place.
- **A payment to anyone else** goes on as usual and never takes a returned coin for safety's sake. What stays open: a payee
  who gives a truly different address while the server lies. (Tried and taken out, review 14: taking a returned coin
  for any payee whenever it cost nothing made unrelated payments collide after every cancel.) If there is a choice, the required coin
  is one no open payment spends.
- **Amounts are checked against the chain**: a payment that states another amount for a coin the phone knows is
  ignored. It can never be mined, and k removed signers could otherwise log one at the earlier vault and make every
  payment wait.
- The page's "used this period" doesn't count ended payments. The next payment usually spends the returned coin, and
  then only the larger counts, so showing both would mislead. The review shows what counts for that payment.
- **No such coin left** (spent, or held by another payment): over the limit the new payment waits, as any other. To
  the same payee the phone warns until a second server confirms (layer 2), past its expiry too.
- **Nobody can block others with it**: an ended payment only matters with k approvals or this phone's own. It holds
  no coins.
- **Member changes**: payments of the earlier vault count the same way for those who were there. A phone restored from
  a backup reads the earlier log again, from the server the vault used then (`before.relay`). It takes that log for
  whole only if it contains the change that made the next vault, with k approvals: the new vault's ID is the start of that
  change's ID. Until then Home and Status say "Earlier payments aren't read yet" (`Reading::is_unread`), and
  the phone asks again after a minute. A new member doesn't have the log: see below.
- **A cancel at the earlier address** pays that address back. A payment from the new one can't spend that coin: move
  the money over (the late-money card), then its descendant counts. That needs enough holders of the old keys; without
  them it's the date or the second server, as for any other.
- **A called-off change**: the app can't make a withheld move impossible. If it is mined later, the money is at the
  new address, which every member who stays controls, and the payments made since are void: they spend coins the
  call-off returned. Every phone follows the move then.

**When a newcomer pays somebody again.** A new member can't read the earlier log, so their app doesn't know of a payment
the earlier group cancelled. The other members' phones do, and warn before they approve.

**A payment taken back or being cancelled, then made again.** Its author's signature is in the log, so k − 1 dishonest
members can still finish it. The new payment to that payee replaces it (spends one of its coins) if any record of it was
taken back, whatever a copy says. If someone logged a copy or an approval first, it can't be taken back and its cancel needs k
signatures. While that cancel waits and the payment has fewer than k approvals, the new payment replaces both; once the
cancel has k, its coins stay with it: a new payment to that payee takes other coins and the phone warns, or it has to wait for
the money.

**A payment that ran out while a server hid it** (`Facts::ran_out_unconfirmed`): it has a signature, it is past its
expiry (+ 30 blocks), and the server doesn't show it as mined. One server's word doesn't end it: k − 1 dishonest members
can finish a payment that has one honest signature, and the server can hide it or show its coin as spent by something
else. It stays on the list until one of these:

- the server shows it as mined
- a second server that is itself past that height doesn't have it, or shows what took its coins 30 blocks deep

Until then a new payment to the same address spends one of its coins, or one that came from them, where one fits; then only
one of the two can be mined and nothing is asked. Otherwise the phone warns ("may have gone out"). It doesn't count to
the limit. With one server (test network, own server) the list has no other end: any date or any "spent elsewhere" would
be that server's word again.

**2. A second server of another operator** (`second_server`). After each read the app sends the kept cancels to it,
and asks it for single transactions by ID (`GetTransaction`): the cancel, move or payment that ended something. If it
doesn't show a cancel, it asks for the cancelled payment too. A payment that ran out unseen is asked for by its own ID.

- What it proves: that a second operator says the same. The bytes must hash to the ID, but the height is that
  server's word. It is not proof of work, and two operators can be wrong together.
- An answer counts once that block is 30 deep. It lifts only the same-payee rule and the words on the page. The limit
  keeps counting.
- What it learns: the IDs, so the vault's address and that these payments belong together, and the IP address unless Tor
  is on. It is reached through the same Tor route, and not at all when Tor can't connect.
- It never holds anything up: it is asked after the screen has its data, for a minute at most, 8 cancels, 16
  questions (each at most one more) and 8 payments that ran out at a time, the same one at most once per 25 seconds (a block). Down or behind means "one server confirmed it".
- Only with a server from the app's list. Someone with their own server isn't sent to another operator without being
  asked. The test network has one operator, regtest none. There, layer 1 stands alone.
- If the second shows the cancelled payment as sent, or doesn't show a payment that is 30 blocks deep on the first,
  Home and Status say that the servers disagree.

**Rejected**, so nobody tries them again:

- *Skip the rule for a payment proposed before the cancel.* Log order is the proposer's to pick: propose first,
  cancel after, and both go out. The cost of having no exception is one new proposal.
- *Hold all of the vault's money until the first payment expires.* One cancel would freeze a vault for a week.
- *Require the coin for every new payment.* It would block payments to others that are safe beside it.
- *Lift the limit too once a second server confirms.* That is still only somebody's word, and the limit is the
  protection against a thief with k keys.
- *Require the second server.* A server that is down, or your own server, would then stop payments.
- *Tell newcomers about ended payments with a signed list in the new log.* A permanent format, and one signer could
  put invented entries in it to block payees.
- *Let a newcomer work it out from the chain.* It shows the move and the cancel, not whom the cancelled one paid. They
  would have to add coins, and fees, to every payment.
- *Give newcomers the earlier log.* The server has it, but it takes the earlier log key and shows them every payment
  and message from before they joined.
- *Read the whole history from two servers.* Twice the traffic, and it answers more than was asked.
- *Take the server's height for "surely past".* A server that jumps ahead would end the wait (tested with 30,000 blocks).

**What remains**: k newcomers who all lack the earlier log can approve such a payment among themselves (tracker). A payment falsely shown as sent, sent after its period ended, counts in the wrong period. A payment the
app never knew was approved (its log entry withheld by the vault's server too) can't be counted. Deposits left out and
invented ones are the same on both servers' word, see the tracker.

### Two heights

A server gives its height in one call and the vault's transactions in another, and only the second can fail.
So an app holds two heights, with a type each, and every question uses one of them:

- **Chain height** (`Facts::height`, `Tip`): how high the chain is.
- **Known up to** (`KnownTo`, `Facts::known_to`): the block up to which the app has read what happened. It is
  never above the chain height, and equal to it when the read worked.

| Question | Height |
|---|---|
| Expiry, lock time, fee and network upgrade of a new payment or move | Chain height; a new wait counts from `wait_from` |
| Is the server's height ahead of the line, is its time right | Chain height |
| Which policy is in force, what left in this period | Chain height |
| Is a kept payment due, or too late to send | Chain height |
| Is a coin or a spend 30 blocks deep, how many confirmations | Known up to |
| Can a payment still be mined: does it hold its coins, does it count to the limit | Known up to |
| Is a payment expired, a change over or done by its date, combined or late coins free again | Known up to |
| May this phone switch to the new vault | Known up to |
| Is a payment over for good (a cancel is dropped, "propose again" may use other coins) | The lowest height of the phone's line, and never above known up to (`surely_reached`) |
| May a change of members be previewed, proposed or approved | Both must be equal ([member-changes.md](member-changes.md#a-history-that-isnt-read-to-the-end)) |

- Known up to is the lower of the two, so a mistake there keeps something possible for longer. It never frees a
  coin early.
- Between a payment's expiry and the block that covers it, its status is **can't tell yet**
  (`PaymentStatus::CantTellYet`). On a server that answers, nobody sees it.
- A payment to someone else that has any approval in the log keeps its hold until it is over for good. That is
  about 3 to 4 hours after its expiry. Its money isn't locked: a new payment may replace it, and then spends one
  of its coins, so only one of the two can be mined. When it may replace only some of them (8 at most), the ones
  this phone approved come first, then the likeliest one of each proposer: no signer can push another's payment
  out with many of their own.
- Changing the limit needs no such check. Every way in which it reads the history (is a change of members under
  way) refuses when in doubt.

### Cancelling

**Any one member can cancel a waiting payment, alone.** (Decided 2026-12-23.)

- The proposer logs the payment together with its cancel: a payment to ourselves that spends one of its
  coins, has no lock and expires in the same block. Approving signs both, or neither. An approval without
  the cancel signature doesn't count.
- Whoever cancels adds their own signature if they hadn't approved, logs it and sends the cancel at once.
  No other phone has to be online. No app sends a cancel before a member asks.
- A member who cancels before k approvals stops the payment in every app. If fewer than k cancel
  signatures exist, the next phones that open add theirs by themselves. This is the same for the proposer: a
  waiting payment is never only taken back.
- A mined cancel is the server's word until the payment is surely past its expiry: see
  [A payment that ended](#a-payment-that-ended-because-another-was-mined).
- Until the cancel is mined, the payment keeps its coins. A new payment that needs them, or that pays the same
  address, is refused: the cancel would win and the new payment would be lost. Finishing the cancel takes no
  more members than approving the new payment.
- The payment's own proposer waits for the cancel too. (An earlier version let them propose again at once.)
- It has to be mined before the payment goes out.

**What it doesn't stop.** The network needs only the k payment signatures, so someone on modified
software can sign the payment and keep back the cancel signature. With one such approver, a member who
didn't approve can still cancel alone. With more, or in 2 of 2 and 3 of 3, it can fail.

**What it costs.** One member can block every payment over the limit until the others replace them.
So a change of members or of the policy can't be cancelled by one member: that takes k.

Payments that don't wait have no cancel ready: their proposer takes them back while nobody else has approved,
and after that a cancel takes k approvals.

### Sending when the delay ends

Every member's app keeps the finished transaction and sends it at the right block. On Android that is an
alarm that starts an expedited job; it worked from deep sleep on an emulator. If no phone manages it,
Home shows "Ready to send" for two days. After that the payment expires and nothing has moved.

### Changing the policy

A change takes k members. A lower limit or a longer delay applies at once. Anything else, including a
mixed change or turning it off, applies at a fixed height `E ≥ T + A + D` under the old policy, and apps
sign only while `E ≥ their tip + D`. Otherwise someone could turn it off and then drain the vault. k
members can cancel it before `E`.

Members sign the change with their Bonsai key under context `ZafePolicy1`, which can never be valid as a
payment. The signed text holds the vault ID, the hash of the policy it replaces, the new values and `E`,
so an old one can't be used again.

## 7. Replacing, adding and removing members

ZIP 48 ties an address to its keys, so every change moves the money.

1. A member proposes it: who joins, who leaves, the new k.
2. Someone new joins by invite and compares six words with each of the members who approve.
3. Every app checks each staying member's new key against the one logged ahead of time (§2), and shows
   anything else as a new person.
4. k members approve. That signs one or more payments that move the coins to the new address, all in one
   approval, leaving out coins worth less than their fee. With a policy set they always wait for the delay;
   without one they go out at once.
5. The new members get a new mailbox and log key. Someone removed can't read what comes after. The app
   shows it as the same vault, with the old history. The old log ends with a pointer to the new one,
   sealed to each member who stays.

**The old address** keeps working for whoever holds k of its keys, and that may stop being the current
members: replace three people in a 3 of 5 and the two who stay can't move what arrives there. So from the
first change the app says "Don't use the old address" and prompts to share the new one. While enough
current members still hold old keys it offers to move late payments across. Coins from an old address may
only go to the current one.

This replaces today's seat repair and seat moves.

## 8. Server and log

The server, invites, sealed messages, log, server moves and Tor stay. The server still sees no keys,
address or amounts. No new routes are needed for payments.

New log entries: keys ahead, proposal, approval with signatures, decline, cancel, policy change, change
of members, sent. They get their own event version. FROST vault logs don't change.

An approval is about 8 KB per coin: ten payments a month with three signers and two coins each is about
6 MB a year, against a hosted quota of 512 MB.

Not needed for these vaults: key generation rounds, nonces, one-tap pools, signing rounds, a leader, seat
repair, nonce anchors.

## 9. FROST vaults

Upstream expects money left in FROST vaults to be lost when Ironwood is frozen or upgraded
([pqzcash#49](https://github.com/zcash/pqzcash/issues/49)). The next release stops creating them on
mainnet and tells any with a balance to move it out. There is no automatic move.

## 10. Build order

0. Move from the librustzcash git patch to the released crates, as one change, with FROST tests passing.
1. Keys, setup, payment checks and signing in a new module, with vectors checked by a separate Python
   script.
2. Three command-line members on regtest with NU8: create, pay, restore from backup.
3. Spending policy.
4. Replacing members.
5. The app.

Every refusal in §5 and §6 has a test that breaks exactly that rule.

**Upstream.** Nothing blocks the build. The released crates have the policy type, its check against a
PCZT (`pczt::zip48::pq::verify_pq_policy`), signing and finalizing. `zcash_transparent` 0.13.1 always
builds PQ inputs as final, so setting `lock_time` alone gives a payment that can be mined at once, with no
error. The app replaces each input with a non-final one (`pq_inputs_mut`, `PqInput::parse`) before the
PCZT is created; signers and the final transaction are both checked for it. Tested offline on the released
crates. Reported as librustzcash#3825. Useful but not needed:
librustzcash#3777, #3783.

**Before mainnet:** the Bonsai audit is published and a vault has been opened from its backup file without Zafe's server.

## 11. Left out, and why

| | |
|---|---|
| Paper keys, heirs, yearly checks, call prompts | Not what a multisig is for |
| Recovery from 24 words, key list on chain | Works on testnet, but the backup file covers the need |
| Key health checks | Later, if vaults go quiet |
| Hardware wallets | Later: none signs ZIP 48 multisig in public firmware yet |
| Timed inheritance | Needs relative timelocks, which Zcash doesn't have |
