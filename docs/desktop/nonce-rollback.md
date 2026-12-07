# One nonce, one package: signing on a computer that can be rolled back

Status 2026-12-07: R1 to R4 are built (local rules, no event version). The user approved them,
and the extra tap in the 2-of-3 case of §5, on 2026-12-07; G1 follows in a separate, gated
change. In `crates/zafe-core/tests/nonce_rollback.rs` both constants are `true`; the two
residual tests still show three packages, as §4 says. Where the build settles what this design
left open:

- **Where R3 records a replaced copy.** `follow_relay` and the relay-move switch run without the
  app's state directory, so they write `<vault id>.retired.bin` (`RETIRED_NONCES` 1) beside the
  log copy before replacing it. Every signing path takes the listed nonces first, pool nonces a
  dropped proposal took are forgotten, and the next `top_up_pool` logs `PoolReset` (the same
  effect as the `POOL_RESET` marker).
- **Automatic approvals** (the sender stepping out, `refresh_dead_rounds`) replace only a nonce
  this device still holds, and only after the vote checks pass; if the nonce was taken meanwhile
  they stop. A member who already signed, or lost its nonces, gets `needs_reapproval` as before.
  How many approvals count is capped per member, and whoever ends a round pays (§5). An approval
  whose post failed is posted again.
- **The extra tap of §5** reaches the UI as `ProposalInfo.can_approve_again`: this member's round
  is sealed and still holds its nonces, and its new approval would seal another round now. The
  tap calls `approve_proposal(.., again: true)`; a plain approve never ends a live round.
- **Stepping out for a silent member** happens before a request only when the new approval would
  seal another round at once. Otherwise the sender asks the round, silent member included.
- **Joining.** A counted approval joins the earliest round that isn't sealed, even a dead one;
  its member then approves again automatically.

## 1. The problem

A FROST signer creates a nonce pair `(d, e)` when it approves, publishes the commitments, and later
signs one signing package with it. Its share is `z = d + e·ρ + λ·c·(s + α)`
([research §1.3](research-multidevice.md#13-raw-state-copy-the-funds-risk-path)). The binding
factor `ρ` hashes the verifying key, the message and every commitment (frost-core 3.0.0
`lib.rs:413-445`), so two different packages never share `ρ`:

- **Two packages** signed with one nonce pair break the goal of this design. The share is still
  hidden, because two equations can't fix three unknowns.
- **Three packages** give three equations in `d`, `e`, `s`: whoever holds them computes the share.

Today a member deletes its nonce before a share leaves (`FileNonceStore::take`, `Member::sign`,
`node::respond`, `node::sign_own_shares`). Restoring a disk image or VM snapshot brings the deleted
nonce back, and each restored copy runs honestly and signs whatever package it is shown. Phones
don't hit this, because Android keeps the nonce directory out of backups. Computers have no such
exclusion, and iOS doesn't have it yet either.

The package a stored nonce signs can vary in three ways:

- **(a) A co-signer re-votes.** `VaultState` keeps only each member's latest approval
  (`vault.rs:756`), and `check_request_logged` (`node.rs:3722`) accepts a request only if it
  uses the latest one. A co-signer who logs new commitments between requests gets one more package
  for each restored copy. Test: `a_cosigner_revote_gives_each_restored_copy_another_package`.
- **(b) The sender picks the signers.** With more than t approvals, `request_signatures` chooses
  them (`order_signers`, `node.rs:3338`: itself, then members not marked silent, then by
  identifier) and swaps out a signer it can't reach (`undeliverable`, `node.rs:3553`). Test:
  `a_leader_can_hand_a_restored_copy_another_signer_set`.
- **(c) The server forks the log.** A copy only checks that the server still holds its own last
  entry (`log_cache`). A server run by a co-signer, or working with one, can show each restored
  copy a different continuation. This hits interactive nonces (tests
  `an_image_taken_before_the_round_closes_signs_once_per_forked_server`,
  `a_sealer_image_on_a_forked_server_signs_a_second_package`) and pool nonces, whose assignment
  to a proposal is a replay of the log (`assign_commitments`, `vault.rs:1262`; test
  `a_pool_image_taken_before_the_payment_signs_once_per_forked_server`).

None of this needs a bug in an honest member's app, only storage that goes back in time.

## 2. The rules

Each rule is **local now** (checked by the signer, never in replay, so no event version and no
gate across members) or **gated later** (changes the log, needs every member updated).

### R1. Rounds: the log decides the package (local now)

For a proposal and PCZT hash, walk the approvals in log order. An approval counts if replay
accepted it, it carries commitments, every commitment parses, there is one per spend to sign, and
this author hasn't logged the same commitments before. Each counted approval joins the earliest round
that is still open and doesn't contain its author yet; if there is none, it opens a new round. A
round with t members is **sealed**. Its package is those members, their counted commitments and the
sighash. A log prefix fixes it, and no later entry can change it.

- **The signer** answers a request only if it is exactly the package of the sealed round that holds
  its own commitments, the proposal is Approved, and every member of that round still approves.
  This replaces "every signer's commitments are its latest logged vote's".
- **The sender** asks for sealed rounds in log order and never builds any other request.
- **A round is dead in the log** once one of its members logs a later approval or a rejection, or
  loses its seat (a member approves again only without nonces for the earlier commitments, and a
  seat switch drops the old key's commitments, `vault.rs:1218`). Dead rounds are only a liveness
  matter. Safety never depends on ending a round, because a nonce signs its own round or nothing.

One-tap votes carry no commitments, so they never join a round, and neither do junk commitments. If nobody re-voted, round 1
is the first t approvers with their only commitments, which is what today's latest-vote check
accepts. That matters for shipped apps (§6).

Every copy that sees the same log gets the same package. That closes (a) and (b) whenever the server
is honest.

### R2. A nonce that seals its round is pinned (local now)

If a member's approval would seal the earliest open round (t − 1 others already logged), it knows
the whole package before it creates the nonce. It writes the package hash into the nonce file
(`NONCES` 3). `Member::sign` refuses any other package, even one that is a valid round on the log
it sees then. If the approval lands in a later round (another approval got in first, or a fork put
one there), the nonce is dead and the member approves again. The pin rolls back with the nonce, so
every copy agrees. Without it, a forking server can put an honest member's approval ahead of the
sealer's reposted one (`approve_loaded` reposts unlogged commitments at whatever position the
server offers, `node.rs:2913`). The sealer's commitments then land in a second round, and the
attacker fills it.

R3 already stops this once the sealer's approval is in its saved log copy: the fork contradicts
the copy, and loading it fails with `RelayForked`. R2 covers the gap before that save. The image
was taken after the nonce file was written and before the copy recorded the approval, for
example because the append's answer never came back. Test:
`a_sealer_image_on_a_forked_server_signs_a_second_package` checks both halves.

### R3. The log copy is the pin for everyone else (local now)

Once a device has saved a log copy in which a nonce's round is sealed, or in which the proposal
that took a pool commitment appears, every later image carries that copy. The copy grows only, and
a server must extend it (`RelayRolledBack`, `RelayForked`). R1 then gives the same package on any
server. A separate pin written when a pool commitment is assigned would add nothing over the saved
copy, and neither helps an image taken before the proposal existed (§4, case 2).

This holds only if the copy and the nonces come back from the same moment. The app keeps the copy
in `<support>/log` and the nonces in `<support>/vaults/<id>/signing` (`zafe_paths.dart`). A
file-level restore that brings back nonces next to an older copy, or none, lets a forking server
start from that older tip. So the copy must follow the same storage and backup policy as
`signing/` ([desktop blocker 1](../desktop.md#launch-blockers-any-build-that-holds-a-seat)).

Two more gaps today:

- `save_copy` (`node.rs:1441`) only prints when the write fails. A share must leave only after the
  copy that fixes its package is on disk.
- A copy can be replaced. The only callers of `LogCache::replace` are `follow_relay` (after a
  dialog, `node.rs:1810`) and a relay-move switch (`relay_move.rs:525`) that drops
  entries `droppable` calls intent (`relay_move.rs:547` counts a vote without shares as intent,
  which includes interactive approvals). Replacing the copy must retire every unreleased
  interactive nonce of a proposal whose votes were dropped, and set the `POOL_RESET` marker when a
  dropped entry was a `Proposal` or `Commitments`. A history that drops entries is evidence of a
  fork or a rollback. (`install_log_copy` only extends a copy, through `LogCache::write`.)

### R4. Hedged nonces (local now)

A VM snapshot that includes memory may also replay the random number generator, if nothing
reseeds it after the restore (see "Not verified"). frost-core derives a nonce as
`H3(random || share)` (`round1.rs:49-56`, `77-90`). Feed it random bytes that also hash the
context: vault id, proposal, PCZT hash, the log head the device sees, and the spend index. Pool
batches hash the log head and the position in the batch. Two copies that replay the same
randomness but see different logs then get different nonces. A copy that sees the same log gets the same nonce and pin, so it
signs the same share. This reduces a memory snapshot to the disk-image case.

### Gated later, not proposed for this release

- **G1** (both drafts rejected for parity, [g1-design.md](g1-design.md)). Replaced by **anchored
  nonces** ([rollback-parity.md](rollback-parity.md)): a computer's nonces are usable only while
  a TPM counter (or, as a fallback, process memory) shows nothing was restored. A
  computer that approves names the other signers' published pool commitments in its vote and signs
  at once with a fresh nonce it never stores. Replay marks the named commitments as taken. The
  computer then holds no nonce at all, so its residual disappears, except when the signing set
  needs two computers, because one of them has to commit first. Phones' pool nonces keep the pool
  residual, but phones aren't rolled back.
- **G2. A hardware counter** bound to each nonce use, such as a TPM NV counter. It would close disk
  images but not a VM whose virtual TPM is snapshotted with it. Platform support is unchecked (see
  "Not verified").

### Considered and rejected

- **"First approval forever" per member.** A member who approves again after a failed round could
  never join another round. A 2-of-2 would deadlock after one lost phone.
- **One deterministic fallback package per nonce.** It allows two packages per nonce by design.
  The fallback comes from the log too, so a fork moves it. If a copy may sign both packages with
  one nonce, the original and one restored copy already reach four, more than enough to leak.
- **No one-tap pool on computers.** It trades a residual that needs three taps (§4, case 2) for one
  that needs none (case 1). Neither is clearly smaller.

## 3. Coverage

| Source | Honest server | Forking server (run by or with a co-signer) |
|---|---|---|
| (a) co-signer re-votes | closed by R1 | closed by R1 + R3 once this device saw the round sealed; open before (§4) |
| (b) sender picks signers | closed by R1 | as (a) |
| (c) interactive, this member sealed the round | n/a | closed by R2 |
| (c) interactive, this member approved earlier | n/a | open until this device saw the round sealed (R3) |
| (c) one-tap pool | closed today (assignment is a replay) | closed once this device saw the proposal (R3); open before |
| Memory snapshot replays randomness | reduced to the rows above by R4 | same |

## 4. What remains, in plain words

After R1 to R4, a member's key share on a computer is exposed only if **all** of these happen:

1. **The server lies on purpose.** A co-signer runs the vault's server, or works with whoever does,
   and shows different copies of the member's computer different histories. An honest server is
   enough to stop it.
2. **The computer is restored twice.** It goes back, as a whole and from one moment, to the same
   earlier disk image or VM snapshot at least twice, so three copies run and each one reaches the server. One copy alone gives the
   co-signer nothing. A second copy breaks the "one package" goal, but the share stays hidden. A
   third copy reveals it.
3. **The image was taken at the wrong moment**, in one of two ways:
   - **Case 1, approval waiting:** after the member approved a payment on that computer and before
     that computer saw the other approvals that complete its round. If the computer's approval was
     the one that completed the round, there is no exposure. The restored copies answer the
     co-signer automatically, with no tap.
   - **Case 2, one-tap:** at any time before the payment existed. The member then has to approve a
     payment on each of the three copies. The co-signer can make the three payments look the same.

If that happens, the co-signer learns the member's share. In a 2-of-n vault it can then spend
alone. In a vault that needs three or more approvals it still needs others. The same exposure
applies to iOS phones until their nonce directory is excluded from backups.

## 5. Liveness cost

"Approve again" means a new set of commitments for the same payment. It is automatic when the app
already holds this member's approval and only the nonces change. It costs a tap when the app has to
ask. The automatic kind happens at most twice per proposal; after that the app asks. Otherwise a
co-signer who re-votes in a loop would make an honest app append in a loop and spend its share of
the log (`quota::author_log_cap`).

| Scenario | Today | With R1 to R4 |
|---|---|---|
| 2-of-2, both answer | one round | unchanged |
| 2-of-2, one phone restored after approving | the restored member approves again; the sender pairs it with the other's logged commitments | the same tap. Round 1 is dead in the log after that later approval, so the other member approves again automatically, either as the sender stepping out or from its background check. No deadlock: two fresh approvals always seal a round. |
| 2-of-3, three approved, a round-1 member silent | if already marked silent, skipped at once; otherwise a timeout, then Start over and a fresh approval from the unfinished round | if the sender is in round 1, it steps out (drops its unreleased nonce, approves again: one log entry, no tap) and seals round 2 with the third approver. If the sender is the third approver, a round-1 member approves again: **one tap more** than today when the silent member was already known |
| 2-of-3, the server won't deliver to a round-1 member | rebuilt with the third approver at once | the sender steps out as above; if it isn't in round 1, a tap |
| Two computers in one round | n/a | no extra cost. The later one seals and is pinned; the earlier one is case 1 of §4 |
| One-tap blocked, interactive fallback | members with shares add commitments (`needs_reapproval`) | unchanged; they form round 1 in log order. A 2-of-2 always ends with both in one round |

Stepping out is safe because dropping a nonce that never signed leaks nothing. A sender's own share
lives only in `.own` until the signature is aggregated.

**A co-signer who votes again in a loop can't veto a payment.** Without a limit, a malicious member
could vote again each time an honest member opens a round, so every sealed round would hold the
malicious member, who never signs. A plain cap per member isn't enough: the attacker would spend
its own approvals ending one honest member's rounds until that member's cap ran out too. So
**whoever ends a round pays for it.** Replay records who ended each round (`Round.ended_by`). An
approval counts against its author's cap unless the author's round was ended by someone else; that
re-approval is free. Past the cap an approval is logged but neither joins nor ends a round. The
attacker's moves are therefore bounded by its own cap, and an attacker is live in at most one round
at a time (its own later vote ends the earlier one).

**A silent member never ends a round, so leaving one costs the member who leaves.** To keep that
cost from draining an honest member before another approval arrives, a charged approval again
(Start over, Approve again, a step-out) is made only when it seals a round at once or when every
other member is already in the round being left (the 2-of-2 shape). Otherwise the app says to wait
for another approval and keeps the budget; `can_approve_again` and `needs_reapproval` follow the
same rule (`ProposalState::may_approve_again`). Once another member approves, the waiting member's
approval seals with it (tests `start_over_against_a_silent_member_waits_instead_of_spending_approvals`,
`start_over_in_a_2_of_2_steps_out_and_the_other_member_follows`, `a_co_signer_ending_one_members_rounds_cant_veto_a_2_of_3`,
`..._3_of_5`, `a_co_signer_voting_again_in_a_loop_cant_veto_a_payment`).

**The cap is t + 2 per member and proposal** (`approval_cap`). A member's own charged approvals are
its first one, one after a restore, and one step-out for each round it can't complete; a round
can't complete when a member is silent or the server won't deliver to it. With one attacker and
one silent member, a member of a t-of-n vault may need to leave up to t rounds. Its first approval
plus a restore plus those step-outs is about t + 2. So a 3-of-5 or 5-of-7 with one silent member
and one attacker still completes. Every free approval answers a charged one, so the log stays
bounded by about (t + 2) × n approvals per proposal.

**Honest 2-of-2 worst case:** B restores and approves again (B: 2), A's re-approval is free. Then
a send fails and the sender presses Start over twice; each step-out costs the sender one and
makes the other's re-approval free (sender: 3 or 4 of 4). A third Start over still fits; after
that the member is capped and the payment is proposed again. That is acceptable: four failed
rounds of the same payment mean something is wrong with a device or the server.

## 6. Shipped apps and version transitions

- **No replay change, no `VAULT_EVENT` bump.** Rounds are computed from the replayed log on the
  device that signs or sends. `NONCES` 3 is a local file format, shared with the device-secret
  change ([research §3.1 A.2](research-multidevice.md#a-storage-on-a-computer-launch-blockers)):
  one bump for both. Version 2 files still read, without a pin.
- **New sender, shipped signer.** A shipped app checks "latest logged vote". A round request
  passes unless a round member re-voted since, and then that member's old nonces are gone anyway.
  No new stall.
- **Shipped sender, new signer.** With exactly t approvals and no re-votes, the shipped sender asks
  for round 1. With more approvals it may pick another set, and the new signer refuses: a stall,
  never a leak. It ends when that person updates, or when a member on the new app presses Send.
  In a 2-of-2 where the shipped app's owner sends after a restore, each Start over makes the
  shipped app approve again, and its request keeps landing one round behind. The new-app member
  finishes that payment by sending it while the other waits.
- **New member restores, shipped member holds round 1.** In a 2-of-2, A (new app) restores and
  approves again, which ends round {A1, B1}. B (shipped app) still holds B1's nonces, so its app
  never offers to approve again, and the new app refuses to pair A's new approval with B1, which
  would reopen the attack. This stall ends when B updates, or when B's send fails and B presses
  Start over (its next approval joins A's round). The rule is not weakened to fix it.
- **Phones.** The rules ship to phones in the same release, since the code is shared. Android gains
  nothing it needed. iOS gains cover for its missing backup exclusion.

## 7. Code changes

| File | Function | Change |
|---|---|---|
| `vault.rs` | `ProposalState`, `apply_versioned` (`Vote`) | record counted approvals in log order and build rounds; derived state only, no change to which entries are accepted. `round_of(commitments)`, `round_dead(round)` |
| `node.rs` | `check_request_logged` → `check_request_canonical` | request = the sealed round holding this member's commitments; proposal Approved; every round member still approves. Used by `respond` and `sign_own_shares` |
| `node.rs` | `request_signatures` | rounds in log order instead of `order_signers`; step out when the sender is in a round that can't complete. Takes the nonce store: callers in `app/rust/src/api/proposals.rs` (send flow) and `zafe-cli` change |
| `node.rs` | `approve_loaded` | pin when sealing (R2); allow approving again when this member's round is dead in the log (drop the unreleased nonce first); hedged randomness (R4) |
| `node.rs` | new `refresh_dead_rounds` | approve again for every proposal whose round holding this member's commitments is dead and whose approval stands, at most twice per proposal; the bridge's background check calls it next to `respond` (it needs a `ChainView` for `check_vote`) |
| `node.rs` | `save_copy`, `load_state` | return the write result; signing paths refuse when a configured copy couldn't be saved (R3) |
| `node.rs`, `node/relay_move.rs` | `follow_relay`, the switch that uses `droppable` | retire nonces of proposals with dropped votes; set `POOL_RESET` when a dropped entry was a `Proposal` or `Commitments` (R3) |
| `session.rs` | `Member::approve`, `Member::sign`, `NonceStore` | pass and store the pin; `sign` refuses another package before taking the nonce |
| `nonce_store.rs` | `FileNonceStore` | `NONCES` 3 body: nonces + optional package hash; version 2 still reads |
| `signing.rs` | `commit` | hedged random input (R4) |
| `zafe-proto` `version.rs` | `NONCES` | 3 |
| `AGENTS.md` | Signing invariants | "latest logged vote" becomes the round rule; record `NONCES` 3 |
| tests | `proposal_rules.rs` | `a_leader_skips_a_signer_the_relay_wont_deliver_to` expects the step-out entry |

## 8. Tests

`crates/zafe-core/tests/nonce_rollback.rs` models a restore by copying a `FileNonceStore` (or
`FilePoolStore`) directory, and a forking server by serving `VACUUM INTO` copies of the relay
database. It signs through `sign_own_shares`, `respond` and `approve`, never `Member::sign`
alone. It compares shares and counts packages, and never combines shares from different packages.

| Test | Today | Flips with |
|---|---|---|
| `a_restored_copy_signs_the_canonical_package_to_the_same_share` | the restored copy's share equals the original's; the round aggregates into a valid signature | never (honest path) |
| `a_cosigner_revote_gives_each_restored_copy_another_package` | three copies sign three packages, and the canonical one is refused after the re-vote | `ROUNDS_ENFORCED`: one package, and the canonical one signs to the original share |
| `a_leader_can_hand_a_restored_copy_another_signer_set` | the restored copy answers a swapped set without a tap | `ROUNDS_ENFORCED`: refused, nonce kept |
| `a_sealer_image_on_a_forked_server_signs_a_second_package` | the sealer's image signs a second round on a fork | `SEALER_PINNED` |
| `an_image_taken_before_the_round_closes_signs_once_per_forked_server` | three packages | never: residual case 1 |
| `a_pool_image_taken_before_the_payment_signs_once_per_forked_server` | one pool commitment, three sighashes | never: residual case 2 (G1 would change it for computers) |

## 9. Decisions for the user

1. Accept the §4 residual for the desktop launch, or require G1, a gated release, first.
2. Take the extra tap in the 2-of-3 case of §5, or keep today's skipping of a known-silent signer
   (which is exactly what (b) exploits).

## Not verified

- Which kernels and hypervisors reseed the random number generator after a VM snapshot is
  restored. R4 doesn't depend on the answer.
- TPM NV counters from a desktop app on Windows and Linux, and whether macOS offers an app any
  hardware counter (G2).
