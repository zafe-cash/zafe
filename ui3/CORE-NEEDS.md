# What the signer screens need from zafe-core

Each is a fact the screens would state but core does not hold. The app works without them; the
line it replaces is given.

1. **The spending policy on a join invite.** `JoinInvite` has the vault's name, k, n and the
   proposer, not the policy the new vault starts with. Join shows no rule card for a member change
   until it does.
2. **A lapsed change can't be put away, and nothing says why it lapsed.** `ChangeStatus::Lapsed`
   (approved, then cancelled by k signers or expired) now reaches the app as its own stage (bridge,
   this branch). Core still gives it an action and it can be approved again, but `can_take_back` is
   only true while gathering or formed, so a lapsed change stays on the Signers tab for good. The
   page says "Its approval was cancelled or ran out of time" because the view doesn't say which.
3. **The last day of a room invite.** The proposer's page would say "The invite works until <day>".
   Not in `ChangeView`.
4. **The move date before approval.** `sends_at` exists only once the change is approved. Before
   that the page says "at once" or "after the policy's wait" from the policy alone (see 11).
5. **The newcomer after `join_ready`.** Nothing tells its phone whether the signers approved,
   cancelled or let the change lapse until the new vault's log has entries. Its Home shows the new
   vault as if it worked (New payment, Receive, the new address) before anyone approved; money sent
   there before a change that is then taken back is outside every signer's app. The app needs a
   "not a signer yet" fact, and an end state.
6. **Cancelled versus expired.** Both are `Lapsed`; the view doesn't say which, or who cancelled.
   (`MemberChangeStage::CalledOff` in the bridge is never produced.)
7. **What is in the way, as typed items.** A refused change carries payment ids in the error's
   message (`PaymentsInTheWay`). The screen binds to a list of typed items
   (`InTheWayItem(kind, id)`, `zafe_error_copy.dart`), today only `payment`. When core names coins
   or money at an earlier address too, the bridge should return, per item: its kind, its id, its
   amount and the block from which the change may go ahead. Until then the amount is read from the
   payment list and "about 13 minutes" is fixed copy.
8. **Done in the bridge, no core change:** the invite again on any signer's phone
   (`member_change_invite`, from `Desk::invite`).
9. **The newcomer's own name.** `join_step` takes no name, so the others see a short key until they
   label it.
10. **A preview before proposing.** Whether a plan would be refused (something in the way), would
    strand money, or would need every signer for every payment is known only after Propose and
    unlock. The plan screen repeats two of core's rules to warn early (`stays < old k`, and
    `k == n` unless the vault was already so); a `preview_member_change(leaving, joining, threshold)`
    returning `everyone_must_approve`, `late_coins_can_follow`, `stuck_if_approved` and the items in
    the way would replace both.
11. **The move's wait as a fact.** Before approval the page says "after the policy's wait" or "at
    once" from the policy alone, with no number. A `moves_after_blocks` (or the date if approved
    today) in `ChangeView` would let it say when.
12. **Late money: whether a move is already asked.** `late_coins` gives the amount and who can sign;
    after a signer taps "Move it here" the row reads the same until the money has moved. The app
    opens the payment that was made; a `move_payment` id on the row would let it say "Waiting for 1
    more signer".
13. **Dismissing a stranger.** Only the proposer can, and only before the change names the joiner.
    Another signer who finds the words differ can only refuse to approve and tell the proposer.
    If that is intended, nothing is needed; the screens say so.
14. **Which words the newcomer confirms.** `join_step` checks only the proposer's pair. The
    newcomer's screen shows every signer's pair so each can compare, but its one button confirms
    the proposer's only.
15. **Words after the vault has formed.** The newcomer's half of each pair runs only inside
    `join_step`. The app now keeps calling it (empty words) from Home every 5 s while the new vault
    holds nothing, and shows the pairs on a "Safety words" screen, so a signer who compares late
    still can while the newcomer's app is open. Unverified on a device. Core could say who has not
    compared yet (for the proposer's and the newcomer's screens) and whether calling `join_step`
    after `Formed` is meant to be supported.
16. **A lapsed change with a newcomer can't be approved again.** `changes_of` reads room candidates
    only while gathering or formed, so in `Lapsed` every joiner reads `confirmed_by_me = false` and
    the action is `WaitForJoiners`. The page then says "To go ahead, propose it again."
17. **Whether the switch is possible yet.** `Follow` is the action as soon as the change is done, but
    `follow_member_change` answers nothing until the move is 30 blocks deep. The app offers the
    button and says "Not yet" after unlock. A `can_follow` flag (or the height) would fix it.
18. **The invited-seat count.** Before a change forms, `joiners` lists every room candidate. The
    headline takes the count from `new_members - staying`; a `joining` field would be plainer.
19. **Refusals that mean "propose again".** `PolicyChanged`, `ChangeTakenBack`, `UnknownChange` and
    `Change(..)` now map to one bridge kind (`ProposeChangeAgain`) with one line of copy. Other core
    refusal text still reaches the phone with "member" and an 8-hex key
    (`membersChanging`, `wordsNotConfirmed`, `tooFewOldKeys`, ...): the bridge should carry the key
    as data so the app can word it.
20. **In the way: mined but not yet deep.** `in_the_way` also lists payments already paid but not 30
    blocks deep; for those the only way out is to wait. The item needs its state (see 7).
21. **Late money this phone can't sign for.** `move_late_coins` answers `TooFewOldKeys` when this
    phone holds no key of the old vault, even when enough holders exist. The app hides the card for
    a vault it joined by a change invite; a `can_sign` on `LateCoinsInfo` would be exact.
22. **Rival changes after one is decided.** `change_view` still returns `Approve`, `CompareWords` or
    `SaveAndBackUp` for a second open change once another is approved or done, and core then
    refuses. The bridge now sets those actions to `Nothing` (`member_changes`); core should.
23. **A policy change in the way of proposing.** `PolicyChanged` is returned both for "this change
    was proposed under another policy" and for "a policy change is scheduled, nothing can be
    proposed yet". The plan screen says to try again once the policy has changed; two errors (or the
    start date) would let it say which.
24. **`Approve` when this phone lacks the saved new vault.** The action comes from the logged ready
    list; `may_change` also needs the material on this phone (`SaveFirst`). The app now saves and
    backs up, then approves, when it gets that refusal; the action could say `SaveAndBackUp`.
