# What the signer screens need from zafe-core

Each is a fact the screens would state but core does not hold. The app works without them; the
line it replaces is given.

1. **The spending policy on a join invite.** `JoinInvite` has the vault's name, k, n and the
   proposer, not the policy the new vault starts with. Join shows no rule card for a member change
   until it does.
2. **A change that lapsed.** `ChangeStage` has `TakenBack` and `CalledOff`; a change whose invite or
   approvals ran out stays `Open` or `WaitingForJoiners`. The page can't say "Not finished in time".
3. **The last day of a room invite.** The proposer's page would say "The invite works until <day>".
   Not in `ChangeView`.
4. **The move date before the last approval.** `sends_at` is set once a set of payments exists. Before
   that the page says "at once" or "after the policy's wait" from the policy alone.
5. **What the newcomer's phone can know after `join_ready`.** Nothing tells it whether the signers
   approved, called the change off or let it lapse, until the new vault's log has entries. Its
   screen says "Waiting for the signers to approve" with no end state.
6. **Who called a change off.** `CalledOff` has no author in `ChangeView`.
7. **What is in the way, as typed items.** A refused change carries payment ids in the error's
   message (`PaymentsInTheWay`). The screen binds to a list of typed items
   (`InTheWayItem(kind, id)`, `zafe_error_copy.dart`), today only `payment`. When core names coins
   or money at an earlier address too, the bridge should return, per item: its kind, its id, its
   amount and the block from which the change may go ahead. Until then the amount is read from the
   payment list and "about 13 minutes" is fixed copy.
8. **The invite again, on any signer's phone.** `propose_member_change` returns the invite once; the
   proposer's phone keeps it in its secure store. A restored or second phone can't show it.
9. **The newcomer's own name.** `join_step` takes no name, so the others see a short key until they
   label it.
