# Zafe on a phone and a computer: design

Date: 2026-12-06. Read-only study of `the repo` at `38668a6`. Paths are relative
to the repo. Every protocol claim cites file:line; anything I did not verify in code is marked
**(unverified)** or attributed to `AGENTS.md`.

## 0. Summary

- **A seat is one device.** Nothing in the protocol or the app says so today, and nothing
  enforces it. A backup restored on a second device gives two live devices with one key. That
  is not a direct funds risk, but it stalls signing in several ways and breaks one invariant
  in spirit. A raw copy of the app's files (which only a computer makes easy) is worse: it
  duplicates FROST nonces.
- **Recommendation.** Ship desktop as a full signer app, with three launch blockers fixed:
  nonce files bound to the machine, a "seat is on another device" guard derived from the log,
  and honest restore copy. None needs a protocol or relay change. Then build the **linked
  computer** (view, draft, never sign) as phase 2: it needs relay work (a reader key, modelled
  on the pending seat key) but no `VAULT_EVENT` bump. A consented seat hand-over with a new
  key, and auditor mode, are phase 3.
- **The linked computer never holds the member's seeds, the key share or `sk`.** It holds the
  UFVK, the log key and a key of its own. It can't vote, reject, propose or write the log. It
  drafts; the phone builds, shows and signs.
- **Main risks.** (1) A computer is a weaker place for a key share and for `qsk` than a
  phone; a second seat on a computer lowers the real threshold. (2) View access given to a
  computer can never be taken back (no log-key rotation, UFVK is permanent). (3) Nonce files
  on a file system that takes snapshots: three signatures from one nonce leak the share
  (§1.3). (4) Any new log event is an every-member upgrade gate, so the plan avoids one until
  phase 3.

---

## 1. Today: one seat on two devices

There are two ways to get there, and they behave differently.

- **Backup restore** (`.zafebackup` or the text form). The backup holds the identity seeds,
  the material, the invite, names and the log copy (`crates/zafe-core/src/backup.rs:68-75`).
  It holds no nonces. The restored device gets the same identity key, the same FROST share,
  the same `sk`, and marks `POOL_RESET` (`app/lib/src/providers/vault_provider.dart:374`,
  `app/rust/src/api/proposals.rs:438-441`).
- **Raw state copy**: the app's support directory and its keychain entries copied or rolled
  back (Time Machine, a synced home folder, a VM snapshot, disk imaging, Migration
  Assistant). This also duplicates nonce files, pool nonces, kept votes, leader files and the
  log copy. Android blocks it (`app/android/app/src/main/res/xml/data_extraction_rules.xml`
  excludes every domain). A desktop OS does not.

### 1.1 Does the app warn today?

No. The restore screen has a title, a file picker and a passphrase field and nothing about the
old device (`app/lib/src/features/backup/restore_screen.dart:125-228`). `addRestoredVault`
only refuses a vault that is already on *this* device (`vault_provider.dart:369-371`). The
spec's only note is the reverse case: a backup from before a seat move has a dead identity
(`spec.md:677`). No code path detects a second holder of the key.

### 1.2 Backup restore: device A (original) and device B (restored), both live

| Area | What happens (code) | Class |
|---|---|---|
| **Inbox reads** | Deliveries are stored per recipient *key* and read by it (`crates/zafe-relay/src/lib.rs:2259`). A and B see the same inbox. Clients always read from cursor 0 (`node.rs:3791`). | - |
| **Inbox acks** | An ack deletes by cursor for that key (`lib.rs:2305`), so whichever device acks first deletes the message for both. `respond` acks a `SigningRequest` when it holds no nonces and no kept reply for it (`node.rs:3834-3836`). B has no nonces for A's approvals, so **B deletes the signing requests A was meant to answer**. `respond` also acks every setup-kind envelope (`node.rs:3793-3804`). | **Stall** (the leader waits, marks the signer silent, the round needs "Start over") |
| **Envelope seqs** | The relay keeps one last seq per (mailbox, sender) and answers 409 to a seq at or below it (`lib.rs:270`, `lib.rs:2154`). Each process's counter is a microsecond clock (`node.rs:260`). The device whose clock is behind gets 409 until its clock passes the other's last send; `send_fresh` retries three times at once, which doesn't help (`node.rs:281`). Signing requests don't go through `send_fresh` at all (`node.rs:3684`). | **Stall**, intermittent |
| **One-tap pool** | B's first `list_proposals` logs `PoolReset` when the seat's pool has unassigned commitments (`node.rs:3065-3080`), which truncates the pool for the *author key* (`vault.rs:83`, `vault.rs:988`): A's unassigned commitments are retired while A still holds their nonces. B then publishes its own (`node.rs:3087-3106`). A sees a full pool and doesn't top up (`node.rs:3087`), but holds no nonces for it. | **Stall**: A can no longer one-tap |
| **One-tap approve on A** | `approve_loaded` uses one-tap only if every assigned commitment is in the local pool store (`node.rs:2878-2884`). On A it isn't, so A falls back to an interactive vote, which blocks one-tap for the whole proposal (`AGENTS.md` "one_tap_blocked"). | **Stall** (slower signing for everyone) |
| **Proposals assigned before the restore** | Commitments already assigned to open proposals stay assigned; only A has their nonces. B shows `needs_new_proposal` / interactive fallback (`AGENTS.md` "Restore vs one-tap"). | Stall |
| **Interactive nonces** | Created per device at approve time and never in a backup, so A and B never share one. B is told to approve again: `needs_reapproval` is true when the logged approval's nonces aren't here (`app/rust/src/api/proposals.rs:361-364`). B's vote **replaces** A's logged commitments (`vault.rs:756`). A's stored commitments now differ from the log, so A's next approve reposts its own (`node.rs:2913-2921`). The two devices overwrite each other. A request built from one device's commitments is refused by the other (`session.rs:306-309`) and never signed twice: the nonce is taken before the share is made (`session.rs:311-313`). | **Stall / confusion**, no leak |
| **A share leaves only for logged votes** | Holds. `check_request_logged` compares against the latest logged vote (`node.rs:3722-3755`), whichever device wrote it. | Safe |
| **Reject never follows a released signature** | One-tap: safe, the refusal comes from the log (`p.shares` has the key, `node.rs:3455`; replay refuses to replace it, `vault.rs:719-725`). Interactive: once the proposal is possibly signed, B's reject is refused because B's nonces aren't here (`node.rs:3459`, `3464`). **But B can first approve again** (it is prompted to, above), which gives it nonces of its own; then `held` is true (`node.rs:3458`) and the reject is logged, although A may already have released a share on A's commitments. The proposal shows Rejected while a signature can exist. `possibly_signed` is only ever set (`vault.rs:768`), so holds, "still sendable" and "Sent anyway" still cover it (rule 5). | **Invariant broken in spirit; confusion**, bounded by rule 5. Not a theft: t members did approve |
| **Leader files** | `.req`, `.own` and `used_commitments.bin` are local (`state_dir.rs:3-14`). B, leading the same proposal, has no used set, so it builds a request over commitment sets A's round already consumed (`node.rs:3600` only skips sets this device knows). Signers who answered A have deleted those nonces and ack B's request away (`node.rs:3834`). B itself can't sign A's commitments. | **Stall** |
| **Pushes** | One token per (mailbox, member), replaced on register (`lib.rs:284`, `lib.rs:2089`). The last device to register gets every push; the other gets none. | **Stall / confusion** (missed approvals) |
| **Long polls, rate** | Both devices share one key's rate bucket (300/min, `limits.rs:47`) and its two wait slots (`wait.rs:9`, `wait.rs:64-65`). | Confusion (429s under load) |
| **Relay quotas** | Storage caps are per key or per pair (`quota.rs:63-68`), so two devices share them. No new exposure for other members. | None |
| **Safety pins** (`safety.pin`, `safety.secret`) | Setup only, deleted by `forget_keygen` (`AGENTS.md`). A backup can't exist before setup ends. | None |
| **Recovery pins** (`recovery/`) | Belong to a phone that is recovering a seat, before it has a vault. Not in backups. | None |
| **Helping a seat move** | Each device makes its own RTS part 1 when it has no saved state (`repair.rs:845-870`) and its own 72 h record (`repair.rs:904`). Other helpers keep the first delta they see per (move, attempt, sender) (`repair.rs:762-764`). Two different sharings from one helper key give sigmas that don't add up; the recovering phone's share check fails. No leak: each run is a fresh additive sharing, and the new phone learns only differences of values a helper already holds. | **Stall** of someone else's recovery (needs a retry) |
| **Keep my seat** | Either device can sign the one keep a seat gets (`repair.rs:554-568`; round 0 only). A thief holding one copy can burn it, or void the owner's real recovery once. Covered by the existing residual ("a keep counts for the seat's lifetime", `docs/security-review-2026-11.md:527`). | Confusion; delays a recovery by a round |
| **Relay moves** | The "one move per phone" rule is a local file (`moves.rs:197-207`). Two devices can each send an arrival for a *different* move with the same key. In a 2-of-3 (m = 2) that lets two moves from one base both reach m, which every phone refuses (`TwoMoves`, `AGENTS.md`). Needs two moves started at once. | **Stall**, rare |
| **Vault log, log copy** | Both append with the same author key. Appends are compare-and-swap on the relay (`lib.rs:2384-2386`) and the client retries after catching up (`node.rs:2022-2037`). Each device keeps its own verified copy. | Safe |
| **Wallet DB** | One SQLCipher file per device, key derived from seeds and vault id (`wallet.rs:101-107`). Each device syncs on its own; note holds are recomputed from the log. | None |
| **The lost-phone case** | A restore does **not** disable the old device. A thief with the unlocked old phone keeps voting. Only a seat move (new identity) removes the old key from the log and relay, and even that recreates the *same* share value (`spec.md:673`, "repair recreates the share at the member's existing identifier"). | **Security**: users assume restore = recovered |

**The reject row is not only a clone effect.** It works on a single restored phone whose old
one is gone: the old phone approved interactively and released its share, the restored phone
is prompted to approve again, does, and then rejects. Present-day finding, bounded by rule 5;
fix in §4 Q7.

So for backup restore: no path found that leaks a share or signs something t members didn't
approve. The damage is stalls, missed pushes, one-tap degraded to interactive for the whole
vault, and a reject that can follow a released share.

### 1.3 Raw state copy: the funds-risk path

A copied or rolled-back state directory carries the same nonce files. `NonceKey` is derived
only from the identity seeds and the vault id (`nonce_store.rs:18-24`), so any machine with
the seeds reads them.

**The algebra.** A signature share with re-randomized FROST is
`z = d + e·ρ + λ·c·(s + α)`. `d`, `e` (the two nonces) and `s` (the share) are unknown; `ρ`,
`λ`, `c` and `α` are known to the co-signers. Each extra signing with the same nonce pair under
a different signing package adds one equation and no unknown. Two signings leave three
unknowns in two equations. **Three signings with one nonce pair give the share.** Counting
across many nonce pairs doesn't change that: k pairs used twice give 2k equations for 2k + 1
unknowns. So one copy (two states) is never enough alone; a second copy or a second rollback
is.

**Interactive nonces.** One dishonest co-signer is enough to make three different packages:
it leads the round, and it may replace its own logged commitments between requests
(`vault.rs:756`). Each copy checks the request against the log's latest votes
(`node.rs:3841`), finds its nonce file present (`session.rs:300-313`) and signs. With three
live copies of one nonce file, that co-signer learns the victim's share. In a 2-of-3 it can
then spend alone.

**Pool nonces.** With an honest relay both copies sign the same package (the log assigns each
pool commitment to one group and spend of one proposal), so the shares are identical. A relay
colluding with a member can show each copy a different continuation of the log: each copy
only checks that the relay still holds *its own* last entry (`AGENTS.md` "Rollback and loss").
Then one pool commitment is assigned to different proposals on different copies. Same count:
three copies.

**Class: funds risk**, narrow (three states of one nonce, plus a dishonest co-signer, plus
for pools a colluding relay). It does not exist on Android. It is the reason `AGENTS.md`
says "the directory must be excluded from backups/device transfer". Desktop has no such
exclusion today, which makes this a launch blocker for any desktop build that holds a seat
(§3.1).

Other effects of a raw copy: everything in §1.2, plus two leaders holding the same `.req`
(harmless: requests are deterministic) and the same kept votes (reposts are idempotent).

---

## 2. Options for phone + computer

Threat model for the computer, compared with the phone: no per-app sandbox (any process of
the user reads the app's files; on Linux and Windows often the keystore too), malware is
common, the machine may be shared or managed by an employer, disks get imaged and synced,
there is no hardware-backed unlock on many machines, and no push (the app works only while
open). The phone is the better signing device and the better trusted display.

### 2a. Independent seats (the computer is its own member)

**What it is.** The computer joins at vault creation with its own identity, share and
safety words, like any member. Nothing new in the protocol.

**What it does to t.** t counts devices, not people. In a 2-of-3 where Ana holds two seats,
Ana signs alone, and whoever takes both of Ana's devices does too. The other member can no
longer stop anything. The relay and the log can't tell two seats belong to one person, and
shouldn't.

**Each seat is another copy of `sk` and `qsk`.** Every member holds them
(`spec.md:78-81`); "against a quantum adversary the threshold falls to one member". A seat on
a computer puts `qsk`, full view access and a key share on the weakest device in the group.

**n grows.** More seats push C(n, t) toward the one-tap limit of 64 groups
(`vault.rs:1272`), after which signing is interactive.

**It can't be added later.** Adding a member to an existing vault is planned, not built
(`spec.md:658`, `spec.md:685`). Today an independent seat exists only if the vault was
created with it.

**When it's right.**
- A desktop-only treasurer (no phone seat at all).
- A personal vault: one person, 2-of-3 over phone, computer and a third device or a trusted
  person. Here "two of my devices" is the point: losing or leaking one device loses nothing.
- A group that wants a seat held by an always-on machine (the CLI member already works this
  way).

**How setup can say it honestly.** The app can't know who holds what, so it says what t
means, once, where t is chosen, and nowhere else:

> Create vault, under the approvals picker: `2 of 3 devices approve each payment.`
> Help (one line): `A person with two devices here counts twice.`

**Verdict.** Supported as-is (it is just a member on another OS), never suggested to someone
who already has a phone seat, and subject to the storage blockers in §3.1.

### 2b. A cloned seat, live on both devices

**Why it is broken today:** §1.2, row by row.

**Why it is unsafe in principle.** One identity key and one share on two devices means:
either device's compromise is the seat's compromise; neither can be revoked without the other
(same key); and the weaker device now holds `sk`. Nothing is gained over 2d except the
ability to approve from the computer, which is exactly the capability we don't want on the
weaker device.

**Could coordination make it safe?** It would need all of:
1. **Per-device nonce ownership**: each device's pool and interactive commitments tagged with
   a device key in the log, so replay never assigns device A's commitment to device B. That is
   a new event format and a new assignment rule, gated on every member (`AGENTS.md`: "any
   change to one-tap assignment must be gated on every member").
2. **Per-device delivery**: relay inboxes and push tokens per device, and acks that don't
   delete for the sibling. A `RELAY_API` body change.
3. **One intent per seat**: approve on one device and reject on the other must resolve
   deterministically, and "reject never follows a released signature" needs each device to
   know what the other released. That needs either a log entry per released share (new
   traffic, and it tells the relay when signing happens) or a device-to-device channel that
   must be reachable before every reject.
4. **Shared leader state** (`used_commitments`), shared seat-move records (`.seen`, deltas),
   shared move state.
5. **Device certificates**: the member key signing device keys, in the log, so one device
   can be dropped. This is add/remove member in miniature.

That is the cost of "add a member" plus per-device plumbing, and the result is weaker than
two independent seats (which at least have independent shares) and weaker than a linked
computer (which can't sign). **Not worth building.** The right response to clones is to
detect them and make one device step back (§3.1).

### 2c. Moving a seat (one device at a time)

Two mechanisms exist; neither is a finished "move to this computer".

**c1. Backup and restore (same key).**
- Exists: export on the phone (`app/rust/src/api/backup.rs:68`), restore on the new
  device (`app/rust/src/api/backup.rs:118`), log copy installed and verified, `PoolReset`.
- Missing: nothing disables the old device (§1.2). Open interactive approvals are lost
  (their nonces stay behind) and need approving again. The 12-word passphrase and the backup
  file now exist as a second way into the seat, forever. No copy explains any of this.
- "Old device disabled" rests on the old app removing the vault. A kept copy of the old
  device still signs.
- Vizor's Wallet Link (the coordinator's study, `research-vizor-desktop.md` item 5) is this
  pattern automated: a one-time AES-GCM package with the mnemonic, uploaded to a relay and
  imported by scanning a QR, with a recovery journal for interrupted imports; after it each
  install is independent. For a single-key wallet two holders of the mnemonic are harmless.
  For Zafe the same pattern produces §1.2. What is worth taking from it: the QR-started,
  relay-carried one-time package and the interrupted-import journal, as the *transport* for
  a move or a link. What can't be taken: "then both installs are independent".

**c2. Seat move (new key), as built for a lost phone.**
- Exists: `repair.rs`, `ReplaceApproval`, pending moves, 72 h wait, `KeepSeat`, the relay's
  pending key and finish (`spec.md:660-675`).
- It gives the new device a new identity; the log and relay then ignore the old key. That is
  a real "old device disabled" at the protocol level.
- Costs for a voluntary move: t co-signers other than the mover must approve, compare
  safety words with the new device, stay online, and wait 72 h; the old key can't help its
  own seat (`AGENTS.md` "A live seat doesn't move").
- It recreates the **same share value** (`spec.md:673`). The old device's share stays valid
  mathematically; only its standing in the log is gone. Killing the share needs a refresh
  (planned, `spec.md:689`).

**What a proper hand-over needs (phase 3, §3.3).** The old device is present and willing, so
neither RTS nor the 72 h wait protects anyone: the wait exists so the old phone can object
(`docs/security-review-2026-11.md:123-133`), and here it is the one asking. The old device
can seal its share and `sk` straight to the new device (ML-KEM layer required, since `sk`
crosses: `AGENTS.md` "`sk` never crosses the relay under X25519 alone") and sign the switch
to a new key itself. That is a new log event, gated on every member, and a relay route that
adds a pending key; the relay's swap still waits for co-signers' finishes (§3.3).

**Verdict.** v1: c1 with the guard that parks the old device (§3.1). Phase 3: the hand-over
with a new key. c2 as built stays what it is for: a lost phone.

### 2d. A linked computer (view and draft; the phone signs)

The recommended answer for "I have a phone seat and want the big screen".

#### What the computer holds

| Holds | Does not hold |
|---|---|
| A key of its own (identity seeds: Ed25519, X25519, ML-KEM), fresh per vault like member identities (`spec.md:198`) | The member's identity seeds |
| The vault descriptor, which carries the UFVK (`vault.rs:168`) | The FROST key package |
| The log key and epoch | `sk`, so no `nk` derivation path, no `qsk`, no `qk` |
| The vault's relay URL and label | The relay's create token |
| The owner's public key (whose computer it is) | Nonces of any kind |
| Its own verified log copy and its own SQLCipher wallet DB (key from *its* seeds) | |
| Names the phone sends it | |

This is a new versioned type (`VIEW_MATERIAL` 1), separate from `VaultMaterial`
(`node.rs:288`), so code that needs a share or `sk` can't be called with it. Today every
`fvk` use goes through `material.vault_keys()`, which derives from `sk`
(`node.rs:366-372`); the view path needs an `fvk` parsed from the descriptor's UFVK and
checked against the descriptor's address (`node::check_address`). The wallet imports the
UFVK as `AccountPurpose::ViewOnly`, not `Spending` (`wallet.rs:539`), so the computer can't
build a spend even by mistake.

Since no `sk`, `qsk` or `qk` crosses, the ML-KEM rule doesn't strictly apply to the link.
Use the layer anyway: the UFVK and the log key deserve it and `zafe_core::pq` exists.

#### What it can and can't do

| Can | Can't |
|---|---|
| Show balance, history, the receive address, signers, open payments and their approvals | Approve, reject, cancel, name itself, keep a seat, approve a seat move, sign a relay move arrival (all are signed by the member key) |
| Export the history CSV | Append to the log: the relay requires poster and author to be members (`lib.rs:2362`, `2366`), and replay ignores non-members (`vault.rs:623-625`) |
| Draft a payment for the phone | Build a PCZT, choose `alpha`, prove or broadcast |
| Receive names and read state from the phone | Read anyone's inbox but its own; send to anyone but its owner |

**Why not propose from the computer.** A `Proposal` entry must be authored by a member. A
second authorship rule would be a new event version (every-member gate). More important: the
phone must be the device that turns intent into a transaction, because the phone is the
display the person trusts. So the computer sends **intent** (recipients, amounts, memo: a
ZIP 321 payment request) and the phone runs today's `propose` and `approve_after_propose`
(`node.rs:2759`). A compromised computer can then at worst suggest a payment the person
reads, in full, on the phone.

**Why never reject.** A reject is a vote. Enough rejects close a payment for everyone
(`vault.rs:761-762`). It stays on the phone.

**`alpha`.** `AGENTS.md`: "`alpha` links `rk` to `ak`: it never leaves the members". A
computer that reads the log holds every proposal's PCZT, `alpha` included. The argument that
this is acceptable: `alpha` is dangerous to someone who knows `ak` but can't otherwise tell
which actions are the vault's; the computer holds the UFVK, which already identifies every
vault action. `alpha` adds nothing to what the UFVK gives. It still never crosses the relay
in the clear (the log is encrypted) and the computer never exports a PCZT. The invariant's
wording should become "never leaves the vault's key holders (members and their linked
computers)". **This is an amendment to a binding invariant and needs the user's yes** (§4).

**One-tap shares are in the log.** Any log reader holding a complete group's shares can
aggregate, prove and broadcast that payment (`AGENTS.md`: "anyone can send it"). A linked
computer therefore *could* send a payment that t members approved, including a cancelled one
that was never swept. That is rule 5 ("signed stays live"), not a new power, but it is a new
holder of it. The linked app never does it; malware on the computer could.

#### Linking

Signal's shape: the computer shows a QR, the phone scans it. Computers often have no camera;
phones always do.

1. **Computer**: makes its identity for this link and shows a QR:
   `zafe-link-v1:` + {its identity public key, the hash of its ML-KEM key, a 32-byte one-time
   secret `s`, the server it will listen on}. Valid 2 minutes.
2. **Phone** (Signers > Linked computer > Link, behind `confirmUnlock`): scans, picks the
   vault if it has several, then:
   - posts a **grant** to the vault's relay (below), signed by the member key;
   - sends an envelope to the computer's key through that relay: its member public key and
     an HMAC under `s`.
3. **Computer**: polls `POST /v1/mailboxes` on its server until the grant lists it (the
   route already serves pending seat keys this way, `lib.rs:1932-1953`; the recovering phone
   uses the same fallback, `spec.md:668`). It reads the hello, checks the HMAC, pins the
   member key, publishes its ML-KEM key, and shows four words.
4. **Both screens show four words**: BIP-39 words over (`s`, computer key, member key, vault
   id). The person reads them side by side and taps **Words match** on the phone.
5. **Phone** sends the view material sealed to the computer (HPKE and ML-KEM), with its
   current log anchor (`LogAnchor`, `node.rs:1558`).
6. **Computer** checks the UFVK against the address, loads the log, checks it against the
   anchor (as a recovering phone does, `AGENTS.md` "Anchors"), saves, and starts syncing.

*Why words on top of a QR.* The QR authenticates the computer to the phone. The other
direction is what matters: if someone else's vault lands on the computer, the person hands
out the wrong receive address. An attacker who never saw the QR can't forge the HMAC. One
who did (a camera, screen-capture malware) could race the phone with a vault of its own; the
words then differ unless it grinds 2^44 keys inside the 2-minute window. A stricter variant
reuses the per-co-signer commit-reveal of seat recovery (`repair::recovery_checks`), which
makes the match a one-shot guess regardless of time (rule 1). See §4 Q6.

*Which server.* The phone never contacts a server the vault doesn't use (privacy: a
private-relay group shouldn't touch Zafe's hosted relay). If the vault's server differs from
the one in the QR, the phone says so and the person types the server on the computer, as on
the Create and Recover screens.

*Compared with Vizor's Wallet Link*: same start (QR, relay-carried one-time package). The
package here is view material, not the spending secret, and the link persists as a revocable
relay grant instead of ending in two independent wallets.

#### Relay: a reader key

The relay already has one class of non-member key: the **pending seat key**, which "may
receive deliveries and read its inbox, the member list, the (encrypted) log and the
mailboxes it is pending in, never write" (`spec.md:668`; `pending_member`, `lib.rs:1461`;
checked in `inbox` `lib.rs:2250-2254`, `inbox_ack` `2292-2296`, `log_read` `2456-2460`). A
reader is that, tied to a member instead of a move.

- **Table** `readers (mailbox, reader_sig, reader_enc, member, granted_day, last_seen_day)`,
  primary key (mailbox, reader_sig), index on `reader_sig`. `RELAY_DB` 9. Added to
  `delete_mailbox` (`lib.rs:767`) and deleted with the member's row when a seat finishes
  (`lib.rs:1628-1632` already deletes the old member and its push token).
- **Routes** (new, so no `RELAY_API` bump; a bare 404 is an older relay, `AGENTS.md`
  "Labels"):
  - `POST /v1/reader/grant`: signed by a member over (label, vault id, reader identity,
    timestamp). At most 2 readers per member. Idempotent.
  - `POST /v1/reader/revoke`: signed by the member (its own readers) or by the reader
    (unlink from the computer).
  - `POST /v1/reader/list`: signed by the member; its readers with `last_seen_day`.
- **Existing routes that accept a reader** (no body change): `/v1/log/read`, `/v1/wait`,
  `/v1/mailbox/members`, `/v1/mailbox/info`, `/v1/mailboxes`, `/v1/inbox`, `/v1/inbox/ack`
  (own inbox only).
- **Sending**: `/v1/envelope/send` accepts a reader as sender only to `Recipient::One(its
  member)`, and a member to `Recipient::One(its own reader)` (`lib.rs:2129-2145` is where
  recipients are resolved). `Recipient::All` never includes readers.
- **Never**: log append, reseed, push register, seat routes, threshold, grant.
- **Hardening (rule 7)**: grant and revoke signatures are verified before the lock
  (`verified`, `lib.rs:1121`), then one membership read and one bounded row write. The grant
  is charged to the member's key. A reader's requests are charged to the reader's own rate
  bucket and wait slots; at most 2 readers per member bounds the extra load at 3× one
  member's.
- **Quotas**: a reader's envelopes fall under the per-pair caps (256 envelopes, 2 MiB,
  `quota.rs:63-64`), and the pair is (reader, its member), so a reader can fill only its
  owner's slot for itself. It can't write the log, so the author cap is untouched.
- **Expiry**: a reader's requests don't call `touch`; only members keep a vault alive. A
  reader not seen for 90 days is pruned.
- **Membership check**: `check_relay_membership` compares member lists only
  (`AGENTS.md`); readers aren't members, so it is unaffected.

- **Client rule that needs a named exception.** `AGENTS.md`: "clients drop envelopes ...
  from non-members", and `read_inbox` does (`node.rs:1389-1391`). A reader isn't a member,
  so link envelopes get their own read path (`link::read`): it accepts exactly one sender
  (the phone: its own granted reader; the computer: its pinned member), only the link
  kinds, verifies the signature and seq as `read_inbox` does, and acks what it handled.
  `read_inbox` keeps dropping them, so `respond` never sees or acks one. This exception
  goes into `AGENTS.md` beside the `alpha` wording.
- **Relay moves and reseeds don't carry grants** (they live only on the relay). After a
  reseed of the same relay, the phone's next refresh finds a reader it has on record missing
  from `/v1/reader/list` and grants it again (an approval already given). After a relay
  move, the phone grants on the new relay when *it* follows, and sends the computer a sealed
  notice through the old relay; the computer shows `Grants moved to relay.dao.org` [Follow]
  and connects to the new relay only on that tap, like a member (`AGENTS.md` "Nothing
  connects to a new relay before the member's tap").
- **403 is not "unlinked".** A revoke leaves a tombstone, and the relay answers a revoked
  reader with a distinct `READER_REVOKED`; only then does the computer delete its data. A
  plain 403 or an unknown mailbox (reseed in progress, move not followed) shows
  `Not linked on this server. Open Zafe on your phone.` and keeps everything.

**Why the grant is not in the log.** A log event would be an every-member gate: an app on an
older `VAULT_EVENT` ignores every entry with a higher tag (`vault.rs:379-384`), and an
updated app tags *all* its entries with the new version (`vault.rs:371-373`). A relay-side
grant needs no member to update. The cost: co-signers can't see that a member linked a
computer, and a relay could hide a grant from the member's own list. See §4 Q4.

#### Revocation and a lost laptop

- **Unlink** on the phone posts a revoke. The relay stops serving the reader. The computer
  shows "Unlinked" on its next read (`READER_REVOKED`, above) and deletes its data.
- **A lost or stolen laptop keeps what it has.** The UFVK can't be revoked without moving
  funds to a new vault (`spec.md:841`), and the log key has no rotation yet (`spec.md:74`).
  After a revoke the thief can still scan the chain and see every past and future payment.
  It can't see new proposals (the relay refuses it) and can't spend. The copy must say this
  when linking, not after.
- **A seat move** (lost phone) deletes the old key's readers with it; the new phone links
  again.
- **A stolen unlocked phone** can link a thief's computer. The thief already holds more
  (the seat). The owner's recovery (seat move) removes it.
- **At rest**: view material is kept in the OS keystore and, on the computer, wrapped with
  an app passphrase (Argon2id, as backups use). Vizor does the same with a weaker KDF.

#### Versions and gates

| Format | Change |
|---|---|
| `VAULT_EVENT` | none |
| `RELAY_API` | none (new routes; existing bodies unchanged) |
| `RELAY_DB` | 9: `readers` table |
| `LINK_CODE` | 1, new (`zafe-link-v1:`) |
| `VIEW_MATERIAL` | 1, new |
| `LINK_MESSAGE` | 1, new (hello, view material, sync, draft payloads; padded to 1 KiB like move messages) |
| Envelope `Kind` | appended: `LinkHello`, `LinkMaterial`, `LinkSync`, `Draft`. An app that doesn't know a kind fails to decode that envelope and drops it from the page (`crates/zafe-proto/src/relay.rs:423-427`); `respond` skips kinds it doesn't handle without acking (`node.rs:3817`). These only ever travel between a member and its own reader. |

Gate: none across members. Both ends of a link are the same person's devices on the same
release. The relay must be promoted first (`AGENTS.md` "Promote the relay before an app that
needs it ships"); against an older relay the phone gets 404 on the grant and says so.

#### Privacy: what the relay learns

- That a member key has a reader key: this person uses a second device. Its IP and when it
  is online.
- Nothing about content. The reader gets the same ciphertext members get.
- Vaults aren't linked: the computer uses a fresh identity per vault, as members do. The
  usual caveat holds: one IP reading several mailboxes; Tor works on desktop too.
- Link traffic is sealed and padded. A draft is visible as "reader sent its member one
  envelope", which roughly marks "a payment is being prepared". The QR path (below) hides
  even that.

### 2e. Watch-only from a UFVK (auditor mode)

Tracker: "Import a vault as view-only (auditor mode from a UFVK)" (`docs/tracker.md:196`).

**Gives**: balance, incoming and outgoing history, amounts, memos, the receive address. No
relay access at all, so the relay learns nothing and nothing can be revoked or needs to be.

**Lacks**: everything that lives only in the log: open payments, who proposed and approved,
signer names, cancelled and rejected payments, the vault's name. No drafts (no channel to a
member). It can't tell a vault spend from an unapproved one.

**For an auditor it is the right amount.** For a member's own computer it is 2d without the
useful half. The two share code (view material without the log key, view-only wallet,
view-mode screens), so 2e is nearly free once 2d exists: an export of the UFVK and birthday
as a file or QR, imported on any install. Because view access is permanent, the export sits
behind `confirmUnlock` and the copy says "for good".

### 2f. Syncing a person's own non-secret data

| Data | Sync? | Why |
|---|---|---|
| Labels this phone gave signers (`names.json`) | Yes, phone → computer only | Useful on the big screen. One-way: a label drives who the person thinks approved; a compromised computer must not be able to rename signers on the signing device |
| The vault's local name | Yes, phone → computer | Same |
| Address book | No new sync | It is planned as log state (`spec.md:787`); the computer gets it from the log |
| Read state (which payments were seen) | Yes, both ways | Harmless; saves a second "new" badge |
| Drafts | Yes, computer → phone | The point of 2d |
| Tor on/off, Zcash server, lock settings | No | Per-device policy. Syncing Tor from a compromised computer could turn it off on the phone |
| Log copy | **Never** | Each device's own copy is its anchor against a relay rollback (`spec.md:295`). A synced copy is one anchor, not two |
| Wallet DB, balance cache | No | Rebuilt from the chain |
| Nonces, pool, kept votes, leader files, pins | **Never** | §1.3 |

**Channel**: envelopes between the member and its reader through the vault's relay, sealed
(HPKE; nothing here carries `sk`), padded, `Kind::LinkSync`. One small document, last writer
wins per field, sent when it changes and at most once an hour, acked by the receiver so the
pair cap never fills.

**Risks**: timing metadata to the relay (small; batched with existing traffic); label
injection (closed by the one-way rule); a stale computer showing old names (it shows the key
beside a claimed name anyway, `AGENTS.md` "Member names are claims").

**Two independent seats of one person** get no sync. The app can't know they are one person,
and shouldn't create a channel that says so.

### 2g. Comparison

| | Signs on computer | Holds `sk`/`qsk` | Protocol change | Relay change | Revocable | Verdict |
|---|---|---|---|---|---|---|
| a. Independent seat | yes | yes | none | none | no (no remove-member yet) | Allowed; only at creation; say what t means |
| b. Cloned seat | yes | yes | large | large | no | No |
| c1. Move by restore | yes (after move) | yes | none | none | old device: by its own app only | v1, with the guard |
| c2/3. Hand-over, new key | yes (after move) | yes | `VAULT_EVENT` 13 | 1 route (pending key) | old key: yes; old share: no | Phase 3 |
| d. Linked computer | **no** | **no** | none | reader key | relay access yes; view no | **Phase 2, the default for phone owners** |
| e. Watch-only | no | no | none | none | no | Phase 3, cheap after d |

---

## 3. Plan

Copy below follows the app's rules: few words, exact values, no toasts (notices and cards),
no sheet on a sheet, nothing interrupts unless it matters. "Device" replaces "phone" in
shared strings once a computer can hold a seat.

### 3.1 Phase 1: with the desktop launch

Goal: a computer can hold a seat safely; one seat stays on one device; nobody is led into a
clone. **No protocol change, no relay change, no version gate across members.**

#### A. Storage on a computer (launch blockers)

1. **Signing state stays on the machine.** `nonces/`, `pool/`, `leader/`, `repair/`,
   `sent/` and the single-file states (`state_dir.rs:1-14`) live under a local, non-roaming
   path: macOS `~/Library/Application Support/<id>` with the backup-exclusion attribute on
   the `signing` directory; Windows `%LOCALAPPDATA%` (never `%APPDATA%`, which roams); Linux
   `$XDG_STATE_HOME`. This closes Time Machine and roaming profiles. It does not close disk
   images or VM snapshots.
2. **Nonce files are bound to the install.** A random device secret, created once and kept
   only in the OS keystore, goes into a **separate key used only for nonce and pool nonce
   files**: `NonceFileKey::derive(seeds, vault id, device secret)`. `NonceKey` itself
   (`nonce_store.rs:18-24`) must not change: it also seals `keygen.state`, `safety.pin`,
   `safety.secret` (`app/rust/src/api/vault.rs:179`), the 72 h `.seen` record
   (`repair.rs:495-497`), kept votes and kept replies, where unreadable is an error or a
   refusal, not "missing". `NONCES` / `POOL_NONCE` 3; version 2 files still read. A state
   directory copied to a machine without that keystore entry has unreadable nonce files, and
   "unreadable nonce files = missing" (`AGENTS.md`) already does the right thing: approve
   again. A device that finds pool files it can't read, or has to create a new device secret
   while nonce files exist, sets the `POOL_RESET` marker. Phones adopt it too (cheap, and it covers iOS, whose backup exclusion
   is still open per `AGENTS.md`).
3. **One process.** A single-instance lock per state directory (Vizor does this on Linux and
   Windows). `FileNonceStore::take` survives two processes (`nonce_store.rs:109`,
   `164-190`), the leader files and pool top-up are not written for it.
4. **Secrets at rest.** `ZafeSecureStore` sets options only for iOS
   (`zafe_secure_store.dart:36-38`). Desktop needs: macOS keychain items device-only and
   not synchronizable; Windows DPAPI user scope; Linux Secret Service. On top, an app
   passphrase (Argon2id, the parameters backups use) wraps the identity seeds and material
   on every desktop OS: a keystore any process of the user can read is not a phone keystore.
   No Secret Service on Linux: the passphrase alone, and the app says so.
5. **Unlock.** `confirmUnlock` uses `local_auth`. Windows Hello and Touch ID where present;
   otherwise the app passphrase. Never "no gate".
6. **No push.** A computer checks only while Zafe is open (long poll, `/v1/wait`). Settings
   shows one line: `This computer checks for payments while Zafe is open.`

Residual, stated in `docs/` and the security page: a whole-machine snapshot restored
**twice** while a payment waits for this computer's signature, with a dishonest co-signer
leading the round, leaks this seat's share (§1.3). Phones don't have this. It is the main
reason the app steers phone owners to phase 2 instead of a second seat.

#### B. One seat, one device: the guard

**Detection, derived from the log.** A device keeps a small journal of the hashes of the
entries it appended itself, written durably *before* each append (in `append_on`,
`node.rs:2022-2030`, through `zafe_core::durable`). While catching up, an entry authored by
this device's own key whose hash isn't in the journal was written by another holder of the
key. Nothing new crosses the wire: a restored device already announces itself with
`PoolReset` and `Commitments` (`node.rs:3065-3106`).

- **Baseline.** On restore, and once on update for existing installs, the journal's baseline
  is the log length after the first verified load. Own-key entries before it are history,
  not evidence.
- **The journal is a file** in the vault's state directory, appended under the same lock and
  durability as nonce files and re-read from disk at every check, because the app's
  background checks (`app/lib/src/notifications/vault_watch.dart`) write from another
  isolate. A journal kept in memory would make the foreground park on its own background
  entries.
- **A restore always announces itself.** Today it writes `PoolReset` only if the pool has
  unassigned commitments, and otherwise a `Commitments` top-up (the target is at least 32,
  `node.rs:2998`, `3026-3029`), and only once `list_proposals` runs without error. Make it
  explicit: the first successful load after a restore logs `PoolReset` unconditionally.
- **On detection the device parks the seat**: it deletes its nonce and pool nonce files (if
  they were copied they are now shared; if not, they are retired or need a fresh approval
  anyway). It **keeps** kept votes, kept replies and `.taking` claims: `reject` reads them to
  know a share may have left (`node.rs:3455-3464`), and with the nonces gone `reject` errs on
  the safe side (`approved_here && !held`). It sets the `POOL_RESET` marker, and stops everything that acts for the seat without
  a tap: `respond` (so it stops deleting signing requests, `node.rs:3834`), pool top-up,
  push registration, helping seat moves, version announcements. It still reads and shows the
  vault.
- **Unreadable journal = parked**, never a fresh start.
- **Taking the seat back** is one tap, **Use this device**: the device logs `PoolReset`
  (valid when the pool is empty too, `vault.rs:983-990`), resets its baseline, registers for
  pushes. The other device then detects *that* and parks. The seat's holder is, in effect,
  the last device to say so in the log.
- A raw copy is caught the same way: the first copy to write anything parks the others and
  makes them delete the shared nonces, usually long before a third use.

**Old device, Needs you card** (the only interruption):

> **Your seat is on another device**
> seen here 6 Dec, 14:02
> [Remove from this device]   ·   [Use this device]

(The time is when this device first saw the other's entry. `PoolReset` carries no timestamp,
`vault.rs:263`, and an entry's own time would be a claim.)

Tap on the card opens a screen (not a sheet) with the same two actions and one more row:

> **I didn't do this**
> Someone has your backup and its 12 words. They can't spend alone.
> Tell your co-signers, then move your seat to a new key.
> [Move my seat]

`Move my seat` opens the existing recover flow on this device with a new identity
(`/recover`): after it, the copied key is dead to the log and the relay. The screen links
one help line: `The copied key share stays valid until the vault moves to a new address.`
(true: §2c; the group may want a new vault.)

`Remove from this device` → `showAppConfirm`: `Remove Grants from this device?` /
`Your seat stays on the other device.` → the existing remove (`vault_actions.dart:119-120`).

Gated actions on a parked device (approve, reject, propose, keep) show the same card inline
instead of acting. No dead end: every state has "Use this device".

#### C. Restore says what it does

Restore screen (`restore_screen.dart`), one line under the title, before the file is chosen:

> Restoring moves your seat to this device. Remove the vault from the old one.

After a restore, if the first load finds own-key entries newer than the backup (the old
device was active after the backup was made), one notice on Home, once:

> Your old device was active after this backup. It will ask to step back.

#### D. First run on a computer

Welcome (`welcome_screen.dart:63`, `71`), unchanged first two actions, third reworded:

> [Create a vault]
> [Join with an invite]
> I already have a seat

`I already have a seat` → one screen:

> **A seat lives on one device**
> Keep it on your phone, or move it here.
> [Move it here]        → the existing "Do you have your backup?" step

Back is the other choice; there is no button that leads nowhere. (Phase 2 adds **Link to my
phone** above it, as the first button.)

Create vault, approvals picker: `2 of 3 devices approve each payment.` Help line:
`A person with two devices here counts twice.`

#### E. Changes, by layer

| Layer | Change |
|---|---|
| core | Own-entry journal (`durable`), detection in catch-up, parked state (`state_dir` const, sealed with the `NonceKey`), device secret in `NonceKey`, unconditional `PoolReset` for "Use this device" |
| bridge | `seat_status()` (active / parked since), `use_this_device()`, parked check in `respond`, `list_proposals` top-up, repair helper, push registration |
| app | Card, screen, restore line, welcome branch, desktop storage options, single-instance lock, passphrase wrap, unlock fallback |
| relay | none |
| versions | `NONCES` 3, `POOL_NONCE` 3 (v2 still read; the files sealed with `NonceKey` are untouched), new local formats `OWN_ENTRIES` 1, `SEAT_STATE` 1. Recorded in `AGENTS.md` |
| docs | `docs/app-notes.md` "Desktop"; `infra/site` docs: backup/restore page, a new "Phone and computer" page; `spec.md` §12.3, §14 |

**Migration.** Existing installs: baseline = current log length on first run; no user-visible
change. Existing nonce files (v2, no device secret) are read until used, new ones are v3.

**Version skew.** A member still on an older app doesn't park. Its clone on a new app does
once the old one writes. Worst case is today's behaviour, never worse.

#### F. Tests that prove it

Core (`crates/zafe-core/tests/seat_clone.rs`, through a real relay like `keygen_async.rs`):
1. Restore B while A is live: B's first load logs `PoolReset`; A parks on its next load; A's
   `respond` leaves a signing request unacked; B answers after re-approval; payment sends.
   (Write it to fail on today's code first: A acks nothing useful and B deletes A's request.)
2. A parked device never appends without `use_this_device`.
3. `use_this_device` on A parks B. Ping-pong ends with exactly one active.
4. Raw copy: two state directories from one snapshot; after either writes, the other holds
   no nonce or pool file. Then the three-package attack from §1.3 (a co-signer re-voting
   between requests) gets at most one share per nonce.
5. Baseline: a restore whose log has own-key entries after the backup doesn't park itself.
6. Unreadable journal parks. A crash between journal write and append doesn't park.
7. Nonce file sealed with device secret X is "missing" under secret Y; v2 files still read.
8. Reject after re-approval (§4 Q7): A approves interactively and answers the signing
   request; B (restored, A gone or not) approves again and rejects: refused, because the log
   holds an own-key approval of that proposal that isn't in B's journal and the proposal is
   possibly signed. Parking gives no ordering here (B can re-approve before A ever loads),
   so the rule is keyed on the journal, not on who parked. Fails on today's code.

App: a new flow in `scripts/appflows/flows.py` (a wiring bug class by construction): restore
on a second emulator while the first is live; assert the card on the first, a payment
approved from the second reaches the payee. Desktop: `bridge_e2e` run on Linux in CI with
the desktop state paths; a manual pass per OS for keystore, lock and unlock.

**Cost** (beyond porting the UI to desktop, which the Vizor study covers): storage and
keystore work per OS 1.5 weeks; guard in core and bridge 1 week; app screens and copy 0.5
week; tests and docs 1 week. **About 4 weeks.**

### 3.2 Phase 2: linked computer

Goal: someone with a phone seat sees the vault and drafts payments on a computer. The
computer can't sign, vote or write the log.

Ship in two steps so the first has no dependency on drafts over the relay.

#### Step 2a: link and view; draft by QR

**Computer, first run** → `I already have a seat` → **Link to my phone** (first button):

> **Link to your phone**
> On your phone: Signers › Linked computer › Link
> [QR]
> Expires in 1:58
> More options › Server: `relay.zafe.cash`

**Phone**, Signers tab, a row under the signer list: `Linked computer` → screen:

> **Linked computer**
> None
> [Link]

`Link` → `confirmUnlock` → scanner. After the scan, one screen:

> **Link this computer to Grants?**
> It will see the balance, history and payments, for good.
> It can't approve or send.
> [Link]

(If the phone has several vaults, a vault row sits above the text. If the QR's server isn't
the vault's: `Grants is on relay.dao.org. Set that server on the computer first.`)

Then both show words. Phone:

> **Same words on your computer?**
> `lamp · river · onion · quiz`
> [Words match]   [They differ]

Computer:

> `lamp · river · onion · quiz`
> Check these on your phone.

`They differ` → `Not linked. Someone else may have seen the code: show a new one.` and the
grant is revoked.

After `Words match`, the computer shows `Reading Grants…` then Home in view mode. View mode
is the normal app minus every signing action: no Approve, Reject, Cancel, no Signers
actions, no backup. Payments show their state (`2 of 3 approved`) and, where the phone
would show Approve: `Approve on your phone`.

**Pay on the computer** is the normal send form. Its button is `Send to phone`, which shows:

> **Scan with Zafe on your phone**
> [QR: a ZIP 321 request]
> 12.5 ZEC to u1…k3x9

The phone's scanner already takes `zcash:` requests (`payment_link.dart:18-19`) and opens
Pay filled in; the person reads the address and amount there and proposes. Nothing new on
the wire, and the relay sees nothing.

**Phone, Linked computer screen once linked:**

> **Linked computer**
> Linux · linked 6 Dec · seen today
> [Unlink]

`Unlink` → `showAppConfirm`: `Unlink this computer?` /
`It stops getting payments. It can still see the balance and history: that can't be undone.`

**Computer after unlink or seat move:** `Unlinked on 9 Dec.` [Remove vault] [Link again].

**Phone, unexpected reader** (the relay lists a reader this phone didn't link): a Needs you
card, `A computer you didn't link is reading Grants` [Unlink]. Derived from
`/v1/reader/list` against the phone's own record.

**Protocol, relay, storage:** §2d. Summary of work:

| Layer | Change |
|---|---|
| proto | `ReaderGrant`, `ReaderRevoke`, `ReaderList` bodies; `LINK_CODE` 1; `LINK_MESSAGE` 1; envelope kinds appended |
| relay | `readers` table (`RELAY_DB` 9, in `delete_mailbox` and seat finish), three routes, reader access on read routes, send rule for the pair, prune after 90 days unseen, `ZAFE_RELAY_*` setting only if the cap is made configurable (then the docs check needs it) |
| core | `ViewMaterial` (`VIEW_MATERIAL` 1), `fvk` from the descriptor's UFVK with the address check, view-only wallet import, `link` module (code, hello, words, material, anchor check), `load_log` for a reader identity |
| bridge | link calls on both sides, view-mode `material()`, typed errors (`RelayTooOld` on 404, `Unlinked` on 403) |
| app | Link screens both sides, view mode gating (one provider: `canSign`), `Send to phone` QR, Linked computer screen, the unexpected-reader card |
| docs | Site page "Phone and computer"; run-a-server page (new routes, storage); `spec.md` §2.1 (a new term), §6.1, §6.2 (what the relay sees), §13; `AGENTS.md` (reader rules, the `alpha` wording) |

**Gating.** No member gate. Relay first: testnet deploys on push, mainnet through
`relay-mainnet.yml`, both before the app release. Older relay: `This server can't link
computers yet.` on the phone before anything is sent.

**Tests.**
- Relay (`crates/zafe-relay/tests`): a reader reads the log, waits, reads and acks only its
  own inbox; gets 403 on append, reseed, push register, seat routes, grant, and on sending
  to anyone but its member; only a member grants; the cap; revoke by member and by reader;
  rows gone after seat finish and `delete_mailbox`; signatures checked before the lock;
  byte counters unchanged by reader reads; a reader never extends a mailbox's life.
- Core (`tests/link.rs`): end to end against a relay; a substituted hello (wrong HMAC)
  ignored; a hello from someone who knows `s` gives different words; view material
  round-trips and has no `sk` by type; a log that doesn't match the anchor is refused; a
  reader's log copy refuses a rolled-back relay like a member's does; `respond` on the phone
  neither acts on nor acks link kinds it doesn't own.
- Negative build test: no function taking `VaultMaterial` is reachable from the view-mode
  bridge surface (a compile-time split is the proof).
- Script `scripts/link-e2e.sh`: CLI member + CLI reader (`zafe link`), pay by ZIP 321 text.
- App flow: link, see a payment appear on the computer, unlink.

**Cost.** Relay 1.5 weeks; core and bridge 2 weeks; app both sides 2 weeks; tests, docs,
relay promotion 1 week. **About 6.5 weeks.** An outside look at the reader routes and the
link exchange is worth adding to the audit scope (`docs/audit-scope.md`).

#### Step 2b: drafts and names over the relay

- **Draft**: `Send to phone` also sends a `Draft` envelope (the ZIP 321 string, padded) to
  the member. Phone, Needs you card:

  > **From your computer**
  > 12.5 ZEC to u1…k3x9
  > [Review]

  `Review` opens Pay filled in, with the full address. The phone proposes and approves as
  today. Drafts expire after 10 minutes unreviewed, like payment links
  (`payment_link.dart:10`), and the card goes. A draft is never acted on in the background.
- **Names and read state** (§2f): `LinkSync` from the phone when a label changes; read state
  both ways.
- Tests: a draft with an address that differs from what the computer displayed is shown as
  what it *is* on the phone (the phone renders only the envelope's content); 257 drafts hit
  the pair cap and fail on the computer without touching other members' inbox space; a
  `LinkSync` from the computer can't change a signer label on the phone.
- **Cost: about 2 weeks.**

### 3.3 Phase 3: hand-over with a new key; auditor mode

#### Hand-over ("Move my seat to this device", old device present)

Replaces the restore-based move for anyone whose old device still works.

**Flow.** New device: `I already have a seat` › `Move it here` › `My old device works` →
shows a QR (its new identity, ML-KEM key, one-time secret). Old device: Signers › my row ›
`Move my seat` → `confirmUnlock` → scan → words on both (as in linking) →

> **Move your seat to the new device?**
> This device stops working for Grants.
> [Move]

→ old device seals {key package, `sk`, log key, relay, create token, log anchor, names} to
the new key under HPKE **and ML-KEM** (it carries `sk`), logs the switch, tells the relay,
waits for the new device's first entry, then removes the vault. New device: `Seat moved.`
and the backup prompt (its backup is new: new identity).

**Protocol.**
- `VaultEvent::SeatHandover { new: IdentityPublic, signature }`, appended (postcard index),
  `VAULT_EVENT` 13. Signed by the old key over ("Zafe seat handover v1", vault id, old, new).
  Replay accepts it only from the seat's current key, for a `new` that never was a member,
  while the seat has no pending move and isn't a helper's key in an unfinished repair (or
  bumps those attempts, as a helper's switch does today). It switches the seat exactly as a
  finished repair does (votes, shares, group slots and name move; interactive approvals
  voided; pool dropped: `spec.md:667`).
- Rule 4 holds: the event changes only the author's own seat, and what it voids (its own
  interactive approvals) it could withdraw anyway.
- Relay: **the log switches first; the relay never runs ahead.** `check_relay_membership`
  tolerates the log ahead of the relay only (`node.rs:1664-1680` walks from the log's key
  back to earlier keys of the seat); a relay holding a key the log doesn't have yet is
  `RelayMembership` for every member. So a relay swap on the old key's word alone would let
  one member freeze the vault by posting a hand-over and never logging it (rule 4). Instead:
  `POST /v1/seat/handover`, signed by the old key, only adds the new key as a **pending**
  key of that seat (what t approvals do today; it reads and receives, never writes). The old
  device then logs `SeatHandover`. The swap on the relay happens on t `SeatFinish`
  signatures from current members other than the old key, which members sign only for a
  switch they read in the log (`repair::sync_seat_moves`, unchanged). Until then the new
  device is "still finishing" (`repair::seat_finishing`), as after a recovery. Cost: the new
  device can approve only after t co-signers' apps have refreshed once.
- **Gate**: offered only when every current member wrote a version 13 event
  (`VaultState::members_below(13)`, `vault.rs:579`), like Move (`AGENTS.md`, `VAULT_EVENT`
  10). An app on 12 ignores a 13-tagged entry, so one early hand-over would split
  membership. During the transition this is a stall for the mover, never a leak.
- What it doesn't do: kill the old share (same value on the new device). Only a refresh
  does.
- A thief with an unlocked stolen phone can hand the seat to itself at once. It holds the
  seat already; the owner's way back is the same seat move as today, one round later at
  worst. Co-signers see `Ana moved her seat to a new device` in Activity, derived from the
  log.

**Tests.** Replay: each acceptance rule has a failing case; a v12 state ignores the entry
and a v13 state with one v12 member doesn't offer it; old key's later entries are ignored;
a pending move blocks it; the transfer payload without the ML-KEM layer doesn't decode
("there is never a classical send"); the relay route rejects any signer but the seat's key
and never changes the member list; a hand-over posted to the relay and never logged leaves
every member's load working; `check_relay_membership` tolerates log-ahead; a `scripts/` e2e with three CLI members.

**Cost.** Core and replay 1.5 weeks; relay 0.5; app 1; tests, docs, audit hand-off 1.
**About 4 weeks**, plus external review (it changes membership).

#### Auditor mode (2e)

Phone or computer, Vault settings › `Share view access` → `confirmUnlock` →

> **Share view access to Grants?**
> Whoever has this file sees every payment, for good. It can't be taken back.
> [Save file]

A `.zafeview` file (`VIEW_EXPORT` 1: UFVK, birthday, network, name). Any install:
Welcome › `Join with an invite` sits beside `Open a view file`. The vault opens in view mode
with no Payments tab. No relay, no log. **Cost: about 1.5 weeks** after phase 2.

### 3.4 Order and totals

| Phase | Ships | Protocol | Relay | Weeks |
|---|---|---|---|---|
| 1 | Desktop seat, storage blockers, one-device guard, honest restore | none | none | ~4 |
| 2a | Linked computer: view, draft by QR | none (`alpha` wording) | reader key, `RELAY_DB` 9 | ~6.5 |
| 2b | Drafts and names over the relay | none | none | ~2 |
| 3 | Hand-over (`VAULT_EVENT` 13), auditor mode | yes, gated | 1 route (pending key only) | ~5.5 + review |

If the desktop launch can wait about six more weeks, ship 1 and 2a together: then a phone
owner's first run on a computer has a good answer ("Link to my phone") instead of "move it
here, or wait".

---

## 4. Open questions, with a recommended answer each

1. **Should desktop launch before the linked computer exists?**
   Recommended: launch phase 1 alone only if desktop is wanted now for desktop-only signers.
   For phone owners the launch has little to offer until 2a. If the date is flexible, 1 + 2a
   together.

2. **May a computer hold a seat at all?**
   Recommended: yes, with the §3.1 blockers and the residual written down. Desktop-only
   treasurers and personal 2-of-3 vaults need it. Don't suggest it to phone owners.

3. **Amend the `alpha` invariant** to "never leaves the vault's key holders (members and
   their linked computers)"?
   Recommended: yes. A UFVK holder learns nothing from `alpha` (§2d). The alternative, a
   linked computer that can't read proposals, is auditor mode.

4. **Should co-signers see that a member linked a computer?**
   Recommended: not in phase 2. It needs a log event, which is an every-member gate, and
   view access was never auditable (backups, a member's own exports). Revisit with the next
   `VAULT_EVENT` bump (phase 3): a `Linked` claim in the log costs nothing extra then, and
   the Signers tab could show `1 linked computer` per row.

5. **Drafts: QR only, or over the relay too?**
   Recommended: QR in 2a (no new traffic, no metadata), relay in 2b because scanning for
   every payment gets old. Keep QR as the fallback.

6. **Link check: words over a QR secret, or the full commit-reveal from seat recovery?**
   Recommended: QR secret + words + 2-minute expiry. The stricter check defends against
   someone who photographs the QR and grinds 2^44 keys in two minutes; reuse
   `recovery_checks` if the audit wants rule 1 applied to the letter.

7. **Reject after re-approval on a second holder of the key** (§1.2): refuse it?
   Recommended: yes, as part of the guard: a device refuses to reject a possibly-signed
   proposal if the log holds any own-key approval of it whose entry isn't in this device's
   journal (entries from before a restore included: the baseline doesn't apply to this
   rule). It is local, needs no gate, and restores "reject never follows a released
   signature" for clones and for a single restored phone, where it fails today (§1.2).

8. **Should a parked device be able to take the seat back with one tap?**
   Recommended: yes (no dead ends; the phone that was restored *from* by mistake must
   recover). The cost is ping-pong when a thief holds the other copy; the exit is
   `Move my seat` (new key).

9. **App passphrase on desktop: required or optional?**
   Recommended: required for a seat, required for a linked computer. Optional only where a
   hardware-backed unlock exists (Touch ID with the Secure Enclave), decided per OS after
   testing.

10. **Reader limits**: 2 per member, pruned after 90 days unseen?
    Recommended: yes. Two covers a laptop and a desktop; 90 days forgets abandoned links
    without the phone having to renew anything.

11. **Does the device secret in the nonce key ship on phones too?**
    Recommended: yes. Android is already covered by backup exclusion, but iOS exclusion is
    still open (`AGENTS.md`), and one code path is easier to test than two.

12. **Linux without a Secret Service or a way to exclude snapshots**: allow a seat?
    Recommended: allow, with the passphrase mandatory and a line in the docs. Refusing
    would push those users to the CLI, which has plain-file state.

13. **Is "Move it here" by restore (phase 1) acceptable until hand-over ships?**
    Recommended: yes. It is what users do today without being told what happens; phase 1
    makes it visible and makes the old device step back.

---

## 5. Not verified

- OS behaviour: that a device-only macOS keychain item is skipped by Migration Assistant;
  what Windows File History and system images include; `local_auth` coverage per desktop
  OS. Check on real machines before relying on §3.1 A.
- `MoveState` being the only thing that stops a second arrival from one key (read
  `moves.rs:197-207` and `AGENTS.md`, not the arrival-signing path).
- The exact behaviour of the app's "Start over" and leader screens with two holders of one
  key: traced in core, not run.
- That an `fvk` parsed from the descriptor's UFVK equals `vault_keys().fvk()` for every use
  (`verify_pczt`, OVK recovery). The address check covers the receiver; the rest needs a
  test before `ViewMaterial` is trusted for review screens.
- Whether background checks share the foreground's process (and so a process-wide lock) on
  each OS; the journal design assumes only a shared file.
- Nothing here was run. The §1.2 table is a code trace; test 1 in §3.1 F is the first thing
  that would confirm it.
