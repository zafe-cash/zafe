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
