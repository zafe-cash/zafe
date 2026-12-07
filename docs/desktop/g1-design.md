# G1: the last signer commits and signs in one entry

Status 2026-12-07: **draft for review, no code.** G1 is required before any desktop release
([desktop.md](../desktop.md) "Decisions", [nonce-rollback.md](nonce-rollback.md) §2 "Gated
later"). This doc answers the questions a build needs; §9 lists what the user decides.

## 1. Idea

A nonce that is created, used and forgotten inside one step is never on disk, so no disk image
or snapshot can bring it back. G1 lets a member be **the last to commit** to a one-tap signing
group: when it approves, every other member's commitment for that group is already fixed by the
log, so it can build the whole signing package, create its nonce, sign and drop the nonce, and
put its commitment and share in one log entry.

A computer uses only this path. It keeps no one-tap pool and stores no nonce, so residual case 2
of [nonce-rollback.md §4](nonce-rollback.md#4-what-remains-in-plain-words) is gone for it. Case 1
(an interactive approval waiting) stays unless §7 is also built.

## 2. Slots in the one-tap assignment (replay, `VAULT_EVENT` 13)

Today `assign_commitments` (`vault.rs`) covers a group only if every member of it has enough
pool commitments left. From v13:

- A member whose pool has **nothing available** when the `Proposal` replays is a **slot member**
  for that proposal. It gets no commitment; its place in the group's package is empty.
- A group is covered if **at most one** of its members is a slot member and every other member
  has enough commitments (as today, counting what earlier covered groups of this proposal took).
- Commitments are taken in the same order as today. `Preprocessed` gains, per group, the slot
  member (if any) and, once filled, its commitments.
- A group with two or more slot members isn't covered. If no group is covered, the proposal falls
  back to interactive signing, as today.

Computers keep their pool empty: when G1 turns on (§8) a computer logs `PoolReset` and never
tops up. A phone whose pool ran out also becomes a slot member, which only helps liveness: it
can seal the same way.

Pool use per proposal: groups that today go uncovered (they hold a computer) now take the other
members' commitments. Still at most `MAX_PREPROCESSED_SUBSETS` groups per proposal; nothing
beyond the existing assignment is ever taken, so a computer can't drain anyone's pool by sealing.

## 3. The `Seal` event (appended variant, v13)

```
Seal { proposal, pczt_hash, groups: Vec<SealedGroup> }
SealedGroup { group: u16, commitments: Vec<Vec<u8>>, shares: Vec<Vec<u8>> }   // one per signing spend
```

Replay accepts a `Seal` only if all of these hold, else it goes to `ignored`:

1. The proposal is Open or Approved and `pczt_hash` matches.
2. Each `group` is covered, its slot member is the author, and the slot isn't filled yet (in this
   entry or before). Groups in one entry are distinct.
3. `commitments` and `shares` each have exactly `signing_spends` items, and every commitment
   parses. Replay doesn't verify shares (as today); a bad share fails aggregation and names its
   author (`InvalidShares`).
4. The author hasn't rejected, and holds no counted interactive approval (an interactive vote
   ends one-tap for that member, as `one_tap_blocked` assumes today).

Effect: each slot is filled, the author's shares join `ProposalState.shares`, the author counts
as approving (`approvals.insert(author, [])`), `possibly_signed` is set, and `ready_group` is
recomputed. A later `Seal` by the same author may fill its other slots; a later `Vote` from it
follows today's `VoteFinal` rule.

## 4. The sealer's nonce

The sealer calls `signing::commit_hedged` with the context: domain tag, vault id, proposal id,
PCZT hash, group, spend index, and **every other member's commitment for that spend**. It signs
with `Member::sign`-equivalent code on the package it just built, and the nonce is dropped
(zeroized) in the same call. Nothing about the nonce is written anywhere.

What the hedge buys: a VM snapshot that replays the random number generator gives a copy the same
nonce **only if** the whole package is the same, so the share is the same too. Any change to the
package (another group, another commitment, another PCZT) changes the nonce.

## 5. Phones that already approved

A phone that approves before the seal signs every group it can (as today) and skips filled-later
slots. When a slot in one of its groups is filled afterwards, the phone **adds shares** for that
group without a tap, because its approval of this PCZT already stands:

- v13 lets a `Vote { approve: true, commitments: [], shares }` follow an earlier vote with shares
  if every group in it is new for that author and its slot (if any) is filled.
- The phone takes the pool nonce (`PoolStore::take`, delete before share) as today, so a pool
  nonce signs at most once whatever the server shows.
- Runs where background checks already run: `list_proposals`, the bridge's background isolate,
  CLI `respond`. Background work acts only on an approval already given.

## 6. The rules that already exist, applied

- **Copy before a share leaves.** The package is fixed by the `Proposal` (assignment) plus the
  sealer's own commitment. The sealer saves its log copy holding the `Proposal` before it builds
  the `Seal` (`save_copy` errors), as `approve` does today.
- **Failed append.** The signed `Seal` bytes are kept before the append (like
  `PoolStore::keep_vote`) and reposted byte for byte. A restored copy that lost them seals again:
  same package and replayed RNG give the same share; otherwise a new nonce, used once. The
  sealer leaks nothing either way. Replay keeps only the first fill of a slot; on a forked
  server each phone still signs each pool nonce once.
- **Reject after release.** A `Seal` carries shares, so `node::reject` refuses (`AlreadySigned`).
- **Possibly signed** is set by the `Seal`, as by any vote with shares.
- **Two computers in every group** of the signer set: no group is covered for them; interactive
  fallback, where one of them holds a nonce (case 1).
- **Adversarial slot member.** Choosing a commitment after seeing the others' is the FROST
  preprocessing model (the binding factor hashes every commitment); pools already work this way.
  A member that never seals blocks only its own groups, as a member that never signs does today.

## 7. Optional: seal an interactive round (closes case 1)

The same idea for interactive signing: a computer posts its commitments **only in the approval
that seals a round** (t − 1 counted members already waiting), with its shares for that round's
package in the same entry. Until then its approval is only kept on the device as intent.
`check_request_canonical` already makes the package a function of the log (R1), so the share
can't be for any other package. Costs: the computer must be online when the round can seal (the
tray keeps it running), and two computers in one round still need one of them to commit first.
Not drafted further until the user decides (§9).

## 8. Gate and transition

- Replay applies §2, §3 and §5 under the highest version seen ≥ 13 (as v9 onward). A v12 app
  ignores v13-tagged entries: it sees no `Seal` and no proposals from v13 apps. A v12 phone that
  signs one-tap under the old assignment takes each nonce before signing, so a disagreement is a
  stall, never a reuse (the existing rule for assignment changes).
- A computer turns G1 on only when every current member has written a v13 event
  (`VaultState::member_versions`, as Move does for v10); each app announces once with
  `node::announce_version`.
- Core never refuses or falls back on a newer tag.

## 9. Decisions for the user

1. **Before every member is on v13**, may a computer hold a seat at all? (a) Yes, with today's
   residual (it publishes no pool and signs interactively, case 1); (b) no: joining, restoring or
   moving a seat to a computer waits until the vault is on v13.
2. **Build §7** (interactive seal, closes case 1 for computers) before launch, or ship G1 alone?

## 10. Tests (written first, failing on today's code)

- `a_computer_seal_leaves_no_nonce`: after a computer approves a one-tap payment, its nonce and
  pool stores are empty, and the payment aggregates.
- `a_restored_computer_reseals_without_a_second_package`: a computer image restored twice on
  forked servers produces at most one share per nonce (flips
  `a_pool_image_taken_before_the_payment_signs_once_per_forked_server` for computers).
- `a_phone_adds_shares_after_a_late_seal` and `a_phone_that_approved_first_signs_once`.
- `a_second_seal_of_a_slot_is_ignored`, `a_seal_by_a_non_slot_member_is_ignored`,
  `a_seal_after_reject_is_ignored`, `a_v12_replay_ignores_seals_and_stalls`.
- Replay determinism: every member's `VaultState` agrees across the transition.
