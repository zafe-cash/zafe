# Bonsai multisig (PQ transparent, ZIP 48 rev 1): exploration, 2026-12-21

Why: on [zcash/pqzcash#49](https://github.com/zcash/pqzcash/issues/49) (2026-12-20) Daira-Emma
Hopwood "strongly recommend[s] against any further deployment of FROST" (elliptic curves have no
future after the NSA timeline) and names Zafe. Funds should move to plain Ironwood or to PQ
transparent with Bonsai. Shielded PQ multisig is expected later via PCD, not in the interim PQ
upgrade. User decision: ship 0.1.31 (NU8) to unblock users, then replace FROST with Bonsai
multisig; no sweep feature planned (no known real users; old builds keep working).

## What Bonsai multisig is

- NU8 ([ZIP 280](https://zips.z.cash/zip-0280)) activates v7 transactions (ZIP 248), PQ transparent
  inputs and outputs (ZIP 273) and Bonsai signatures (ZIP 274). NU8 is live on testnet
  (4,726,000) and mainnet (3,685,000); our PQ spend below was tested on testnet only. ZIP 274 says deployment depends on an external audit still
  in progress, and the Bonsai site says the scheme has had no independent review.
- Bonsai is a hash-based (SPHINCS-style) signature: 40-byte public key, 7,812-byte signature.
  **It has no threshold or multi-party form** ([valargroup/bonsai docs/hsm.md](https://github.com/valargroup/bonsai/blob/main/docs/hsm.md)).
- A multisig is a **script**: a PQ output commits to a body
  `<K1> OP_CHECKPQSIG <K2> OP_CHECKPQSIGADD … <Kn> OP_CHECKPQSIGADD <k> OP_NUMEQUAL`, and the spend
  carries exactly k signatures plus empty items for the others. 2 to 20 keys
  (`zcash_transparent::bundle::pq::threshold::MAX_KEYS`; the Bonsai site's 200 is not the ZIP 48 limit).
- Signing is **stateless and deterministic**: no nonces, no rounds, no commitments. Each key has a
  budget: 2^21 signatures (regular) or 2^28 (high-volume), counted across every copy of the key,
  one signature per input it helps spend.
- No xpubs: each cosigner hands over a **batch of pre-derived public keys**
  (`m_pq/48'/coin'/account'/133273'/0'/(i', [01,00])`); address i needs k signatures from the keys
  at i, so the smallest batch caps the number of addresses. **The seed alone recovers nothing**:
  the policy (every cosigner's keys) must be backed up with it.

## Testnet run (zcash-devtool `main` 8bb1378, `wallet bonsai multisig`)

2-of-3 Alice/Bob/Carol; wallets, age identities, policy and PCZTs kept in
`~/.cache/zafe-bonsai-run` (Alice holds the leftover ~0.0398 TAZ at her t-address and ~0.01 in
Ironwood). Setup: `key-batch` (3 keys, 330-byte text batch + a digest read out to the
others), `create` (787-byte policy), `check`, `accept --threshold 2-of-3 --confirmed <each other>`
with the compared policy ID, `address` (all three derived the same `tutest1…` address).

| Step | Result |
| --- | --- |
| Fund: Ironwood → PQ treasury, 0.04 TAZ | v7, fee 4,000 zat, `f9be7a6c…1198` |
| `propose` (spends every coin of one address to a legacy t-address) | unsigned PCZT 569 B, fee 20,000 zat |
| `sign` per cosigner | PCZT grows by one 7,812 B signature (8,421 B); under 3 s on this PC |
| `finalize` with 1 signature | refused: `MissingPqSignatures { found: 1, required: 2 }` |
| `finalize --broadcast` with 2 | 15,895-byte v7 tx, mined in block 4,769,290, PQ spend verified, `fe2553b8…ac9f` |

The fee follows ZIP 317 revision 3: one logical action per 800 bytes of a PQ input, so a 2-of-3
input (~16 KB) costs ~20 actions (20,000 zat at 1,000 zat per action). Size and fee grow with k
and with the number of coins: a PCZT carries about 7,812 × k × coins bytes of signatures (fits a
relay entry, `MAX_ENTRY_BYTES` 960 KiB, up to ~125 signatures).

**Public on chain**: every cosigner public key and k (the body is in the input script), which keys
signed, amounts, and the link from each coin to the transaction that funded it. A shielded funding
transaction still hides the sender of a deposit.

## Locked payment (2026-12-22)

The same 2-of-3, one coin of 900,000 zat, signed by Bob and Carol with `lock_time` 4,770,421 and
expiry 4,770,821. txid `a80190f29a61a09deeeb7c13de82739dbb32a6cdacf39dbf6fe727957ad2e8cb`.

- Sent at tip 4,770,413 and again at 4,770,420, the node refused it: "transaction is locked until
  after block height 4770421".
- Sent at tip 4,770,421 it was accepted, and mined in block 4,770,422, the first one allowed. After a
  refusal the node rejects the same transaction until the next block, so a sender retries per block.
- `PcztParts.lock_time` and `expiry_height` are public, but `zcash_transparent` 0.13.1 sets the PQ
  input's `sequence` to `None`, which means final and switches the lock off. No public setter: the
  test patched one line. Signer, combiner, finalizer and extractor accepted it unchanged.
- devtool's `sign` shows the payment and fee, not the lock.
- Patches and files: `~/.cache/zafe-locktime`, `~/.cache/zafe-bonsai-run/lock.*`.

## Key list on chain (2026-12-22)

A key change that carries its own backup. The old vault (Alice, Bob, Carol) paid its coin to a new one
(Alice, Bob, Dave) and, in the same transaction, sent each new holder a zero-value Ironwood output
whose memo is the new policy. Bob and Carol signed.

| Step | Result |
|---|---|
| Policy, names included | 277 bytes, 282 of the memo's 512 with a 5-byte header |
| Fee | 23,000 zat, against 20,000 without the three memos |
| Size | 28,210 bytes, against 15,895 |
| Proof | 3 s on this PC; made by one member, merged with the signed copies |
| Move | `25b4a7f38effa23d076b88c87281510d2f128567613c92b5de2611c2346ab814`, block 4,770,463 |
| Alice and Bob restored in empty wallets from their words, starting one block earlier | 3.4 s and 4.7 s to sync; memo identical to the original policy |
| Payment from the new vault signed by those two wallets only | mined in block 4,770,467 |
| Old address to the move, `GetTaddressTransactions` | 0.5 s |
| Words alone, from NU8 on testnet (about 44,500 blocks) | 59 s, about 13 days of blocks; same memo found |

- **An outdated key list is enough.** It names the old address, the server lists the transaction that
  emptied it, and that transaction holds the next list. Repeat until an address still has money.
- **The first key list isn't on chain** until the vault's first payment. Until then the printed one or
  the apps' copies are the only ones.
- devtool can't do this unpatched: `propose` pays legacy addresses only and `sign` refuses any
  shielded part. A real signer must also check that the memos hold the new policy.
- Bob's and Carol's signing step couldn't see the memos. Patch: `~/.cache/zafe-locktime/card.patch`.

## Key check, offline signing and a sleeping phone (2026-12-22)

One locked payment, 1,000,000 zat from the Alice, Bob and Dave vault, `lock_time` 4,770,525, txid
`be74da500b5a161290db20d7c76715322861b46bed26846f91449ec0132b8001`. Programs: `~/.cache/zafe-proofs`.

**Key check.** `zpq-blake2-160` signs under any context string. A check signed under `ZafeKeyCheck`
verifies against the key in the key list and is refused as a payment, even when the message is a
32-byte payment digest. It is also refused for another holder's key and for another date. 7,812
bytes, 22 ms to sign and 0.08 ms to verify on this PC. librustzcash exposes signing under `ZcashT`
only, so the app calls the signature crate directly. Each check uses one of a key's 2^21 signatures;
one a day for 20 years is 7,300.

**Offline signing.** Dave's words went into a program running with no network. It checked that the
coin belongs to the vault and that the lock is on, showed payee, fee, lock and expiry, and answered
with only its 7,812-byte signature. That signature, not a whole PCZT, is what goes back.

**QR.** Simulated camera: tilt up to 9 degrees, perspective, blur, uneven light, noise, and 25% of
codes missed. `ur` fountain codes, read with `rqrr`, five transfers per size:

| | 200 B per code | 350 B per code |
|---|---|---|
| Payment to the offline device, 575 B | 5 of 5 exact, 5 codes | 5 of 5 exact, 6 codes |
| Signature back, 7,812 B | 5 of 5 exact, 124 codes, 25 s at 5 per second | 5 of 5 exact, 138 codes, 28 s |

Per coin, so a 10-coin payment is about 4 minutes: consolidate coins first. No real camera was used.
The scanned copy is the one that went into the payment.

**A sleeping phone.** Android 15 emulator, screen off, app not running, forced into deep Doze, app in
the "rare" standby bucket. The app holds the finished transaction and wakes itself with
`setAndAllowWhileIdle`, which needs no permission. No push and no server were involved.

| How the app sends after waking | Woke | Reached the network |
|---|---|---|
| Straight from the alarm | yes, 185 s and 18 s late | **no**, both times: Android blocks the app's network |
| Straight from the alarm, battery set to "Unrestricted" | yes, 14 s and 9 s late | yes |
| Alarm starts an expedited job that needs a network | yes, 10 s late | yes, 0.5 s later |

The "Unrestricted" run sent the locked payment: mined in block 4,770,552, 27 blocks after the unlock,
because the first attempt was the blocked one. The job run sent the same bytes to a test address
only. The phone passed them to a small program on this PC that submitted them.

- If an alarm is ever needed, build it as an alarm plus an expedited job (`ACCESS_NETWORK_STATE` is
  required). Decided 2026-12-24 not to: the 15-minute check is enough for a two-day window
  ([spec.md](../spec.md), "Sending when the delay ends").
- Alarms may be up to several minutes late, and a rarely used app gets few while-idle alarms: one
  retry was put off by 55 minutes. So every member's phone should hold the payment.
- **Not tested:** a real phone, brands with their own battery savers, iPhones, and a phone that
  restarted and hasn't been unlocked.

## Hardware

- Measured prototypes only: Ledger Nano S Plus signs a regular Bonsai key in ~8-12 s, key setup
  ~10 s (Bonsai site, measurements). Valar's Ledger fork
  [valargroup/app-zcash](https://github.com/valargroup/app-zcash) has the Bonsai signer in open,
  unmerged PRs (#34-#44) and no threshold support in any PR title.
- Keystone firmware has a `zcash_bonsai` app that holds single keys only and refuses threshold
  coins before review
  ([payment.rs](https://github.com/KeystoneHQ/keystone3-firmware/blob/HEAD/rust/apps/zcash_bonsai/src/payment.rs)).
- Vizor's "Vault" (chainapsis/vizor-wallet) is a single-key Bonsai address per account, signed by
  Ledger or Keystone; it is not a multisig.
- What a device needs beyond Bonsai signing to be a cosigner (ZIP 48 rev 1, "PQ transaction
  construction"): derive and export key batches on the ZIP 48 path (estimate: Vizor's ZIP 333
  single-key export takes ~11 s per key on a Nano S Plus, with its 512 top-tree leaves), parse a threshold body and find its own key, check its
  key-origin entry and the coin's commitment, accept a PCZT that already carries other
  signatures, show k and n, treat an output as change only against a policy it holds (else as a
  payment), never show the sum of its inputs as the total, and carry ~7.8 KB per signature over
  its transport (Keystone's reply QR is 64 KiB).

## Upstream gaps

- ZIP 48 now specifies the policy encoding (`Z48P`). [zcash/zips#1590](https://github.com/zcash/zips/pull/1590)
  (merged 2026-12-22) added its `start` field and replaced the policy hash with a policy identifier that
  covers no keys (`ZcashZIP48PolID1`). Before that:
  zips#1579 was folded into [zcash/zips#1542](https://github.com/zcash/zips/pull/1542) on
  2026-12-18 and [zcash/zips#1578](https://github.com/zcash/zips/issues/1578) is closed. devtool
  `main` still uses its own `ZPQM` messages, batch digest and policy ID; the librustzcash types
  are [zcash/librustzcash#3657](https://github.com/zcash/librustzcash/issues/3657) /
  [#3777](https://github.com/zcash/librustzcash/pull/3777).
- The librustzcash wallet crates don't track threshold-wallet coins
  ([zcash/librustzcash#3662](https://github.com/zcash/librustzcash/issues/3662)); devtool asks
  lightwalletd for the unspent coins of one address instead.
- ZIP 48 key derivation (context, ZIP number, script type 133273) is provisional, and devtool
  derives it on Testnet and regtest only. Single-key Bonsai on mainnet *(check)*: Vizor's
  Keystone path signs Mainnet requests.
- `ths` 0.5.1 has no NU8; Zebra v8 + the NU8 lightwalletd build run devtool's regtest tests.

## What it would change in Zafe (not decided)

- Gone: FROST DKG, `sk`/`qsk` agreement, nonces, rounds, one-tap pools, re-randomization, the
  nonce-rollback and anchored-store work for desktops.
- Kept: the blind relay and signed vault log for coordination, proposals and approvals, member
  verification of every output before signing, safety words (now over key batches and the
  policy ID), seat moves become policy updates (a new address set).
- New: per-key signature budget tracking, key-batch top-ups and address issuance, policy backup
  alongside the seed, ZIP 317 rev 3 fees, the transparent privacy story (Ironwood stays for
  receiving and paying out).
