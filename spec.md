# Zafe: multisig for Zcash

Specification, draft, 2026-12-23. Built and tested in the command-line member, replacing members (§7)
included; the app has no screens for §7 yet.

Members share a vault, someone proposes a payment, k of n approve, it is sent. Vaults are ZIP 48 k-of-n
scripts with post-quantum (Bonsai) keys, plus an optional spending policy.

What was tested: [docs/bonsai-multisig.md](docs/bonsai-multisig.md). Until 2026-12 vaults used FROST;
that design and code are in the git tag `mainnet-v0.1.31`, and why it was dropped is in
[docs/bonsai-vs-frost.md](docs/bonsai-vs-frost.md).

## 1. What changes for members of older vaults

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
  except in the backup. It is a hash (BLAKE2b, personal `Zafe_MemberSeed_`) of the two seeds of the
  member's app identity, so a backup of the identity restores the key as well.
- The key for the vault's `s`-th set of members is the ZIP 48 key at account `s`, index 0, regular mode:
  `m_pq / 48' / coin_type' / s' / 133273' / 0' / (0', [01, 00])`.
- ZIP 48 forbids using one account's key in two policies. Every proposed change of members takes the next
  `s`, so a number is never used for two sets of members, and several changes can be proposed side by side.
  (Using a number up only on the first approval let two members void everyone else's change by approving
  their own first.)
- Each app logs its public keys for the next 20 values of `s` ahead of time, so an offline member doesn't
  hold up a change, and logs more whenever fewer than 20 are left above the highest `s` proposed. These
  are signed with the member's current Bonsai key, under context `ZafeKeysAhead1`.

## 3. Creating a vault

Today's flow: create, invite, join, compare safety words, done. What differs:

- The key generation rounds go. Each app sends one public key, sealed to the other members.
- The words also cover every member's keys (§2), k, n and the policy, by adding their hash to each
  member's commitment before anything is revealed. If someone changed the invite on its way, the words
  differ, before any key is used.
- The creator picks the network, the first block, how long payments stay open and the policy; the invite
  carries them. A joiner refuses a first block more than 100 blocks above the tip.
- Every member signs one description of the vault: members, keys, k, the ZIP 48 policy identifier, the
  address commitment, spending policy and the other settings. Its hash is the vault ID that policy changes and later keys are signed for. The creator
  writes it as the first log entry, and only then sends the log key.
- Each app builds the ZIP 48 policy itself, checks it as ZIP 48 requires, and compares two full 32-byte
  values with the others: the policy identifier, which covers k, n, the network and each member's seed
  fingerprint, account and place but no key, and the address commitment, which covers k and every key.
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
one, sealed to each member who stays (§7). Without the server it opens only the old address, so Home
shows today's "Back up this vault" until each member has saved again. Signers shows who has.

A member who lost both phone and backup is replaced (§7). More than n − k such losses lose the money.

## 5. Payments

1. **Propose.** The app builds a v7 PCZT with the vault's coins, payees, change to the same address, the
   exact ZIP 317 fee, and an expiry of 7 days or the vault's setting.
2. **Check.** Every app checks it on its own before signing, and refuses otherwise:
   - this network, v7, the current branch ID, no other transparent inputs, no Sapling or Orchard part,
     no real Ironwood spends
   - every input is this vault's coin, with its exact script and key origins
   - every output is a payee as shown or change to this vault; shielded outputs are recomputed from
     their contents, so the payee can really open them
   - no payee is this vault, at its current or any earlier address: money to an old address would look
     like it left without counting, or like it stayed when it didn't
   - the shielded part can really be finished: its binding key fits its amounts, the empty pools are
     exactly as our builder leaves them, and its padding isn't used by another payment this phone knows
   - the exact fee, and `zip233_amount` of zero, so nothing is burned
   - lock time, sequence and expiry as in §6
   - no coin held by another live payment, unless this one replaces it
3. **Approve.** The app signs each input with context `ZcashT` and logs the signatures, 7,812 bytes per
   coin. An approval can't be withdrawn, as the app says today. It counts only if the signature of
   every coin verifies.
4. **Send.** The app that adds the k-th approval combines the first k valid ones in
   log order and sends. Nobody is asked after that. Any member's app
   can do it if that one fails.

**Coins.** A payment holds its coins, change included, while someone other than its proposer has approved
it and it can still be mined. A member's app also holds the coins of whatever that member approved. A
payment that replaces others must spend a coin of each, so only one can happen. A new payment never picks a
held coin unless it replaces or cancels the payment holding it, because that would silently cancel it.

**Payments that ended early.** A payment that was taken back, declined by enough members, or not approved
within 24 hours can still be finished by other software until it expires. In Zafe it is closed: nobody can
approve it, not even a member who declined it. Its coins can be spent again. A new payment to the same payee always spends one coin of each such
payment (at most 8), so the payee can't be paid twice. A payment to someone else does so only when it needs the
coins or would otherwise wait. An approval still counts after the payment it replaced has expired.

**Coins of open payments.** A new payment avoids coins that any open payment spends, if the others are enough.
Otherwise two members proposing at the same moment would pick the same coin, and one payment would fail.

Of the coins left, a payment without a delay takes the largest first. One with a delay takes the coins that add up to
the least that covers it, because they stay held for days. The app shows three amounts: the total, what is
held, and what a new payment can use.

A payment is at most 300,000 bytes. Beyond that the app first joins coins with a payment to itself.
If less than 57 zatoshi would be left over, no exact fee is possible, and the app asks for another amount.
Change is split into up to 4 coins, so one waiting payment doesn't tie up the whole balance.

A mining reward paid to the vault is shown but never used: nodes refuse to spend one next to transparent
change, so it needs another tool.

The app says of every payee whether it is paid shielded or in public. A unified address with a Sapling
and a transparent receiver is paid in public, because Zafe can't pay Sapling, and the app warns about it.

A declined payment that someone already approved can still be sent until it expires. The app says so.

### Lookalike addresses

Thieves make an address whose start and end match one the victim has paid, because people compare only
those. Each app checks for this itself, from its copy of the log. Nothing is looked up or sent anywhere.

- **The rule.** Leave out the beginning every address of a kind shares (`t1`, or everything up to the last
  `1` of a unified address). Compare the first 6 and the last 6 characters left, place by place. If 6 or more
  of those 12 are the same and the two pay different receivers, the app warns.
- **One payee** is the receiver the vault would pay: the shielded one if there is one, else the transparent
  one. The same receiver in another encoding is the same payee. An address that only carries a known
  receiver beside another one is a different payee, because the money would go to the other.
- **Compared with**: payees this vault paid, its own addresses past and present, payees in its other
  payments, and the recipients above it in the same payment. Every spelling the vault paid counts.
- **Known** means that a payment of this vault to that payee was approved, still wanted (not declined, taken back
  or cancelled) and mined. A known payee never gets the warning.
- **What a transaction from outside pays is never read as an address book**, so nobody can plant an address
  by sending the vault money, not even with an output to that address in the same transaction. A signer can
  add an address by proposing a payment to it. It isn't known then, and the warning names that payment.
- The warning never blocks and adds no button. It is on the page where the payee is entered, on Review, on
  the request, and on the page of a payment that can still go out.

**False alarms.** Two honest unified addresses look alike by chance once in 1.4 million pairs; `t1`
addresses more rarely. A new payee in a vault that has paid 100 addresses: 1 in 14,000. Over
all first 100 payees of a vault: 1 in 280. The cost is one more look at a payment that needs a call anyway.

**What it doesn't stop.** An address with 5 or fewer of the 12 characters in common (about a minute's
work for one computer), one that resembles nothing in the vault, a payee who was replaced at the source, or a payee that got paid once
already by mistake. The first-payment line stays the main protection.

## 6. Spending policy

Optional, off by default, set at creation or later under Settings.

**"Payments over 50 ZEC in 7 days wait 1 day after approval closes."** Three values: a **limit**, from 0 to
any amount, the **period** it covers, 1, 7 or 30 days (7 unless changed), and a **delay** of 1, 3 or 7 days.
It isn't an allowance one person can spend alone, as on Safe or Squads: every payment still needs k
approvals, and the wording must not suggest otherwise.

### Who enforces what

- **The network enforces the delay.** The payment's `lock_time` is signed, and nodes refuse the
  transaction until that block. Tested on testnet: refused one block early, mined in the first block
  allowed.
- **Members' apps enforce the limit.** The chain can't see it. Each app adds up the period itself and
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
- Payments that waited don't count: they had their delay, and counting them would make every payment wait
  for the next period. A phone reads this from the mined transaction, not from the log: a lock time, an
  expiry exactly 2 days after it, and `0xFFFFFFFE` on every input.
- A payment counts from the highest height the evidence allows: the one the server gives, the heights of the
  coins it spends, and its expiry less the vault's window. So a server can't make a payment look older than
  its own transaction says.
- A fully approved payment within the limit from before a change of members counts too, while it can still
  be mined.
- A payment that is over by the server's height, but not yet by the app's own line, still holds its coins.
  Paying the same person again spends one of them, so only one of the two can be mined.
- While an approved payment may only look expired, because of a height the app can't prove, it keeps counting
  and holding its coins. After a real expiry that lasts about 3 to 4 hours. Paying the same person again, or
  a payment that needs those coins, replaces it.
- What a server can still do: answer, but leave out a payment that was mined, until it is past
  its expiry. If the period is longer than the vault's window, that payment then no longer counts. Another
  server shows it.
- The period is the one of the policy in force at the tip, also for payments made under an earlier policy.
- A payment in the log counts, and holds coins, only if this phone knows its coins with those values, and
  if it expires no later than an app would accept. Otherwise a few members could log a payment from
  invented coins and make every other payment wait.

### Times

`T` is the tip when proposed, `A` the time to approve, always 24 hours, `D` the delay, in 25 s blocks. So
a 1-day delay goes out 2 days after the proposal.

| | Within the limit | Over it |
|---|---|---|
| `lock_time` | 0 | `T + A + D` |
| Input sequence | `0xFFFFFFFF` | `0xFFFFFFFE` on every input |
| Expiry | `T +` the vault's window | `lock_time +` 2 days |

- The app checks a payment again at the moment it signs, not only when it showed it.
- An app signs an over-limit payment only while `lock_time ≥ F + D`, so the full delay is still ahead of
  every signature. `F` is the height waits count from: the tip, or higher if the tip looks low ("The
  height" below). The tip's time has to be within 30 minutes of the phone's clock.
- With `0xFFFFFFFF` everywhere the lock is ignored, so apps check the sequence.
- Neither height may cross a network upgrade the app knows of: signatures stop working there. A
  payment without a delay gets an earlier expiry if at least a day is left. One with a delay is refused,
  and the app shows the date from which it can be proposed.
- The app shows the date it goes out, not the length of the delay.

### The height

A server says how high the chain is, and it can lie. An app trusts three things: its own clock, the first
server it ever read, and two different servers that agree. From the first height it keeps a line: 25
seconds a block, 3% and 3 hours either way. The line follows what it reads at most once a day and never by
more than 3% of the time passed, so a lie moves it by 43 minutes a day at most, however often it is told.

| What happens | Paying and approving | Waits | Cancelling | Reading |
|---|---|---|---|---|
| Server too high | Refused | Counted from the line, so none ends early | Works | Works, with heights cut to the line |
| Server too low, or the chain halted | Works | Longer by the missing blocks | Works | Works |
| Server's time or the phone's clock wrong | Refused until they agree | Unchanged | Works | Works |
| Chain halt of 3 h | Works | Unchanged | Works | Works |
| Halt of 12 h or 3 days | Works | Longer by about 9 h or 67 h, less 43 minutes a day | Works | Works |
| Blocks up to 3% fast or slow | Works | Unchanged | Works | Works |
| Blocks faster than that for days | Refused until two servers confirm the height | Unchanged | Works | Works |

- Leaving a server that lied is enough: the line never moved to its height.
- "Confirm height" asks a second server. If both are fresh and within 72 blocks of each other, the line
  starts again there. Two servers run by one operator are one server; the app can't tell.
- A phone set up on a lying server starts with a wrong line, until its height is confirmed.
- After a long halt a phone that is older can find a payment by a newer phone too late to sign, because it
  counts more blocks. The older phone proposes it instead, or confirms the height.
- Block headers don't help. The light server's interface leaves the compact block's header empty, and the
  tree state holds only a hash and a time. A header doesn't state its height either: checking one means
  checking the work of every block before it, about 5 MB a day.
- The network enforces the wait itself. A wrong height can only make an app agree to a lock that is too
  early, or refuse.
- A server can give its height and fail to give the vault's transactions. What happened is known only up to the
  last block that was read: up to there a payment can be expired, a coin deep, a change done. After it the app
  says it can't tell yet, and it neither proposes nor approves a change of members
  ([the table](docs/bonsai-spec.md#two-heights)).
- A server that answers but leaves a deposit out can't be noticed by one app. It matters in a change that keeps
  fewer than k old members ([member-changes.md](docs/member-changes.md#weaknesses-that-remain)).
- An app keeps what it read from a server only while the height fits. What it kept, and a server with a wrong
  time, never prove that something is over: only the lowest height the app's own line allows does.

### What strangers can put on the chain

Anyone can pay the vault, with any transaction, and after the vault's first payment its script is public. So
the history an app reads is partly written by strangers.

- A transaction counts as a payment of ours only if the last item of an input's script, read the way the
  network reads it, is exactly our script. A stranger's coin can carry our script inside its own.
- What an app can't read, what has nothing to do with the vault, and a waiting payment shown before its date
  are set aside and counted for the user. They stop nothing. If such a transaction did pay the vault, that
  money isn't shown until the app can read it.
- A history stops an app only when it can't be true: a spend of a coin the server never showed, one coin
  spent twice, the same transaction twice. Only a server can cause that, so the way out is another server.
  Cancelling works meanwhile.
- Coins worth less than spending them costs are never moved and hold up no change of members. Coins worth a
  little more pay their own fee, and may stay behind in a change of members while they are at most 1% of the
  money. Someone who sends more than that in small coins can make a change with leavers wait for a combining
  payment. That money is then the vault's.
- However many coins there are, an app tries only as many as fit one payment, and proposes at most 8 combining
  payments at a time, the largest coins first.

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
- **Cancelling needs neither our server nor the log.** Every waiting payment that k members approved has k
  cancel signatures in the phone's own copy. The app sends the cancel to the chain first and logs it
  afterwards, also when our server is down, refuses, or the log is full, and when the chain server's
  history or height doesn't add up. It waits at most 40 seconds for each read before it goes on with its copy. Sending a payment that is due works from the copy too. A cancel that
  still lacks signatures, and taking back a payment that doesn't wait, need the log.
- **Nothing a server says makes an app forget, refuse or delay a cancel** while the payment could still be
  mined. The app checks a cancel against the payment itself, not against the server's height, history or
  announced upgrades. It keeps a cancel, and never sends the payment, until its own line is past the
  payment's expiry. With no Zcash server and no copy of the chain it still signs the cancel and logs it, and the
  next phone sends it.
- The app says "sent" only when a server took the cancel or shows it mined. Otherwise it says why not. A server
  that takes a cancel and drops it can't be told apart from an honest one, so every phone that reads the
  log sends it again until it is mined.
- A cancel that takes k members (a payment that doesn't wait, a change of members) is one payment back to
  ourselves. An app joins one that is already in the log only if it passes its own check and lasts long enough,
  and proposes a new one otherwise, so a false entry by one member stops nobody. It never relies on what the
  entry says it replaces: it lists that itself. Entries for one transaction stand side by side and none
  replaces another ([docs/log-records.md](docs/log-records.md)). If other payments hold every
  coin of the cancelled one, it names those too: one coin can only go out once anyway.
- Until the cancel is mined, the payment keeps its coins. A new payment that needs them, or that pays the same
  address, is refused: the cancel would win and the new payment would be lost. Finishing the cancel takes no
  more members than approving the new payment.
- That refusal is a hold on everyone, so it applies only while the payment could still go out and its cancel
  is one the app would sign (right coin, value, expiry and destination). A payment only its author signed
  holds others only if it is that author's first cancelled one in a day. So one member can hold payments
  for as long as one honest cancel takes, once a day, however much they log.
- A completed cancel spends a coin, so a payment that is still being approved and shares that coin has to be
  proposed again. A member can cause that as often as they log a waiting payment and cancel it. A payment
  within the limit is safe once its last approval is in, since it goes out at once.
- There is no exception for the payment's own proposer: they wait for the cancel too, even when nobody else
  approved. (An earlier version let them propose again at once; the first payment could then still go out.)
- The hold also covers the address before a change of members. A payment still being cancelled there keeps
  the new vault from paying the same address until the cancel is in a block, if k members approved it or
  this phone did. The app reads the old log again before it quotes, proposes or approves, so a new member's
  app, which has no old log, can propose such a payment but not complete it.
- An app doesn't approve a payment either while an earlier one to the same address is being cancelled, unless
  both spend the same coin.
- It has to be mined before the payment goes out.

**What it doesn't stop.** The network needs only the k payment signatures, so someone on modified
software can sign the payment and keep back the cancel signature. With one such approver, a member who
didn't approve can still cancel alone. With more, or in 2 of 2 and 3 of 3, it can fail.

**What the wait relies on.** A member can only cancel what they can see. Our server can't forge entries,
but it can stop showing new ones to one member, and that phone can't prove it. A server working with k
dishonest approvers can hide a payment from the others for the whole wait. The app notices silence:

- Once a day, when it syncs, each phone leaves a signed note on the server: the length and hash of the log it
  saw, and when. Only the latest per member is kept; it isn't in the log. The server learns nothing it
  didn't know: who synced, and a hash of entries it stores.
- A note that names entries this phone wasn't shown is reported with its author's name. No note from anyone
  else for 3 days is reported as "not heard from the others", also when the server refuses to show notes or
  nobody was ever heard. Only days on which this phone synced count, so time offline is not silence. A note
  names its server like every request; one left on another server says nothing.
- A server that hides entries has to hide the notes too, or show old ones, so the phone goes quiet after 3
  days. **That is longer than a 1-day wait**, and a dishonest member can sign fresh notes for a server they
  work with. A dishonest member alone can only claim to know more than they do, under their own name.
- So with a 1-day delay the wait relies on the server showing the entry. Longer delays give the notes time.
  The chain itself never shows a payment before it is mined.

**What it costs.** One member can block every payment over the limit until the others replace them.
So a change of members or of the policy can't be cancelled by one member: that takes k.

Payments that don't wait have no cancel ready: their proposer takes them back while nobody else has approved,
and after that a cancel takes k approvals.

### Sending when the delay ends

Every member's app keeps the finished transaction, and every sync sends what is due. A sync runs when the
app is open, when the server pushes, and on Android in a background check every 15 minutes that needs a
network. There is no alarm at the exact block. A sleeping phone runs the check late: by Android's
limits, as we understand them and not yet measured on a phone, about once a day at worst, for an app that
is rarely opened. The network accepts the payment for two days and one phone is enough, so a late check costs hours, not the
payment. An alarm would only save those hours, and it dies in the same cases the check does: an app that
was force-stopped or put to sleep by the phone's maker. iPhones have no background check, so a vault with
only iPhones sends when a member opens Zafe.

If no phone manages it, Home shows "Ready to send" for those two days, and the proposer's phone says so if
its own check couldn't send. After that the payment expires and nothing has moved.

### Changing the policy

A change takes k members. It applies at once only if every part is as strict or stricter: the limit equal
or lower, the period equal or longer, the delay equal or longer. For the same limit a longer period counts
everything a shorter one does and more, so it never lets more out. Anything else, including a
mixed change or turning it off, applies at a fixed height `E ≥ T + A + D` under the old policy, and apps
sign only while `E ≥ their tip + D`. Otherwise someone could turn it off and then drain the vault. k
members can cancel it before `E`.

The log doesn't say reliably when an entry was written, so a member could keep an old, almost approved
change and complete it months later, after `E`. Each phone therefore notes the height at which it first
saw a change complete. If the change loosens what that phone enforces, it starts there no sooner than one
full old delay after that height, whatever the change says. A height that fails the clock checks above
isn't noted. A phone that was off, or was just restored,
enforces the older, stricter policy for up to that long.

Members sign the change with their Bonsai key under context `ZafePolicy1`, which can never be valid as a
payment. The signed text holds the vault ID, the new limit, period and delay, `E` and a hash that chains
every policy before it, so an old one can't be used again, even if the values come back.

## 7. Replacing, adding and removing members

ZIP 48 ties an address to its keys, so every change moves the money. The full design, with what is logged
and signed, races, crashes and threats: [docs/member-changes.md](docs/member-changes.md).

1. A member who stays proposes it: who leaves, how many join, the new k. The new vault keeps the spending
   policy in force.
2. Someone new joins by invite. Each member who will approve compares six words with each new member, one
   pair at a time; the words cover the new member's keys.
3. Every app derives the new vault itself: each staying member's key is the one logged ahead of time (§2),
   new members are the ones named by the proposer, and an app approves only if those are the people it
   compared words with. A new member's key can't be one a member announced. A new member's phone takes
   the new vault only with the signature of the proposer whose words its person confirmed, whoever
   delivers it.
4. Every new member, and at least k' members of the new vault in all, first prove they hold their new key
   and have the new vault saved and backed up: each signs a `ready` statement with that key. A staying
   member who approves must be among them.
5. k members approve. That signs a statement naming the new vault, and the payments that move the coins to
   the new address, all in one approval: every coin worth its fee, at most the 64 largest, one payment
   per coin. Left out are coins of a payment that already has k signatures, or whose cancel has. An app
   refuses if the move leaves behind another coin worth moving that was there when the move was built.
   When fewer than the old k members stay, the move is one transaction instead and must take everything
   (see "The old address"). With a
   policy set the payments always wait for the delay; without one they go out at once. A vault with no
   coins changes members by the statement alone.
6. From the k-th approval until the move is mined or can no longer be, the vault pays nobody, changes no
   policy and approves no other change. One member can't cancel it. Before anyone else approved, the
   proposer takes it back; after that k members call it off by sending a coin of each payment back to the
   vault. Every cancel of a payment is still signed and completed. It takes one coin out of the move;
   the change is done through the other coins, or at its date when cancels took them all, and that coin
   follows later.
7. The new members get a new mailbox and log key. Someone removed can't read what comes after. The old log
   holds the new log key sealed to each member who stays, so a member who was away, or restores an older
   backup, follows from there. The app shows it as the same vault, with the old history.

**The old address** keeps working for whoever holds k of its keys, and that may stop being the current
members: replace three people in a 3 of 5 and the two who stay can't move what arrives there. Members who
left never help (decided 2026-12-24). A change that cuts the current address off like this is refused,
when it is proposed and at every approval, while something worth moving is there or can still land
there: a payment with k approvals, a cancel that was asked, anything of ours that isn't 30 blocks deep.
One member cancels the payment, or it is paid. Up to 1% of what moves may stay, so small coins from
outside don't hold a change up. Money at an earlier address doesn't block: the signers are told the
amount that will be out of reach, and the approval is refused if it grew since they looked (decided
2026-12-24). After the switch the old vault stays open while a payment there can still go out, so any
one member can still cancel it. So from the
first change the app says "Don't use the old address" and prompts to share the new one. While enough
current members still hold old keys it offers to move late payments across: a payment logged in the
current vault, signed with the old keys, that can only pay the current address and never waits.

This replaces today's seat repair and seat moves.

## 8. Server and log

The server, invites, sealed messages, log, server moves and Tor stay. The server still sees no keys,
address or amounts. No new routes are needed for payments.

New log entries: keys ahead, proposal, approval with signatures, decline, cancel, policy change (proposed,
approval, decline), change of members (proposed, joined, ready, move, approval, decline, taken back), sent. A
decline of a change of members or policy only tells the others: it stops nothing, and an approval by the same
member replaces it. They get their own event version.

An approval is about 8 KB per coin: ten payments a month with three signers and two coins each is about
6 MB a year, against a hosted quota of 512 MB.

Not needed for these vaults: key generation rounds, nonces, one-tap pools, signing rounds, a leader, seat
repair, nonce anchors.

## 9. FROST vaults

This app can't open them. Upstream expects money left in them to be lost when Ironwood is frozen or
upgraded ([pqzcash#49](https://github.com/zcash/pqzcash/issues/49)), so it has to be moved out with the
old Zafe app, 0.1.33. On 2026-12-22 the mainnet server had 7 such vaults, two of them in use that day. This
app ships as a separate one (`cash.zafe.app`), so nobody's old app is replaced ([releasing](docs/releasing.md)).

## 10. Build order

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
librustzcash#3783. Zafe writes ZIP 48's policy encoding and identifier (zips#1590, merged 2026-12-22) itself
until a `zcash_keys` release has both (librustzcash#3777, #3852).

**Before mainnet:** the Bonsai audit is published and a vault has been opened from its backup file without Zafe's server.

## 11. Messages, log and server

Carried over from the first version and in use today.

**Identity.** Each member has one identity per vault (Ed25519 to sign, X25519 and ML-KEM-768 to receive),
so the server can't link a member's vaults.

**Envelopes.** Every message is signed over the mailbox, sender, recipients, a number that only goes up,
and the sealed body: HPKE (X25519, HKDF-SHA256, ChaCha20-Poly1305) per recipient, with an inner ML-KEM
seal for key material. Anything for another mailbox, from a non-member, badly signed or out of order is
dropped.

**Safety words.** Each member commits to a random secret, reveals it only after holding every other
commitment, and compares BIP-39 words over everyone's keys and secrets. A revealed secret is never used
again. Creating a vault is one run with one member list, so four words give a hostile server one guess in
2^44. In a change of members each pair compares on its own and strangers can start pairs, so those are six
words, and a phone starts at most 256 pairs with people the change doesn't name. A dishonest proposer with
the server gets at most 2^16 combinations against 2^66: about 2^-50 per change
([the sum](docs/member-changes.md#odds-of-faking-the-words)).

**Requests.** Every request to the server is signed over its kind (the route), the server it is for and its
content, so it does nothing as another kind or on another server. The server is named by the address in the
vault, without `https://`: the phone knows it from the invite and its certificate check, and a server knows
the addresses it was set up under (`ZAFE_RELAY_NAMES`). A name a server says about itself isn't used, since it
could name another one. A server with two addresses lists both; one that lists none answers only to apps on
the same machine.

**Log.** A hash chain of signed entries, encrypted under the vault's log key. Every phone keeps its own
copy and refuses a server that is missing its last entry, holds a different one or lost the vault. Beside
the copy it keeps the length and hash it last saw. A copy that is damaged, gone or older than that is said on
screen and never treated as a first load. One tap reads the history again from the server, and it is taken
only if it holds everything left on the phone, that last hash and what the members' notes name. If it doesn't,
the phone says the server shows another history, and following it anyway takes a warning and an unlock. Until
then a waiting payment can still be cancelled from the part that is readable.
Replaying the same log gives every phone the same state; invalid entries are skipped the same way by all.

**Server.** It stores and forwards sealed messages and the encrypted log, and sends pushes with no
content. It sees mailbox ids, members' public keys, how many must approve, linked computers' keys and the
days they were seen, push tokens, IP addresses, each message's kind and size, who wrote it and when, and the
members' daily notes (how long a log each has seen, its last hash and the time). It never sees balances,
addresses, amounts, payees or private keys. It can delay or refuse service, and can't forge, read or spend.
Unread messages go after 30 days; hosted servers delete a vault nobody has opened for a year.

**Moving servers.** Each vault records its own server and files itself there under a random label. One
member starts a move and shares a link; each member taps to follow. It switches when
m = max(k, n − k + 1) current members have signed the same target, so those left behind can't pay on the
old one. Design: [docs/relay-move.md](docs/relay-move.md).

**Linked computers.** A member can link a computer that sees the vault and can't sign. The server lets it
read, the members' notes too, and never write.

**Network.** With Tor on, nothing connects directly. There is no telemetry.

## 12. Left out, and why

| | |
|---|---|
| Paper keys, heirs, yearly checks, call prompts | Not what a multisig is for |
| Recovery from 24 words, key list on chain | Works on testnet, but the backup file covers the need |
| Key health checks | Later, if vaults go quiet |
| Hardware wallets | Later: none signs ZIP 48 multisig in public firmware yet |
| Timed inheritance | Needs relative timelocks, which Zcash doesn't have |
