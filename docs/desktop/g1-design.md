# G1: a computer commits only in the approval that seals a round

Status 2026-12-07: **v2, a proposal for review; no code.** The user required G1 before any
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

**Phone change (local, no replay change; ships in a phone release before desktop):**
`needs_reapproval` also fires when a member holding no commitments and no shares has approved
(intent) and that member is in no covered one-tap group. The phone then adds interactive
commitments in the background, as it does today once one-tap is blocked (its approval already
stands). Phones keep interactive nonces on Android-excluded storage, as today.

Older phones don't do this: the payment waits for a one-tap group or a tap ("Approve again"), a
stall, never a reuse.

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
6. `save_copy` (errors), sign the share, zeroize the nonce, keep the share as `.own`, then lead:
   `request_signatures` for that round.

Nothing in the nonce store is ever written. `Member::sign`'s pin (R2) isn't needed: the nonce
signs once, in step 6, for the package fixed in step 2.

## 4. Two computers

Two computers both waiting would never commit. Rule: when every approver who could seal with
this computer is itself intent-only, the one with the lowest identifier commits first, with a
stored nonce. That member keeps case 1 of §4 for that payment. Devices can't tell computers
from the log; "intent-only" is what they see, and a phone in intent mode (§2, old app) is
treated the same.

## 5. Rules that stay as they are

- Reject after release: a computer's share is released in step 6; `reject` refuses after
  (`AlreadySigned`), and before step 4 it has nothing to take.
- Possibly signed, holds, `spend_watch`, `still_sendable`: unchanged (the approval is a normal
  vote).
- A co-signer who re-votes just before each seal: each conflict restarts at step 1; a round the
  co-signer ended is charged to it (`ended_by`), as today.

## 6. Decisions for the user

1. **v2 instead of the recorded "`VAULT_EVENT` 13".** Trade-off: no replay change and no gate,
   but a computer never signs one-tap, must be online (tray) when a round can seal, and needs
   the §2 phone change shipped first.
2. **Before phones have the §2 change**, a computer still works but its payments may wait for a
   tap. Accept, or hold the desktop release until that phone release is out (recommended: hold;
   it is a normal app update, not a gate).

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
