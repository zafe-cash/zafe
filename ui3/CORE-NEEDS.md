# What the signer screens need from zafe-core

Core now gives the screens almost everything they asked for (a1c8ff98): typed blockers, a preview
before proposing, whether a new signer's seat is in effect and what the room says, whether the
switch is possible yet, called off as its own stage, putting an ended change away, the policy on a
join invite, the wait in seconds, the seat count, and late money's `can_sign` and `move_payment`.
The screens bind to those and nothing stands in for them any more.

Still open:

1. **The last day of a room invite.** The proposer's page would say "The invite works until <day>".
   Not in the bridge.
2. **The newcomer's own name.** Bound in the app; built 2026-12-25: `say_my_name` on the newcomer's phone once words can be
   compared (call it again until it returns the number of signers), `joiner_names` on the others'. Still a
   claim: show it with the short key. Before: `join_step` takes no name, so the others see a short key until they
   label it. The Join screen's "Your name" field is kept on the newcomer's phone only. Until core sends
   it, each signer is asked for a name right after the words match. A name core sends is a claim: the
   app shows it with the short key.
3. **Amounts before proposing.** `preview_member_change` says what would be stuck and what is in the
   way, not what would move or stay. The plan screen states no amounts.
5. **Which of the two the room said, and when.** `join_room_says.over` lists who said the change is
   over. The newcomer's screens show those keys; a reason (taken back, another change went ahead)
   would let them say more than "is over".
6. **A dishonest proposer can hand a newcomer a vault of their own** (documented in
   `docs/member-changes.md`, not built): the newcomer's phone would show that vault's address
   once its seat reads as in effect there. The app shows no address before then.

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

11. **A newcomer reads the vault's own move as money received.** Bound in the app; closed 2026-12-25: core knows the earlier
    addresses, so the move is never in `received_payments` (test in `tests/members.rs`). What is listed
    are payments to the earlier address; those below `seat_since_height` came before this seat. The app can
    drop its quiet first check. Before: Its wallet doesn't know the old
    address, so `received_payments` lists the move. The app records the first receipts of a vault
    joined by a change without telling them, so a real payment in that same first check is missed too.
    A flag on `ReceivedInfo` ("came from this vault's previous address") would close it.
13. **A push for what happens on the chain.** The server pushes log entries and messages only.
    Received, the last day of a wait, a confirmed cancel, sent and moved wait for the phone's own
    check. A phone that sees one first could post a content-free wake to the others; that needs a
    relay route.
14. **iPhones** have no background check, and the relay has no APNs sender, so closed iPhones hear
    nothing and send nothing.

15. **What an unapproved spend took.** Bound in the app; built 2026-12-25: `unapproved_spend_details`. `has_hidden_payees` means
    part went to shielded payees nobody can read; a payee without an address has an unknown script. Before: `UnapprovedSpendInfo` has only the txid and the block. The alert
    needs the amount that left (core's `overview.rs` already works out spent minus received for these
    movements), the time of the block, and the payees and their amounts when they can be read from the
    chain (public outputs that aren't the vault's). Say when a payee can't be read. The alert is laid
    out without them today and takes its time from `tx_chain_facts`.
16. **A limit on "Paid before".** Bound in the app; built 2026-12-25: `payments_before_member_changes`. The list comes from this
    phone's own copy of the old log and only holds mined payments. A newcomer or a phone without the old
    log gets `is_known: false` and an empty list: say "this phone doesn't know" there, never "First
    payment". Before: The app counts this from `list_proposals`. After a signer change the
    new vault's log starts empty, so known payees read as first payments again. The old vault's sent
    payments, or a list of paid addresses that follows the switch, would close it.

17. **Which payments are at the old address.** Bound in the app; built 2026-12-25: `ProposalInfo.is_at_the_old_address`. Before: `ProposalInfo` has no flag, so the app calls
    `payments_at_the_old_address` beside every `list_proposals`; the two can disagree for a moment, and
    when the second call fails the app keeps the last answer. A field on `ProposalInfo` would close it.
18. **The id in `propose_payment`'s refusal.** Bound in the app; built 2026-12-25: `ZafeError.blocking_payment`. Before: The quote carries `cancel_first`, but a proposal refused
    for the same reason says only `PaymentRefused` with a text. The app asks for the quote again to
    find out which payment it waits for.
19. **A cancel at the old address isn't seen by the quote.** Bound in the app; fixed 2026-12-25: quoting and proposing read the old
    log again and refuse with the payment's ID (`cancel_first`, `blocking_payment`) until the cancel is in a
    block. The app's own `waitingForOldCancel` is gone. Cancelling an old payment through the bridge also works
    without a sync before it. Before: `cancelling()` looks at the current
    vault's log only. After a switch, a payment being cancelled at the old address and a new one to
    the same payee can both go out. The app holds the new one back itself (`waitingForOldCancel` in
    `proposals_provider.dart`), from the stages of its last refresh, so a cancel
    asked since then is missed; core should refuse it.
20. **Dead variants.** Removed 2026-12-25. Before: `MemberChangeBlockerKind::EarlierMoney` and `MemberChangeBlockerState::MoveItFirst`
    are never produced. The app has no copy for them; they can go at the next bridge change.
21. **`spec.md` still allows proposing again at once** (corrected 2026-12-25) when nobody else approved the waiting payment.
    Core refuses until the cancel confirms, and the screens follow core.

22. **Details of a payment at the old address.** Bound in the app; built 2026-12-25: `review_proposal` reads their fee,
    change and wait from the old log. Before: `review_proposal` looks in the current vault only, so
    that page shows no fee and no locked money.

23. **"This phone won't sign this cancel."** When core doesn't trust a cancel, or can't sign it here, the page
    still says it waits for a phone. A field on `ProposalInfo` (can this phone's signature still come, and
    if not why) would let it say so. The app now says since when the cancel waits, after a day.
24. **When this phone started listening.** `ContactInfo` has no `since`, so a signer never heard from reads
    the same after an hour and after a month. The app says nothing for those.
25. **The two heights in `servers_disagree`.** Only in the message, so the app says that the servers
    disagree, not at which blocks.
26. **Which payment calls a change off.** `call_off_member_change` returns a payment, but neither
    `ProposalInfo` nor `MemberChangeInfo` says which change it stops. The change page can't say "1 of 2
    agreed, tell Ravi"; it opens the payment after the tap, and that page counts the approvals. An
    optional `called_off_by: {payment, approvals}` on `MemberChangeInfo` would do.

27. **Earlier payments that never reached the chain.** `history` has only what is on the chain, so a payment
    declined, expired or not sent before a change of signers has no row after it. A list of the earlier
    vaults' closed proposals would add them.
28. **The offline copy of earlier payments.** `payments::last_seen` returns the `Overview` only, so offline a
    payment cancelled before a change shows its fee and time, not its amount or payee. The kept earlier logs
    (or their proposals) would fill it.
29. **A move from an old address looks like a payment.** `Purpose::FromOld` is a normal open proposal, and
    `LateCoins` still lists the same money. The app hides the second one by its amount
    (`lateWithoutMove`); the proposal's ID on `LateCoinsInfo` for a move someone else started would be exact.

Landed and bound: money at an earlier address (warns with its amount, `approve_member_change_seeing`),
`CancelFirst`, payments at the old address, `seat_in_effect` and `is_done` (an empty vault's newcomer
relies on `is_done`, so the app takes either).

Notes for whoever changes the bridge:

- The plan screen proposes one leaver at a time (Replace, Remove) or one joiner (Add). Core takes
  lists; the screens have no way to pick two leavers.
- `put_member_change_away` refuses a done change. A signer who left removes the vault instead.
