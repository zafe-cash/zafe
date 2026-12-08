# G1: a computer commits only in the approval that seals a round

Status 2026-12-08: **rejected for parity.** The user requires a computer to get a phone's
guarantees, one-tap included; the chosen design is [rollback-parity.md](rollback-parity.md)
(anchored nonces). Kept for its reviews. Was: **v3, a proposal; no code.** v2 had a second independent review (§9); v3
folds in its fixes. The user required G1 before any
desktop release ([desktop.md](../desktop.md) "Decisions"). That decision named "`VAULT_EVENT` 13,
gated"; v2 needs no event version but changes what a computer can do (§6), so it waits for the
user's yes. v1 (slots in the one-tap assignment) is in §7 with the review that sank it.

## 1. Idea

A nonce that is created, used and forgotten inside one step is never on disk, so no disk image
or snapshot can bring it back. A computer therefore:

- **publishes no one-tap pool** (on turn-on it logs `PoolReset` and deletes every pool nonce it
  holds, assigned or not), and
- **commits only when its approval seals an interactive round**: the other t − 1 members'
  commitments are already in the log, so the package is fixed (R1). In one call it creates the
  nonce, appends the approval, saves the log copy, signs its share and drops the nonce.

Until it can seal, the computer's approval is **intent**: a logged approval with no commitments
and no shares, which today's replay already accepts (`Vote` arm, `approvals.insert(author, [])`).

Residual cases 1 and 2 of [nonce-rollback.md §4](nonce-rollback.md#4-what-remains-in-plain-words)
are gone for computers, except §4 (two computers).

## 2. Who commits first

A round needs t − 1 members with interactive commitments before a computer can seal it. Phones
that approved one-tap hold none, and today nothing makes them add them while some one-tap group
could still complete (`one_tap_blocked`). Example: 2-of-3, phone A approved one-tap, phone B is
away, computer C wants to approve. Without a change, the payment waits for B.

**Phone change (local rules only, no replay change; ships in a phone release first):**

- **Trigger: any intent vote** by another member (approve, no commitments, no shares). Honest
  apps cast no other empty vote (one-tap carries shares, interactive carries commitments), so
  the trigger doesn't depend on which groups are covered (an open proposal at turn-on, or one
  rekeyed by a seat move, still lists the computer in covered groups).
- **Then the phone adds interactive commitments without a tap**, through the background path
  (`to_refresh` / `refresh_due`, and the `needed` gate in `approve_loaded`, which today returns
  early for a member holding shares unless `again || one_tap_blocked()`). Its approval of this
  PCZT already stands; the new nonce is new, so no nonce signs twice. This amends the AGENTS
  rule that automatic approvals never follow a released share: **adding** commitments after
  one-tap shares, on another member's intent vote, is allowed; **replacing** a nonce after a
  released share still isn't.
- Phones keep interactive nonces where Android excludes them from backups. iOS must exclude its
  nonce directory before it ships (already required).

Older phones get no tap for this case (their `needs_reapproval` needs `one_tap_blocked`): the
payment waits for a one-tap group. A stall, never a reuse.

## 3. The seal step (computer, local)

Each attempt, inside one call:

1. Catch up and save the copy. If this approval wouldn't seal a live round now (R1: the earliest
   unsealed round lacking this member has t − 1 members, all still approving), stop: stay intent.
2. Build the canonical package of that round with this member added.
3. `commit_hedged` with context = the **full serialized package minus own commitment, the signer
   identifiers, the PCZT hash, the spend index** and the log head (finding 3 of §7: the
   current R4 context doesn't pin the signer set).
4. Append the approval (`Vote` with commitments). On `Conflict`: zeroize, go to 1. The generic
   `append_on` retry (same bytes after catch-up) and the "repost stored commitments" path
   (`approval_unlogged`) are **off** for this flow.
5. Lost answer: re-read the log a bounded number of times. If the entry is there, continue; if
   not, zeroize and stop (intent stays; the next check starts at 1). An orphan commitment that
   lands later makes a round with no nonce: it dies, and this member approves again (charged,
   `approval_cap`; past the cap, the app asks).
6. `save_copy` (errors), sign the step-2 package **in memory** (not through `sign_own_shares`,
   which reloads state and takes from the store), zeroize the nonce, keep the share as `.own`
   **with its request hash**, and send a `SharesMsg` for the canonical request to every round
   member (`read_shares` matches the request hash, not the leader). Then lead
   (`request_signatures`). `respond` answers a request for that round from `.own`, so a phone
   that pressed Send can still collect it.

**When sealing runs:** only while this member's latest vote is intent, or its round is dead.
Never while its own round is live (that would drain its `approval_cap`). If its round is sealed
but it holds neither nonce nor `.own` (an orphan that landed late, Start over, the
`InvalidShares` cleanup, a crash between 4 and 6), it logs an intent vote, which ends that round,
and starts again. The bridge's "Approve again" offer (`!nonces.contains && may_approve_again`)
is off on computers.

**Dead rounds:** replay puts an approval in the earliest unsealed round even when it is dead
(`count_approval`). If that is where this member's approval would land, it first fills it with a
throwaway commitment (nonce zeroized at once; a dead round never signs), then seals the next.

**Relay moves:** if `write_target` would switch to another relay's chain between step 1 and 4,
abort and start again.

**Off on computers:** `top_up_pool` (after keygen, `app/rust/src/api/vault.rs`, and on every
`list_proposals`), and every path into `approve_in_round` with a stored nonce (`approve`,
`approve_again`, the leader's step-out, `refresh_dead_rounds`). `finalize` must check that `.own`
belongs to the request it is aggregating.

Nothing in the nonce store is ever written. `Member::sign`'s pin (R2) isn't needed: the nonce
signs once, in step 6, for the package fixed in step 2.

## 4. Two computers

A computer **never commits first on its own.** Any co-signer can cast an intent vote, so an
automatic tie-break would let an attacker choose the moment a computer stores a nonce. When the
only members who could seal with it are intent-only (two computers, or a co-signer playing at
one), the payment waits, and the computer offers **Sign first on this computer**, a tap with
one line: the signing secret stays on this computer until the others sign. That tap is case 1
of [nonce-rollback.md §4](nonce-rollback.md#4-what-remains-in-plain-words), chosen by the
person.

## 5. Rules that stay as they are

- Reject after release: a computer's share is released in step 6; `reject` refuses after
  (`AlreadySigned`), and before step 4 it has nothing to take.
- Possibly signed, holds, `spend_watch`, `still_sendable`: unchanged (the approval is a normal
  vote). Intent counts toward Approved (`approvals.len()`), so `possibly_signed` latches and a
  cancel holds the notes until expiry plus margin even if no round ever sealed: over-cautious,
  not unsafe. The UI shows "ready to send" only for a sealed, live round.
- A co-signer who re-votes just before each seal: each conflict restarts at step 1; a round the
  co-signer ended is charged to it (`ended_by`), as today.

## 6. Decisions for the user

1. **v2 instead of the recorded "`VAULT_EVENT` 13".** Trade-off: no replay change and no gate,
   but a computer never signs one-tap, must be online (tray) when a round can seal, may ask
   for one tap when two computers (or a stalling co-signer) wait on each other (§4), and needs
   the §2 phone change shipped first.
2. **Release order (user, 2026-12-07): desktop waits until the phone release with the §2 change
   is out.** Decision 1 is being talked through; no G1 code until then.

## 7. Considered and rejected: v1, slots in the one-tap assignment

v1 gave a member with an empty pool a "slot" in each one-tap group; it filled the slot with a
`Seal` entry carrying its commitment and share, and phones signed the group afterwards. An
independent review found:

1. Phones held pool nonces from their approval until the `Seal`, and added shares with no tap:
   a restorable phone imaged in between signs a different package per forked `Seal`.
2. "Highest version seen" made v13 apps replay slots while v12 apps didn't: `Preprocessed`
   group indices diverge, so votes, status and reservations diverge, even in phone-only vaults.
3. The hedge context didn't bind signer identifiers; a copied commitment let one nonce sign two
   packages when the RNG is replayed.
4. A co-signer's `PoolReset` (or C(n, t) > 64) forces interactive signing anyway, so slots alone
   never met the threat model; this is why v2 is the interactive seal.
5. A late share add re-ran `count_approval` and ended the phone's live round.
6. A reject could be overridden by an automatic late add.
7. Gaps: slot definition with partial pools, seat-move rekeying, turn-on keeping assigned pool
   nonces, every function assuming complete groups, split seals, `check_vote` on the seal.

## 8. Tests (written first, failing on today's code)

- `a_sealing_computer_stores_no_nonce`: 2-of-3, two phones commit, the computer seals; its
  nonce and pool stores stay empty, and the payment aggregates.
- `a_restored_computer_on_forked_servers_signs_one_package_per_nonce`: images of a computer
  holding only intent, restored three times on forked servers, give three different nonces.
- `a_phone_adds_commitments_when_a_computer_waits` (the §2 example completes without B).
- `a_seal_conflict_restarts_and_never_reuses_a_nonce`, `a_lost_append_answer_drops_the_nonce`.
- `two_computers_lowest_commits_first`.
- `an_intent_vote_never_makes_a_computer_commit_first` (a co-signer's intent vote in a
  2-of-3 leaves the computer waiting, nonce store empty).
- `a_phone_leader_collects_a_sealing_computers_share`, `a_dead_round_is_filled_then_sealed`,
  `a_sealed_round_without_nonce_or_own_is_ended_by_intent`.

## 9. Second review (v2), folded into v3

Found sound: the computer's nonce signs only the step-2 package on every fork (`LogEntry::create`
binds index and head); a RAM snapshot after step 3 signs the same share; the hedge separates
packages; `SigningNonces` zeroizes on drop; reject after the seal refuses; replay is unchanged.
Fixed in v3: the tie-break (§4), the phone trigger and background path (§2), a phone leader
collecting the share (§3 step 6), dead rounds, orphan and crash states, relay-move aborts, the
paths that must be off on computers, and the "ready" display (§5).
