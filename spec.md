# Zafe: Shielded Multisig for Zcash

**Spec version:** 1.0-draft
**Date:** 2026-09-29; checked against the code 2026-10-27
**Status:** Design spec, largely built (Android app, relay, CLI). Sections say when something is planned rather than built. The rules the code enforces today are in `AGENTS.md` ("Protocol invariants"); what's left is in `docs/tracker.md`.
**Supersedes:** `spec.v0.md`. See `spec-review.md` for why it was rewritten.

---

## 1. What Zafe is

Zafe is a **Safe-style multisig for shielded ZEC**. A group of members jointly controls a shielded Zcash address. Any member can see the balance and history, propose payments, and approve them. A payment goes out only when at least **t of the N** members sign.

It is a mobile app (Android today; iOS and desktop from the same codebase later), plus a small relay that forwards encrypted messages between members' devices. Zafe hosts one; a group can run its own.

### 1.1 How it differs from Safe on Ethereum

Zcash's shielded pools have no scripts or contracts, so there is no on-chain multisig. Zafe uses **FROST threshold signatures** (ZIP 312). The members' devices jointly produce **one ordinary spend signature**, and the chain can't tell a Zafe vault from a single-user wallet.

| | Safe (Ethereum) | Zafe (Zcash, Ironwood) |
|---|---|---|
| Threshold enforced by | Contract, on-chain | Cryptography, off-chain (FROST) |
| Visible on-chain | Owners, threshold, all transactions | Nothing, not even that it is a multisig |
| Creating a vault | One person deploys | All N members run a key ceremony |
| Changing members | On-chain transaction | Off-chain key ceremony (§10) |
| Fully revoking a member | Remove the owner | New vault + move funds (§10.3) |
| Rules (guards, modules, limits) | Enforced on-chain | Enforced by each member's app (§11) |
| Lost keys below threshold | Funds stuck | Funds lost permanently |

### 1.2 Goals

1. Non-custodial: neither Zafe the company nor the relay can spend, and nothing short of t members' keys can.
2. Private: only members see balances, counterparties, amounts and memos. The relay and Zafe servers never get viewing keys or plaintext transaction data.
3. Mobile-first UX comparable to Zodl or Vizor for everyday actions: receive, view history, propose, approve.
4. No blind signing: every member's app independently checks exactly what a transaction does before contributing a signature.
5. Built only on audited, upstream Zcash and FROST libraries. No custom cryptography.

### 1.3 Non-goals (v1)

- Hiding members from each other or roles with less than full view access (every member sees everything; §2.3).
- Transparent-pool (t-address) multisig.
- Rules enforced on-chain (impossible in the shielded pool).
- Hardware-wallet members (M4; §16).
- Custodial recovery by Zafe.

---

## 2. Concepts

### 2.1 Glossary

| Term | Meaning |
|---|---|
| **Vault** | A shielded account controlled by a FROST group: one Ironwood/Orchard receiver and one unified full viewing key (UFVK) |
| **Member** | A person with a Zafe device that holds one FROST share of a vault, plus the vault's shared secret. Member = signer (the app says "signer"); there are no other roles in v1 |
| **t / N** | Signing threshold / number of members. `2 ≤ t ≤ N ≤ 15` in v1 (`keygen::MAX_MEMBERS`) |
| **Identity key** | Per-vault, per-member long-term keypair used to authenticate and encrypt messages. Separate from any Zcash key |
| **Vault secret `sk`** | The ZIP 2005 shared secret that every member holds. It derives `nk`, `qsk`, `qk` and `rivk` |
| **Proposal** | A request to perform a vault action. Built today: payments (the app calls a proposal a "payment"). Planned: address-book, rule and membership changes |
| **Session leader** | The member device that runs an interactive FROST signing round for a proposal. Always a member, never the relay |
| **Relay** | Open-source store-and-forward server for encrypted envelopes, the encrypted vault log and push notifications. The app calls it the **server**. Each vault lives on one relay at a time, chosen at creation (Zafe hosts one; anyone can run one) and movable later (§6.4) |
| **Vault id / label** | The vault id (16 random bytes) binds keys, the descriptor and log entries. The **label** is the vault's mailbox id on its relay; new vaults get a random label different from the vault id (§6.4) |
| **Vault log** | Hash-chained, member-signed, encrypted log of every vault event (§6.3) |
| **Linked computer** | A member's own second device that views the vault: it holds the descriptor (UFVK), the log key and a key of its own, never a share or `sk`. On the relay it is a **reader** of that member: it reads, and sends only to its member. It can't vote, sign or write the log; it drafts payments as ZIP 321 text the phone proposes (`docs/desktop/research-multidevice.md` §2d) |

### 2.2 Keys held by each member device

| Key | Source | Shared? | Purpose | Revocable? |
|---|---|---|---|---|
| Identity signing key (Ed25519) | Random, on device | Public key shared | Signs every message and vote | Yes (rotate) |
| Identity encryption key (X25519) | Random, on device | Public key shared | Receives HPKE-sealed messages | Yes (rotate) |
| FROST key package (share of `ask`) | FROST DKG | **No**, unique per member | Spend authorization (t of N) | Yes, via share refresh (§10.2) |
| Vault secret `sk` | Joint agreement at creation (§7.4) | **Yes**, all members | Derives `nk`, `qsk`, `qk`, `rivk` per ZIP 2005 | **No** (fixed for the address) |
| UFVK (`ak`, `nk`, `rivk`) | `ak` from DKG + `sk` | Yes, all members | Scan chain, build PCZTs, verify outputs | **No** |
| Vault log key | Random, from the creator at setup (rotation on membership change is planned, M3) | Yes, current members | Encrypts vault log entries | Yes, once rotation is built |

### 2.3 Consequences of ZIP 2005 you can't design around

- Every member holds `sk`, so every member has **permanent full view access** to the vault: all past and future incoming and outgoing transactions. This can't be revoked without moving funds to a new vault.
- `sk` alone **cannot spend**. Spending always needs a RedPallas signature valid under `ak`, which requires t FROST shares.
- Per ZIP 2005, each member MUST protect `qsk` (derived from `sk`) as carefully as their FROST share, because it is required for quantum recovery of Ironwood funds.
- **Against a quantum (discrete-log-breaking) adversary the threshold falls to one member.** ZIP 2005 "Usage with FROST": *"a quantum adversary may be able to steal the funds with only access to `qsk`, which is held by every participant"*; it RECOMMENDS moving FROST funds to a post-quantum threshold protocol as soon as one exists. Until then the t-of-n guarantee holds only while discrete logs on Pallas stay hard.
- **Recorded traffic can stand in for a member.** The `sk` contributions (§7.4) and seat recovery's vault secret (§10.3, `RepairSigma`) travel HPKE-sealed with X25519. Anyone who keeps those ciphertexts (the relay operator, a relay backup, or a network observer, since TLS is classical too) and later breaks discrete logs recovers `sk` and so `qsk`, without any member's device. zips#895 records the same issue for COCKTAIL-DKG payloads (implementations SHOULD NOT retain them; quantum-resistant encryption is an open issue). `sk` is fixed for an address, so a vault whose setup or recovery traffic was recorded stays exposed; only moving funds to a new vault helps.
- `ask` itself never exists: `ak` comes from the DKG, so no single party ever holds all the spend key material. Deriving `ask` from `sk` too (one seed recovers everything) would put the whole key with whoever knows `sk`, which defeats FROST. Zafe gives that up on purpose: recovery needs t members (or their backups), not one seed.

---

## 3. Protocol foundation

| Reference | What Zafe uses it for |
|---|---|
| ZIP 258: NU6.3 deployment | Ironwood pool, active since block 3,428,143 (2026-07-28); Orchard is withdrawal-only |
| NU7 | Branch id `0x77190AD9`: testnet since block 4,465,026, mainnet at 3,543,405 (about 2026-11-05). Blocks go from 75 s to 25 s (ZIP 218), so expiry windows scale by 3 (§9.6). Status and guards: `AGENTS.md` "Upstream status" |
| ZIP 229: v6 transaction format | Transaction format and sighash (includes the Ironwood digest); anchors are in authorizing data, so a transaction can be re-anchored after signing |
| ZIP 2005: Ironwood quantum recoverability | Key derivation for FROST vaults (`use_qsk = true`, shared `sk`); note plaintext lead byte `0x03` |
| ZIP 312: FROST for spend authorization | Re-randomized FROST over RedPallas; signers must verify the sighash |
| ZIP 317 | Fee calculation and signer fee checks |
| ZIP 316 | Unified addresses and UFVK encoding |
| ZIP 311 (optional) | Payment disclosures (future) |

Zafe vaults hold funds in the **Ironwood pool**. The receiver is an Orchard-type receiver in a unified address, derived per ZIP 2005.

---

## 4. Architecture

```text
 ┌──────────────── Member device (×N) ────────────────┐
 │  Flutter UI                                         │
 │    vaults · balance · history · proposals · approve │
 │                     │ flutter_rust_bridge           │
 │  zafe-core (Rust)                                   │
 │    wallet   zcash_client_backend + _sqlite          │
 │             (vault UFVK, no spending key)           │
 │    pczt     build · prove · verify · sign · extract │
 │    frost    reddsa frost::redpallas (rerandomized)  │
 │    vault    DKG · sk agreement · repair · refresh   │
 │    comms    identity keys · HPKE · vault log        │
 │    rules    signer-side rules (planned)             │
 │  Secure storage (iOS Keychain / Android Keystore)   │
 └───────┬─────────────────────────────┬───────────────┘
         │ encrypted envelopes         │ compact blocks,
         │ (HTTPS, long polls)         │ tx broadcast (gRPC/TLS)
         ▼                             ▼
 ┌─────────────────┐            ┌───────────────┐
 │  Zafe Relay     │            │  lightwalletd │──► Zcash network
 │  (blind)        │            │  (public or   │    (Ironwood)
 │  mailboxes      │            │   self-host)  │
 │  vault log store│            └───────────────┘
 │  push (FCM)     │
 └─────────────────┘
```

### 4.1 Design principle: FROST vault = external-signer account

Zodl and Vizor already support **Keystone** accounts: the phone holds only a viewing key, syncs, builds a PCZT, and an external device supplies the spend signature. A Zafe vault works the same way. The only difference is that the "external device" is a FROST round among members.

Each device therefore:

1. Imports the vault UFVK as an account with **no spending key** (§8), from the vault's birthday height.
2. Syncs with lightwalletd (Spend-before-Sync) to show balance and history locally.
3. Builds PCZTs for proposals from its own wallet state.
4. Contributes FROST signature shares and, as leader, injects the aggregate signature into the PCZT.

The relay never needs the UFVK. No server builds transactions.

### 4.2 Components

| Component | Tech | Holds | Trust |
|---|---|---|---|
| Zafe app | Flutter + `flutter_rust_bridge` | UI state | Trusted, on the member's device |
| zafe-core | Rust | All keys and secrets for this member; wallet DB | Security-critical |
| Relay | Rust (axum) + SQLite now (single self-hostable binary); Postgres for the hosted tier later | Encrypted envelopes, encrypted vault log, push tokens, public identity keys | Untrusted for custody and content; sees metadata |
| lightwalletd | Existing | Nothing vault-specific | Untrusted; availability and IP-level privacy |

### 4.3 Stack decision and rationale

- **Flutter + Rust core via `flutter_rust_bridge`.** This is Vizor's architecture: one UI codebase for iOS, Android, macOS, Windows and Linux. Vizor is Apache-2.0, so its patterns and code can be reused.
- **Upstream crates directly:** `zcash_client_backend`, `zcash_client_sqlite`, `zcash_keys`, `zcash_primitives`, `pczt`, `orchard`, `reddsa` (`frost-rerandomized` / `frost::redpallas`), `frost-core`. These are MIT/Apache.
- **Pinned crate set:** see §4.4.
- **Zodl's SDKs are a reference only.** They are AGPL-3.0-only. Don't copy code from them unless the licensing is resolved.
- **ZF `frost-tools` (`zcash-sign`) and `zcash-devtool`** are reference implementations and test oracles for PCZT signing and byte-compatibility.

### 4.4 Pinned dependency set (open item V9, researched 2026-09-29; librustzcash moved to the NU7 line 2026-10-12)

All crates come from crates.io. **No git forks.**

| Crate | Version | Features | Why |
|---|---|---|---|
| `reddsa` | **0.5.2** (2026-05-22) | `frost` | The redpallas FROST ciphersuite, built on `frost-rerandomized` / `frost-core` **3.0.0**. Includes `dkg` and `repairable` wrappers and the `EvenY` `post_dkg` hook (even-Y normalization after DKG is automatic) |
| `frost-core` | 3.0.0 | — | Refresh (`keys::refresh`, generic over the ciphersuite), `min_signers` in packages, cheater detection |
| `frost-rerandomized` | 3.0.0 | — | `sign`, `aggregate`, `RandomizedParams::from_randomizer` (§9.5.1) |
| `orchard` | 0.16.0 | (no `unstable-frost`) | `FullViewingKey::from_bytes` (§7.4), PCZT signer `apply_signature` |
| `pczt` | 0.10.0-pre.1 | `signer`, `orchard`, `prover`, `io-finalizer`, `spend-finalizer`, `tx-extractor` | Ironwood-aware PCZT roles |
| `zcash_client_backend` | 0.25.0-pre.1 | `orchard`, `pczt`, `lightwalletd-tonic`, `sync`, `tor` | Sync (Ironwood scanning), proposals, PCZT creation |
| `zcash_client_sqlite` | 0.23.0-pre.1 | `orchard`, `transparent-inputs`, `serde` | Wallet database |
| `zcash_primitives` | 0.31.0-pre.1 | — | v6 transaction and sighash |
| `zcash_protocol` | 0.11.0-pre.0 | `local-consensus` | Network upgrades: NU7 branch id `0x77190AD9`, testnet height 4,465,026. Mainnet's height (3,543,405, zips#1405) is in no release yet, so Zafe sets it (`wallet::MAINNET_NU7_HEIGHT`) |
| `zcash_keys` | 0.17.0-pre.1 | `orchard`, `unstable-frost` | UFVK and UA encoding; `unstable-frost` exposes `UnifiedFullViewingKey::from_orchard_fvk` (it only enables the `orchard` dependency, not orchard's own `unstable-frost`) |

**Why `reddsa` 0.5.2 and not the alternatives:**
- `reddsa` **0.6.x** (2026-09-25) removed the `frost` feature ("the FROST ciphersuites will be moved to the `frost` repository"). As of `frost` main (2026-07-21) there's no redpallas crate there yet, and nothing like `frost-redpallas` is on crates.io.
- **frost-tools** pins `reddsa` at git `ed49e9ca` (2024-08), with `frost-core` 2.2 and `frost-rerandomized` 2.0.0-rc.0. Those predate DKG refresh and `min_signers` in `PublicKeyPackage` (added in 3.0.0-rc.0 and 3.0.0), which §10.4 depends on.
- **Compatibility:** `orchard` 0.16 depends on `reddsa` 0.6 and `pasta_curves` 0.6, while FROST stays on `reddsa` 0.5.2 / `pasta_curves` 0.5, so the tree has two copies of the curve crate. RedPallas keys, signatures and `α` cross between them through their canonical bytes. (With `orchard` 0.15.5 both sides shared `pasta_curves` 0.5.)
- **Known upgrade later:** when the redpallas ciphersuite ships from the `frost` repository on `pasta_curves` 0.6 / `group` 0.14 (where `orchard` 0.16 already is), switch to it and drop the byte conversions. Key packages are serialized with the `frost-core` 3.x encoding, so check that the move preserves serialization, or plan a migration of stored packages.

**Messaging crates (zafe-proto), found during implementation:** `ed25519-dalek` 2.2, `hpke` 0.12.0 (X25519-HKDF-SHA256, ChaCha20-Poly1305), `chacha20poly1305` 0.10 (XChaCha20-Poly1305 for the vault log). The newest generation (`ed25519-dalek` 3, `hpke` 0.14) needs stable `sha2` 0.11, which conflicted with `bip32`'s pin `sha2 =0.11.0-pre.4` pulled in by `zcash_client_backend` 0.24. The NU7 line pulls `bip32` 0.6 on stable `sha2` 0.11, so this can be revisited. Our own crypto stays on `rand_core` 0.6; the Zcash APIs now take `rand_core` 0.10 (`zafe_core::zrng`).

**Feature gotchas:** `zcash_client_backend`'s `pczt` feature enables `transparent-inputs`, so `zcash_client_sqlite` must enable `transparent-inputs` too, and `serde` for PCZT creation. Otherwise sqlite fails to compile. `zcash-devtool` documents the same constraint.

**Supply chain:** use `cargo vet` or `cargo deny` with this pinned set. Keep `Cargo.lock` checked in for the app and CLI. Security-critical crates (`reddsa`, `frost-*`, `orchard`, `pczt`) are reviewed when they change versions.

---

## 5. Identity and secure messaging

### 5.1 Identity keys

- Generated when the member creates or joins a vault. One identity per member per vault, so the relay can't link a member's vaults.
- `IdentityPublic = { sigPk: Ed25519, encPk: X25519 }`, published to the relay.
- The FROST `Identifier` for a member is `Identifier::derive("Zafe member identifier v1" || vaultId || sigPk)`, which binds the share to the identity.

### 5.2 Envelope format

Every message between members goes through the relay as an `Envelope`:

```typescript
interface Envelope {
  v: 1
  mailbox: string              // the vault's label: its mailbox id on the relay (§6.4)
  from: string                 // sender sigPk (hex)
  to: string[] | "all"         // recipient sigPks, or all current members
  seq: number                  // per-sender monotonic
  ciphertext: Uint8Array       // HPKE-sealed body (one per recipient), or
                               // AEAD under the vault log key for log entries
  sig: Uint8Array              // Ed25519 over all fields above
}
```

- Direct messages (DKG round 2, `sk` contributions, FROST signing packages and shares): **HPKE** (RFC 9180, X25519 + HKDF-SHA256 + ChaCha20-Poly1305), sealed per recipient.
- Vault log entries: XChaCha20-Poly1305 under the vault log key.
- Recipients drop any envelope for another mailbox, whose signature fails, whose sender isn't a current member, or whose `seq` isn't higher than the last one seen from that sender. `seq` is a microsecond clock that never goes below the last value the process issued (`node::SeqCounter`).

### 5.3 Safety words

The **safety words** are four BIP-39 words that every member compares out of band. All members must confirm the same words **before the DKG starts** (§7.2). This is the only defence against a malicious relay impersonating members during setup.

They come from a commit-then-reveal exchange after membership is locked (`zafe_core::sas`, since 2026-10-15; before that a 12-digit hash of the member keys, which a relay could grind in days on one core). Each member picks a random secret value for this setup attempt (kept sealed in the setup's state before anything is sent, 2026-11-13; before, a signature by its identity key over the vault id), sends a commitment to it (`SafetyCommit` envelope), and sends the value (`SafetyReveal`) only once it holds every other member's commitment. The words hash the vault id and every member's key and value. A relay that shows two members different member lists must commit to its own values before it learns the honest members' values, so a match is a one-shot guess: 2^-44. A revealed value never comes back: leaving a setup deletes its state, so opening the same invite again commits to a new value (the others, who pinned the old commitment, stop; the setup starts over with a new invite). A member also **pins** what it reveals against (2026-11-13): before its value leaves the phone it durably stores the sealed member list and every other member's commitment (`safety.pin`, sealed with the vault's nonce key, deleted with the key-generation state). From then on the words are only over the pinned members, reveals are checked against the pinned commitments, and any other list or commitment the relay serves stops the setup. Without the pin, a relay controlling a member of the list could, after the reveal, serve that member's commitment and value again, ground against the revealed value. An unreadable pin is an error, never a fresh start.

---

## 6. Relay

### 6.1 Responsibilities

- Create vault mailboxes. Register member identity public keys (as a mailbox access list).
- Store and forward envelopes. Delete them after every recipient acknowledges, or after 30 days (`DELIVERY_RETENTION_SECS`).
- Store the **encrypted vault log** (append-only) so new or restored devices can catch up.
- Send push notifications with **no content**: just "vault activity". FCM only; APNs tokens are accepted but not yet sent to.
- Authenticate every request by identity-key signature. Rate-limit per key and IP, and cap storage per mailbox so no one member can fill it for everyone (per (sender, recipient) inbox caps, a sender's part of the vault's messages, an author's half of the log), and for the whole database, where above 90% only mailboxes older than 30 days write (`zafe_relay::{limits, quota}`). Verify signatures and bound the work before taking the database lock; pages stop at 16 MiB of items; pushes go out at most once per 30 s per device token.
- Delete mailboxes nobody uses (`zafe_relay::expiry`; hosted relays: no member request for a year, or no member but the creator within 30 days). Each phone keeps its own copy of the log, so the relay's copy is a cache.
- Optionally require a **create token** (`ZAFE_RELAY_CREATE_TOKEN`) to create or restore a mailbox, so a private relay serves only its own groups.
- Keep **reader grants** for linked computers (`/v1/reader/grant`, `revoke`, `list`): a member signs a grant for one key, at most 2 per member. A reader reads the log, waits, reads the member list and its own inbox, and sends only to its member; it never appends, reseeds, registers pushes, approves seat moves or keeps a vault alive. A revoke (by the member or the computer) leaves a tombstone the computer is told about; a reader unseen for 90 days is dropped, and a member's readers go when its seat moves. Grants live only on the relay: a reseed or a move doesn't carry them.

### 6.2 What the relay can see and do

| Can see | Cannot see |
|---|---|
| Mailbox ids, member public keys, IP addresses, message timing, sizes, push tokens; that a member key has a linked computer (its reader key, its IP and when it is online) | Balances, addresses, amounts, recipients, memos, proposals, UFVK, `sk`, shares; what the phone sends its computer (sealed and padded) |

| Can do (and the mitigation) | Cannot do |
|---|---|
| Censor or delay messages (members see stalled sessions and can move the vault to another relay, §6.4; relays are self-hostable) | Spend |
| Withhold or reorder log entries (hash chain and member signatures detect gaps and forks) | Forge member messages or votes |
| Serve an older log (restore an old database, or lose data), or a different history (each device keeps its own copy of the log and refuses a relay that no longer holds its last entry, §6.3) | Make a device accept a log shorter than the one it already saw |
| Impersonate members during setup **if the safety words are skipped** (the UI blocks the DKG until they are confirmed) | Read content |
| Refuse service or delete a vault's mailbox | Move a vault to another relay (a switch needs members' signed arrivals, §6.4) |

### 6.3 Vault log

The vault log is the shared, ordered state of the vault. Each entry:

```typescript
interface LogEntry {
  vaultId: string
  index: number
  prevHash: Uint8Array         // hash of previous entry (index-1)
  author: string               // sigPk
  body: VaultEvent             // encrypted under vault log key
  sig: Uint8Array              // author's Ed25519 over (vaultId, index, prevHash, H(body))
}

type VaultEvent =                     // Rust variant (zafe_core::vault::VaultEvent), event version
  | { type: "VAULT_CREATED"; descriptor: VaultDescriptor; memberSigs: Record<string, Uint8Array> }  // Created
  | { type: "PROPOSAL"; proposal: Proposal }                                    // Proposal
  | { type: "VOTE"; proposalId: string; pcztHash: Uint8Array; vote: "approve" | "reject";
      commitments?: Uint8Array[]; shares?: GroupShares[] }                      // Vote (§9.4, §9.5.2)
  | { type: "COMMITMENTS"; batch: Uint8Array[] }                                // Commitments (§9.5.2)
  | { type: "PROPOSAL_CANCELLED"; proposalId: string }                          // Cancelled
  | { type: "TX_BROADCAST"; proposalId: string; txid: string }                  // Broadcast, up to v11
  | { type: "NAME"; name: string }                                              // Name, v2
  | { type: "BACKUP_VERIFIED"; epoch: number; at: number }                      // BackupVerified, v3 (§12.2)
  | { type: "REPLACE_APPROVAL"; old: string; new: IdentityPublic; signature: Uint8Array }  // ReplaceApproval, v4 (§10.1)
  | { type: "REPAIR_RETRY"; replacement: number; helpers: string[] }            // RepairRetry, v5
  | { type: "REPAIR_DONE"; replacement: number }                                // RepairDone, v5
  | { type: "POOL_RESET" }                                                      // PoolReset, v8 (§12.3)
  | { type: "VAULT_MOVED"; target: MoveTarget; arrivals: Record<string, Uint8Array>; at: number }  // VaultMoved, v10 (§6.4)
  | { type: "TX_SENT"; proposalId: string; tx: Uint8Array }                    // SignedBroadcast, v12
  // Planned (M3), not built:
  | { type: "MEMBERSHIP_CHANGED"; descriptor: VaultDescriptor; memberSigs: Record<string, Uint8Array> }
  | { type: "LOG_KEY_ROTATED"; epoch: number }
```

The current event version is 12 (`zafe_proto::version::VAULT_EVENT`). `AGENTS.md` ("Vault log and versions") records what each version changed and how it is gated: members on different event versions would compute different states, so each new rule is gated, either on the version the author's app wrote or on every member having updated.

- The relay assigns `index`. Clients reject an entry if `prevHash` doesn't match their local head. On a fork, the app stops and warns: "relay inconsistency".
- **Every device keeps its own copy of the log** (§14). A load re-verifies the copy and then asks the relay for the copy's **last entry**: the relay must still hold it, and it must be the same entry (same hash). Otherwise the app refuses the relay with a typed error and shows nothing from it: `RelayRolledBack` (the relay has fewer entries than this device saw: an older database was restored, or data was lost), `RelayForked` (another entry at a position this device saw) or `RelayLostVault` (the relay doesn't know the vault). This closes the rollback attack: a relay that serves an older log could otherwise bring back a cancelled proposal whose one-tap shares are already complete. A device with no copy yet gets an anchor instead: a restore installs the backup's log copy (backup version 3) before its first relay load, and a phone recovering a seat checks the log anchor each helper sends (§10.1). Only a restore from a version 1 or 2 backup, which has no copy, trusts its first load.
- **Restoring a relay from members' copies.** A relay that lost the vault is recreated by any member with `POST /v1/mailbox/reseed` (`node::reseed_relay`): the first request creates the mailbox with the vault's current members and threshold (as of the end of the copy's log), each request appends a batch of entries (the relay checks index, mailbox, hash chain and each author's signature, not that the author is a *current* member, since seats move), and the last one opens it. Until then only its maker can continue it, and it can't be joined. A relay that holds only an older part of the log is caught up by ordinary appends from the member's copy, and only if the relay's entries are the copy's (otherwise `RelayForked`). In-flight envelopes (signing requests, repair messages) and push tokens are not restored: members ask again and the apps register their tokens again. A member whose copy is shorter than the restored log catches up on its next load. Moving to a *different* relay is a relay move (§6.4).
- **Broadcast txid (event version 7).** `TX_BROADCAST` is valid only if its `txid` equals the txid the proposal's PCZT fixes. A v6 txid excludes spend-auth signatures and the proof, so it is the shielded sighash members already compute; vaults have no transparent inputs, so no other part differs. Without the check any member could log any txid for an approved proposal, releasing the note reservation and making that txid count as "logged as sent" for the unapproved-spend alert. Events written with versions 1-6 replay unchanged; a PCZT that does not parse (members reject it, so it can never be signed) skips the comparison.
- **Sent needs proof (event version 12).** `TX_SENT` carries the signed transaction: valid only for an approved proposal whose PCZT gives the same txid (shielded sighash), with no transparent part and every Ironwood spend authorization signature valid over it (`tx::check_signed`; proofs and the binding signature are not checked). The txid excludes signatures, so a txid alone proves nothing: from version 12 `TX_BROADCAST` is ignored, since any member could close a proposal for everyone with it. Every member keeps the bytes and resends them if the transaction drops out of the mempool.
- **Relay membership check.** The relay cannot read the log, so it cannot verify the members and threshold a restorer gives `reseed`. Every load compares `POST /v1/mailbox/info` (members, threshold; at most once a minute per relay and mailbox) with the membership the replayed log ends with, tolerating a seat move the relay has not applied yet. A difference is `RelayMembership`: the relay is not used (funds were never at risk; the relay could lock members out or move seats on fewer approvals). Members agree on a fresh relay and restore there. A relay without the route is checked on its member list only.
- **Leaving a fork.** `RelayForked` is not final for the minority device: after the other members agree the relay's history is right, the user can discard the device's copy and follow the relay (`follow_relay`). The relay's whole log is verified from entry 0 first; entries only this device had are dropped and counted; it refuses when there is no fork.
- Anything that changes the vault is valid only with enough member signatures, and clients check them when replaying the log: a seat move needs t approvals (§10.1), a relay move m arrivals (§6.4), and the planned address-book, rule and membership proposals t approvals.
- Interactive FROST signing packages and shares are **not** logged. They go as direct HPKE messages. (One-tap shares travel in `VOTE` entries, §9.5.2.)

### 6.4 Per-vault relay, labels and moves

Design and security review: `docs/relay-move.md`. The rules the code enforces: `AGENTS.md` ("Relay moves", "Labels", "Per-vault relay").

- **Per-vault relay.** Each vault records its relay in its material (`VaultMaterial.relay`: URL, label, create token). The creator picks the relay, and the invite carries its URL and the label (invite version 3). Vaults created before 2026-10-25 have no URL and use the app-wide setting.
- **Labels.** The vault id binds keys, FROST ids, `sk` commitments, safety words, the descriptor and every log entry (`EntryHeader.mailbox`). The relay files the vault under a label: random for new vaults, equal to the vault id for older ones. The relay checks that every entry in a mailbox carries the same vault id. Every move gets a fresh label, created on the new relay before anyone else learns it, so someone who knows the vault id can't take the vault's mailbox on another relay first.
- **Create token.** A relay may require a token to create or restore a mailbox (§6.1). Members get it only sealed (with the log key at setup, in repair sigmas) and in backups, never in invites or seat links.
- **Moves.** One member starts a move and shares a link (`https://zafe.cash/move#…`) through the group's own chat. Each member taps to follow; nothing connects to the new relay before that tap. A member's **arrival** is a signature over the move target: vault id, move id, relay URL, label, base log index and hash, and an expiry 14 days after the start. The vault switches when one `VAULT_MOVED` entry carries arrivals from **m = max(t, N − t + 1)** distinct current members: at least t, so payments work on the new relay, and more than the members who could be left behind, so they can never reach t on the old one. Replay checks every arrival, the base hash, and that the move comes after the last switch. Two switches from one base are followed by nobody (`TwoMoves`). Move is offered only once every current member's app writes event version 10.

---

## 7. Vault creation

### 7.1 Inputs

Name, network (`test` / `main`), `N`, `t`, the approval window (§9.6) and the relay (§6.4). Initial rules and address book are planned (§11). The UI warns that losing more than `N − t` members' keys permanently locks the funds, with an extra warning for `t = N`.

### 7.2 Flow

```text
1  Creator: create vault draft on relay → mailbox + invite
2  Invite:  link (remote) or QR (in person); carries the vault id, the
            relay URL and label, the creator's sigPk, a join token, t, N
            and the vault name; new members can join for 72 h after it was
            issued or renewed by the creator
3  Members join, publish IdentityPublic
   (the creator's phone locks membership itself once every seat is taken)
4  ALL members confirm the safety words
      remote: read the 4 words over a call / a chat the members trust
      in person: show them side by side
   → a member's round 1 goes out only after it confirmed ("They match")
   Steps 4-8 run as repeated steps (node::keygen_step), each member's state saved on
   its phone (encrypted, written before anything it covers is sent), driven by the app
   and by background checks woken by pushes: members don't have to be online together.
   Every member still has to take part. Until the vault's first log entry the creator
   can cancel the setup on the relay.
5  FROST DKG (frost-core dkg part1/2/3, redpallas):
      part1 packages → broadcast via relay
      echo check: each member broadcasts H(all part1 packages it received);
                  any mismatch → abort
      part2 packages → HPKE-sealed to each recipient
      part3 → key package (own share) + group public key ak
      normalize to even Y: apply redpallas `EvenY::into_even_y` to the
      key package and public key package (ZIP 2005 requires the last bit
      of repr(ak) to be 0; orchard rejects ak otherwise). frost-client
      does the same in dkg/cli.rs
6  sk agreement (§7.4)
7  Derive UFVK from (ak, sk) per ZIP 2005; derive unified address
8  Build VaultDescriptor; every member signs H(descriptor)
   → VAULT_CREATED logged with all N signatures
9  Each device: import the UFVK (§8) with the descriptor's birthday
   (the creator's chain tip + 1; joiners refuse one more than 10 blocks
   above their own server's tip); start sync
10 Prompt each member to make an encrypted backup (§12.2)
```

Every member's app displays the resulting address, and the address is part of the descriptor all members sign. If any device derives a different address, it refuses to sign. Wherever a descriptor is accepted later (a log's `Created` entry, a backup) its address must be the one its UFVK gives (`node::check_address`), and screens show the UFVK's address, never the stored one (2026-11-13).

### 7.3 Vault descriptor

```typescript
interface VaultDescriptor {        // zafe_core::vault::VaultDescriptor
  vaultId: string                  // random 16 bytes
  version: 1                       // zafe_proto::version::DESCRIPTOR
  name: string
  network: "test" | "main" | "regtest"
  threshold: number                // t
  members: {
    identity: IdentityPublic
    frostId: Uint8Array            // Identifier
    displayName: string
  }[]
  groupPublicKey: Uint8Array       // ak
  ufvk: string                     // ZIP 316 encoding
  address: string                  // unified address, Ironwood/Orchard receiver
  useQsk: true
  birthdayHeight: number
  proposalExpiryBlocks: number     // approval window, §9.6
  epoch: number                    // will increment on every membership change (M3)
  transcriptHash: Uint8Array       // binds the descriptor to the DKG run
}
```

The descriptor contains the UFVK, so it is only ever stored or sent encrypted (log key or HPKE).

### 7.4 Agreement on the vault secret `sk`

ZIP 2005 requires the participants to *privately agree* on `sk`. Zafe uses a contribution scheme so no single device's random number generator determines it:

1. Each member i generates 32 random bytes `r_i` and, in DKG round 1, broadcasts the commitment `c_i = BLAKE2b-256("Zafe_SkCommit___", vaultId || sigPk_i || r_i)` (the string is the BLAKE2b personalization). Every commitment goes into the second echo members compare (the round-1 echo extended with all commitments, `echo_with_commitments`), so a member can't show different commitments to different members. Then each member HPKE-seals `r_i` to every other member, and each recipient aborts unless `r_j` matches `c_j`. Without the commitment the last member to send could wait for everyone else's `r` and grind its own (fixed 2026-10-01, `DKG_ROUND1` 3; the issue str4d raised on zips#895).
2. `sk = BLAKE2b-256("Zafe_VaultSecret", vaultId || H(DKG transcript) || r_1 || … || r_N)` (personalization, then input), with contributions ordered by `frostId` (`keygen::combine_vault_secret`).
3. Derive the key components (ZIP 2005 § "Changes to the Protocol Specification", § 4.2.3, `use_qsk = true`):

   ```text
   nk       = ToBase^Orchard( PRF^expand_sk([0x07]) )
   qsk      = truncate_32( PRF^expand_sk([0x0C]) )
   qk       = BLAKE3.derive_key("Zcash ZIP 2005 qk-derivation v1", qsk, 32)
   rivk_ext = ToScalar^Orchard( PRF^expand_qk([0x0D] || I2LEOSP_256(ak) || I2LEOSP_256(nk)) )
   ```

   `PRF^expand_k(t) = BLAKE2b-512("Zcash_ExpandSeed", k || t)`. `sk` is 32 bytes, and `H^ask(sk)` is **not** used (`ask` is the FROST-shared key). Internal (change) keys come from `rivk_ext` through the standard derivation (`H^rivk_int`, `0x83`), which `orchard` already implements.
4. Build the FVK with `orchard::keys::FullViewingKey::from_bytes(ak || nk || rivk_ext)`. This is public in `orchard` (0.15.5 and the pinned 0.16.0) and validates all three components. Wrap it as a UFVK with `zcash_keys::keys::UnifiedFullViewingKey::from_orchard_fvk` (`zcash_keys` feature `unstable-frost`), with no Sapling or transparent components.
5. Every member checks that the resulting UFVK and address match the ones all members sign in the descriptor (§7.2 step 8).

#### 7.4.1 Upstream status (open item V1, researched 2026-09-29)

- **No upstream library implements ZIP 2005 FROST key derivation yet.** `orchard` 0.15.5 on crates.io and `main` (as of 2026-09-28) have no `qsk`/`use_qsk` code. The `unstable-frost` feature only makes `SpendValidatingKey::{to_bytes, from_bytes}` public.
- **frost-tools derives FROST viewing keys the old way.** `zcash-sign/src/generate.rs` uses `FullViewingKey::from_sk_ak_incompatible_with_quantum_recoverability_and_will_be_removed`, from an `orchard` fork (`conradoplg/orchard@42015f1`, the not-yet-merged orchard#475). The comment says ZF "directed us to keep this non-quantum-recoverable constructor for now (frost-tools#591) … Quantum recoverability is deferred." It sets `nk` and `rivk` from `sk` the old way (`rivk = H^rivk(sk)`) with no `qsk`. **Vaults created that way (including by Konclave and other tools built on frost-tools) are spendable today but not recoverable under ZIP 2005.** The Recovery Protocol would check `ak` against `H^ask(sk)`, which doesn't match a DKG-generated `ak`. frost-tools#591 was closed on 2026-08-15 after Ironwood signing merged, but it kept this non-recoverable derivation.
- **ZF has confirmed this is blocked upstream** (frost#1094, reply from conradoplg on 2026-09-21): FVK derivation for FROST under ZIP 2005 *"is blocked on zcash/zips#895 being finished and integrated with ZIP 2005, and then implemented. Yes, if you use `from_sk_ak_incompatible_with_quantum_recoverability_and_will_be_removed` you are giving up on quantum recoverability and would need to migrate to a new wallet then that is supported."* zips#895 ("[ZIP 312] Specify key generation, change randomizer handling", open, last updated 2026-08-28) now has a "Contributory Generation of sk" section (re-checked 2026-10-01): each participant's `sk_i = random_bytes(32)` is a COCKTAIL-DKG payload and `sk = H(n ‖ len(payload_1) ‖ payload_1 ‖ …)`. Zafe's agreement (§7.4) differs; align when COCKTAIL-DKG ships with Pallas (§7.5).
- **What this means for Zafe:** the derivations *from* `sk` (`nk`, `qsk`, `qk`, `rivk_ext`) are already normative in ZIP 2005 § 4.2.3, which is deployed with NU6.3. What's still open is *how participants agree on `sk`* and *how the DKG is run*. Zafe's reading is that the Recovery Protocol checks `rivk_ext = H^rivk_ext_qk(ak, nk)`, `qk = H^qk(qsk)`, `nk = H^nk(sk)` and a signature under `ak`, and never checks how `sk` was agreed. If so, a vault built as in §7.4 steps 1–4 is recoverable whatever agreement method #895 eventually standardizes. ZIP 2005's normative "Usage with FROST" section supports it: participants "MUST privately agree on a value `sk`", with no method required. **ZF confirmed it (U1, 2026-10-01):** conradoplg on frost#1094: a change is *"very unlikely"*; the pending zips#895 work is about how participants agree on `sk` (COCKTAIL-DKG), *"but if you have your own system that will also work."*
- **What Zafe does:** implements the four derivations above in `zafe-core` (`keys.rs`, using `blake2b_simd`, `blake3` and `pasta_curves`), then builds the FVK with the public `from_bytes`. This is the one place Zafe writes key-derivation code itself, so:
  - **Check the shared building blocks against `orchard`:** for random `sk`, compute `H^nk(sk)` and the legacy `H^rivk(sk)` with Zafe's code and confirm they give byte-identical results to `orchard::keys::FullViewingKey::from(&SpendingKey::from_bytes(sk))`. That confirms the `PRF^expand`, `ToBase` and `ToScalar` code.
  - **The new parts** (`0x0C`, BLAKE3 `qk`, `0x0D` `rivk_ext`) have no official test vectors. Zafe's own are in `crates/zafe-core/test-vectors/zip2005_use_qsk.json` (from `tests/zip2005_vectors.rs`, checked independently by `scripts/check_zip2005_vectors.py`); they are offered upstream in frost-tools#609 / #610 (open as of 2026-10-27).
  - **Switch to the upstream API** once `orchard` (or `zcash_keys`) ships a ZIP 2005 constructor. Replace Zafe's code and keep the vectors as regression tests.
- **ZIP 326 wallet rules for `use_qsk = true` accounts** (vault birthday is after NU6.3):
  - Never scan the Orchard pool for the vault; scan only the Ironwood pool, from the birthday height.
  - Never send Orchard-pool funds to the vault.
  - Keep `use_qsk = true` for every key in the account.
  - Record `useQsk: true` in the descriptor and backup. ZIP 2005 says recovery requires knowing it.
- **Form of `sk`:** 32 bytes (the Orchard spending-key length). ZIP 2005 places no other constraint on it for the `use_qsk` path. The contribution hash in step 2 produces 32 uniformly distributed bytes. Don't pass it through `orchard::SpendingKey::from_bytes`, whose rejection of `H^ask(sk) = 0` doesn't apply here.

### 7.5 Future standard DKG: COCKTAIL-DKG

- **COCKTAIL-DKG** (c2sp.org/cocktail-dkg, v0.2.1) is a standalone 3-round DKG for FROST, derived from ChillDKG. It defines a **Pallas / BLAKE2b-512** ciphersuite. Its design matches Zafe's threat model:
  - it treats the coordinator as *"an untrusted facilitator"*
  - it encrypts shares pairwise with ECDH, so the coordinator can relay them
  - its final CertEq round has all participants sign a canonical transcript, which catches a coordinator showing different messages to different participants
  - it identifies which participant misbehaved
- **Status (2026-10-27):** zips#895 is weighing whether to specify FROST key generation for Zcash on top of it (nuttycom, 2026-08-24: v0.2 "has now landed … can now be reassessed"). ZF's production implementation (frost#1033, open) says it is blocked on C2SP#216 (closed 2026-07-13; feedback on v0.2.1 continues in C2SP#299) and possibly on the spec being finalized. There's a WIP PR (frost#1032, open). **No production Rust crate exists yet.**
- **Zafe v1 decision:** use `frost-core` 3.0.0 DKG (`reddsa` 0.5.2 redpallas `dkg`) with Zafe's own versions of COCKTAIL's protections: HPKE-sealed round 2 (§5.2), the echo check, and all-member transcript signatures (§7.2 steps 5 and 8). The DKG code lives in `keygen.rs`, so it can switch to COCKTAIL-DKG, plus the standardized `sk` agreement from zips#895, once a production crate exists. A switch only affects **new** vaults. Existing vaults keep their keys.
- The DKG choice doesn't change the key material a vault ends up with (`ak`, shares, `sk`). It only changes how that material is agreed. So existing vaults stay valid.

### 7.6 Post-quantum transport of `sk` (built 2026-11-20, after 0.1.29)

**Problem** (§2.3). Two messages carry `sk` material over the relay, and both are sealed only with X25519 HPKE:
- `SkContribution`: the `r_i` contributions at setup;
- `RepairSigma`: the whole `vault_secret` at seat recovery.

Anyone who keeps those ciphertexts and later breaks discrete logs gets `qsk`. zips#895 records the same issue: implementations SHOULD NOT retain the messages, and quantum-resistant encryption is an open issue there.

**Fix: a hybrid layer on those two payloads only.** The outer envelope stays the same; an inner layer is added under it.

1. **Key.** Every identity has an ML-KEM-768 key pair (FIPS 203, `ml-kem` crate).
   - It is derived from the identity seeds: `seed = BLAKE2b-512("Zafe_PqKemSeed__", sig_seed || enc_seed)`, then `DecapsulationKey::from_seed`.
   - So no new secret is stored, and backups and restores keep it.
2. **Inner seal.** `pq_seal(ek, context, plaintext)`:
   - `(ct, ss) = Encaps(ek)`;
   - `key = BLAKE2b-256("Zafe_PqSealKey__", ss || ct || H(ek) || context)`;
   - output `ct || nonce || XChaCha20-Poly1305(key, nonce, plaintext, aad = context)`.
   - The result is then HPKE-sealed as today. A recorder must break both X25519 and ML-KEM.
   - `context` is domain-separated per use and binds sender and recipient: for setup also the vault id (`keygen::contribution_context`); for recovery the replacement and attempt (`repair::sigma_context`).
3. **Setup.**
   - `Round1Msg` (`DKG_ROUND1` 4) carries each member's `ek`. It travels in the member's signed public envelope, and the echo covers `H(ek)` for every member.
   - Each `r_i` is `pq_seal`ed to the recipient's `ek` from its round-1 message.
   - A round-1 message without `ek` can't be decoded: older apps get `UpdateRequired`, and there is no classical fallback.
4. **Recovery.** Keys travel with the seat-recovery values (§10.1), scoped to one recovery `subject` (the new phone's key) and pruned with them:
   - A new route `/v1/seat-check/pq` (`/v1/seat-check/pq-read`) stores `Signed<PqKeyPut { subject, owner, ek }>`, where `owner` signs it. The relay can withhold a key but can't swap one. The size is exact (1,184 bytes), checked and charged before the lock (rule 7). `RELAY_DB` 8, no `RELAY_API` bump: an older relay answers 404 and recovery says "update the server".
   - The recovering phone puts its own key (`owner = subject`).
   - A fixed co-signer puts its key next to its `Announce`. A fixed member also puts it when it sees a pending seat move in the log, so it can be named in a retry.
   - A helper sends `RepairSigma` (`REPAIR` 4) only with the whole payload `pq_seal`ed to the `ek` that `r.new` signed. With no such key, it waits. It never sends classically.
   - The recovering phone still opens a `REPAIR` 2/3 sigma from an older helper. By then the ciphertext has crossed the relay, so refusing it would only strand the recovery. Only a real helper can produce one, since it's signed by the helper's identity. The protection is on the sending side: fixed helpers never send classically, and the gate below keeps older apps from becoming helpers.
5. **Gate on the helpers, not on all members.** Helpers are the approving co-signers (`vault.rs` replay), and approving needs the safety words, which need the recovering phone's commit. So:
   - The recovering phone posts its commit only to co-signers that have put a key. Without the words, an older app can't approve, so it can't become a helper.
   - `retry_repair` names a stand-in only if it has put a key for this subject, and a stand-in that names itself puts its key then. (Every helper a retry names must log it, so the stand-in always runs this.)
   - A second bound comes from `REPAIR` 4 retagging the helper-to-helper deltas too. A 0.1.29 helper (tags 2-3) can't read an updated helper's delta, so it can finish its classical sigma only if every helper of the attempt is old. This is intended and pinned by a test: keep the deltas on tag 4.
   - What's left:
     - a recovery whose helpers are all older apps (for example, an older app writing a retry that names older helpers);
     - recoveries whose commits went out before the update: such an older co-signer already has its words and can still approve, but its sigma then needs every helper to be old (above).
   - Gating on all members would let one unreachable non-helper block recovery for good.
6. **What it doesn't fix.**
   - Vaults whose setup or recovery traffic was already sent keep a fixed `sk`; only moving the funds helps.
   - The FROST shares (`DkgRound2`, `RepairDelta`) stay classical: a discrete-log break gives `ask` from `ak` (in the public round-1 envelopes) anyway.
   - The log key sent at setup (`LogKey`) stays classical too; the one inside `RepairSigma` is covered, since the whole sigma payload is sealed. With it, a recorder sees the vault's viewing key and history, a privacy loss but not `qsk`. Under ZIP 2005's recovery rules that can't move funds.
   - Identity and TLS remain classical. An *active* quantum attacker during setup is out of scope; this fix is about recorded traffic.

---

## 8. Balance and history

- Each device syncs independently from lightwalletd using `zcash_client_backend` (Spend-before-Sync) into a local `zcash_client_sqlite` database.
- **Account type:** the vault UFVK is imported with `AccountPurpose::Spending { derivation: None }`, as Zodl and Vizor do for Keystone accounts. A `ViewOnly` account does not track note witnesses, so it could never build a spend. No spending key is stored; spend authorization always comes from FROST.
- **Birthday height ≥ 2:** sync downloads the chain state at (scan range start − 1), and lightwalletd reads height 0 as "unspecified". This only matters on regtest.
- **Proposals:** built with `propose_transfer` and `create_pczt_from_proposal`, using change to the Ironwood pool and `OvkPolicy::Custom` with the vault's external OVK for payments and its internal OVK for change (a sweep uses the internal one for both), which §9.3 verification requires. `OvkPolicy::Sender` sets no internal OVK, which leaves change's `out_ciphertext` random. A vault never pays its own addresses (`node::propose` refuses). While the vault has fewer than 4 spendable notes, change is split into up to 4 notes (`wallet::change_split_policy`), so several proposals can be open at once.
- Balance, notes, and incoming and outgoing history (with memos) come from the local database, never from the relay.
- The history UI merges chain data with vault log data: who proposed a payment, who approved it, labels.
- lightwalletd sees the device IP and broadcast transactions, but not which notes belong to the vault. Zcash community guidance for Ironwood-era light clients recommends network-layer privacy (Tor or Nym), randomizing the start height, and randomizing broadcast delays. Tor is built in (optional, fail-closed, 2026-10); randomized start heights and broadcast delays are not done.

### 8.1 Light-client infrastructure (open item V4, researched 2026-09-29)

| Component | Ironwood status | Notes |
|---|---|---|
| `zcash/lightwalletd` | **Supported since v0.5.x** (PR #567, merged 2026-07-21); latest v0.5.4 (2026-08-27) | Parses v6 transactions, compact blocks, tree states, subtree roots, mempool, `poolTypes` filtering. `CompactTx.actions` was renamed `orchardActions` (same field number); Ironwood actions are field 9. **Requires an NU6.3 backend (Zebra ≥ 6.0.0).** An older lightwalletd stalls at the first v6 transaction. Reports `lightwalletProtocolVersion` in `GetLightdInfo` (PR #589) |
| `zcash_client_backend` 0.24.0 / `zcash_client_sqlite` 0.22.0 (2026-08-19) | **Scans Ironwood** (`IronwoodDomain` in `scanning/compact.rs` and `scanning/full.rs`) | `import_account_ufvk` exists for view-only accounts, which is the Keystone-style pattern in §4.1 |
| `pczt` 0.9.3 (2026-08-07) | **Ironwood signing supported** | `roles::low_level_signer::Signer::{sign_ironwood_with, sign_orchard_with}` (this closes the rest of V3) |
| Zebra 6.3+ | Built-in lightwalletd-compatible server (off by default) | Lets a self-hosted relay tier run one binary instead of Zebra plus lightwalletd |
| Zaino 0.10.0 (Z3 stack indexer) | Not verified | Possible future backend |
| Public mainnet endpoints | **In use (2026-10-06)** | The app lists Zec Rocks (global, na, eu, ap, sa), Fastz (global, na, eu, ap; added 2026-11-20), Stardust (us, eu) and Zcash Explorer for mainnet, and testnet.zec.rocks for testnet (`lightwalletd_presets.dart`) |

**Zafe policy:**
- **Check the server on connect.** Call `GetLightdInfo` on every sync and refuse a server on the wrong network or more than 3 blocks behind the wallet's known tip (`wallet::check_server`: "server behind", not a sync error). Before proposing, compare its consensus branch id with the one the app expects for the tip (`wallet::ensure_current_branch`); a mismatch means the app predates a network upgrade ("update Zafe"), while syncing and balances keep working.
- **Default endpoints.** The public community servers above, the first one as the build default, with failover to the next on unreachable, timeout, TLS or server-behind errors, and custom endpoints (as Vizor does). Zafe doesn't run its own lightwalletd (an earlier plan).
- **Cross-check the chain tip.** Optionally compare the tip and tree state against a second server, to catch a lying server (§13.1).
- **Scanning** follows ZIP 326: Ironwood pool only, from the vault birthday height (§7.4.1).

---

## 9. Proposals and signing

### 9.1 Proposal types (v1)

```typescript
type ProposalAction =
  | { kind: "PAYMENT"; payments: Payment[] }           // 1..50 recipients (batch); built
  | { kind: "ADDRESS_BOOK"; add: Contact[]; remove: string[] }   // planned
  | { kind: "RULES"; rules: VaultRules }               // planned
  | { kind: "MEMBERSHIP"; change: MembershipChange }   // planned, §10
  | { kind: "MIGRATE"; toVault: VaultDescriptor }      // planned, §10.3

interface Payment {
  address: string       // unified / Orchard-receiver address; transparent
                        // and TEX recipients allowed with a warning, no memo
  amountZat: bigint     // zatoshis
  memo?: Uint8Array     // ≤ 512 bytes, shielded recipients only
  label?: string        // local label, never on-chain
}

interface Proposal {
  id: string            // random 16 bytes
  vaultId: string
  epoch: number
  author: string        // sigPk
  action: ProposalAction
  pczt?: Uint8Array     // PAYMENT / MIGRATE only
  pcztHash?: Uint8Array
  reservedNotes?: Uint8Array[]   // nullifiers of selected notes
  createdAt: number
  expiryHeight?: number
}
```

Proposals that don't move funds (address book, rules) will need t approvals and **no** FROST signature. The approvals are the authorization, and every client checks them when replaying the log.

As built, a proposal is a `PROPOSAL` event with the payments, the PCZT and its hash, the tip it was built against, `signingSpends` and `autoSend` (§9.5.2). Its notes are the PCZT's spends. A proposal with **no payments** is a sweep: it spends a cancelled proposal's notes back to the vault, so that a fully signed cancelled transaction can never be mined (§9.5.2).

### 9.2 Building a payment proposal (on the author's device)

1. Check the payments against rules and the address book (§11, planned) and warn or block.
2. Select notes from the local wallet, **excluding notes reserved** by other open proposals.
3. Input selection (`GreedyInputSelector` over the wallet plus the notes it must spend, §9.2 "Possibly signed"), then `create_pczt_from_proposal` (Creator, Constructor, IO Finalizer). Proofs are added later by whoever sends, in parallel with collecting signatures (the proof doesn't depend on them).
4. Publish a `PROPOSAL` log entry with the PCZT and its hash.
5. In the app the proposer approves in the same step, under the same unlock (2026-10-16); the CLI proposes and approves separately.

**Note reservation** (two layers). In the log, a proposal that spends a note of an earlier open or approved proposal that still reserves is ignored by every member (`NotesInUse`); broadcast and cancelled proposals don't block, since a respend is how a cancelled transaction is invalidated. From event version 12 a proposal reserves only while a member other than its author approves it, a one-tap vote included (rule 4: one member alone can't freeze funds; with a threshold of 1 the author's approval signs; the author's own shares never count, since replay doesn't verify them), and only until the earlier of its expiry and its claimed tip plus the vault's window, slack and rounding (`VaultState::reservation_end`; the tip is the proposer's word). Members refuse a proposal whose claimed tip is more than 10 blocks (scaled) above theirs ("sync first") or more than the window below. Every client holds the same notes in its wallet (locks), plus its own proposals and possibly-signed cancelled ones; a broadcast transaction that is neither mined nor in lightwalletd's mempool, and can't be resent, releases them (the app reads the whole mempool rather than looking up one txid).

**Possibly signed** (rule 5). A proposal that reached Approved, or got a vote with shares, may have a signed transaction, whatever is decided later. Such a cancelled or rejected proposal, or a broadcast one that dropped (not mined, not in lightwalletd's mempool), can mine until its expiry or until its notes are spent: while a member's tip is below its expiry plus 10 blocks (scaled) and none of its notes has a spend that deep, a new proposal is approved only if it spends one of its notes, so at most one of them can mine. Only such proposals logged before the new one count: a later one can't block a logged proposal (one member could otherwise stall every payment), at the cost that it may duplicate it. The proposer's wallet spends one of its notes for each (`wallet::ForcedInputs`, paying the extra actions); "Make it unsendable" sweeps them back to the vault instead.

### 9.3 Independent verification (every member, before voting)

Each member's app parses the PCZT locally and refuses to show an Approve button unless **all** of these pass:

1. **Network and version:** v6 transaction, correct consensus branch ID for the current height, network matches the vault, expiry within the vault's window (§9.6).
2. **Spends:** every spend that needs a signature belongs to this vault (the spend's `ak` equals the vault's `groupPublicKey`, and the nullifier derives from the vault's `nk`). For each spend, `rk == ak + [α]·G`, where `α` is the spend's randomizer from the PCZT. `α` must not be zero (then `rk = ak` and the spend shows the vault key on chain) and no two spends may share one (their `rk` would match and link them); both are refused before this member releases any share, as Konclave does (zips#895). As ZIP 374 requires of every Signer (and ZIP 312 of every participant), a PCZT that still carries a `dummy_sk` is refused, and an output's `user_address`, when present, must contain the output's recipient (its Orchard receiver, which Ironwood shares). Local checks only, never part of replay.
3. **Outputs:** every output is exactly one of:
   - a payment in the proposal (same address, amount and memo). **Zafe builds every payment output with the vault's external outgoing viewing key**, and members recover it with that key. Recovery decrypts the real ciphertext and checks it against the note commitment, so the compared recipient, amount and memo are what the recipient actually receives. An output the vault can't recover is rejected.
   - change to **this vault's own address**. The plaintext recipient must belong to the vault, **and** the output must trial-decrypt with the vault's incoming viewing key for that scope (otherwise a valid commitment with a garbage ciphertext would silently burn the change), **and** it must be recovered with the vault's internal outgoing viewing key as exactly the change address (internal scope, index 0), its value and an empty memo, so change carries nothing members can't see.
   - a zero-value output (padding), which moves no funds. Its ciphertexts are random by construction (a residual channel).
   Any other output means rejection. Spends must each be either a vault note (nullifier and `rk` checked against the vault viewing key) or a zero-value padding spend already signed by the IO Finalizer. In v1, transparent, Sapling and Orchard-pool components are rejected outright.
4. **Value:** inputs − outputs = fee, the Ironwood bundle's value balance (what the network charges) equals it, every other pool's is 0, and the bundle's flags are exactly what the wallet's builder sets. The fee must **equal** the ZIP 317 conventional fee (the marginal fee × max(2, number of actions)), with the marginal fee in effect at the proposal's target height (tip + 1): 1,000 zat from the ZIP 2009 reduction (Mainnet 3,590,000, Testnet 4,465,026), 5,000 zat before it. No tolerance: overpaying the fee is a way to burn funds. Because the builder chooses the number of actions, the count is bounded too: at most max(2, vault spends, payments + change outputs), where vault spends counts only notes worth more than that marginal fee, and change outputs are the vault's non-zero outputs (at most 4, the wallet's split target), or one zero-value vault output when there is no other change. A zero-value vault spend needs no real note (the action circuit skips the Merkle check when the spent value is 0), and no honest wallet spends a note worth at most the marginal fee in an action of its own (zcash_client_sqlite never selects one; zcash_client_backend admits one only where it adds no action), so such spends are still signed but not counted. Padding beyond the bound (dummy spends, zero-value or dust vault spends, zero-value outputs) would raise the fee out of change, so it is rejected. Fewer actions are accepted: the fee only goes down. Every proposed payment must be worth more than 0: zero-value outputs are never matched to a payment, so a memo-only payment of 0 fails as a missing payment (the app requires an amount).
5. **Sighash:** compute the v6 sighash locally from the PCZT, and use only this value as the FROST message.
6. **Rules** (§11, planned) pass, or the proposal carries a rule-override flag that the rules themselves allow.
7. **Hash:** `pcztHash` matches the PCZT bytes.
8. **Chain view** (the member's own wallet): the claimed tip is near the member's (above), and the proposal spends a note of every possibly-signed cancelled or rejected proposal that can still mine (§9.2).

The approval screen shows every recipient, amount, memo, fee, the change amount, and the address-book name or an "unknown address" warning. Only after this does the member choose Approve or Reject.

### 9.4 Voting and FROST round 1

- **Approve** = a signed `VOTE(approve)` on the log **plus FROST round-1 commitments**, one per spend that needs a signature, generated at that moment.
- **Reject** = a signed `VOTE(reject)`. A proposal fails when `N − t + 1` members reject. A phone that may have released its signature (one-tap shares, a reply to a signing request sent or kept to send, or one being made) never logs a reject: the others would read "no signature". It takes (deletes) its nonces first, so nothing can sign after the check.
- Secret nonces are kept in app files encrypted with XChaCha20-Poly1305 under a key derived from the identity seeds and vault id (`NonceKey`), written durably (fsync + rename), and **excluded from backups and device transfer** (Android `allowBackup=false` and data-extraction rules; iOS needs `isExcludedFromBackup`, not done). Each nonce is keyed by `(proposalId, pcztHash, spendIndex)`.
- **Nonce rule:** a nonce produces at most one signature share. It is deleted *before* the share is sent. A member never produces two shares with the same nonce, under any circumstances.

This makes approval asynchronous. Members approve whenever they open the notification, and the signing round needs them again only for round 2. **One-tap signing (§9.5.2) removes that second step** whenever members have pre-published commitments: approving signs.

### 9.5 Signing round 2

This interactive round runs when one-tap signing (§9.5.2) can't.

1. **Session leader** = whichever member sends the approved proposal (any member can). A leader never messages itself; when it is one of the signers it signs its own part locally.
2. The leader picks t approvers whose commitments no earlier request used: itself first, then the others, and last those it saw leave a round unanswered (`node::order_signers`). For each spend it builds the signing package (commitments plus the sighash as the message), with the randomizer set to that spend's `α` from the PCZT (§9.5.1). It sends the packages by HPKE to those t members. Requests are deterministic, so sending the same request again is safe.
3. Each of the t members runs the §9.3 checks again. It answers only a request built from the log: every signer's commitments are the ones its latest vote logged (never a pool commitment, never a vote whose append failed or that a reject replaced), so a signature never exists unless the proposal reached Approved in every member's log. It checks that the package's message equals its locally computed sighash and that each randomizer equals the corresponding spend's `α` in the PCZT. Then it signs with `frost_rerandomized::sign(signing_package, nonces, key_package, Randomizer::from_scalar(α))`, deletes the nonce, and sends the signature share.
4. The leader verifies each share individually (FROST cheater identification) and aggregates with `RandomizedParams::from_randomizer(ak, α)`. It injects one signature per spend with the pczt `Signer` (`sign_ironwood_with` → `action.apply_signature(sighash, sig)`, which checks the signature against the spend's `rk`). Then it runs the Spend Finalizer, extracts the transaction, broadcasts it through lightwalletd, and logs `TX_SENT` with the signed transaction. Proving runs while shares are collected, since the proof doesn't depend on them. A share that doesn't verify ends the round: the leader names the signer, asks it last from then on, and starts over.
5. If a member in the chosen set doesn't answer, the leader's user can **start over**: the request is dropped, the silent members go last, and the members who had signed approve again with fresh commitments (a member can re-approve exactly when it holds no nonces for that proposal and PCZT).

**Spends to sign:** every action in the Ironwood bundle where `spend().spend_auth_sig()` is `None` (an unsigned spend in the v6 Orchard bundle is rejected: vaults never hold Orchard-pool notes, ZIP 326). Don't filter by value. The IO Finalizer already signs true dummy spends during PCZT creation, so anything still unsigned belongs to the vault and needs a FROST signature, including zero-value spends the wallet controls. Konclave had a bug from filtering by value. Each pool is signed through its own `Signer` entry point, and asking the wrong one returns no spends rather than an error, so track `(pool, actionIndex)`. This mirrors `zcash-sign/src/sign.rs` in frost-tools.

#### 9.5.1 Randomizer: use the PCZT's `α` (resolved from open item V2)

**Decision:** the FROST randomizer for each spend is the `α` that the Constructor put in the PCZT when the proposal was built. Neither the leader nor the relay generates a new one.

**Why this is necessary:** `α` determines `rk = ak + [α]G`. `rk` is part of the transaction's effecting data, so it feeds the sighash, which is the FROST message. It is also a secret input to the Halo 2 proof. So `α` has to be fixed before the message exists, and before round 1. ZIP 312's `randomizer_generate(msg, commitments)` (hash fresh randomness with the message and the commitments after round 1) can't be applied as written, because the message already depends on `α`.

**Deviation from ZIP 312 (re-checked 2026-10-01).** The zips#895 draft drops the message: the Coordinator **MUST** derive the randomizer after round 1 as `HR(random_bytes(Ns) ‖ encode_group_commitment_list(commitment_list))`, then the builder uses it as `α`. Interactive signing could follow that order (commitments, then `α`, then the PCZT, then round 2); one-tap signing can't, because commitments are published before any proposal exists, and several signer groups share one `α` per spend. Zafe uses the builder's `α` in both flows, as frost-tools' `zcash-sign` does. The draft's rationale calls the commitment binding a hedge that "prevents the Coordinator from fully influencing the randomizer, reducing its trust assumptions". If ZF requires it, a proposer can compute each spend's assigned commitments before building the PCZT (`assign_commitments` depends only on the pools and the spend count) and set `α = HR(seed ‖ those commitments)`; that needs a way to choose `α` in the PCZT builder, and a rebuild when another log entry lands first. Asked as U5.

**Why it is secure:**
- **Unforgeability:** the Re-Randomized FROST paper (Gouvêa & Komlo, ePrint 2024/436; quotes checked against the PDF 2026-10-01) proves unforgeability in a game where *"signatures are allowed to be generated under an adversarially-chosen randomizer"*. The adversary supplies `α` in each round-2 signing query, **after** seeing the honest parties' round-1 commitments (Fig. 4: `OSign` returns commitments, then `OSign'` takes the adversary's message, signer set and `α`). The extraction treats `α` only as a public value (*"the above approach would hold even if α0 ≠ α1, due to the fact that this value is public"*). So a randomizer chosen by the proposer, even a malicious one, is covered whether it is fixed before round 1 (interactive signing) or after pre-published commitments (one-tap, §9.5.2). It can't be used to forge.
- **Privacy / unlinkability:** this depends on `α` being uniformly random. The paper and ZIP 312 both put the coordinator (the transaction builder) in charge of the transaction's privacy: *"the coordinator is trusted with the privacy of the signature … but they still can't forge signatures."* In Zafe the proposer builds the PCZT and already sees everything, and all members are trusted with privacy anyway (§2.3). So a proposer who biases `α` only harms privacy they already control.
- **Linkability: `α` must stay among the members.** `rk = ak + [α]G`, so anyone who knows `α` and `ak` can link the transaction to the vault's long-term key (raised by Daira-Emma Hopwood, 2026-10-01). In Zafe `α` exists only inside the PCZT, which travels in the encrypted vault log and in HPKE signing requests and sits on members' devices; the broadcast transaction doesn't contain it, and backups and the CSV export carry no PCZT. Members learn nothing new from it (they hold the FVK and see every vault transaction). Any future feature that exports a PCZT or a signing package outside the vault (hardware signer, auditor export, support logs) must strip `α` or treat it as viewing-key material.
- **What hashing in the commitments is for:** the paper and the `frost-rerandomized` docs describe binding the randomizer to the message and commitments as a hedge. It keeps the randomizer unique and uniform "even in case of random number generator failure". It isn't needed for unforgeability. Zafe relies on the PCZT builder's CSPRNG for `α` (the `orchard` builder samples it).

**Daira-Emma Hopwood on U5 (Discord, 2026-10-01):** *"The security proof in ePrint 2024/436 does not require α to be chosen after the commitments (in fact, when considering security against forgery as opposed to privacy, it allows the adversary to choose α). However, knowing α allows anyone to link the transaction containing rk to the long-term group public key ak."* This confirms the unforgeability reading above for both flows; the linkability caveat is handled as described. **ZF on the ZIP 312 deviation** (conradoplg, frost#1094, 2026-10-01): *"That is fine. That procedure is really to offer an additional layer of protection against a possible weak RNG by the coordinator. But you need to trust the coordinator (and all participants) to keep alpha secret anyway."*

**Earlier ZF statements:** zips#895 changes ZIP 312's randomizer handling *"after I realized that it couldn't possibly be generated using the message as an input"* (conradoplg). In frost#1094 (2026-09-21): *"there will always [be] a mechanism for feeding an external randomizer since it is required for Zcash."* **API caveat:** in `frost-rerandomized` 3.0.0, the only public way to sign with an externally supplied randomizer is `sign()`, and it is `#[deprecated]` (it points to `sign_with_randomizer_seed`, which can't take a fixed `α`). The `Randomize` trait is private. Zafe calls `sign()` with `#[allow(deprecated)]` in one wrapper function, and switches when ZF either removes the deprecation or adds `sign_with_randomizer` (they've said they might remove it).

**Upstream precedent:** frost-tools does exactly this. `zcash-sign` reads `action.spend().alpha()` for every unsigned spend and prints it as "Randomizer #idx". The operator passes it to `frost-client coordinator --randomizer`. The coordinator then uses it verbatim (`RandomizedParams::from_randomizer`) instead of generating one (`coordinator/round_2.rs`). The `frost-rerandomized` API documents `from_randomizer` / `Randomizer::from_scalar` as intended *"for compatibility reasons with specifications on how the randomizer must be generated"*, and requires the value to be uniformly random.

**What Zafe adds beyond frost-tools:**
1. **Members check the randomizer.** In frost-client, participants receive the message and randomizer from the coordinator and sign without seeing the PCZT. In Zafe every member recomputes the sighash and reads `α` from the PCZT itself, and refuses on any mismatch (§9.3). A wrong `α` can't forge, but it would waste the round or break unlinkability. A wrong sighash is the actual attack.
2. **One session covers many spends.** frost-client handles one message and one randomizer per session (`signing_package.first()`, `randomizer[0]`). Zafe sends one signing package and one randomizer per spend in a single round-2 message, with separate nonces for each spend.
3. **The randomizer travels over HPKE.** ZIP 312 requires a confidential channel for it. In Zafe it's inside the PCZT that every member already holds, and it's never sent unencrypted through the relay.

#### 9.5.2 One-tap signing (preprocessed commitments)

Implemented 2026-09-29. Approving a payment signs it; the payment can then be sent by any single member.

1. **Pools.** Each member's app publishes `COMMITMENTS` log events: batches of fresh FROST round-1 commitments (FROST's preprocessing round, done ahead of time). The secret nonces are stored on the device **before** the event is appended, under the same rules as §9.4. The app tops the pool up to `pool_target = clamp(16 · C(n−1, t−1), 32, 256)` (16 single-spend proposals' worth), deepened to cover one proposal spending every unspent vault note (notes · C(n−1, t−1), at most 1024, published in batches of 256), when it drops below half.
2. **Deterministic assignment.** When a `PROPOSAL` event is replayed, every member computes the same assignment from the log: for each signer group (all t-subsets of members, descriptor order), each spend (the proposal declares `signingSpends`, which members check against the PCZT) and each group member, the member's next unused pool commitment. A commitment is assigned at most once, ever. If the vault has more than 64 groups (e.g. 5-of-9), or no group has every member's pool, the proposal falls back to interactive signing (§9.4–9.5). **Event version 6 (2026-10-07):** a group is assigned only when each of its members still has enough commitments (checked in group order against what earlier groups of the same proposal took), so a member with no pool (a new phone after a seat move, a headless member) no longer takes one-tap signing away from the others; the groups it is in aren't assigned and it approves interactively. Proposals written with versions 1–5 keep the all-or-nothing rule, so old logs replay exactly as before, and an app that doesn't know version 6 skips those events instead of computing another assignment (`VAULT_EVENT`, gated by construction: the rule applies to the version the author's app wrote).
3. **Approve = sign.** The approving member runs the §9.3 checks, then for every group containing it and every spend: builds the signing package from the assigned commitments with its locally computed sighash, checks the commitment is its own and its nonce is present **before consuming any nonce**, takes (deletes) the nonce, and signs with the spend's `α`. The `VOTE` carries the shares per group (`C(n−1, t−1)` groups: 2 for 2-of-3, 6 for 3-of-5, 20 for 4-of-7). **A vote with shares can't be withdrawn or replaced**, because the shares are out. From event version 12 that member may add commitments for interactive signing (its shares stay): when no group can complete any more (another member approved interactively, say after losing its pool), the payment is signed in an interactive round instead of being stranded. An interactive request never uses pool commitments.
4. **Ready.** The first group (in group order) whose members have all posted shares is the ready group. Anyone can aggregate it from the log, verifying every share (cheater identification), prove, broadcast and log `TX_SENT`. No request round and no other member online.
5. **Auto-send.** The proposer chooses `autoSend` per proposal (the app always sets it since 2026-10-16): the member whose vote completed the ready group sends immediately (from the log order everyone agrees who that is). Otherwise any member sends when they choose. Two members sending the same proposal broadcast the same transaction (same txid; v6 txids exclude authorizing data).
6. **Cleanup.** When a proposal closes (sent, rejected, cancelled), each device deletes the nonces of its commitments assigned to that proposal.
7. **Restore.** Backups carry no nonces, so a device restored from a backup logs `POOL_RESET` (event version 8), which retires its commitments that no proposal has been assigned yet. An open proposal that was already assigned the lost commitments has to be proposed again (`node::propose_again`).

**Security.** The unforgeability argument is the one in §9.5.1: the Re-Randomized FROST game lets the adversary choose the message, the signer set and `α` after the honest commitments are public, building on the preprocessing analysis of FROST (Bellare et al., CRYPTO 2022). The requirements are the usual ones, enforced in code: each commitment gets at most one round-2 response; the package (sighash, `α`, group) is fixed before the share is produced; the member verifies the transaction itself. Daira-Emma Hopwood confirmed (2026-10-01) that the proof doesn't need `α` chosen after the commitments and even lets the adversary choose it (U5, §9.5.1); ZF accepts the ZIP 312 deviation (conradoplg, same day).

**Consequences to show in the UI.** Approving can't be withdrawn. A cancelled or rejected proposal that may be signed can still be sent by a member until its expiry height, and the next payment must spend one of its notes. Invalidating it for certain means spending its notes: a sweep (§9.1), which needs t approvals ("Make it unsendable" in the app).

### 9.6 Proposal status

```text
draft → open → approved (≥ t approvals) → signing → broadcast → mined → confirmed(10)
side exits: rejected | cancelled (by author, before signing) | conflicted
          | expired (expiryHeight passed) | failed (with reason)
```

As built, the log tracks `Open`, `Approved`, `Rejected`, `Cancelled` and `Broadcast` (`vault::ProposalStatus`); mined and expired come from the wallet and the chain tip.

- **Re-anchoring:** under ZIP 229, anchors are authorizing data, so a proposal whose anchor has gone stale can be re-anchored and re-proved without invalidating the sighash or the collected signatures (resolved as V6, §19).
- **Expiry:** the transaction's expiry height is the target height plus the vault's approval window (`descriptor.proposalExpiryBlocks`: default 7 days, chosen at creation from 1 to 30 days), rounded up to a multiple of 144 blocks so it doesn't reveal when the proposal was made. Members accept the window plus 96 blocks of tip slack plus the rounding. Counts are in 75 s blocks and scale by 3 from NU7 (25 s blocks); expiry is cut short before a known network upgrade. After expiry, the proposal must be rebuilt. Exact rules: `AGENTS.md` ("Notes, expiry, sending").

---

## 10. Membership changes

Changing members depends on the group, so Zafe offers two operations, rotation (§10.2) and migration (§10.3), and explains the trade-off in the UI. Both are planned (M3). Built today: moving a lost member's seat to a new phone (§10.1).

### 10.1 Replace a lost device (same member)

The member keeps their seat. Two ways back in (§12): restore from an encrypted backup, or **repair** (§10.4.2), where t other members regenerate the member's share on the new device.

**Repair as implemented (2026-10-01; `zafe_core::repair`, `VaultEvent::ReplaceApproval`, event version 4):**
1. The new phone makes a fresh identity and shows a **recovery code** (`zafe-recover-v1:<hex postcard {identity}>`, shared like an invite). Before approving, each co-signer and the new phone compare four **safety words** by voice or in person (2026-10-15; until then an 8-digit code of the new keys, which someone who swaps the code in transit could match by generating keys for seconds). The words come from one commit-reveal exchange per co-signer through the relay (`/v1/seat-check/put|read`, signed values, 2026-11-13; before, one secret for every co-signer through `/v1/recovery/*`): the co-signer announces itself, the new phone publishes a commitment to a secret for that co-signer (from its signature over the co-signer's key), the co-signer publishes a challenge (derived from its signature over the new key and that commitment), the new phone pins that co-signer's commitment and challenge (a file per new identity and co-signer, sealed with a key from the identity) and only then reveals that secret to it, and both compute `BLAKE2b(new identity, co-signer key, secret, challenge)` as 4 BIP-39 words. A swapped code is committed before the challenge exists, a secret revealed to one co-signer says nothing about another's words, and the new phone's words for a co-signer are only over its pinned challenge (a row whose challenge the relay serves differently is refused), so each match is a one-shot guess (2^-44). The co-signer's challenge is derived from the commitment it saw, so it needs no pin. The relay keeps one slot per (new phone, co-signer, kind) and no cap per new phone; a co-signer's announce and challenge are charged to its address like a creation (`creates_per_ip`), and the new phone may only answer a co-signer that announced. The new phone lists words per co-signer key with a **Words match** tap; approving takes the confirmed words.
2. Co-signers approve in the log: `ReplaceApproval { old, new, signature }`. From event version 12 (2026-11-13, security review "Seat moves") `signature` is over `relay::SeatMoveApproval` = `("Zafe seat move approval v2", vault id, old, new, round)`, where `round` is how often the seat's owner kept it; the move id is `H(vault id, old, new, round)`. Replay accepts it only from a current member other than `old`, for a current `old` and a `new` that is not and never was a member, while `old` has no other pending move and `new` isn't another pending move's key. At **t approvals** the move is **pending** (`VaultState::replacements`, `switched == false`): `old` is still the member and `new` isn't one. The old phone is told first (push and a **Keep my seat** card under **Needs you**; any gated action on it asks too). A **keep** is one signed object, the old key's signature over `relay::SeatCancel` = `("Zafe seat move cancel v1", label, vault id, move id, old, new, at)`: the log's `KeepSeat { replacement, at, mailbox, signature }` (any current member may log it; replay rebuilds the signed bytes with the label it carries and checks it against the old member's key, the move pending and in round 0) and the relay's cancel (any member may post it). Only the old phone's tap ever creates the signature; members' refreshes log a cancel the relay shows and post a keep the log holds. After a keep, a new round of t approvals may move the seat and that round can't be kept; its approvers see "the old phone said it still has this seat on <date>: call them first". A helper may stop helping a pending move for good (`StopHelping { replacement }`, logged so a restore doesn't undo it): its `RepairHelped` for the move no longer counts, no restart may name it (nor its key after its own seat moves), so the seat can't switch while it is named. Background writes of the old key void nothing. Up to version 11 (the old format, `"Zafe replace member v1"`) t approvals moved the seat at once; those logs replay as before, and once a current member's entry carries version 12, every approval replays under the new rule.
3. **The seat switches** once every helper of the current attempt logged `RepairHelped`: the descriptor's member identity is swapped in the replayed state, and votes, one-tap shares, signer-group slots and the shared name move to the new key. Interactive approvals are voided (their nonces were on the lost device; a proposal approved at exactly t reopens). The old key's pool and backup attestation are dropped. From then on the old key's entries are ignored and chain verification uses the membership as of each entry. A helper's own seat switching gives every other unfinished repair it helps with a new attempt (finding E). The new key's word never completes anything: `RepairDone` only ends the repair after the switch.
4. **The relay follows signatures** (relay API 2): t valid approvals from other current members (`POST /v1/mailbox/replace-labelled`, signed over the vault id) add `new` as a *pending* key: it may receive deliveries and read its inbox, the member list, the (encrypted) log and the mailboxes it is pending in, never write. The relay removes `old` and makes `new` a member only on t `SeatFinish` signatures (`"Zafe seat move finish v1"`, label, vault id, move id, old, new) from current members other than `old` (`/v1/seat/finish`); a member signs one only for a switch it read in the log, so the relay never drops `old` before the log did. The relay's seat rules are per move: a signed cancel (`/v1/seat/cancel`) takes the pending access of the one round-0 move it names (that move id is never taken again; the relay keeps the signature and shows it in `/v1/mailbox/info`); finishes count on a cancelled row too, so a cancel after the switch can't strand the seat; at most 16 moves pending per seat (409 "too many open moves for this seat"). Clients compare only the relay's member list with the log (log ahead tolerated, also by several moves of one seat: any earlier key of it may stand in); members' refreshes carry such a chain forward oldest first, giving the relay a switched move's approvals once its old key is the relay's member, then their finish; pending keys aren't checked, since one can't write, reads only ciphertext and its own inbox, and honest phones address one only for a move pending in their log. The relay learns t from the creator before sealing (`/v1/mailbox/threshold`). A co-signer gives the new phone a **seat link** (`zafe-seat-v1:`: the relay URL and label); without one, the new phone looks through the mailboxes the relay lists it in (`/v1/mailboxes`, pending ones included).
4a. The first t approvers are the **helpers**. Each runs RTS part 1 (deltas, saved before anything is sent) and seals a delta to every other helper at once. For a pending move it then waits **72 h** (`repair::SEAT_MOVE_WAIT`) from when its own phone first saw the t-th approval (a sealed `<move id>.seen` record, `durable::create_new`; a lost record restarts the wait; never an entry's timestamp), logs `RepairHelped` and checks that it counted. Its sigma goes only **once the seat switched** (every helper logged its part), sealed to the new key directly, with the public key package, `sk`, the log key, the relay's create token and its **log anchor** (`Kind::RepairDelta` / `RepairSigma`, `REPAIR` 3). So a valid keep always means no honest helper's sigma went out, and once the seat switched a keep is refused. The switch is the point of no return; the owner is assumed to open the app within the 72 h. The new phone shows only "your co-signers wait up to 3 days before finishing" until sigmas arrive (it has no log key before), may reach its key before the relay's finish, and until then its writes are "still finishing" (`repair::seat_finishing`), not errors.
5. The new phone takes a vault only through a co-signer the person confirmed with **Words match** (kept with the recovery identity): the log key and vault id come from that co-signer's sigma, the log must check against its anchor, and the co-signer must be a current member who approved moving the seat to this phone (2026-11-13; before, the last sigma's key and any vault the relay listed). It reads the log with that key and checks it against every helper's anchor before trusting it, finds its move and the helpers, requires a sigma from every helper with identical vault data, and checks that the repaired verifying share equals the member's share in the public key package, that the group key matches the descriptor, and that `sk` gives the descriptor's UFVK. Its material carries the current membership. Other members' apps save their material with the new membership when they see a move.
6. **The member confirms the vault before it is saved**: the new phone shows the vault address's last 8 characters (derived from the UFVK) to compare with a co-signer, a second check after step 5's confirmed co-signer.

**The FROST identifier stays the same** (repair recreates the share at the member's existing identifier), even though the identity key changes. So in this one case the `Identifier` is not re-derived from the new `sigPk` (an exception to §5.1). The replayed state records the mapping (`Replacement::frost_id`).

**Stalled repairs (2026-10-01, event version 5):** any member who isn't helping (never the old key of the seat: from version 12 it is still a member while the move is pending, and can't help rebuild its own seat) can offer to take over from a helper who never does its part: `RepairRetry { replacement, helpers }` (the threshold of current members, the author among them, the new key not). Up to event version 10 it starts a new attempt at once; from version 11 (2026-11-13) only once every member of `helpers` logged the same list in the current attempt (`Replacement::retries`), so one member can't restart a repair alone; the other helpers tap **Agree**. The app offers it only once every current member but the new key and the stalled helper wrote a version 11 event. Repair messages carry the attempt, so a stalled attempt's never mix in. The new phone logs `RepairDone` once its key checked out (on its first refresh), which ends the repair for everyone.

**Limits:** a backup made by the lost phone still holds the old identity: restoring it gives a key share that works but an identity the relay no longer accepts.

### 10.2 Rotate (keep the vault address)

Use this for add, remove or replace when every departing member is trusted to delete their data.

| Operation | FROST mechanism | Who must be online | Result |
|---|---|---|---|
| **Add** member | Repair toward a **new** identifier (§10.4.2) | ≥ t existing members (the helpers) + the new member | N+1, same t, same `ak` and address |
| **Remove** member | DKG refresh among the remaining members, excluding the removed one (§10.4.1) | **All** remaining members | N−1, same t (requires N−1 ≥ t), same `ak` and address |
| **Replace** (remove X, add Y) | Remove first, then add | All remaining members, then ≥ t of them + Y | N, same t |
| **Change t** | **Resharing** (§10.4.4). Not in `frost-core`, whose refresh rejects a changed `min_signers` (`Error::InvalidMinSigners`); asked upstream in frost#1082 | ≥ old t members (the dealers) + every member of the new set | New n and t, same `ak` and address. Until it is built, **Migrate** (§10.3) |
| **Proactive refresh** (no membership change) | DKG refresh among all members | All members | Same set; old shares made useless once deleted |

Order matters for **Replace**: refresh first, then repair from the refreshed shares. Repairing first would give Y a share on the old polynomial that X's old share still combines with.

Every operation starts as a `MEMBERSHIP` proposal with t approvals, and finishes with a new `VaultDescriptor` (`epoch + 1`) signed by all members of the new set and logged as `MEMBERSHIP_CHANGED`. The log key is rotated on every removal.

**What rotation does NOT do** (the UI shows this before confirming). The FROST book puts it this way: *"the Refresh Shares functionality does not 'restore full security' to a group … the security of the group [depends] on the threshold of all previous set of participants being honest."*
- A removed member **keeps full view access**: they hold `sk` and the UFVK, so they can see all past and future vault activity.
- A removed member keeps `qsk`.
- A removed member's old share still combines with any other member's **pre-refresh** share. If a remaining member kept or backed up an old share, the removed member plus that member (t in total, for t = 2) can spend. Only migration removes this risk.
- **Raising t doesn't bind the old group.** Old shares stay shares of the same key, so any old t who kept theirs can still sign at the old threshold (§10.4.4). This is inherent to keeping the key, not a gap in the protocol.

So the UI offers rotation for **friendly** changes (a lost phone, adding someone, raising t as a precaution) and says it trusts everyone to delete old keys; anything **hostile** (removing someone who may not cooperate, raising t because a member isn't trusted) goes to migration.

### 10.3 Migrate (new vault)

Use this for hostile removal, changing t until resharing (§10.4.4) is built, or when rotation isn't supported. It is the only way to revoke old shares.

1. The new member set creates a new vault (§7).
2. A `MIGRATE` proposal in the old vault moves all funds to the new vault's address. It needs t approvals from the old members, may take several transactions if there are many notes, and costs fees.
3. The old vault is marked `archived`. Its history stays viewable.
4. Payers must be told the new address. The UI provides a "share new address" step.

**Late payments (migrate + reshare):** payments keep arriving at the old address for a while. To let the new group sweep them, migration can also reshare the *old* key to the new member set (§10.4.4); the new vault's members then sweep the old address into the new one. Remaining risk: colluding old members who kept their shares can race that sweep for funds that land after the move. It is small and shrinks as payers update.

### 10.4 FROST mechanics (open item V5, researched 2026-09-29 against `frost-core` 3.0.0)

#### 10.4.1 Refresh via DKG (`frost_core::keys::refresh`)

- Uses `refresh_dkg_part1` → `refresh_dkg_part2` → `refresh_dkg_shares`. It has the same 3-part shape and channel requirements as the DKG: part 1 is broadcast, part 2 is sealed point-to-point, and senders are authenticated. The same echo check and HPKE rules from §7.2 apply.
- `max_signers` can be **smaller** than the original, as long as it stays ≥ `min_signers`. Leaving an identifier out removes that participant. `min_signers` must equal the original.
- The group verifying key (`ak`) is unchanged. Each participant's verifying share changes.
- Refresh with a trusted dealer (`compute_refreshing_shares`) also exists. Zafe doesn't use it, because a dealer would briefly be a single point of trust.
- **Delete old shares only after confirming it worked.** The FROST book: *"Applications should first ensure that all participants who refreshed their KeyPackages were actually able to do so successfully, before deleting their old KeyPackages … it might require successfully generating a signature with all of those participants."* So Zafe keeps both old and new key packages until a **test signature** succeeds. The test is a FROST signature over `"Zafe refresh check" || vaultId || epoch` by every member of the new set, in groups of t. Only then does each device delete its old package and attest to the deletion in the log. Backups are re-made afterwards, because old backups contain old shares (§12.2).
- **Refresh can only shrink the group.** It never adds identifiers. Adding a member is a repair (§10.4.2).
- `PublicKeyPackage` and `KeyPackage` must carry `min_signers`, which is set automatically for packages created with `frost-core` ≥ 3.0.0. Zafe vaults are always created on 3.x (§19 V9).

#### 10.4.2 Repair (`frost_core::keys::repairable`, RTS from ePrint 2017/1155)

- **Helpers:** at least `min_signers` existing members (`repair_share_part1` returns an error with fewer).
- **Rounds:**
  1. Each helper sends a `delta` to every other helper (sealed point-to-point).
  2. Each helper sums what it received into a `sigma` and seals it to the member being repaired.
  3. The member being repaired sums the sigmas (`repair_share_part3`) and gets a `KeyPackage` at the target identifier.
- **It works for a new identifier**, which is how adding a member works. The FROST book describes removing a member with refresh (2-of-3 → 2-of-2) and then using repair "to issue a new share and move from 2-of-2 back to 2-of-3".
- **`repair_share_part3` doesn't check the result.** It sums whatever sigmas it receives, so one bad helper can give the member a wrong share. That can't cause theft, but it makes the member useless without anyone noticing. Zafe adds these checks:
  - **Lost-device repair:** the recovered `verifying_share` must equal the member's verifying share in the stored `PublicKeyPackage`.
  - **New member:** the new member publishes its `verifying_share`, and every member adds it to its `PublicKeyPackage`. The test signature from §10.4.1 is then run with the new member plus t−1 others before the change counts as complete. If it fails, the operation is aborted and the helpers are asked to redo it, or cheater identification during the test signature points to the bad share.
- Repair doesn't need or change `sk`. The new member receives `sk` separately (HPKE, §7.4).
- The redpallas even-Y form is preserved: refresh adds shares of a zero polynomial and repair reconstructs points on the existing polynomial, so `ak` and its sign never change. `reddsa` 0.5.2's `post_dkg` hook only runs in the initial DKG, and nothing more is needed afterwards.

#### 10.4.3 Operational constraints

- **Removal needs every remaining member online** (for the refresh). If a remaining member is unreachable, the choice is: wait, remove that member too (if t still fits), or migrate.
- **Refresh and repair messages are asynchronous.** They go through the relay mailboxes like the DKG. Each part only needs the others' messages from the previous part, so members can do their part whenever they open the app. A session times out after 7 days and restarts.
- Signing proposals pause while a refresh is running, because shares are changing.

#### 10.4.4 Resharing: changing t on the same key (checked 2026-10-04)

`frost-core` 3.0.0 can't change t, but the maths can: FROST shares are Shamir shares of `ask`, and **resharing** (Desmedt-Jajodia 1997; GRR98; the same scheme as Human Network's Algorithm 4, `holonym-foundation/whitepapers`) moves them to a new set with a new threshold while the key stays `ak`.

- **Dealers:** at least the **old t** members of the old set. Dealer `h` takes `λ_h · share_h` (its Lagrange coefficient over the dealer set, at 0) as the constant term of a random polynomial of degree `t_new − 1`, broadcasts Feldman commitments to the coefficients, and seals one evaluation to each member of the new set.
- **Receivers:** every member of the new set checks, against the **old** public key package: each dealer's constant-term commitment equals `λ_h · verifying_share_h` (else that dealer dealt something other than its share), their sum equals `ak` (else abort), and each received evaluation matches the dealer's commitments. Its new share is the sum of the evaluations; new verifying shares follow, and a test signature by the new set (§10.4.1) runs before anyone deletes the old package.
- **Lowering t needs the old t to agree**, so a minority can't weaken the vault. Raising t needs every member of the new set online to receive.
- The redpallas even-Y form is kept (`ak` never changes).
- **Not built.** `crates/zafe-core/tests/reshare.rs` shows it on our pins with `frost-core`'s `internals` feature (2-of-3 → 3-of-4 → 2-of-3, same key; below-t dealer sets and dishonest dealers rejected). Shipping it means our own cryptographic code: a written spec and the external audit first.

**What no resharing can do: revoke a kept old share.** An old share is a share of the *same* key, so any old t who kept theirs can still sign at the old threshold, forever. Proactive security only *assumes* deletion; nothing enforces it: phone enclaves can't do Pallas arithmetic, so shares live in app memory and a member who roots their phone can copy one; app attestation proves the app only at the moment it attests; Zcash has no scripts to refuse an old-key signature; and a new key means a new address (it commits to `ak`). So:
- Raising t never makes things worse: t old members willing to keep and combine shares could already spend before the change. It protects against *honest* members' old shares leaking later (a sold phone, an old backup), not against people already able to collude.
- Only **migration** (§10.3) revokes.
- **Unapproved-spend alert** (`spend_watch`, built): every member's wallet sees the vault's spends. A spend whose transaction matches no proposal in the vault log means keys were used outside Zafe (old shares, or t compromised devices); the app alerts loudly. It doesn't stop the theft but tells the group at once. A spend is accounted for when its txid is logged as sent, or is the txid the PCZT of a proposal that may be signed fixes (it reached Approved or a vote carried shares), whatever was decided after and however long ago it mined: the txid commits to every action, so it is exactly the transaction members verified. There is no grace window. A cancelled or rejected payment whose transaction mined anyway shows as "Sent anyway".

**Forward secrecy of ceremony messages.** Refresh and resharing only help against an attacker who wasn't recording. Today every envelope is HPKE-sealed to the recipient's **long-term** X25519 identity key (the sender's half is ephemeral, the recipient's static), and the relay holds ciphertext until it is acknowledged (≤ 30 days; anyone on the path can keep it). Whoever later gets a member's identity key opens every recorded message to that member: DKG round-2 packages, `sk` contributions, repair sigmas, reshare deals, signing requests (with `alpha`). That gives them the member's *old* shares, and an old share plus another member's share from the same round undoes the refresh (Human Network §2.3, §4.1). Before refresh or resharing ships, each ceremony uses **one-time encryption keys**: every participant publishes a fresh X25519 key signed with its identity key, deals are sealed to it, and the private key is deleted when the ceremony ends (like Signal's pre-keys). Human Network uses forward-secure PKE (CHK03, key-evolving); for a handful of phones and rare ceremonies, one-time keys do the same job. Signing rounds can follow later (they carry `alpha`).

---

## 11. Rules and address book (enforced by members' apps)

Rules and the address book are planned, not built (2026-10-27). The CSV export (§11.3) is built.

### 11.1 Rules

```typescript
interface VaultRules {
  maxPerTxZat?: bigint
  maxPerPeriodZat?: { amount: bigint; periodDays: number }
  allowlistOnly?: boolean               // only address-book recipients
  largePayment?: { overZat: bigint; approvals: number }  // needs k ≥ t approvals
}
```

- Rules are part of the vault state, set at creation or by a `RULES` proposal with t approvals.
- **Every member's app enforces the rules before voting and before signing in round 2.** Period limits are computed from the vault's own chain history, which every member can see.
- `largePayment.approvals` can require **more** than t approvals. That's enforced by the apps: an honest member's app won't produce a share until k approvals are logged.
- **Limitation (show it in the UI):** rules are not on-chain. Any t members acting together can bypass them, for example with modified apps. Rules protect against mistakes, a compromised relay, and a single rogue member, not against t colluding members.

### 11.2 Address book

- `Contact = { name, address, addedBy, addedAt }`. It is changed only by `ADDRESS_BOOK` proposals with t approvals.
- Payments to addresses outside the address book show a prominent warning, or are blocked when `allowlistOnly` is set.

### 11.3 Export

A CSV export of the vault history (`history::CSV_HEADER`): date, txid, direction, counterparty, contact, amount_zec, fee_zec, memo, proposal_id, proposer, approvers. It is generated locally from the wallet database and the vault log, never on a server.

---

## 12. Recovery and backup

### 12.1 Threshold reality

- If up to `N − t` members lose their keys, the vault is still fully usable, and lost seats can be repaired (§10.1).
- If more than `N − t` members lose their keys, the funds are **permanently lost**. Zafe can't help. The app shows this when a vault is created and whenever a member's backup status is missing.

### 12.2 Encrypted backup

- Contents (`backup.rs`, `BACKUP` 3): identity seeds, FROST key package, `sk`, the vault descriptor (with `useQsk = true`), the log key, the vault's relay (URL, label, create token), the invite, the names this member gave the other signers, and this device's copy of the vault log (§6.3). **Never** FROST nonces, pool nonces or the wallet database key.
- Encryption: a passphrase run through Argon2id (at least 64 MiB, 3 iterations), then XChaCha20-Poly1305. Since 2026-10-16 the app generates the passphrase (12 BIP-39 words, 128 bits) and the member types 3 of the words back before export. A typed passphrase (older backups) must be at least 12 words or pass a zxcvbn score of 4 or more.
- Destinations: a `.zafebackup` file through the system share sheet (a drive, a password manager, another app), or the same bytes copied as text (`zafe-backup-v1:`).
- The app tracks who has a verified backup (a member attests to it in the log) and shows the vault's "backup health". Implemented 2026-10-01: `BACKUP_VERIFIED` for the current epoch, logged once the backup has been decrypted again on the device and saved or copied out of the app; the Signers tab shows the count and each signer's status.
- Warning shown when backing up: the backup plus the passphrase give that member's full capability.

### 12.3 Restore

Restore the backup, install its log copy (`node::install_log_copy`, verified), then sync the vault log from the relay, then resync the wallet from the birthday height. The restored device logs `POOL_RESET` (§9.5.2), because its backup holds no nonces. Once log-key rotation exists (M3), a member restoring from before a rotation will need another member to send the current key.

---

## 13. Security model

### 13.1 Guarantees

| Threat | Result |
|---|---|
| Relay compromised | Can censor, delay and analyse metadata. **Cannot** spend, read content, or forge votes. Setup impersonation is blocked by the safety words (§5.3). Can't move the vault elsewhere (§6.4) |
| lightwalletd compromised | Can hide or delay chain data and see IP addresses. Can't spend. A wrong balance can't cause a bad signature, because members verify the PCZT itself |
| Fewer than t members compromised | Cannot spend. Can see everything (they hold `sk`) |
| t or more members compromised | Can spend. Rules can be bypassed. This is inherent |
| Author's device compromised | Can propose malicious PCZTs. Other members' checks in §9.3 catch any mismatch with what they are shown |
| Linked computer compromised (or lost) | Sees what the UFVK and the log show: balance, history, proposals, for good (a revoke stops new proposals, never the UFVK). **Cannot** spend, vote or write the log. Could send a payment t members already signed, as any log reader can (rule 5). A computer that saw the link code can race the phone; the four words, checked on both screens, catch it |
| Zafe company | Operates only the relay. Same as "relay compromised" |

### 13.2 Assumptions

- Members actually compare safety words during setup.
- Members' devices and OS secure storage are not compromised.
- Upstream libraries (`frost-core`, `reddsa`, `orchard`, `pczt`, librustzcash) are correct.
- In a rotation or reshare, departing members delete their shares, and every member deletes old shares and old backups (only migration removes this assumption; §10.4.4).
- Ceremony messages aren't recorded by someone who later steals a member's identity key, until one-time ceremony keys ship (§10.4.4).

### 13.3 What is impossible (tell users plainly)

- On-chain rules, timelocks, or recovery modules.
- Revoking a former member's view access without migrating, or a linked computer's: unlinking stops new proposals reaching it, never its UFVK.
- Revoking a kept old key share without migrating: whoever kept old shares can sign at the old threshold (§10.4.4).
- Recovering funds with fewer than t keys.
- Showing the public or DAO non-members spending totals without giving someone a viewing key or per-payment disclosures.

---

## 14. Data storage

| Location | Data | Protection |
|---|---|---|
| Device secure storage | Identity keys, FROST key package, `sk`, log key | Keychain / Keystore, biometric or passcode gate for signing |
| Device files (nonces) | FROST nonces and pool nonces (this-device-only) | XChaCha20-Poly1305 under a key derived from the identity seeds and vault id; excluded from backups and device transfer |
| Device app database | Wallet database (notes, transactions), descriptors | SQLCipher, key derived from the identity seeds and vault id (not stored) |
| Device files | This device's copy of each vault's log (`<vault id>.log`: the entries exactly as the relay holds them, encrypted under the vault log key, which is in secure storage; grows only; it is the anchor against a relay that rolls back, §6.3), the relay's last reachability (`<vault id>.status`) and this phone's part in a relay move (`<vault id>.move`, encrypted with a key from the vault secret) | No more than the relay's own storage holds; atomic writes; the log copy is carried by backups (§12.2) |
| Relay (SQLite, `ZAFE_RELAY_DB`) | Mailboxes (label, vault id, last-seen day), public identity keys, encrypted envelopes (30 days), encrypted vault log, push tokens | Host disk encryption; no content keys; unused mailboxes expire (§6.1) |

---

## 15. Repository layout

```text
zafe/
├── app/                    # Flutter app (Android today; iOS not yet built)
│   ├── lib/
│   └── rust/               # flutter_rust_bridge crate (rust_lib_zafe)
├── crates/
│   ├── zafe-core/          # keys, keygen, signing, PCZT, verify, vault, wallet, relay client, moves
│   ├── zafe-relay/         # relay server (axum + SQLite)
│   ├── zafe-proto/         # envelope + vault log types (serde, versioned)
│   └── zafe-cli/           # headless member for testing and CI
├── infra/
│   ├── regtest/            # regtest through `ths` (Docker)
│   ├── relay/              # relay Dockerfile, Fly.io and VPS deploys
│   └── site/               # the website
├── scripts/                # m0-e2e.sh, move-e2e.sh (three CLI members on regtest), benchmarks, generators
├── docs/                   # tracker, audit scope, design and release notes
└── spec.md
```

`zafe-cli` is a full member without a UI. It makes end-to-end tests possible (`scripts/m0-e2e.sh`: three CLI members run a 2-of-3 vault on regtest; `scripts/move-e2e.sh`: the same three move it between two relays; both run locally, not in CI) and was the first thing built (§16, M0). The full command list is in `AGENTS.md` ("Commands").

---

## 16. Milestones

**M0: Core protocol (CLI, testnet)**
*Status 2026-09-29: **complete.*** `scripts/m0-e2e.sh` runs three separate `zafe` CLI members through the relay: invite and join, matching safety numbers (replaced by safety words on 2026-10-15), key generation over sealed envelopes, vault funded on Ironwood regtest (`infra/regtest/`), payment proposed, independently verified and approved, FROST-signed, broadcast and logged. Library-level tests: 51 plus the Docker-gated `regtest_e2e`. **Cross-checked against frost-tools `zcash-sign`** (`tests/zcash_sign_crosscheck.rs`): on zcash-sign's real testnet Ironwood fixture, Zafe reproduces the on-chain sighash; on a Zafe PCZT, zcash-sign prints the same sighash and randomizers, accepts Zafe's FROST signatures, and writes byte-identical spend-auth signatures. The relay was still in-memory then (SQLite since).
DKG + safety check + `sk` agreement + UFVK/address → sync → PCZT → FROST signing for all spends → broadcast. Three `zafe-cli` members running over a local relay. Resolve every upstream open item. Cross-check signatures and transactions against `zcash-sign` / `zcash-devtool`.

**M1: App v1 (testnet)**
Flutter app with vault creation (invite link and QR), receive, balance, history, payment proposals, independent verification screen, approve/reject, async signing, push notifications, hosted relay.
*Status 2026-10-27: done on Android (testnet relay `testnet.relay.zafe.cash`); iOS not built.*

**M2: v1 feature-complete (mainnet beta)**
Batch payments, address book, rules, CSV export, encrypted backup and restore, repair, backup health. External security audit of zafe-core and the protocol. **Mainnet gate:** a hosted relay and a small end-to-end mainnet dry run, then a beta (label only, no cap). (U1, ZF confirming the key derivation gives recoverable vaults, was answered 2026-10-01.)
*Status 2026-10-27: the mainnet beta is out on Android (`mainnet-v*` releases, relay `relay.zafe.cash`). Built: batch payments, CSV export, backup and restore, repair, backup health. Not built: address book, rules (§11). The external audit is still to come (scope: `docs/audit-scope.md`).*

**M3: Membership**
Rotation (repair to add members, refresh to remove them, resharing to change t, §10.2), one-time ceremony keys (§10.4.4), migration flow with late-payment sweeps, desktop builds. (The unapproved-spend alert, first planned here, shipped early: §10.4.4.)

**M4: Platform**
Paid hosted relay tiers (self-hosting and relay moves shipped early: `infra/relay/README.md`, §6.4), dapp SDK (proposal requests from third-party apps), hardware members (Keystone/Ledger FROST support permitting), payment disclosures.

---

## 17. Business model

- **Open source:** the app, zafe-core and the relay, under Apache-2.0 (or MIT/Apache dual). No AGPL code from the Zodl SDKs.
- **Revenue:** a hosted relay with a free tier (for example up to 3 vaults and N ≤ 5), paid tiers (larger vaults, more history retention, priority support, SLAs), and enterprise support and custom deployments. Self-hosting stays free.
- **Trust story:** the code can be audited, the relay is blind, and a vault can move to a self-hosted relay at any time without moving funds (the relay holds nothing that matters for custody).

---

## 18. Landscape

| Project | What it is | Relation to Zafe |
|---|---|---|
| Konclave (deegalabs, Apache/MIT) | Desktop (Tauri) FROST treasury; browser DKG; blind relay; **helper server holding the UFVK** builds PCZTs; mainnet Ironwood spends | Closest product. Zafe differs by being mobile-first, **building PCZTs only on members' devices** (the server never holds a viewing key), async approvals, signer-enforced rules (planned), and **ZIP 2005 quantum-recoverable vault keys**. Tools built on frost-tools currently use the legacy, non-recoverable derivation (§7.4.1); confirm this for Konclave's own code |
| Quorum / zcash-multisig | Next.js + keyless coordinator; testnet Ironwood 2-of-3 | Hackathon-stage web app |
| ZF frost-tools | `frostd`, `frost-client`, `zcash-sign` CLIs | Reference implementation and test oracle |
| Zodl / Vizor | Single-user wallets with Keystone (PCZT) support | Pattern source: view-only account plus external signer |

---

## 19. Open items

| # | Item | Blocks |
|---|---|---|
| ~~V1~~ | **Resolved (2026-09-29), with follow-up:** no upstream ZIP 2005 FROST constructor exists (frost-tools deliberately uses the legacy, non-recoverable derivation). Zafe implements the ZIP 2005 derivations itself and builds the FVK with the public `FullViewingKey::from_bytes`. DKG output is normalized with `EvenY`. `sk` is 32 bytes. See §7.4.1. **Follow-up:** vectors written (§7.4.1); get them cross-checked upstream; move to the upstream API when it ships | M0 |
| ~~V2~~ | **Resolved (2026-09-29):** use the PCZT's `α` as the FROST randomizer (§9.5.1). Checked against frost-tools @ `06c0dbdb` (`zcash-sign/src/sign.rs`, `frost-client/src/coordinator/round_2.rs`), frost @ `0966bd15` (`frost-rerandomized`), ZIP 312, and ePrint 2024/436 | — |
| ~~V3~~ | **Resolved:** `pczt` 0.9.3 `roles::low_level_signer::Signer::{sign_ironwood_with, sign_orchard_with}`, then `action.spend().alpha()` and `action.apply_signature(sighash, sig)` (in `orchard` 0.15.5 `pczt/signer.rs`); the v6 sighash is `v6_signature_hash(&pczt.into_effects(), SignableInput::Shielded, …)`; dummy spends are signed by the IO Finalizer | — |
| ~~V4~~ | **Resolved (2026-09-29):** lightwalletd ≥ v0.5 (on Zebra ≥ 6.0) and `zcash_client_backend` 0.24 support Ironwood. Zafe uses public community servers and checks them on connect (§8.1) | — |
| ~~V5~~ | **Resolved (2026-09-29):** `frost-core` 3.0.0 supports DKG refresh (can remove members, N shrinks, t fixed) and repair (lost share or new identifier, ≥ t helpers). Changing t → resharing in our own code (§10.4.4, checked 2026-10-04) or migrate. Repair output isn't verified, so Zafe adds verifying-share checks and a test signature before old shares are deleted. See §10.2 and §10.4 | — |
| ~~V6~~ | **Resolved (2026-09-29):** `pczt` 0.9.3 `roles::updater::Updater::set_ironwood_spend_witnesses` sets or refreshes spend witnesses (and hence the anchor) **after** signing without changing the sighash, as long as proofs haven't been created yet. Proving happens after signing, at broadcast time. `Builder` also supports deferring anchors until proving. Evidence: `pczt` tests `wallet_can_set_ironwood_witness_after_signing` and `builder_can_defer_anchors_until_proving` | — |
| V7 | **Measured on a phone (2026-09-29).** Nothing Phone A024, Snapdragon SM8735 (1× Cortex-X4 + 7× A720), Android 16, via `scripts/android-bench.sh`. Proving-key build / 2-action Ironwood proof: 1 thread **3.4 s / 4.6 s**, 2 threads 2.6 / 3.5 s, 4 threads 2.2 / 2.2 s, 8 threads **2.1 s / 1.7 s**, ~113 MB peak. Pinned to the two slowest cores (A720 @ 2.0 GHz, a mid-range proxy): 6.5 s / 8.9 s single-threaded, 4.5 s / 4.8 s on two. Round 2 (verify + FROST sign): **12 ms, 6.8 MB peak** (25 ms pinned). The desktop i7 is only ~1.4× faster than this phone. **Estimate for budget phones** (Cortex-A55-class cores, not measured): about 2–3× slower per core than the pinned run, so roughly 10–25 s to build the key and prove. Acceptable for a leader-only, once-per-payment step with a progress bar. Build the proving key once per app session and reuse it. Still open: a real low-end device run, and Zakura's faster prover when it supports Ironwood | M1 |
| V8 | **Feasible (resolved in design; device prototype pending).** Round 2 (full PCZT verification plus FROST signing) takes ~10 ms and **~6 MB peak memory for the whole process**, well inside an iOS Notification Service Extension's 24 MB / ~30 s budget. Design: approval (round 1) is always an explicit user action in the app. Round 2 runs **automatically in the NSE** on a push, and only for a signing request that matches a proposal the member already approved; every §9.3 check runs again, so it never signs anything new. The NSE needs the key share and vault secret in a Keychain access group shared with the extension (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, because the phone may be locked), a cached chain tip, and the PCZT fetched from the log. No wallet database and no proving. Pushes must be visible alert pushes with `mutable-content` (silent pushes are throttled). Fallback: sign on next app open. Android: an FCM high-priority data message, then sign in `onMessageReceived` or expedited WorkManager | M1 |
| ~~V9~~ | **Resolved (2026-09-29):** all published crates, no git pins (see §4.4) | — |
| D1 | Maximum N (default 15): DKG cost is O(N²) messages; confirm the UX | M1 |
| ~~D2~~ | **Resolved:** default approval window 7 days, 1 to 30 at creation (§9.6) | — |
| D3 | Free vs paid tier limits | M4 |
| ~~U1~~ | **Answered (frost#1094, 2026-10-01):** vaults derived per §7.4 (ZIP 2005 § 4.2.3, agreed `sk`, `ak` from the DKG) are expected to stay recoverable; a change is "very unlikely" and "if you have your own system that will also work". Daira-Emma Hopwood (Discord, 2026-10-01): "that's the intended usage with use_qsk = true". Left: get our `use_qsk` vectors cross-checked upstream (frost-tools#609 / #610, open) | — |
| ~~U2~~ | **Answered (frost#1094, 2026-09-21):** an external-randomizer API will always exist; `sign()` may be un-deprecated | — |
| ~~U3~~ | **Answered (frost#1094, 2026-10-01):** the redpallas ciphersuite moves to the FROST repo with the same serialization; any 0.5.x security fix before then will be worked out | — |
| U4 | **Upstream:** COCKTAIL-DKG Pallas implementation (frost#1033). The ZIP 312 key-generation spec is drafted in zips#895 (§7.4.1) | Not blocking (§7.5) |
| ~~U5~~ | **Answered (2026-10-01):** a builder-chosen `α` is fine (Daira-Emma Hopwood: the proof even lets the adversary choose it; conradoplg: the ZIP 312 step only hedges a weak coordinator RNG). Caveat: `α` links `rk` to `ak`, so it stays among members (§9.5.1) | — |

The questions and answers are in `upstream-asks.md`.
