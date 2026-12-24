# What the signer screens need from zafe-core

Core now gives the screens almost everything they asked for (a1c8ff98): typed blockers, a preview
before proposing, whether a new signer's seat is in effect and what the room says, whether the
switch is possible yet, called off as its own stage, putting an ended change away, the policy on a
join invite, the wait in seconds, the seat count, and late money's `can_sign` and `move_payment`.
The screens bind to those and nothing stands in for them any more.

Still open:

1. **The last day of a room invite.** The proposer's page would say "The invite works until <day>".
   Not in the bridge.
2. **The newcomer's own name.** Built 2026-12-25: `say_my_name` on the newcomer's phone once words can be
   compared (call it again until it returns the number of signers), `joiner_names` on the others'. Still a
   claim: show it with the short key. Before: `join_step` takes no name, so the others see a short key until they
   label it. The Join screen's "Your name" field is kept on the newcomer's phone only. Until core sends
   it, each signer is asked for a name right after the words match. A name core sends is a claim: the
   app shows it with the short key.
3. **Amounts before proposing.** `preview_member_change` says what would be stuck and what is in the
   way, not what would move or stay. The plan screen states no amounts.
4. **A seat in effect when no coin moved.** `seat_in_effect` reads the chain: a coin at the new
   address paid from the old one. A change of an empty vault moves nothing, so the app also takes
   `join_room_says.is_done` (as many old signers as the new k said done). If neither ever holds,
   the newcomer's phone says "Not a signer yet" for good.
5. **Which of the two the room said, and when.** `join_room_says.over` lists who said the change is
   over. The newcomer's screens show those keys; a reason (taken back, another change went ahead)
   would let them say more than "is over".
6. **A dishonest proposer can hand a newcomer a vault of their own** (documented in
   `docs/member-changes.md`, not built): the newcomer's phone would show that vault's address
   once its seat reads as in effect there. The app shows no address before then.

7. **Who may say a change is over or done (for the core review to check).** A fresh reviewer read
   `join::what_the_room_says` as counting notes from any room member, and anyone holding the invite
   can enter the room. The app therefore shows "over" only as that key's claim and never routes it
   to removing the vault; `is_done` still switches the newcomer's phone to a working vault.
8. **A newcomer who restored a backup.** The app asks `seat_in_effect` only for a vault it joined by
   a change invite (the stored invite says so). A restored backup has no invite, so that phone shows
   the vault as working at once. A flag in the material ("joined by a change, not yet in effect"),
   or `seat_in_effect` being right for every vault, would close it.

9. **The amount at the new address between the move and the switch.** Home shows the done change's
   `moving_zat` as "At the new address" (the coins the move took, before its fee). The exact
   balance of the new address, read before this phone switches, would be better.
10. **A record of the change in the new vault.** After the switch the new vault's log has no
    changes, so Activity and the "Signers changed" card on Home come from a note this phone writes
    when it switches (`PastChange`, secure store). The newcomer's phone and a restored phone have
    none. The new vault's description knows its previous one: a bridge call giving who left, who
    joined and when would let every phone show the row.

11. **A newcomer reads the vault's own move as money received.** Closed 2026-12-25: core knows the earlier
    addresses, so the move is never in `received_payments` (test in `tests/members.rs`). What is listed
    are payments to the earlier address; those below `seat_since_height` came before this seat. The app can
    drop its quiet first check. Before: Its wallet doesn't know the old
    address, so `received_payments` lists the move. The app records the first receipts of a vault
    joined by a change without telling them, so a real payment in that same first check is missed too.
    A flag on `ReceivedInfo` ("came from this vault's previous address") would close it.
12. **When a newcomer's seat is in effect** has no notification: it waits for the `seat_in_effect` fix.
13. **A push for what happens on the chain.** The server pushes log entries and messages only.
    Received, the last day of a wait, a confirmed cancel, sent and moved wait for the phone's own
    check. A phone that sees one first could post a content-free wake to the others; that needs a
    relay route.
14. **iPhones** have no background check, and the relay has no APNs sender, so closed iPhones hear
    nothing and send nothing.

15. **What an unapproved spend took.** Built 2026-12-25: `unapproved_spend_details`. `has_hidden_payees` means
    part went to shielded payees nobody can read; a payee without an address has an unknown script. Before: `UnapprovedSpendInfo` has only the txid and the block. The alert
    needs the amount that left (core's `overview.rs` already works out spent minus received for these
    movements), the time of the block, and the payees and their amounts when they can be read from the
    chain (public outputs that aren't the vault's). Say when a payee can't be read. The alert is laid
    out without them today and takes its time from `tx_chain_facts`.
16. **A limit on "Paid before".** Built 2026-12-25: `payments_before_member_changes`. The list comes from this
    phone's own copy of the old log and only holds mined payments. A newcomer or a phone without the old
    log gets `is_known: false` and an empty list: say "this phone doesn't know" there, never "First
    payment". Before: The app counts this from `list_proposals`. After a signer change the
    new vault's log starts empty, so known payees read as first payments again. The old vault's sent
    payments, or a list of paid addresses that follows the switch, would close it.

Coming from core (announced, not in this branch yet), and where each lands in the app:

- **Money at an old address no longer blocks; it warns with its amount, and approving asks again if
  the amount grew.** `blockerLine` (`change_model.dart`) drops the `moveItFirst` line, the amount
  joins `stayWarnings`, and `_approve` (`change_screens.dart`) repeats its confirm on the new
  refusal.
- **"Propose again" waits for the cancel (`CancelFirst`).** The closed-payment page in
  `payment_page_model.dart` says it can be proposed again once the cancel is through.
- **A payment still waiting at the old address after the switch** arrives as a waiting payment:
  Home and the payment page show it; nothing changes in the signer screens.
- **`seat_in_effect` and the room's `is_done` are being fixed.** Until then the app only warns
  ("The change of signers isn't done yet" on Home, a warning on Receive) and hides nothing:
  `kSeatGates` in `join_change_screen.dart` is false. Set it to true to hide New payment, the
  address and the signer actions again.

Notes for whoever changes the bridge:

- The plan screen proposes one leaver at a time (Replace, Remove) or one joiner (Add). Core takes
  lists; the screens have no way to pick two leavers.
- `put_member_change_away` refuses a done change. A signer who left removes the vault instead.
