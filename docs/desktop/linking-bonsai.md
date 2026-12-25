# Linked computers on ZIP 48 vaults

A linked computer shows a member's vault and sends that member's phone payment drafts. It never holds
a key that approves anything. Pairing (code, four words, grants, drafts) is unchanged from
[research-multidevice.md §2d](research-multidevice.md) and [linking-ux.md](linking-ux.md). This page
covers what a k-of-n ZIP 48 vault changes: what the computer holds, how it reads the vault without a
seat, and how it stays with the vault when its members or its server change.

## What it holds

| Holds | Why |
|---|---|
| Its own identity, made for this vault | Signs its requests, opens its inbox |
| `ViewMaterial`: vault description, log key, server and label, the owner's public keys | The description carries every member's public key and every earlier address, so the computer derives the addresses itself |
| Its own copies of the log and of what it read from the chain | Sealed with a key from its own seeds (`FileKey`); the log copy catches a server that rolls back or forks |
| `ViewMaterial.before`, the vaults it followed from | Explains payments made before a member change |

It never holds `VaultMaterial`, a member's seeds or signing key, the server's create token, or the seed
of the ML-KEM key a member uses. `view.rs`, `reading.rs`, `link/computer.rs`, `link/watch.rs` and the
bridge's `linked.rs` and `linked_seat.rs` never name those types; tests read the sources.

"Owner" below is the member whose phone linked the computer.

## What it verifies itself

- **The phone:** the four words cover the code's secret, both keys, the vault and the computer's own
  nonce. The material is accepted only after Words match.
- **The log:** every entry's signature, order and rules, by the same replay phones use, against the
  phone's `LogAnchor` at linking and its own copy after that.
- **The address:** derived from the description's keys, never taken from a field. It shows only when
  the owner has backed up this vault, the vault is in effect (a member who just joined has nothing
  until the money moves) and it hasn't moved to new members. While the log holds a change
  with all its approvals, that takes a new reading of the chain: the copy on disk may be older than the
  move. If the Zcash server doesn't answer, stands still or tells a height the computer can't believe,
  there is no address then.
- **The money:** its own reading of the chain from its own Zcash server. "Sent" means mined.
- **The height:** held against the computer's own clock, on a line kept in its own files, as on a phone
  (spec "The height"). It takes the line along when it follows new members. A height too far ahead is cut
  to the line; while the clock isn't sure, no change counts as settled, no address is given for a vault
  that may have moved, and nothing is followed. Two Zcash servers that agree (`confirm_height`) end the doubt.
- **What an earlier Zcash server said:** it reads everything again after a change of server, after a
  history that doesn't add up, and once a day.
- **That the vault's server shows every entry:** at most once an hour it reads the notes members leave
  there (spec "Cancelling") and compares them with its log. A member who knows more entries, or silence
  for 3 days on which it synced, is kept for the screen (`vault_contact`). It hears its owner's phone too, and never leaves a
  note. As on a phone this only warns.
- **A new vault after a member change:** see below. The phone's word is not enough.

It can't check that a payment on screen is what the phone will be asked to approve. The phone shows
and checks that again, and that is the screen to trust.

## If it is stolen

A thief who opens it **can** read the log, names, amounts, addresses and memos, and what is added until
it is unlinked; keep all of that afterwards; send drafts the phone shows as drafts; and send to the
network a payment that already has its k approvals, or the ready cancel of a waiting one, since the log
holds the signatures. Neither moves money anywhere the k members didn't sign for. The thief can also
read a join invite's room token from an open member change and appear in the room; the four words stop
a stranger there.

A thief **cannot** approve, propose, cancel through the log, or change members: the server takes no
log entries from a reader, and replay ignores an author who isn't a member. No key on it signs for the
vault. Unlinking stops new reading, not what was already read. Until then the computer goes along with
every member change its owner follows: removing another member doesn't remove it.

## What it does and doesn't do

- **Reads:** address, balance, payments with their steps, received money, spending policy, member
  changes, money left without approval, CSV.
- **Drafts:** one `zcash:` request to its own phone, with one payment or several, 10 minutes, never
  approved in the background. A request is at most `DRAFT_MAX_URI_BYTES` (2,048): the composer builds
  it with `draft_request` and says how many payments fit before anything is sent. The phone lists every
  payment with its full address, then takes the draft through its own review and quote. The computer
  drops its draft once its phone proposes the same payments.
- **Refuses:** approve, reject, cancel, send, propose, any policy or member change. The bridge opens a
  desk only for a member's source; a linked source gets `OnYourPhone`. What it reads says so too: no
  member change carries an action, `can_follow` and `can_take_back` are false, no late money is
  `can_sign`.
- **It doesn't send approved payments.** It could, without a key. It doesn't, because a computer that
  only watches can be explained in one line; because the server can hide a fresh cancel from it, and
  sending is the one act where a stale view costs something; and because it can't log `Sent`. Any
  member's phone sends in the two days a waiting payment has. The tracker keeps the idea.

## When the vault changes members

The new vault has a new address, id, log key and mailbox. The computer has none of them.

1. The computer sees the change in the log and its payments on chain. From the first mined payment it
   stops showing the old address and stops sending drafts (`LinkError::PhoneFirst`: "Open
   Zafe on your phone to finish the move.", no button).
2. The owner's phone follows the change. It then sends the computer the new view through the **old**
   mailbox (`LinkMessage::NextVault`), sealed to the ML-KEM key it kept from linking, and grants it on
   the new mailbox. The phone tries again until both are done. After several changes, or a change and a
   server move, it takes each step in order; a server that no longer answers fails its own step only.
   After each grant it looks for the kept key again and takes the grant back if an unlink deleted it
   meanwhile. The app keeps the vault it moved from until the phone told of the newest one.
3. Once that message is in its inbox the computer says "The vault has a new address" (`LinkError::NewMembers`)
   with **Switch to the new address**; Link again shows only when switching failed. The person taps it. The computer accepts the view only if **its own** old log
   has that change with exactly this description, the log key hashes to the value the old members
   signed, the mailbox is the one that key gives, the server is the one the change names, the owner
   stays, and **its own** chain reading shows the change done and 30 blocks deep. Then it opens the new
   log and checks that it starts with that description.
4. The old view stays in `before`, so earlier payments keep their names and memos.

- **A payment that can still leave the old address:** a phone keeps the old vault open for it. So does
  the computer: `before` holds that log's key, and while such a payment exists each read loads the old log
  again, so the payment shows with its date and any cancel. The computer neither sends nor cancels it.
  Between 30 blocks and Follow it shows only the notice; the phone shows the payment.
- **The owner leaves:** once the change is done and 30 blocks deep, the computer is unlinked
  (`OwnerLeft`). The new log key was never sealed to that phone, so there is nothing to send. The leaver's phone keeps its old desk for a payment there that
  can still go out; the computer doesn't show it.
- **The computer was off:** each step waits in the mailbox it was sent to, so it follows one change
  after another. If the server dropped the message, link again.
- **The phone lost the computer's key** (reinstalled, or restored from a backup): it can't seal the new
  view, so at the change it unlinks that computer, which then says so and offers a new code.
- **A computer linked after a change** gets no earlier logs. Money from before shows without names or
  memos, as for a member who just joined.

## When the vault changes servers

The phone sends `Moved` through the old mailbox and grants on the new server, to the computers whose key
it kept; it unlinks any other reader the server lists. The computer follows on a tap, after the new log
shows the switch. The notice stays in the old mailbox, so an app closed before it saved the new view
follows again.

## Restore, unlink, idle

- Grants live on the server only. A restored phone doesn't know its computers: they show as "a computer
  you didn't link" until unlinked or linked again. A server restored from a member's copy has no
  grants: `NotLinkedHere`, and the computer keeps what it has.
- Unlink revokes the computer in the current mailbox and in every earlier one, so it also works on a
  computer that hasn't followed yet. An earlier server that no longer answers doesn't block the unlink;
  that mailbox then still answers the computer if it comes back. The computer can unlink itself, in every
  mailbox its server lists for it and in those it followed from. 90 days unseen ends a grant.
- Removing the vault from the phone first unlinks the computers linked from that phone. Without a
  connection they stay linked and read on: the phone says so and asks again before it removes the vault.
- Unlink doesn't change the log key: a computer that kept it can read what a server hands it until the
  next change of members.
- A link left open (the app closed before the words) ends at the next launch, also when the vault changed
  members in between. When the vault moves servers, telling the computers unlinks it on the old one.

## Formats

- `VIEW_MATERIAL` 3: adds `before`. Version 2 isn't read; no release wrote it.
- `LINK_MESSAGE` stays 1: `NextVault` is appended and no release reads the format yet.
- `LINK_READER` 1: `link-readers/<reader>` in the phone's state directory, the computer's ML-KEM key,
  sealed with the phone's `FileKey`, written when the view is sent and deleted before an unlink. It is also
  the phone's own record of whom to take along: a member change or a server move tells and grants only
  computers with a kept key, and unlinks any other reader the server lists.
- The server changes in one place: a reader may read the members' notes (`/v1/notes/read`), or it couldn't
  notice hidden entries as a phone does. A note holds the log's length, its hash and a time, less than the
  log the reader already reads. Leaving one stays for members. Granting needed nothing new: the next vault's
  mailbox is an ordinary one.

## Seen as an attacker

| Attempt | What stops it |
|---|---|
| Server swaps the code's phone, or a second phone answers | MAC under the code's secret, `Contested`, four words with the computer's nonce |
| Stolen code used by another computer | The view is sealed to the ML-KEM key hashed in the code |
| Server replays the linking material, or change A's view after change B | Material is read only while linking; `NextVault` is bound to the old vault, label, phone and computer, and must match a change in that log |
| Another member, or the server, sends a next view | `link::read` takes the pinned owner only, signature and seq checked |
| Owner's phone sends a view of some other vault | The old log must name that description and key hash with k signatures behind the move |
| Server hides entries | Same exposure as a phone: the copy catches rollback, the members' notes name entries it wasn't shown or go silent, the chain still shows money leaving; no act depends on it |
| Zcash server lies about the change being mined | It can stop the address and drafts, or allow a follow to a vault k members already signed for; no money moves |
| Zcash server tells a height far ahead | The computer's own line cuts it: nothing settles, no address for a vault that may have moved, no follow. The first server a new computer asks sets the line, as on a new phone |
| Server forgets an unlink, so the reader looks linked at the next change | The phone deleted that computer's key, so it gets no view and no grant. It can still serve that computer the old log, whose key the computer already has |
| Drafts sent after unlinking, or by an unknown computer | Revoke drops them; the phone reads only computers in its own record |
