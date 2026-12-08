# Rollback parity: one-tap signing on a computer, as safe as on a phone

Status 2026-12-07: **direction chosen by the user: anchored nonces; a computer in a VM offers only
the linked computer.** 2026-12-08: the **counter anchor ships at launch**, created by the
installer (one UAC prompt during install); the memory anchor is the fallback when there is no
TPM, the prompt is declined, or on macOS. Stages 1, 2 and the core of stage 4 are built (§6f);
nothing is wired into the bridge yet. Written after the user rejected
[G1 v3](g1-design.md) ("the computer only seals") because it gives a computer neither one-tap
nor a phone's liveness. Threat model and the rules already built (R1 to R4):
[nonce-rollback.md](nonce-rollback.md).

## 1. Summary

**What a phone's safety rests on.** Not cryptography. Android never copies the app's files into
a backup or a device transfer (`app/android/app/src/main/AndroidManifest.xml:11-13`,
`res/xml/data_extraction_rules.xml`), so a nonce that was used and deleted never comes back. A
rooted flash dump or an emulator snapshot would break a phone the same way a disk image breaks a
computer.

**No signing scheme can replace that** (§2). One-tap means the computer's commitment is
published before the payment exists. A restored copy has exactly the state the original had, so
it signs whatever payment it is shown with that same commitment. Every scheme we found either
needs something outside the restored image, or makes the commitment after the payment is known
(so the computer must be online after the proposal: that is v3), or only tolerates a fixed
number of reuses.

**Recommendation: anchored nonces.** Give the computer the property the phone has: a nonce
that no restore brings back. Same pool, same votes, same log events as a phone. Only where the
nonce lives changes:

- **Counter anchor (the launch path).** Nonces on disk in one encrypted store, usable only
  while a counter in the TPM matches it. A restore brings back the file but not the counter, so
  the app destroys the store. The pool survives restarts and sleep, as on a phone. The installer
  creates the counter with one UAC prompt; after that the app needs no admin rights (tested on
  an Intel laptop, §6a).
- **Memory anchor (fallback: no TPM, prompt declined, macOS).** Nonces live only in the
  running app's memory, sealed and wiped before sleep. Nothing on disk to restore.

A computer that starts without its nonces does what a restored phone does today: it logs
`PoolReset` and publishes a new pool.

**Parity.** With the counter anchor a computer is a phone: one-tap, the same liveness, the same
taps, a pool that survives sleep. The safety argument is the phone's: no restore can bring a
used nonce back into use.

**Where it falls short.** On the memory fallback the pool dies on sleep and quit, so a laptop
that slept since a payment was proposed approves interactively for it (no extra tap with the
§4.5 phone rule, but the payment waits for a phone). A virtual machine can roll back its
memory and its virtual TPM together, so a computer in a VM holds no seat: it offers the linked
computer (§4.4).

**What it costs.** No event version, no replay change, no gate. Phones change in one background
rule. An anchored store, a TPM backend per OS, an installer step, the memory fallback, VM
detection.

## 2. Why a signing scheme alone can't do it

Take the hardest case: a 2-of-2, the co-signer runs the relay, the computer is restored from one
image three times. There is no honest witness.

1. One-tap needs the computer's commitment in the log **before** the proposal, so that any
   member can sign at its tap.
2. Other members compute the group commitment from published points by group operations. So
   the computer's effective nonce is a fixed combination of the k secrets behind those points:
   in FROST `d + e·ρ`, k = 2 (frost-core 3.0.0 `round2.rs:106-108`).
3. A restored copy is the same state. Shown another proposal, it returns another equation in
   the same k secrets and the share. k + 1 equations give the share: three for FROST.
4. So a restored copy must either learn from **outside its image** that the nonce was used
   (an anchor), or the nonce must not be fixed before the package is (the commitment comes
   **after** the message), or reuse is only bounded by k.

This sorts every candidate:

| Family | Examples | What it can give |
|---|---|---|
| **Anchor** outside the restored image | memory, TPM counter, VM generation ID, the member's phone, witnesses | true one-tap, if the anchor holds |
| **Commitment after the message** | BIP-327 deterministic last signer (= v3), MuSig-DN, Arctic, GKMN21 | no stored nonce, but the computer must act after the proposal and before the others can sign |
| **Bounded reuse** | k nonces per commitment | k uses at most; not safe in aggregate (§5.1) |

Even two uses are not harmless. A 2026 attack forges a MuSig2 signature from 256 nonce pairs
that were each used twice, with Wagner's algorithm at about 2^37 work
([Kohen, 2026-03-19](https://nkohen.github.io/blog/musig2-nonce-reuse)). A restored pool is
many nonces each used twice. [nonce-rollback.md §1](nonce-rollback.md#1-the-problem) calls two
packages "still hidden"; that is a discrete-log claim for one nonce and may not hold for a pool: the
attack is on MuSig2, and its transfer to re-randomized FROST is not checked (question 6).

## 3. Candidates, ranked

Three tests, the ones that sank v1 and v3. **Safe:** 2-of-2, the co-signer runs the relay,
three restores. **Off:** the computer was off since before the proposal; does the payment still
complete on its one tap? **Phones:** does a phone lose anything?

| # | Candidate | Safe | Off | Phones | Cost and gate | Verdict |
|---|---|---|---|---|---|---|
| 1 | **Anchored nonces, memory** (§4.2) | yes on a physical computer; no against a VM memory snapshot | no: interactive, a phone answers in the background | one new background rule | local only, small | **recommended, launch** |
| 2 | **Anchored nonces, TPM counter** (§4.3) | yes on a physical computer; a VM snapshot rolls a virtual TPM back | **yes** | none | local only; a TPM library; needs access to the TPM (§5.2) | **recommended, where usable** |
| 3 | Linked computer: the phone signs ([research §2d](research-multidevice.md#2d-a-linked-computer-view-and-draft-the-phone-signs)) | yes (no nonce on the computer) | n/a | none | already planned | ships alongside; only for members with a phone |
| 4 | G1 v3: commit only when sealing ([g1-design.md](g1-design.md)); BIP-327's stateless last signer | yes, anywhere | no; the computer must go last; two computers need a tap | background rule | local only | **the VM mode** |
| 5 | VM generation ID check (§5.2) | closes VM snapshots, not surely online ones | with 2 | none | Windows needs admin to read it; Linux has no read | later, with an installer service |
| 6 | Commit on sight: the computer logs a per-proposal commitment derived from the rest of the package | yes if it is last in every group | no | a phone that tapped first owes a background answer | new log event, gate | dominated by 1 + 4 |
| 7 | MuSig-DN-style proof of a deterministic nonce | yes | no | must verify proofs | custom circuit on Pallas/Vesta, unaudited; gate | research only |
| 8 | Arctic | no 2-of-2 exists | no | 2t − 1 signers online for round one | new DKG, new scheme; gate | fails 2-of-2 and "any t sign" |
| 9 | Co-signers witness each nonce use | no in 2-of-2 | no | must be online to witness | new events, gate | rejected |
| 10 | Phone or group releases the nonce key once | no in 2-of-2 (group); yes (own phone) | no | same as 9 | new messages | own phone = candidate 3 |
| 11 | k nonces per commitment | k uses, then lost; forgeable in aggregate | yes | all members change signing | forks FROST, no proof; gate | rejected |
| 12 | Pool commitments expire by chain height | narrows the window only | yes | pools refresh more | replay change, gate; trusts lightwalletd for time | not worth a gate |
| 13 | Backup-exclusion flags only (Time Machine, `FilesNotToSnapshot`, `CACHEDIR.TAG`) | no: imaging tools and VMs ignore them | yes | none | tiny | add as hygiene, never as the guarantee |
| 14 | TPM- or Secure-Enclave-wrapped keys, Windows Hello keys | no: a wrapped key is a blob on disk and comes back with it | - | - | - | not rollback protection |
| 15 | Independent witness server | yes unless it colludes | yes | none | a new trusted party | rejected: phones trust no server |

## 4. Recommended design: anchored nonces

### 4.1 The rule

A computer's nonce, pool or interactive, is used only while its anchor shows that nothing was
restored since the nonce was made.

| Machine | Anchor | Pool survives a restart | Status |
|---|---|---|---|
| Physical computer with a TPM counter (installer step done) | counter | yes | launch (§4.3) |
| Physical computer without one (no TPM, prompt declined, macOS) | memory | no | launch (§4.2) |
| Virtual machine | none usable | - | no seat; linked computer only (§4.4) |

Phones keep `FileNonceStore` and `FilePoolStore` untouched.

### 4.2 Memory anchor

**Stores.** `SessionNonceStore` and `SessionPoolStore`: the existing `NonceStore` and
`PoolStore` traits (`session.rs:90`, `:116`), nonces in process-wide maps behind one lock, zeroized on
drop. Kept votes, `.req`, `.own` and used commitments stay on disk as today (a round pin stays
with its nonce, in memory): they hold shares or public data, and a share is a fixed function of nonce and
package, so replaying one reveals nothing new. Built in the bridge where the file stores are
built today (`app/rust/src/api/proposals.rs:274-281`, `vault.rs:280`), chosen by `isDesktopOs`.

**Steps.**

1. **Start.** Stores are empty. Delete any files under `nonces/` and `pool/` left by an older
   build. For each vault call `top_up_pool(reset = true)`: it logs `PoolReset` when the replayed
   pool still has unassigned commitments, then `Commitments` with a new pool
   (`node.rs:3151-3200`, `top_up_pool_loaded`).
2. **Approve, one-tap.** As a phone: `approve_loaded` checks that every assigned commitment is
   in the pool, `sign_groups` takes the nonces and signs, the vote carries the shares.
3. **Approve, interactive.** As a phone, the nonce held in memory until the round's request.
   `approve_loaded` already falls back to this when a pool nonce is missing
   (`node.rs:2902-2923`).
4. **Before suspend.** The OS tells the app the computer is about to sleep (§5.3). The app
   zeroizes both stores and marks "reset on wake". On wake: step 1.
5. **Quit or crash.** The nonces are gone with the process.
6. **Hygiene.** Core dumps off; pages locked where the OS allows (best effort: swap is never
   read back into a process, so a swapped nonce is inert bytes).

**Why it is safe.** Walk the restores:

| What is restored | What the copy holds |
|---|---|
| Disk image, file backup, clone to another machine, any number of times | no nonce: none was on disk |
| Files restored under the running app | the app uses its memory, not the files |
| Hibernation image (memory written to disk), restored and resumed | no nonce: dropped before suspend |
| Swap or page file | inert: nothing reads it back |
| VM snapshot with memory | **the nonces come back**: §4.4 |
| Replayed RNG | R4 already hedges each nonce with the log head |

A nonce is taken out of the map before a share leaves, as today (`FileNonceStore::take`), so a
running app never signs twice with one.

### 4.3 Counter anchor (the launch path)

**What exists.**

- **The counter**: one TPM NV counter per app ID (`cash.zafe.Zafe`, `.Testnet`) and OS user,
  attributes `COUNTER | AUTHWRITE | AUTHREAD | NO_DA`, empty auth, no `ORDERLY`. A second
  ordinary NV index holds a random 32-byte **install id**, written once and then write-locked
(`WRITEDEFINE` + `NV_WriteLock`), so no process can change it. Its last 4 bytes are the
  counter's handle, so `anchor.bin` (a plain file) can't be pointed at another counter, and
  reads and increments run under an HMAC session bound to the index Name. Both are defined by the elevated
  installer step (§6b), which writes `anchor.bin` (`NONCE_ANCHOR` 1: both index handles and the
  install id) in the state directory. The app only reads and increments, as a standard user
  (§6a).
- **The store**: **one file per computer**, `signing/anchored.bin`, holding every vault's
  interactive nonces (with their R2 pins) and pool nonces, plus `g` (the counter value it
  belongs to), the install id and a list of taken entries (below). Encrypted with
  XChaCha20-Poly1305; `g`, the install id and the format version are in the associated data.
  One file, so a partial restore can't pair old nonce files with a current manifest.
- **The store key**: derived from a random secret wrapped by a non-exportable TPM key (Windows
  Platform Crypto Provider; Linux a TPM-sealed object; in `signing/anchored.key`) **and** the
  identity seeds, so the nonces also stay behind the launch password. Only the non-exportable
  key stops a disk cloned to another PC (an admin there could recreate the indices); the
  install id catches the honest case. The unwrapped key may be cached in memory; nonces never.
- **Unchanged files**: kept votes, `.reply`, `.req`, `.own`, used commitments. They hold shares
  or public data; a share is a fixed function of nonce and package.

**The invariant.** A nonce signs, and a pool commitment is published, only after the counter
has moved past every store image that still contains that nonce, and the store written for the
new value is durable.

**Open** (every operation starts here, under one process lock, never held across `.await`):
read `anchored.bin`, unwrap the key, read the counter `c` and the install id. Valid only if the
file decrypts, its install id matches the TPM's, and `g == c`. Anything else **destroys the
store** (delete `anchored.bin`, keep `anchored.key`), and the vaults recover as after a phone
restore: the next `top_up_pool` sees its unassigned logged commitments aren't all held and logs
`PoolReset` (decided from state, not a marker). Nonces are never cached in memory between
operations.

**The counter moves first.** A store is never written with a value the counter hasn't reached:
a store image ahead of the counter would open as valid once anything (any local process can)
brings the counter up to it, with every nonce it held (review 2026-12-08, §6d).

**Take** (one signing step: a one-tap vote's groups, an interactive approval's spends, or a
request's shares; one increment however many nonces, batched: check all, take all, sign all):
(1) open; (2) increment the counter and read it back: continue only if it is exactly `g + 1`,
else destroy; (3) remove the nonces from the in-memory store and record the step in the taken
list (vault, proposal, PCZT hash, for pool takes too); (4) write the store with `g + 1` (temp,
fsync, rename with write-through, fsync dir; on Windows `MOVEFILE_WRITE_THROUGH` or
`FlushFileBuffers`, since `durable::sync_dir` is a no-op there); (5) sign; (6) zeroize.

**Put** (a pool batch or an interactive approval, batched): (1) open; (2) increment and read
back `g + 1`; (3) add the new nonces; (4) write with `g + 1`; (5) only now publish the
commitments (append the vote or `Commitments`).

**Discard** (reject, approve again, `retire_nonces`, `forget_closed_nonces`): removes nonces
without recording a taken step and without a share, so `claimed` stays exact. It needs no
increment: an old image that still holds the discarded nonce is the same as one taken before
the discard, and its first use moves the counter.

The process lock covers the TPM calls and their `NV_RATE` retries, so a concurrent open never
sees the counter mid-step.

**Crash table.**

| Crash after | Disk | Counter | Next open | Effect |
|---|---|---|---|---|
| step 1 (open) | `g` | `g` | valid | nothing happened |
| step 2 (increment) | `g` | `g + 1` | destroy | every vault's pool lost, no share left; liveness |
| step 4 (write) | `g + 1` | `g + 1` | valid, nonces gone | take: the step reruns from kept vote / `.reply`, or approves again; put: unpublished nonces sit unused until the next `PoolReset` |

**Restores.** Every store image is at or behind the counter at the moment it is taken, and the
counter only grows. An image whose `g` is behind is destroyed on open. An image at the current
value is the current store. So a nonce is in a valid store only until its take moves the
counter, and every copy of an older image is stale. Partial restores: `anchored.bin` alone is
an old `g` (destroyed); `anchored.key` alone changes nothing; `anchor.bin` never changes after
the installer step. Reinstall: a new counter starts above every value any counter on that TPM
held (§6a), and the install id is new.

**Existing mechanisms.** The `.taking` rename and `NonceStore::claimed` become the taken list
inside the store. **A destroyed store fails closed, and stays so**: the next store records
`destroyed_at` (the log length when it was found destroyed), and `claimed` answers yes for
every proposal created before it, whatever the log later shows, so `reject` refuses
(`AlreadySigned`) where it can't know. Approving again stays possible (fix 9); `cancel` is
unaffected and expiry frees held notes. A failed `keep_vote` aborts the vote (today it only
logs). R2 pins live with their nonce in the store. Kept votes are
reposted byte for byte as today.

**Known residual (`destroyed_at`).** It is the log length at the first settle after the
destroy. A relay working with a co-signer can serve an old, shorter log right after a restore,
set the cutoff low, and `reject` can then follow a signature made before the restore. Phones
have the same residual after a restore, and there is no local fix.

**Before the bridge uses this store:** fix 9 (a member that lost an unreleased nonce approves
again automatically) must land, or a destroy strands the rounds it held.

**A scope that won't decrypt** (a seat recovered onto the same computer brings new seeds under
the same vault id) drops only that vault's scope and marks it lost, with its own `destroyed_at`;
other vaults keep their nonces. Dropping only removes nonces, so it is safe.

**TPM errors.** `TPM_RC_NV_RATE`: wait and retry, bounded, under the lock; signing waits, never
skips the increment. A transient error (TBS busy, a file locked by antivirus) is retried and
never destroys; only a decrypt failure, an install id mismatch or `g != c` destroy. Indices or
wrapping key gone (TPM cleared, firmware update, profile reset): the store is destroyed and
this computer runs on the memory anchor until **Secure this computer** runs again. An app
update never re-runs the define while `anchor.bin` and its indices exist. Increments:
one per signing step and per pool batch, tens a day; TPM NV endurance is far above that.

**Normal-use destroys** (each costs every vault on the computer a `PoolReset`, a new pool, dead
rounds re-approved against `approval_cap`, and reject refused for proposals open then): a crash
or power cut between increment and write; another process bumping the counter; a TPM clear or
firmware update. Rare by design; tests cover each.

**Installer define.** One attempt, never retried (a non-empty owner auth could count toward
lockout on some TPMs). `TPM_RC_BAD_AUTH`, NV space full, no TPM, or a declined prompt: the
memory anchor, and Settings offers **Secure this computer**.

### 4.4 Virtual machines: no seat

A VM snapshot can include memory and the virtual TPM, so neither anchor holds (decided
2026-12-08: a computer in a VM offers only the linked computer). Detection is safety-critical:
a wrong "not a VM" brings the whole exposure back through the virtual TPM. **Uncertain means
VM**: a seat is refused on create, join, restore and seat moves, and an existing seat stops
signing. A Windows host with VBS sets the hypervisor bit too, so the check reads CPUID
0x40000003 (root partition) and SMBIOS, `kern.hv_vmm_present` on macOS; the test matrix is
question 3.

### 4.5 A payment proposed while the computer was off

The computer comes back with a new pool; the open payment was assigned its dead commitments, or
none. Nobody should tap twice.

- **The computer** approves interactively (step 3). If t − 1 interactive commitments are
  already in a live round, its approval seals it and signing proceeds.
- **Phone rule (local, background, no replay change):** a phone whose approval stands with
  one-tap shares only, and that sees another member's counted approval waiting in a live
  unsealed round it is not in, adds interactive commitments through the background path
  (`refresh_dead_rounds` / `to_refresh`). This is [G1 v3 §2](g1-design.md#2-who-commits-first)
  with a wider trigger; its review found the step sound, because the nonce is new and nothing
  is replaced. It amends the rule "automatic approvals never follow a released share" for
  **adding** only. Today that phone gets `needs_reapproval`, a tap, and only once
  `one_tap_blocked()` is true (`app/rust/src/api/proposals.rs:387-398`); the `needed` gate in
  `approve_loaded` (`node.rs:2856-2860`) returns early otherwise and must admit this case.
  **What the phone pays:** one log entry, one approval counted against its `approval_cap`
  (t + 2 per proposal; this is its first counted one), an interactive nonce held until the
  round signs, and a background wake. **Who can trigger it:** any member's interactive
  approval, so a co-signer can make each phone do this once per proposal; the cap bounds it.
- **A computer that had approved interactively and then restarted** lost that nonce without
  using it. It approves again automatically, charged to its `approval_cap`. A durable
  "released" mark (written before a share leaves; `.own` and kept replies already exist) tells
  this apart from a nonce that signed.
- **`needs_new_proposal`** is not shown on a computer for a pool nonce lost with the session
  (`one_tap_stuck` fires in a t-of-t today): Approve falls back to interactive instead.

Outcome in a 2-of-3 (phones A, B; computer C), A proposed and approved while C was off: C taps,
its approval waits; A's phone wakes on the push and adds commitments; the round seals; A or C
sends. One tap each. If B taps first instead, A and B complete one-tap as today.

### 4.6 What each device stores

| | Phone | Computer, memory anchor | Computer, counter anchor | Computer in a VM |
|---|---|---|---|---|
| Pool nonces | files, out of backups | process memory | one store file + TPM counter | none |
| Interactive nonces | files, out of backups | process memory | same store | none (made and used in one call) |
| Kept votes, `.req`, `.own` | files | files | files | files |
| Log copy | file | file | file | file |

### 4.7 Log events, versions, gates

- **No new event, no `VAULT_EVENT` bump, no replay change.** The computer uses `Commitments`,
  `PoolReset` and `Vote` as a phone does. Nothing is gated on other members.
- **Local formats:** none for the memory anchor. The counter anchor adds one local file,
  `NONCE_ANCHOR` 1 (`anchor.bin`: index handles and install id) and `ANCHORED_STORE` 1
  (`signing/anchored.bin`, §4.3).
- **Shipped phones** lack the background rule: their owner gets today's `needs_reapproval` tap
  in the §4.5 case. A stall, never a reuse.
- **AGENTS.md** changes when built: the amended automatic-approval rule, the session stores,
  "a computer's nonces never touch disk".

### 4.8 Costs and failure cases

| Case | What happens |
|---|---|
| App restarts or the computer wakes from sleep | `PoolReset` + `Commitments`: two log entries per vault. About 2.5 KB per pool batch of 32; ten wakes a day is near 18 MB a year against the hosted 512 MiB log cap (`crates/zafe-relay/src/quota.rs:60-69`), half of it per author. Measure before launch (question 4). |
| The OS gives no suspend notice (forced hibernate, critical battery) | the hibernation image holds nonces. Exposure needs that image restored and resumed three times. Question 2 says how to find and close such a path; the counter anchor has no such case. |
| Crash between taking a nonce and posting the vote | the kept vote (on disk) is reposted, as today. |
| Suspend while a round waits for this computer's share | the nonce is dropped; on wake the computer approves again automatically (§4.5). The other members' round is dead; they follow through `refresh_dead_rounds`, as after a phone restore. |
| A co-signer makes the computer restart-loop its approvals | bounded by `approval_cap`, as today. |
| Two app processes | already excluded (one process per desktop, `instance_lock.dart`). |
| The CLI (`zafe`) | dev-only plain files, unchanged. |

### 4.9 Code changes (memory anchor and the phone rule)

| File | Change |
|---|---|
| `crates/zafe-core/src/session.rs` | `SessionNonceStore`, `SessionPoolStore`: memory maps for nonces and pins, kept votes delegated to the file store; `wipe()` |
| `crates/zafe-core/src/nonce_store.rs` | split nonce files from kept votes in `FilePoolStore` so the session store reuses the second half |
| `crates/zafe-core/src/node/rounds.rs` | `to_refresh`: the phone rule; automatic re-approval for a nonce lost unreleased |
| `crates/zafe-core/src/node.rs` | `approve_loaded`: the `needed` gate admits the phone rule; `one_tap_stuck`: false when Approve can fall back; a "released" mark before a share leaves |
| `app/rust/src/api/proposals.rs`, `vault.rs` | build session stores on desktop; reset on start; `wipe_signing_nonces()` for the suspend hook |
| `app/` (per OS) | suspend and wake notifications; core dumps off |
| `vault.rs`, `signing.rs` | none |

### 4.10 Tests (written first)

- `a_restored_computer_holds_no_nonce`: copy the whole state directory after a pool is
  published; the copy's stores are empty and it logs `PoolReset`.
- `three_restored_copies_on_forked_relays_never_share_a_commitment`: the residual tests of
  `tests/nonce_rollback.rs`, run with session stores, give three different nonces.
- `a_wipe_before_suspend_leaves_nothing_to_resume`.
- `a_payment_proposed_while_the_computer_was_off_completes_with_one_tap_each` (2-of-3 and 2-of-2).
- `a_phone_adds_commitments_when_an_approval_waits_in_a_round`; `..._never_replaces_a_nonce`.
- `a_computer_that_lost_an_unreleased_nonce_approves_again_once`.
- Counter anchor: `an_image_restored_twice_signs_at_most_once`, `a_crash_between_increment_and_write_destroys`, `a_store_image_is_never_ahead_of_the_counter`,
  `an_unreadable_counter_stops_signing`, against a TPM simulator.

### 4.11 Build order

1. **Core behind a counter trait with a fake** (WSL and CI have no TPM): the anchored store,
   open/take/put, the crash points, fail-closed `claimed`. Acceptance: the two residual tests
   in `tests/nonce_rollback.rs` (pool image, waiting approval) give one package when a restore
   copies the state directory but not the fake counter; crash-point tests. Written failing
   first.
2. **Real backends**: Windows TBS, Linux `/dev/tpmrm0`; the TPM-wrapped key; a smoke test on a
   Windows host.
3. **Installer step and Settings > Secure this computer.**
4. **Memory anchor fallback, re-approval of a lost unreleased nonce, the phone rule** (they
   change signing rules: AGENTS.md in the same change, and an independent review of the code).
5. **Before release:** VM detection with its test matrix; AMD fTPM and discrete TPMs; a machine
   with a non-empty owner auth.

Phones keep `FileNonceStore` and `FilePoolStore`; the anchored store is chosen by `isDesktopOs`
only. The phone tests and the size sweep must match `ddcb8fe`.

## 5. The survey

### 5.1 Signing schemes

Every scheme below that removes the stored nonce does it by making the commitment a function
of the message. None can be published before the proposal exists, so none gives one-tap to a
computer that was off.

| Scheme | Signers needed | Removes stored nonce | Cost | Pallas / re-randomized / ZF |
|---|---|---|---|---|
| **BIP-327 `DeterministicSign`** (MuSig2); the same rule in the BIP 445 draft for FROST | any; **one** stateless signer per session, the last | yes, for that one | a hash | this is G1 v3. Not in frost-core; we build it on `commit` |
| **Arctic** (Komlo, Goldberg; PKC 2025, [ePrint 2024/466](https://eprint.iacr.org/2024/466)) | **2t − 1** in round one, t in round two; honest majority | yes | under 1 ms per signer for n ≤ 10; keys of size C(n − 1, t − 1); new key generation; no identifiable abort | none. Authors' Rust code only |
| **MuSig-DN** (Nick, Ruffing, Seurin, Wuille; CCS 2020, [ePrint 2020/1057](https://eprint.iacr.org/2020/1057)) | **n-of-n** | yes | a Bulletproof per signature: about 1 s to prove, 50 ms to verify, 1.1 KB | none. Its PRF needs a pair of twist curves over the signature group's order; unknown for Pallas |
| **GKMN21** (Garillot, Kondi, Mohassel, Nikolaenko; CRYPTO 2021, [ePrint 2021/1055](https://eprint.iacr.org/2021/1055)) | t, dishonest majority | yes | 3 rounds; garbled-circuit proofs, about 1 MB and 132,000 AES calls per co-signer (Arctic's Table 1) | none |
| **Gerhart, Li Calsi, Russo, Schröder** (EUROCRYPT 2026, [ePrint 2025/1478](https://eprint.iacr.org/2025/1478)) | t of n, adaptive | yes, for at most d signatures per epoch, then a key update | 2 rounds; a Bulletproof per nonce (66 ms prove, 13 ms verify at d = 1024, Ristretto255) | none. Counting signatures per epoch is itself state a restore loses (our inference) |
| **Kondi, Orlandi, Roy** (CRYPTO 2023, [ePrint 2023/216](https://eprint.iacr.org/2023/216)); **Braun et al.** (CRYPTO 2026, [ePrint 2026/1978](https://eprint.iacr.org/2026/1978)) | **two parties only** | yes | 2 rounds; Paillier setup, or a 44 s one-time setup | none |
| ROAST, SPRINT, HARTS, Sparkle | - | no: they add robustness or adaptive security, not statelessness | - | - |

What the sources say, in their words:

- **Deterministic nonces alone are fatal.** RFC 9591 §1: "deriving nonces deterministically
  allows for a complete key-recovery attack in multi-party, discrete logarithm-based
  signatures". §5.2: "Each participant MUST delete the nonce and corresponding commitment after
  completing sign and MUST NOT use the nonce as input more than once to sign."
- **Why only the last signer can be stateless.** BIP-327, "Modifications to Nonce Generation":
  "DeterministicSign requires the argument aggothernonce which should be set to the output of
  NonceAgg run on the pubnonce value of **all** other signers ... Hence, using
  DeterministicSign is only possible for the last signer to generate a nonce and makes the
  signer stateless". The BIP 445 draft adds for FROST: "the deterministic nonce must also bind
  to the signer set", the finding that sank G1 v1.
- **Our exact threat, named by a production user of that rule.** BitGo runs its HSMs as the
  stateless last signer: "If an attacker could clone a signer immediately after nonce creation
  but before providing nonces from the other signers, the signer could be tricked into
  producing multiple signatures for the same nonce"
  ([Bitcoin Optech field report](https://bitcoinops.org/en/bitgo-musig2/)).
- **Counters in VMs.** MuSig-DN's authors: an increment-only counter "can be very difficult or
  even nearly impossible to implement ... securely, e.g., when the signing process is run in a
  VM" ([Blockstream](https://blog.blockstream.com/musig-dn-schnorr-multisignatures-with-verifiably-deterministic-nonces/)).
  GKMN21's slides list "Restoring from backups; Virtual Machines loaded with old snapshots",
  and reject helper nodes as "inapplicable to our dishonest majority setting", which is our
  2-of-2.
- **Arctic's numbers.** "Arctic requires µ ≥ 2t−1 parties to participate in signing"; it
  suggests moving "a (t = 2, µ = 2, n = 3) configuration" to "(t = 2, µ = 3, n = 4)". A 2-of-2
  can't exist, and a 2-of-3 needs all three in round one.
- **Memory is where upstream expects nonces.** A ZF maintainer on
  [frost#591](https://github.com/ZcashFoundation/frost/issues/591): "In principle the
  SigningNonces just need to stay in memory between the two FROST rounds ... unless you're
  generating them in advance and caching them." frost-core 3.0.0 `round1.rs:254`: "if you're
  using this method (because e.g. you're writing it to disk between rounds), be careful".
- **ZIP 312** is still a Draft and is silent on nonce reuse, pre-published commitments and
  rollback. frost-core 3.0.0 has no deterministic or stateless feature.
- **Hardware signers rely on storage that can't go back.** Ledger keeps a MuSig2 session
  secret in flash between the two phases and deletes it before signing
  ([app doc](https://github.com/LedgerHQ/app-bitcoin-new/blob/develop/doc/musig.md)); Frostsnap
  ratchets a nonce seed in device flash. Both assume flash is never restored: the anchor
  family.
- **How many uses leak.** Three signatures solve `(d, e, s)` (BIP 445 draft, footnote on
  replayed sessions). Two leave a discrete-log problem, not an information-theoretic one, and
  across many nonces two uses each allow a forgery in MuSig2 (§2).

**Bounded reuse (candidate 11).** A commitment of k points with nonce `Σ d_j·ρ^j` needs k + 1
uses to solve. No paper analyses it, it replaces `frost_core::round1/round2`, every member must
switch at once, and the Wagner-style forgery of §2 applies with fewer than k + 1 uses per
nonce. Rejected.

**Witnesses (candidates 9, 10).** For a witness to stop a forking relay, any two approvals of
one nonce must share an honest device that is never rolled back. With t − 1 corrupt members
that takes (n − 1 + t)/2 of the other n − 1 members: both others in a 2-of-3, and more than
exist in a 2-of-2. It also ties every signature to members who are not signing it.

### 5.2 Hardware and platform anchors

A wrapped key is not an anchor. Only state that lives outside every disk image is.

| Platform | What exists | Usable as an anchor by a normal-user app? |
|---|---|---|
| **TPM 2.0 NV counter** | `TPM2_NV_Increment` on a `TPM_NT_COUNTER` index. It never goes down, even if deleted and recreated: "The TPM must prevent a rollback attack caused by a counter being deleted and then being recreated with a lower value" (TCG TPM 2.0 Library r1.59, Part 1) | the right primitive. Creating the index needs owner authorization (`TPM2_NV_DefineSpace`: "TPM_RH_OWNER or TPM_RH_PLATFORM+{PP}") |
| Windows, TPM | standard users reach the TPM through TBS, but only commands on a fixed allow-list ("the allowed TPM 2.0 commands are fixed in the TPM driver", [Command Blocking](https://learn.microsoft.com/en-us/windows/win32/tbs/command-blocking)); Windows discards the owner password ([Microsoft](https://learn.microsoft.com/en-us/windows/security/hardware-security/tpm/change-the-tpm-owner-password)) | **unknown**: neither the standard-user list nor the storage owner auth is published. Needs a test on real machines (question 1) |
| Windows, Platform Crypto Provider keys; Windows Hello keys | TPM-wrapped blobs that can be exported "for backup and restore purposes" | no: the blob returns with the disk. The "platform counters" API reads registry copies |
| Windows, VBS enclaves; Pluton | sealing only; Pluton's rollback protection is for firmware | no counter for apps |
| Linux, TPM | `/dev/tpmrm0` is mode 0660, group `tss` ([tpm2-tss udev rule](https://github.com/tpm2-software/tpm2-tss/blob/master/dist/tpm-udev.rules)) | only for a user in group `tss`: one admin step, which a `.deb` can do and an AppImage can't |
| Linux, `systemd-creds --user` (systemd 256+) | TPM-bound sealing | no: an old ciphertext still decrypts |
| macOS, Secure Enclave | its counters serve the passcode and biometrics; a Secure Enclave key is a device-bound keychain item | no app counter found; the same-Mac restore case is not addressed by Apple |
| Intel SGX counters | removed on Linux since SDK 2.9 | no |
| **Virtual TPM** | QEMU/swtpm state is part of a snapshot ("Snapshotting (migration into storage like QoW2 or QED)") | rolled back with the VM. Hyper-V, VMware, VirtualBox: not documented; assume the same |
| **VM Generation ID** | a 128-bit value that changes when the VM "starts executing a snapshot (every time)", is "recovered from backup" or is "imported, copied, or cloned" (Microsoft white paper). Hyper-V, QEMU (`-device vmgenid`), libvirt, Xen | Windows: reading it "must be run with administrator or system privileges". Linux: the driver feeds the RNG only; the user-space uevent was added in 6.8 and reverted in 6.9. Microsoft also warns that for online snapshots a workload detects the change "opportunistically, but not deterministically" |
| Backup exclusion: macOS `isExcludedFromBackup`, Windows `FilesNotToSnapshot`/`FilesNotToBackup`, Linux `CACHEDIR.TAG` | honoured by the OS's own backup; `FilesNotToBackup` is ignored by System Restore; `CACHEDIR.TAG` is opt-in in borg, restic and tar; Timeshift btrfs: "Nothing is excluded" | hygiene only. The Windows keys are under HKLM (installer only) |

So at launch the one anchor every computer has is its own memory. The phone, for comparison:
Android documents exclusion from cloud backup and device transfer (the app sets both), and says
nothing about rooted images or emulator snapshots; Apple describes `isExcludedFromBackup` as a
size optimisation, not a security guarantee.

**Does a wake tell us anything?** The TPM's `resetCount` moves on a reboot and `restartCount`
on a resume, and neither moves when a disk is restored under a running system, so they detect
power cycles, not restores. They could tell a resume from disk apart from a resume from memory
(question 2).

### 5.3 Suspend and hibernation

The memory anchor needs the app to drop its nonces before memory is written to disk.

| OS | Notice | Time | Limits |
|---|---|---|---|
| Windows | `WM_POWERBROADCAST` / `PBT_APMSUSPEND` | "approximately two seconds" | it does "not distinguish between different low-power states", so the app wipes on every sleep. Fast Startup is safe: "Windows closes all applications and logs off all user sessions" first. On Modern Standby laptops desktop apps are "stopped by the Desktop Activity Moderator" and the system can hibernate later: whether the notice arrives first is **not verified** (question 2) |
| Linux | logind `PrepareForSleep(true)` with a delay inhibitor lock | up to `InhibitDelayMaxSec`, default 5 s | one boolean for suspend and hibernate. Without logind: no notice |
| macOS | `kIOMessageSystemWillSleep` | the sleep waits for the acknowledgement, up to 30 s | portables default to `hibernatemode 3`: memory is copied to disk on every sleep. So the wipe is needed on every sleep |

A wipe takes microseconds. Each wake then costs a pool publish (§4.8).

## 6. Open questions

1. **Can a normal-user app create and increment a TPM NV counter on Windows 10/11?** Settles
   whether most computers get the counter anchor. Test: a 50-line TBS program run as a standard
   user on three machines (Intel PTT, AMD fTPM, a discrete TPM), plus reading
   `HKLM\Software\Microsoft\Tpm\AllowedW8UserCommands`. On Linux: decide whether the `.deb` adds
   the user to `tss`.
2. **Is every path to a hibernation image announced?** Modern Standby then hibernate, critical
   battery, a forced hibernate. Test on a Modern Standby laptop with a logging build. If some
   path is silent, either read `restartCount` at wake (needs TPM read access, question 1) and
   wipe when it moved, or disable the pool on machines where hibernation is on.
3. **Telling a VM guest from a host.** CPUID's hypervisor bit is also set on a Windows host
   with VBS. Proposed: CPUID 0x40000003 `CreatePartitions`/`CpuManagement` for a Hyper-V root,
   SMBIOS strings elsewhere, `kern.hv_vmm_present` on macOS. Settle with a test matrix
   (Hyper-V, VMware, VirtualBox, QEMU, Parallels, WSL2, Qubes). A wrong "not a VM" leaves a
   memory snapshot uncovered.
4. **Log growth from a pool per wake.** Measure entries per day on a real laptop. If it is too
   much: publish a smaller pool on computers (local policy), or add one event that resets and
   refills in one entry (a `VAULT_EVENT` bump, gated).
5. **VM mode (decided 2026-12-08: linked computer only).** Was: build G1 v3, or say "use the linked computer" in a VM? v3
   is the larger build; the linked computer is already planned but needs a phone.
6. **Update nonce-rollback.md §1 and desktop.md:** two uses of one nonce are computationally
   hidden, not "two equations, three unknowns", and two uses across a pool may allow a forgery
   (check that the MuSig2 attack carries over). Wording only; the rules don't change.
7. **The phone rule and the automatic re-approval** amend "automatic approvals replace only a
   nonce still held". They need the same independent review G1 got before code.
8. **A VM Generation ID reader** (a small Windows service installed with the app) would let a
   VM use the anchors too. Worth it only if VM users turn out to matter.
9. **Memory hygiene per OS:** `VirtualLock`/`mlock` limits for a normal user, core-dump and
   Windows Error Reporting settings, and frost#1110 (zeroize is not a volatile write).

## 6c. Review of §4 (2026-12-08) and the fixes the build includes

An independent review read §4 against the code. Nothing breaks key-share safety on the counter
path. Fixes, all required:

**Counter anchor (the launch path)**
1. **One store per computer, not per vault.** One counter serves every vault, so a take in
   one vault must not make another vault's store look stale: one store file under one lock
   (§4.3).
2. **Bind the store to this TPM.** A disk cloned to another PC must never find a matching
   counter by chance: the store key is wrapped by a non-exportable TPM key (Windows Platform
   Crypto Provider, Linux `tpm2` primary under the owner hierarchy). A missing index or an
   unwrap failure destroys the store and falls back to the memory anchor until **Secure this
   computer** runs again; never "unreadable, stop forever".
3. **Serialize takes** inside the process; never hold the lock across `.await`.
4. No `ORDERLY` attribute (its counter jumps forward after an unclean shutdown).

**Memory anchor (fallback: no TPM, declined prompt, macOS)**
5. **The wipe seals the store.** It bumps an epoch; `put`/`take` refuse while sealed or if the
   epoch moved since the call began (covers `top_up_pool_loaded` and `approve_in_round` racing
   the wipe). Only the wake path unseals, after wiping again. The wipe runs synchronously in the
   native power callback, not over a Dart channel.
6. **Sleep backstop:** at `put` record time-slept-so-far (boot clock minus unbiased monotonic
   clock per OS); at `take` destroy the nonce if it moved. Catches any sleep, announced or not.
7. **Small pools, republished only when the person is there.** Computers publish the base pool
   target (no deep pool), and republish after a wake only when the app is in front or opened.
   Modern Standby counts every screen-off as a sleep; deep pools per wake would fill the
   author's half of the log in months.
8. Linux: retake the logind delay lock after every resume; no logind, no pool.

**Both**
9. **A member whose round holds a nonce it lost without releasing a share may approve again
   automatically** (charged as usual; `approval_cap` allows about three per payment). Today
   `approval_stale`/`approval_unlogged` need a held nonce, so a 2-of-3 stalls until the third
   member approves.
10. Startup cleanup deletes only `*.bin` and `*.taking`, never `.reply` or `.vote`.
11. The "released" mark fails closed and only ever allows approving again; it never relaxes
    `reject` (a disk restore rolls the mark back). `MemoryNonceStore::claimed` must be real.
12. Decide a needed `PoolReset` from state (my unassigned logged commitments not all held), not
    a marker file.
13. Key share hygiene: `WerAddExcludedApplication`, `PR_SET_DUMPABLE=0`, no core dumps.
14. VM detection must not take a Windows host with VBS for a VM.

**Phone rule (§4.5): safe.** It adds a fresh nonce and never replaces one; replay already accepts
it (v12); Android keeps every guarantee. Its own mode in the `needed` gate and `to_refresh`
(not `again`). AGENTS.md wording: "an automatic approval may **add** a fresh nonce after a
released share; it never **replaces** one". iOS gains one exposure until its nonce directory is
excluded (already required before iOS ships).

## 6d. Review of §4.3 (2026-12-08)

Found and fixed in §4.3: **the store was written with `g + 1` before the counter moved**, so an
image taken between the two opened as valid once anyone bumped the counter, still holding
every untaken nonce; three such images gave three packages (key-share risk). Now the counter
moves first and is read back. Also fixed: a separate discard so `claimed` stays exact; pool
takes recorded with their proposal; fail-closed made sticky (`destroyed_at`); `keep_vote`
failure aborts; Windows rename write-through; write-locked install id; transient errors never
destroy; batch put/take. Found fine: kept votes, `.reply`, `.own` and pins (each a share over
an already fixed package); one increment per step once the counter moves first.
Build notes: batch `new_pool_commitments` and `sign_groups`; cache the unwrapped key, never
nonces (`info()` calls `held`/`contains` per proposal); one process-wide store with a scope per
vault (the bridge builds per-vault stores today, and keygen builds `FilePoolStore` directly);
`MemoryNonceStore::claimed` must be real.

## 6e. What the counter does not cover (re-check of 8d43484, 2026-12-08)

The counter protects against **restored state**: disk images, backups, clones, an attacker
who only issues TPM commands (any local process stepping the counter, an admin redefining
indices). Bound install id, both handles in the store's associated data and the HMAC-session
Name check were confirmed; a counter redefined at the same handle starts above every earlier
value (reference code: `NV_Increment` from `NvReadMaxCount() + 1`, `NvDeleteIndex` raises
the floor, `TPM2_Clear` too and also kills `anchored.key`), so it can only destroy.

It does **not** cover code that can tamper with the TPM transport: admin or root on the
computer, or on Linux the same user where ptrace or `LD_PRELOAD` reaches the app. Such code can
return an old counter value and make an old store open. It is outside the threat model the
same way a rooted phone is: it can already read the key share and nonces from the app's
memory. The response HMAC is not checked (with empty auth it would prove nothing); only a
salted session to an attested TPM key would add anything, and root defeats that too.

## 6f. Stage 4 core (2026-12-08)

Built in `zafe-core`, not wired (tests: `crates/zafe-core/tests/reapproval.rs`, plus
`a_restored_computer_holds_no_nonce` in `nonce_rollback.rs`):

- **Memory anchor**: `session_store::SessionStore` (fixes 5, 6, 12). Handles are built per
  call and refuse `put`/`take` once a wipe or a sleep happened since; the backstop is
  `zafe_tpm::sleep` (Windows code compiles, macOS is untested).
- **Fix 9**: `approval_lost`. "Never released" can't come from the taken list alone: it dies
  with a destroy (anchored) or a quit (memory). So both computer stores keep **release marks**
  on disk (`RELEASE_MARKS` 1): the commitments they made and the ones they released, written
  before a nonce enters or leaves. Phones answer "not provably unreleased" and keep the tap.
  The re-approval waits until the computer's round is sealed or dead, so a laptop that sleeps
  every night while its approval waits alone spends no cap until a round can sign.
- **Phone rule**: `commitments_wanted`, in `to_refresh` and in the `needed` gate of
  `approve_loaded`. It reposts a held nonce that no round holds, so a failed add isn't
  replaced.
- **Batch reads**: `AnchoredNonces::snapshot` answers `info()`-style queries from one open,
  and refuses every nonce mutation.

Found on the way:

- **A leader that already signed its own share** (`.own`) for a round the computer then lost
  needs a tap. Its file store can't prove the nonce unreleased. The §4.8 row "they follow
  through `refresh_dead_rounds`" holds only while the leader still holds its nonce.
- **`reject` on a memory-anchor computer** is refused for every proposal logged before its
  last start or sleep. This is the fail-closed `claimed` that §4.3 gives a destroy.
- **The phone rule can fire on a tap too**: a plain Approve on a phone in that state adds
  commitments. If the add fails a vote check, the tap still answers as before and the
  background retries. A recovered seat inherits the old key's one-tap vote, so it follows the
  rule with a fresh nonce.

Open: `one_tap_stuck` still says "propose again" for a pool lost with the session (§4.5,
bridge stage). Release marks and the taken list are never pruned. Fixes 7, 8, 10 and 13 are
app work. The Windows sleep clock under Modern Standby is unverified.

## 6g. Stage 3a: wiring, no UI (2026-12-08)

- **Store selection** (`app/rust/src/signing.rs`, `zafe_core::signing_store`): phones keep the
  file stores. A desktop first needs a **physical** machine verdict (`machine.rs`, cached per
  process): a VM or an uncertain verdict refuses every computer store, TPM or not
  (`signing_store::select`, tested with fake verdicts), and `anchor_state()` carries the
  verdict for the VM screen. Then the anchored store when the record opens (Windows
  `{app}\anchors\<SID>-<app id>.bin` in the checked install folder, else `<root>/anchor.bin`; `open_anchor`:
  bound record, install id readable, per-user key loaded or created), the memory store when the
  record is absent or its counter or key is gone, and **unavailable, retried on the next call**
  when the TPM is busy or fails (never cached as memory). Before `init_signing` (Dart, both
  `initLogCache` sites) every store call fails. A gone counter or key at run time moves the
  process to memory; `secure_this_computer` re-picks.
  The keygen pool goes through the same stores. The first store of a vault in a process
  deletes `*.bin` and `*.taking` under its `nonces/` and `pool/` (fix 10).
- **As data:** bridge `anchor_state()` gives `phone | tpm | memory | unavailable`, reasons,
  `one_tap` and `fail_closed` (anchored: the store's sticky destroyed flag; memory: always,
  since `claimed` refuses for proposals logged before the start or the last sleep).
- **Batch reads:** `info()` reads one snapshot; `forget_closed` and `forget_closed_nonces` go
  through `forget_all`/`discard_all`, one step on the anchored store instead of one per
  proposal in the history.
- **Fix 7:** computers ask for the base pool target (no note count), and the memory pool
  publishes only while the sleep hooks are armed and the window is in front: focused and not
  locked (`set_window_shown`, set only on focus, cleared on blur, minimize, hide, the app lock,
  including a launch that starts locked, and every sleep wipe); `top_up_pool` still logs the `PoolReset` a lost pool needs
  (`PoolStore::publishes`).
- **Sleep hooks (fixes 5, 8):** the runners call `zafe_signing_wipe`/`zafe_signing_wake`
  (C ABI in `power.rs`) from the OS callback: Windows `WM_POWERBROADCAST` with
  `RegisterSuspendResumeNotification`, Linux a logind `sleep` delay lock (wipe, then release
  on `PrepareForSleep(true)`; on resume retake the lock and unseal only if that worked),
  macOS `NSWorkspace` will/did sleep. `zafe_signing_hooks` arms the pool only when the
  callbacks are in place; the flag lives in the library instance the runner loaded, so a Dart
  copy loaded from elsewhere never publishes.
- **Hygiene (fix 13):** `WerAddExcludedApplication` (Windows), `PR_SET_DUMPABLE` 0 and
  `RLIMIT_CORE` 0 (Linux), `RLIMIT_CORE` 0 (macOS).
- **VM detection** (`zafe_tpm::machine`, bridge `machine_check()`, enforced as above): any VM
  evidence wins; physical needs readable, clean firmware strings and either no hypervisor or
  the Hyper-V root partition. A Windows guest with VBS is itself a Hyper-V root that hides
  VMware or VirtualBox from CPUID, and SMBIOS can be copied from the host, so the root branch
  also needs every ACPI table readable with no VM OEM, table or creator ID (VBOX, VMWARE,
  BOCHS, BXPC, QEMU, PRLS, XEN, and Hyper-V's own guest IDs VRTUAL and MSFTVM, which on a root
  mean a nested guest; `GetSystemFirmwareTable('ACPI')`) and a readable PCI device list
  (`HKLM\SYSTEM\CurrentControlSet\Enum\PCI`) with no VM vendor (15AD, 80EE, 1AF4, 1AB8,
  5853, QEMU's 1234 and 1B36); any unreadable table or list means uncertain (CPUID 0x40000003 EBX with CreatePartitions, bit 0, and
  CpuManagement, bit 12, as `HV_CREATE_PARTITIONS` and `HV_CPU_MANAGEMENT` in Linux 6.8
  `include/asm-generic/hyperv-tlfs.h`, "Group B"). Results: this WSL2 guest says **vm** (EBX
  `0x003b8030`, a WSL kernel); the Windows 11 laptop host with VBS and WSL2 says **physical**
  (EBX `0x002bb9ff`, SMBIOS ASUSTeK G614JV, ACPI IDs `_ASUS_`, `INTEL`, `MSFT` and others,
  PCI vendors 10DE, 10EC, 8086; run as a standard user). A nested hypervisor shows
  root bits too, so a VM vendor in SMBIOS still makes it a VM.

Not run: the runners (Windows and macOS compile only in CI; the Linux hooks file compiles in
the build container), the Inno Setup `[Code]`, the udev rule, an elevated `define` through the
helper, a real sleep with the hooks.

Open: the AppImage stays on the memory anchor by design; after a key-only loss
(`anchored.key` unreadable but the counter there) the computer stays on memory and
`install_in` refuses ("already secured"), so Secure this computer must learn to recreate the
key (safe: old images can't decrypt); containers and Flatpak are not detected as VMs; the
macOS hook uses `NSWorkspace` (no `IOAllowPowerChange` acknowledgement).

## 6b. Installer step (decided 2026-12-08, built 2026-12-08, revised after review)

The step is one helper, `zafe-tpm-setup` (a bin of `crates/zafe-tpm`, reusing
`install_record`/`uninstall_record`). It only defines or removes the two NV indices and writes
the anchor record. **The elevated helper is never run from, and never writes into, a folder
the user can write.** The wrapped store key (`signing/anchored.key`, PCP key or sealed object)
is per user: the app creates it as the standard user the first time it opens a record
(`signing_store::open_anchor`), never the elevated step.

- **Windows: a per-machine install** (`PrivilegesRequired=admin`, `{commonpf}`, the folder
  page disabled, one UAC prompt at install), so the helper lives in an admin-only folder. The
  installer and the uninstaller run the helper only when `{app}` is under `{commonpf}` (an admin
  who forced `C:\Zafe` with `/DIR` gets no TPM step). After installing it asks once per
  machine (`HKLM\Software\Zafe\<app id>`, never in silent installs) and runs
  `zafe-tpm-setup define --app-id <app id>` (already elevated). **The anchor records live in
  the install folder**, `{app}\anchors\<user SID>-<app id>.bin`: the installer creates
  `anchors` with the normal Program Files ACL, which only administrators can ever create or
  change, so no user can pre-create it, own it or plant a link in it. (An earlier build used
  `%ProgramData%\Zafe\anchors` and fixed its ACL with `icacls`; a standard user can
  pre-create that folder and own it, and `icacls /T` then walks through a planted junction, so
  that code is gone.) The helper only runs from an install folder under Program Files
  (`SHGetKnownFolderPath(FOLDERID_ProgramFiles)`) whose owner is Administrators, SYSTEM or
  TrustedInstaller and whose DACL gives no write, create, delete, `WRITE_DAC` or `WRITE_OWNER`
  right to Users, Authenticated Users, Everyone or Interactive (`anchors::trusted_folder`); it
  checks `anchors` the same way, then writes the record with `create_new`, refusing reparse
  points, and refuses to run unelevated. The app applies the same checks before it reads its
  record. The user is the **logged-on user of the installer's session**
  (`WTSQuerySessionInformation`, then `LookupAccountName`): `WTSQueryUserToken` needs SYSTEM's
  TCB privilege, which an elevated installer doesn't have, and the session user is the right
  one for an over-the-shoulder elevation too. **Secure this computer** (bridge
  `secure_this_computer`) passes the app's own SID and elevates only that checked helper.
  Uninstall runs `undefine-all --app-id <app id>` (every user's record for this app), then
  removes `{app}\anchors`. The per-user PCP key is deleted only when the elevated uninstaller
  runs as that same user (the usual consent prompt); after an over-the-shoulder uninstall the
  other users' PCP keys stay behind, orphaned and useless (their counters are gone), and
  `anchored.key` files in user folders are never touched by an elevated process. Checked on
  the laptop as a standard user: Program Files, `Windows Defender` and `Common Files` pass;
  `ProgramData` (Users may create) and `C:\Users\Public` (Interactive may write) are refused.
- **Linux `.deb`:** the helper is at `/usr/lib/<pkg>/zafe-tpm-setup` (root-owned), and the app
  runs `pkexec` only on that path after checking the file and its folder are root-owned and not
  writable by others, through `/usr/bin/pkexec` by absolute path. The helper opens the TPM as
  root, then drops to `PKEXEC_UID` (or
  `SUDO_UID`) before touching any file, and refuses to run as root with neither. The record
  stays `<state dir>/anchor.bin`, written as the user. The package ships one udev rule,
  `/usr/lib/udev/rules.d/70-<pkg>-tpm.rules`:
  `SUBSYSTEM=="tpmrm", KERNEL=="tpmrm[0-9]*", TAG+="uaccess"`, and `postinst`/`postrm` only
  reload and re-trigger udev. It defines nothing.
  **What the rule allows** (from the udev, logind and kernel documentation; not yet tried on
  a Linux machine with a TPM): `uaccess` gives the user of the active local seat an ACL on
  `/dev/tpmrm0`, so any process of that user can send TPM commands through the kernel's
  resource manager (unlike Windows TBS, Linux filters no command). With an empty owner auth
  that includes defining and undefining owner NV indices, and using or exhausting TPM
  resources. For Zafe that can only destroy: removing or redefining our counter destroys the
  store (§6e: a new counter starts above every value any counter held), and bumping it does
  the same. It also lets that user's processes use the TPM for anything else the owner
  hierarchy allows with empty auth, which a `tss` group membership would allow too; the rule
  is per seat rather than permanent. Without the rule the app can't read the counter as a
  standard user, so it is required for the counter anchor on Linux.
- **AppImage:** no helper, no udev rule, **no elevated step at all** (`pkexec` on a file in a
  user-writable mount is the same escalation): it runs on the memory anchor, and
  `secure_this_computer` returns that as the reason.
- **macOS:** nothing (the iCloud counter is a later, opt-in piece); memory anchor only.
- **What the step records:** the indices it defined (a restored image brings the index back but
  not the counter value, which is the point).

## 6a. Hardware results (2026-12-07, one Windows 11 laptop)

Asus ROG Strix G614JV, Windows build 26300, Intel PTT (`INTC`), standard user, Modern Standby
(S0 low power idle) with hibernate on; DC "hibernate after" 3600 s, and it does hibernate from
standby in daily use (Kernel-Power 42 after 506).

- **Question 1, settled on this machine.** Through TBS as a standard user: `TPM2_NV_DefineSpace`
  (owner, empty auth) is refused by Windows itself (`0x80280400`, TPM_E_COMMAND_BLOCKED; it never
  reached the TPM, so no dictionary-attack count). From an elevated process (one UAC click, the
  "secure this computer" step) the same define succeeds: owner auth is empty here
  (`OSManagedAuthLevel` policy 5). The standard-user process then increments and reads that
  counter (1 → 2 → 3) without elevation. Test index `0x01504A5E` (counter, `AUTHWRITE |
  AUTHREAD | NO_DA`, empty auth) was undefined afterwards. Consequence for the design: with an
  empty index auth any local process can bump the counter, which only destroys the store (code
  that tampers with the TPM transport is out of scope, §6e)
  (lose the pool, a liveness cost), never revive a nonce. Still to check: other TPM makers
  (AMD fTPM, a discrete TPM), and machines whose owner auth isn't empty.
- **Reinstall (2026-12-08, same laptop).** A counter starts at the highest value any counter on
  the TPM ever held, across undefine and across indices: after a counter reached 3 and was
  undefined, a new one at the same index read 8 after five increments (3 + 5), the same index
  defined again read 9 after one, and a different index read 10. So undefine, define and an old
  image can't line up an old counter value with an old store on this TPM (TPM 2.0 Part 1,
  NV counter initialization; to confirm on AMD fTPM and a discrete TPM).
- **Stage 2 backends (2026-12-08, same laptop, standard user, `tpm_smoke exercise`).** A
  missing index answers `TPM_RC_HANDLE` (`0x8B`) to `NV_ReadPublic` and `NV_Increment`, read
  as gone. The Platform Crypto Provider creates a persisted RSA 2048 key without elevation
  (1.3-1.5 s), its export policy reads 0 (not exportable), RSA-OAEP with SHA-256 wraps and
  unwraps the 32-byte secret (unwrap about 90 ms), and once the key is deleted the unwrap is
  gone. `NCryptDeleteKey` refuses `NCRYPT_SILENT_FLAG` (`NTE_BAD_FLAGS`). Windows already
  holds owner-range indices here (`0x01800100`, `0x01810008`, `0x01820002`, `0x01880001`,
  `0x01880011`), so the define picks at random and skips them. The test index above
  (`0x01504A5E`) was outside the TCG owner range (`0x01800000-0x01BFFFFF`, TCG handle
  registry v1.1); the build uses that range.
- **Stage 2 backends on hardware (2026-12-08, same laptop).** `tpm_smoke define` (elevated,
  one UAC click) picked counter `0x0183AA33` and install id `0x01A5505C` in the TCG owner range,
  defined both, wrote and write-locked the id, and wrote `anchor.bin` (450 ms); the new counter
  started at 11, above the earlier tests' 10. `exercise` as a standard user: install id matches,
  increment and read back 11 → 12 (30 ms), missing indices map to gone, the PCP key is created
  without elevation (1.8 s, export policy 0) and unwraps (85 ms), a deleted key maps to gone,
  the write-through rename works. `undefine` removed both indices. Linux is untested on hardware.
- **Review fixes (2026-12-08, same laptop, standard user).** The install id now ends with the
  counter handle and the store's associated data holds both handles, so an edited
  `anchor.bin` pointing at a lower counter destroys instead of reopening an old image. Counter
  reads and increments run under an HMAC session (unbound, unsalted, empty auth: the HMAC
  still covers the cpHash, which holds the index Name), with the Name computed from an
  `NV_ReadPublic` just before. Measured: a session on a null-hierarchy noDA HMAC key works
  through TBS (about 60 ms with key creation) and the same session with a wrong Name is
  refused (`TPM_RC_BAD_AUTH`); our Name computation matches the TPM's on all five Windows
  indices. Residual: whoever redefines an identical counter at the same handle gets the same
  Name, but a new counter starts above every value any counter held (above), so that can
  only destroy the store. A PCP key is created with `PCP_NO_DA_PROTECTION` (reads back 1),
  so a Windows Hello PIN lockout can't block unwrap.
- **Question 2, running.** A hidden logger (`WM_POWERBROADCAST` + `RegisterSuspendResumeNotification`,
  30 s heartbeat) records the next standby-to-hibernate.

## 7. Not verified

- Paper bodies of MuSig-DN, GKMN21 and Kondi-Orlandi-Roy: abstracts, the authors' slides and
  blog post only. Arctic was read in the authors' PKC copy.
- Windows: the TBS standard-user allow-list, the storage owner authorization on a
  Windows-provisioned TPM, where Platform Crypto Provider key files live, and whether
  `PBT_APMSUSPEND` arrives before a Modern Standby or critical-battery hibernate. Microsoft's
  own pages disagree on whether the owner password is kept.
- Virtual TPM behaviour on snapshot revert for Hyper-V, VMware and VirtualBox; VM Generation ID
  support in VMware, VirtualBox and clouds.
- macOS: any app-usable counter (none found, not proven absent); what honours the backup
  exclusion besides the system backup; whether a Secure Enclave key deleted from the keychain
  returns after a same-Mac restore; current `hibernatemode` defaults on Apple silicon.
- That hibernation maps to a TPM Restart (the spec text was partly lost in extraction).
- Whether the 2026 two-use forgery on MuSig2 carries over to re-randomized FROST (read as a
  summary of the blog post, not the full text).
- Nothing here was run. The designs in §4 are traced against the code, not tested.
