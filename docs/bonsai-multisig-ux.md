# Bonsai multisig: the ideal experience (research, 2026-12-21)

Research and a recommended design for a k-of-n vault on post-quantum transparent outputs
(ZIP 48 revision 1). Nothing here is built or decided. Mechanics and the testnet run are in
[bonsai-multisig.md](bonsai-multisig.md); this file is about what a person sees.

Marks used below: **[sourced]** has a link, **[measured]** comes from our own run,
**[inference]** is our reasoning from sourced facts, **[proposal]** is a design choice for the
user to accept or reject.

## Summary

- **Approving gets simpler than it was with FROST.** An approval is one signature made on one
  device at any time: no rounds, no nonces, no second trip. A restored backup is safe to sign
  with, and one seat can live on a phone and a computer. Most of Zafe's hardest machinery
  (one-tap pools, round rules, nonce anchors for desktops) has nothing left to protect.
- **Setup can stay the flow people already have**: invite, name, four safety words, then one
  new confirm ("2 of 3") and the backup. Key batches travel through the relay as signed
  messages and the safety words cover them and the policy. Whether four words meet ZIP 48's
  authentication rules is our reading and should be asked upstream.
- **One address per vault, like Safe.** The open ZIP change
  [zcash/zips#1590](https://github.com/zcash/zips/pull/1590) would limit threshold wallets to
  the address at index 0 for now, and a single address is also valid under the merged text. So
  batches, top-ups and address caps never reach the user in v1.
- **Say the privacy truth in one line and use shielding at the edges.** The vault's balance,
  members' keys, k, and who signed are public. A vault cannot hold shielded funds under
  k-of-n once FROST is gone. What stays private is the counterparty: pay the vault from a
  shielded wallet, pay out to shielded addresses.
- **Three things get worse and need design, not copy**: an approval cannot be taken back
  (cancel means expiry or a competing spend); changing members or k means a new address and
  moving the funds; a lost device with no backup is a lost key for good (no seat repair).
- **Fees are per coin and tiny; coin count matters for hardware time, not money.** A 2-of-3
  coin costs 20,000 zat (0.0002 ZEC) to spend; a Keystone needs roughly half a minute per
  coin. Pick the fewest coins, never spend dust, show the exact fee and the exact Max.
- **Hide the signing budget.** 2^21 signatures per key per address is unreachable in normal
  use. Count it internally and move to a fresh address long before it matters.
- **Timelocked recovery (Liana-style) is possible at consensus but not available**: ZIP 273
  bodies enforce `OP_CHECKLOCKTIMEVERIFY` (absolute only, no relative lock), ZIP 48 defines
  only the plain threshold body, and signers refuse anything else. No inheritance feature now.

## 1. What the best multisig products do

Quotes come from pages a research agent opened on 2026-12-21 (near-verbatim: re-check any
quote before reusing it in public). "Not found" means the product's public docs don't say.

| Product | What to take from it |
| --- | --- |
| **Safe** | Owners and threshold change in place through a queued transaction, at one address for life (the address part is general knowledge, not on the linked page) ([managing owners](https://help.safe.global/articles/9629761095-managing-safe-owners-and-signatures)). A strict queue names what blocks what ([transaction queue](https://help.safe.global/articles/5444195122-transaction-queue)). Rejecting an approved transaction is a replacement that "will require a small transaction fee" ([reject and delete](https://help.safe.global/articles/3608612277-reject-and-delete-transactions)). Its verification advice is "If you can't verify it, don't sign it", but the checklist sends signers to outside decoders and simulators ([guide](https://help.safe.global/articles/4369997924-how-to-verify-safewallet-transactions-on-a-hardware-wallet)). |
| **Bybit, Feb 2025** | Signers approved "a disguised malicious transaction" proposed through "a compromised Safe{Wallet} developer machine" ([Safe Ecosystem Foundation](https://safefoundation.org/blog/safe-ecosystem-foundation-statement)). The lesson for any multisig: the approver's own device must rebuild and check what it signs, never trust the proposer's screen. Zafe already does this. |
| **Casa** | Phone key + hardware key + a recovery key held by Casa. Replacing a bitcoin key is a new vault and a move: "The new key cannot sign for the old keyset"; health-check every remaining key first; a lost key adds security questions and a 7-day wait ([key rotation](https://support.casa.io/knowledge/key-rotation-replacing-a-key-in-the-casa-app)). Inheritance is a service: "a 6-month verification period, during which you'll receive monthly notifications" ([FAQ](https://support.casa.io/knowledge/inheritance-faqs-vault-owner)). |
| **Unchained** | "We have disabled our traditional key replacement feature." The path is now: create a new vault, move everything by internal transfer, close the old one ([key replacement](https://help.unchained.com/how-do-i-conduct-a-key-replacement), [guide](https://help.unchained.com/how-do-i-replace-the-keys-to-my-vault)). Their critique of timelock wallets: "keeping the timelocks active requires resetting them at least once during every 15 month period" ([article](https://www.unchained.com/blog/examining-the-tradeoffs-of-miniscript-timelock-wallets)). |
| **Nunchuk** | The closest model to Zafe: "Add Wallet → Select Group Wallet", others join by link or QR over an encrypted channel ([Group Wallet](https://nunchuk.io/blog/group-wallet)). Key replacement "walks you through creating a new multisig wallet" and "automatically prepares a rollover transaction" ([key replacement](https://nunchuk.io/blog/key-replacement)). On-chain inheritance timelocks; postponing one means a guided migration ([autonomous inheritance](https://nunchuk.io/blog/autonomous-inheritance)). No cosigner verification step found in its docs. |
| **Bitcoin Keeper** | Says the consequence plainly: "Changing a rule later may require a new wallet and moving bitcoin"; the old one becomes an archived wallet, "Keep old keys and configuration backups until you have accounted for funds" ([Ask Keeper](https://www.bitcoinkeeper.app/ask-keeper)). |
| **Liana** | Recovery key that "can only spend the coins after the wallet has been inactive for some time", enforced on chain by a relative timelock, so each coin must be refreshed before it lapses. Best one-line backup warning: "without the descriptor you won't be able to recover from your backup", plus the reassurance that the descriptor alone cannot spend ([README](https://github.com/wizardsardine/liana/blob/master/README.md), [usage](https://github.com/wizardsardine/liana/blob/master/doc/USAGE.md)). Desktop only. |
| **Sparrow / Specter** | Expert tools: xpub and fingerprint exchange by USB, QR or SD card, then registering the wallet on each device so it "knows it's parts of a multisig setup and can protect against various attacks"; a post-setup test list (small deposit, restore, small spend) ([Specter guide](https://docs.specter.solutions/desktop/multisig-guide/)). Sparrow has manual coin control and UR animated QR ([features](https://sparrowwallet.com/features/)). |
| **Squads** | Approver view with progress like "2/3 approved · 1/4 rejected", a simulate button and explicit warnings; any change of members or threshold cancels every active transaction; optional time lock between approval and execution ([transactions](https://docs.squads.xyz/app-guide/transactions/how-transactions-work.md), [time locks](https://docs.squads.xyz/app-guide/settings/time-locks.md)). Tells Ledger users to "Enable Blind Signing". |
| **Fireblocks / BitGo** | Rules, not signatures: ordered policy rules by initiator, destination, amount and amount over time, whitelists, velocity limits, approval groups with thresholds ([Fireblocks](https://developers.fireblocks.com/reference/configure-transaction-authorization-policy), [BitGo](https://developers.bitgo.com/docs/policies-overview)). All of it needs a policy-enforcing server that holds a key. |
| **BIP-129 (BSMS)** | The standard setup check for script multisig: each signer checks its own key, sees the policy and the first address; "An attacker who tampers with the multisig configuration must also change the wallet's first address" ([BIP-129](https://bips.dev/129/)). |

Copy:
1. **Join by link or QR into an encrypted group** (Nunchuk). Zafe has it.
2. **One short human check at setup that covers the whole configuration** (BSMS's first
   address). No consumer product the agent read documents one; Zafe's four words are ahead.
3. **Say "new wallet and a move" in plain words and prepare the move for the user** (Casa,
   Nunchuk, Keeper, Unchained). This is how every script multisig handles key replacement;
   nobody has made it disappear.
4. **One-line policy backup warning with the reassurance** (Liana).
5. **Approver's device verifies by itself; progress shown as a count** (Squads; the Bybit
   lesson).
6. **Keep the old wallet visible until it is empty** (Keeper's archived wallet).
7. **Health check before a risky change** (Casa): Zafe's existing backup check, run before
   Change signers.

Avoid:
1. **Trusting the coordinator's screen or blind signing** (Bybit; Squads on Ledger).
2. **Verification that needs outside tools** (Safe's checklist).
3. **Silent mass cancellation on a settings change** (Squads). In Zafe, Change signers should
   name the open payments it will end.
4. **Timelocks with a deadline the user must remember** (Liana-style refresh; Unchained's
   critique).
5. **Coin control, consolidation prompts and fee tutorials**: none of the consumer products
   documents prompts for these; only expert tools expose coins.
6. **Server-held policy keys** (Casa, Unchained, Fireblocks, BitGo): they buy recovery,
   inheritance and spending rules, and cost the blind-relay promise. Not Zafe's model.

Not found for any product: documented handling of address reuse or fresh-versus-static
receive addresses, and what hardware devices display for a multisig spend.

## 2. What Zodl and others are building

**Bottom line: Zodl has a product called Zodl Vault with multisig "coming", and a Zodl
engineer wrote the reference Bonsai multisig. No public source says Zodl Vault's multisig will
be Bonsai / ZIP 48. Linking the two is our inference.**

Zodl Vault **[sourced, third-party wording]**:
- "Zodl Vault, a desktop app for long-term $ZEC savings, launching first on macOS", with a
  waitlist; and "multisig is coming in the near future, with inheritance planning also on the
  list"
  ([THORChain blog,
  2026-10-23](https://blog.thorchain.org/zodl-and-thorchain-shielded-zcash-zodl-vault-and-the-case-for-redundant-swap-routes),
  the author's summary of a podcast with Zodl's comms lead, not a direct quote). No date given.
- Josh Swihart's forum updates mention "multisig vault flows" in connection with viewing-key
  export ([2026-05-11](https://forum.zcashcommunity.com/t/why-now-zodl-update-on-zcash/55644))
  and earlier ZIP 48 work "for FROST multisig"
  ([2026-03-30](https://forum.zcashcommunity.com/t/exit-the-system-zodl-update/55139)). Both
  predate the FROST deprecation. *(Reported by a research agent; wording not re-checked.)*
- So "vault" has two meanings upstream: Zodl Vault is a desktop savings app; the "Vault" in
  Vizor and Keystone firmware is a single-key Bonsai address.

A public draft covers the transport such a product would need: Wallet-to-Wallet Messaging
([zcash/zips#1435](https://github.com/zcash/zips/pull/1435), Arya, open). That is the job
Zafe's relay does; watch it, since a standard mailbox would make cross-wallet vaults possible.

What Zodl's public code shows **[sourced]**:
- Zodl 3.23.0 ([zodl-inc/zodl-android#2605](https://github.com/zodl-inc/zodl-android/pull/2605),
  merged 2026-12-18) ships single-key PQ transparent addresses. *(Feature list reported by the
  research agent.)* No public issue, PR or branch for threshold wallets in the apps or SDKs.
- One hint that private multisig work exists:
  [zodl-inc/zcash_voting#12](https://github.com/zodl-inc/zcash_voting/pull/12) (Nicolas
  Gailly, 2026-11-12) mentions "the multisig branches of both wallet SDKs". It does not say
  which multisig, and in November that was plausibly FROST.
- Nicolas Gailly's PRs carry Zodl ticket numbers (COR-3543 on
  [devtool#290](https://github.com/zcash/zcash-devtool/pull/290)).

The design direction in the reference implementation **[sourced]**
([devtool#283](https://github.com/zcash/zcash-devtool/pull/283), merged 2026-12-17;
[#290](https://github.com/zcash/zcash-devtool/pull/290),
[#297](https://github.com/zcash/zcash-devtool/pull/297),
[librustzcash#3783](https://github.com/zcash/librustzcash/pull/3783), all open):
- **Setup**: one cosigner is the coordinator, collects key batches as files and builds the
  policy; every cosigner checks its own keys, compares the policy ID over a second channel and
  accepts with the agreed "2-of-3" and each other member's confirmed batch digest. The
  authenticated channel is left to the users. This is the gap a relay with safety words fills.
- **Policy storage**: a view-only "policy account" in the wallet database; a vault's coins
  count as value "not yet spendable" because the wallet holds no spending key for them.
- **Spending**: `propose` spends every coin of one address; `sign` shows each payment and the
  fee and asks; an output is called change only when it returns to a spent address of the
  policy ("devtool's own conservative choice").
- **Hardware member**: the computer wallet holds a viewing key and no seed. Setup is one
  key-request QR out and one answer back; a spend is one QR out and one back; "the device
  shows the payment and signs". "Nothing in the answer proves which party wrote the keys",
  so the user scans straight from the device's screen. A ForgeBox ran the whole 2-of-3 flow
  over QR on 2026-12-15 with non-public firmware. What the device displays for a threshold
  spend is not public.
- **Blocked**: Mainnet is refused; hardware waits for firmware; wallet balances wait for
  librustzcash. No timeline or audit statement found.

Others **[sourced unless marked]**:
- ZIP 48 revision 1 was written by `p0mvn` (Valar); Nicolas Gailly reviewed it and wrote the
  encodings that were folded in.
- [zunkerlabs/cosign](https://github.com/zunkerlabs/cosign) (2026-12-17): "Authenticated,
  encrypted cosigner channel for Zcash post-quantum (Bonsai) multisig. Testnet only,
  unreviewed." The closest thing to Zafe's relay; worth reading before building.
- Valar's wallet libraries have a second revision 1 implementation; DeegaLabs reviews the
  PRs and says it builds threshold wallet software; Asigna documents transparent multisig
  vaults for Zcash. *(Research agent's findings; not re-checked.)*
- Vizor: single-key vault only.

What this means for Zafe **[inference]**: the visible upstream path is desktop-and-hardware
first (devtool, Keystone, a macOS Vault). Nobody visible is doing phone-first, group-first
setup with a relay. If Zodl ships a Bonsai vault it will likely speak standard `Z48P` and
PCZTs, so interop (open question 11) is a real option and a reason to keep Zafe's policy
bytes standard.

## 3. Corrections to our own notes

- **ZIP 48 now has encodings.** [bonsai-multisig.md](bonsai-multisig.md) says the key batch and
  policy encodings are missing. Revision 1 merged on 2026-12-18
  ([zcash/zips#1542](https://github.com/zcash/zips/pull/1542)) with `Z48B` (key batch) and
  `Z48P` (policy) encodings and a policy hash (BLAKE2b-256, personalization
  `ZcashZIP48Policy`); [zcash/zips#1578](https://github.com/zcash/zips/issues/1578) is closed.
  What is still provisional is devtool's own `ZPQM` format, batch digest and "policy ID"
  ([zcash-devtool README](https://github.com/zcash/zcash-devtool/blob/main/README.md)).
- **The text is still moving.** [zcash/zips#1590](https://github.com/zcash/zips/pull/1590)
  (Kris Nuttycombe, open, reviewed by Nicolas Gailly on 2026-12-19) would: fix the address
  window at index 0 ("A wallet MUST NOT give out an address, delegate authority to issue it or
  direct change to it at any child other than 0"), replace the full policy hash with a stable
  policy identifier plus a comparison of the address commitment, define a policy backup, let
  a viewing key delegate address issuance, and disable outgoing-ciphertext recovery for
  threshold spends. Design so both texts hold.
- **Fee table.** ZIP 48 gives input sizes: 2-of-2 and 2-of-3 are 20 logical actions, 3-of-5
  is 30, 20-of-20 is 197. The 320,000-byte relay limit allows "about twenty 2-of-3 inputs per
  transaction" ([ZIP 48, Size and fees](https://zips.z.cash/zip-0048)).

## 4. Each constraint, and the experience it should become

### 4.1 Setup: key batches, digests, policy hash

What ZIP 48 requires **[sourced]**:
- Each cosigner sends its batch "over a channel that authenticates it as the sender, such as a
  meeting in person or an end-to-end-encrypted group whose members have verified each other's
  identities". A wallet "MUST establish the authenticity of each other cosigner's batch
  independently", also when a coordinator hands it an assembled policy.
- Cosigners "SHOULD confirm that they hold the same policy by comparing the [Wallet policy
  hash] over an authenticated channel separate from the one that carried the batches", and a
  comparison "MUST cover all 32 bytes".
- Before showing an address the wallet must have (a) "verified that the threshold k and the
  number of cosigners n match the values agreed upon", by "displaying both values to its user
  and requesting explicit approval", and (b) the user's confirmation "that a backup of the
  policy contains every cosigner's public key at that index".

What devtool does today **[measured]**: five commands per person (`key-batch`, `create`,
`check`, `accept`, `address`), a 32-hex-digit batch digest read out per member, and a
64-hex-digit policy ID compared by eye. Fine for a tutorial, not for a phone.

What Zafe already has: invites, an identity key per member, signed envelopes through a blind
relay, a commit-then-reveal four-word check that hashes every key and value in the setup
(one guess for the relay, 2^-44), a descriptor every member signs, and a signed vault log.

**[proposal] One flow, same screens as today, one added confirm:**

1. **Create a vault**: Vault name, Your name, Members, Signatures needed (unchanged screen).
2. **Invite members**: link or QR (unchanged).
3. Each device derives its key for the vault and posts a signed `Z48B` batch. Nobody sees this.
   It replaces DKG rounds 1 and 2. There is no `sk` to agree on and nothing secret crosses the
   relay.
4. **Compare safety words**: four words, now computed over every member's identity key, every
   batch, k, n and the policy hash (under #1590: the policy identifier and the address
   commitment). **They match** / **They don't match** (unchanged screen).
5. **Confirm the rule** (new, one screen): the big line is "2 of 3", then "One public
   address" (4.2), then the member names. One button: **Create vault** for the creator, **Join
   vault** for the others. This
   is ZIP 48's explicit k and n approval. Each device then signs the policy into the log
   (today's descriptor signatures).
6. **Back up** (existing flow, now a gate): Receive stays locked until the backup is saved.
   This is ZIP 48's second MUST. Wording on the locked Receive: "Back up to get your address."

Why this is not a shortcut **[inference]**: the devices compare all 32 bytes of the
policy hash themselves, over messages signed by identity keys; the people authenticate those
identity keys and the policy with the words. That is the same structure as devtool's spoken
digests with a shorter human string and a commit-reveal that stops grinding. ZIP 48 allows a
wallet to "authenticate the cosigner and the contents of the batch directly". Whether 44 bits
of commit-reveal is acceptable where the ZIP says to compare 32 bytes is a question for the
ZIP's authors (open question 3); if not, the fallback is a longer code on the same screen,
never a second step.

Cuts: no coordinator role in the UI (the creator's phone assembles the policy, every phone
checks it); no batch files; no digest screen; no policy ID shown outside vault details; no
"account number" (each vault gets a fresh ZIP 48 account, recorded in the backup so a restore
never reuses one: devtool warns that a restore from seed alone "issues multisig account 0
again").

Hardware member at setup (later): after the name step, "Scan with your Keystone" replaces the
silent derivation: one request QR to the device, one reply QR back
([zcash/zcash-devtool#290](https://github.com/zcash/zcash-devtool/pull/290)). Everything
after is the same.

### 4.2 Addresses

Facts **[sourced]**: no public derivation, so each member supplies a key per address index and
"the smallest batch caps the addresses". Revision 1 uses the external branch only, so change
goes to a policy address too. A policy update "only appends keys". #1590 would allow only
index 0 for issuing and change. Reusing a receiver needs the user's agreement once
([ZIP 333](https://zips.z.cash/zip-0333): a wallet reuses an external receiver "only after its
user has agreed once to the reuse of that receiver").

**[proposal]**
- **One address per vault.** Receive shows one `u1…` address and QR, the same forever (until
  members change, 4.7). Change returns to it. This is Safe's model, which teams already
  understand, and it is the only model both ZIP texts allow.
- **Privacy cost of reuse is small here**: every coin of the vault is co-spent sooner or
  later, which links addresses anyway, and the body reveals every key on the first spend.
- **Reuse consent rides on the Confirm step.** ZIP 333 lets a wallet show a receiver again
  "only after its user has agreed once to the reuse of that receiver", and #1590 applies that
  rule to index 0. The Confirm screen's second line, "One public address", under "2 of 3"
  makes the tap on **Create vault** / **Join vault** that agreement. No extra screen. Whether
  one tap may carry both approvals is our reading (open question 3 covers it).
- **Batch size 1 for now.** Extra keys can be appended later without a new ceremony (updates
  are signed log entries from keys the words already authenticated). Software members would
  never notice a top-up; a hardware member would get one Needs you card to scan.
- **Receive screen**: address, QR, **Copy vault address**, **Share vault address**, and one
  line: "Public address: anyone can see its balance." Nothing about indices or batches.
- **Who can pay it [inference]**: a PQ receiver needs a v7 transaction, so a payer needs an
  NU8-ready wallet. Exchanges and old wallets may refuse a PQ-only address for a while. The
  practical path for a team is exchange → a member's own wallet → vault. Worth one line in
  the docs, not in the app. Check wallet and exchange support before promising anything.
- **Incoming payments carry no memo** ("A post-quantum (PQ) payment is transparent and cannot
  carry a memo", devtool README). Activity can show amount and time only. A team that needs
  invoice references must agree them out of band, or use amounts.

### 4.3 Approve = sign

Facts: signing is stateless and deterministic; `sign` took under 3 s on a PC **[measured]**;
each member signs the same unsigned PCZT and a combiner merges them **[sourced]**; a signer
must refuse unless its own key origin is right, must show an output as change only when it can
check it against the policy, and a signer without the policy "SHOULD show its user k and n"
and must not show the sum of its inputs as the total.

**[proposal]**
- **Approve stays one tap after unlock**, and now it always is. The app signs every coin of
  the payment and appends the signatures to the log. No "waiting for round", no "approve
  again", no "start over", no silent signers, no leader. `Needs you` cards and the Approve
  screen stay as they are.
- **Sign in parallel.** Every member signs the unsigned PCZT, so a log entry or a hardware
  reply never carries more than that member's own signatures (7,812 bytes per coin).
- **Whoever adds the k-th signature sends it**, as today ("it goes out on its own"). Any
  member's device can finish, since nothing secret is needed. A payment to a shielded
  address needs one proof first; that also needs no key.
- **What the approver sees** (existing Approve screen, same rows): Payments (address, amount),
  Change (back to this vault, checked against the policy on this phone), Network fee (exact),
  "Approvals needed" as "1 of 2". Add nothing. The app checks the rest silently: every input
  is a vault coin, its own key origin, fee equals ZIP 317, expiry.
- **An approval is final.** A signature cannot be withdrawn: anyone holding k of them can send
  the payment until it expires. So **Decline** exists only before you approve, and stopping
  an approved payment is the existing **Make it unsendable** (a competing spend of the same
  coins back to the vault, about 20,000 zat per coin for 2-of-3) or waiting for expiry. Keep
  the approval window (expiry height) exactly as it is; it is the only free cancel.
- **Offline and async**: nothing to design. A member can approve days later, from a restored
  phone, or from a computer, and the result is the same.
- **Phone, computer, hardware** (4.3.1).

#### 4.3.1 Devices

| Signer | State | Per payment |
| --- | --- | --- |
| Phone (software key) | Buildable on testnet now | One tap. Measure signing time on a mid-range Android before promising "instant" (under 3 s per coin on a PC). |
| Computer | Buildable | Same. With stateless signing the nonce-rollback and VM concerns of the FROST desktop go away **[inference]**; a computer could hold the member's key itself (open question 4). |
| Keystone (QR) | Firmware "in review and is not public yet" ([devtool#290](https://github.com/zcash/zcash-devtool/pull/290)) | One request QR, one reply QR. Vizor measured about 4 s to sign each coin and about 330 bytes/s to scan the reply ([Vizor Keystone notes](https://github.com/chainapsis/vizor-wallet/blob/main/docs/keystone/bonsai.md)), so one 7,812-byte signature is about 24 s of scanning: **roughly 30 s per coin** and at most 8 coins per reply (64 KiB) **[inference from single-key numbers]**. |
| Ledger | No threshold support in any public PR ([valargroup/app-zcash](https://github.com/valargroup/app-zcash)) | 8 to 12 s per signature on a Nano S Plus for single-key ([bonsai-multisig.md](bonsai-multisig.md)). |

Hardware rules worth copying from Vizor: show the time before starting ("Keystone: about
1 min"), keep one request and one reply per payment, and refuse an amount that does not fit
the device with the amount that does. One Zafe-specific line: a device that does not hold the
policy shows change as a payment, so the app says before the scan "Your Keystone shows the
change as a payment to …abcd" (the vault's own address ending).

### 4.4 Fees and coins

Facts **[sourced]**: ZIP 317 revision 3 counts one logical action per 800 bytes of PQ input.
Per coin spent: 20,000 zat for k = 2, 30,000 for k = 3, roughly 10,000 × k. "Fewer, larger
coins cost less to spend than many small ones." About twenty 2-of-3 inputs fit one
transaction. Our run: one coin, fee 20,000 zat; devtool's test: two coins, 40,000 zat.

**[proposal]**
- **No fee education.** 0.0002 ZEC per coin is small; show the exact **Network fee** on
  review and nothing at creation.
- **Pick the fewest coins** (largest first). The fee is linear in coins, so merging coins
  early saves no money; it only moves hardware signing time from later to now. No
  "consolidate" feature, no consolidation prompts.
- **Dust never gets picked.** The address is public, so anyone can send tiny coins that cost
  more to spend than they hold. A coin worth no more than its own spend fee is left out of
  selection and out of the spendable amount. Vault details can show "3 coins too small to
  spend (0.00004 ZEC)". Never warn on Home about them.
- **Max is exact.** Max = the most that one transaction can send after fees, within the
  transaction size limit and, if a hardware member must sign, the device limit. When the
  balance does not fit: "Max for one payment: 12.4 ZEC. Send the rest in a second payment."
  (Vizor does the same: "warns that the rest needs a separate transaction".)
- **Many-coin warning only where it costs time**: on review, when a hardware member is among
  the likely signers and the payment has more than 2 coins, show the estimate. Software
  members never see coin counts.
- **Balance** on Home is the sum of spendable coins. Pending arrivals as today.

### 4.5 Privacy

Facts **[sourced]**: "PQ outputs are transparent. Their values, their spends and the links
between them are public permanently" (ZIP 273). "A spend reveals the threshold body: the
threshold k, the number of keys n, and every key" (ZIP 48). Which keys signed is visible in
each spend. "While few parties use PQ outputs, using one is itself identifying" (ZIP 273).

Is a hybrid the right default? **[inference + proposal]**
- **A shielded vault balance is not available.** Shielded k-of-n needed FROST; the guidance
  that deprecated it ([zcash/pqzcash#49](https://github.com/zcash/pqzcash/issues/49)) leaves
  plain Ironwood (one key) or PQ transparent. A shielded "inbox" in front of the vault would
  be held by one key or by a key every member has, which is 1-of-n: any single member (or
  thief of one phone) could take what sits there. That breaks the one promise a multisig
  makes, so it should not be the default, and probably not a feature.
- **The hybrid that is free is at the edges.** Funding from a shielded wallet hides who paid
  in (our run did this: Ironwood → vault). Paying out to an Ironwood receiver hides who was
  paid; the amount leaving the vault stays public. Consensus allows it (v7), Vizor ships it
  for single-key vaults with device review of the shielded output, and devtool's single-key
  `bonsai spend` pays Ironwood. The threshold path does not do it yet: devtool's multisig
  `sign` "refuses a PCZT with a Sapling, Orchard or Ironwood part, because it cannot show that
  part". Zafe would build it on `pczt` itself; each approver's device must check the shielded
  output from the PCZT's own fields (recipient, value), since #1590 would switch off
  outgoing-ciphertext recovery for threshold spends. Treat as buildable but unproven.
- **Defaults**: when a recipient gives a unified address, pay its shielded receiver (already
  what the libraries prefer). On Send, a transparent recipient gets no warning; it is the
  recipient's choice.
- **The one line** (Receive, first-run, site): "Public address: anyone can see its balance."
  For Send help and the site: "Paying a shielded address hides who you paid, not how much."
- **Site and positioning must change**: today's docs say "A shielded Zcash wallet that a group
  controls together". After the change the true headline is about shared control and
  post-quantum safety, with privacy described as above.
- **Members are more exposed than in a Safe in one way**: which keys signed each payment is
  public and stable, so an observer learns "signer 1 and signer 3 approved this" for every
  payment. Names stay off chain. Not worth a UI line; worth a sentence in Security docs.

### 4.6 Signing budget

Facts **[sourced]**: each key has 2^21 signatures (regular mode), "about one signature for
each coin of its address that it helps to spend"; signing the same input again costs nothing
new. ZIP 48 suggests high-volume keys only for an address "paid in every block".

**[proposal] Never show it.** 2,097,152 coin spends per member per address is out of reach
for a team vault; dust sent by an attacker does not consume it because dust is never spent.
The app keeps a counter per key (in the log, since every signature is there) and, far below
the limit, treats "this address is used up" as a reason to move the vault (4.7). The only
user-visible trace is in Security docs. No setting for key mode: regular for everyone.

### 4.7 Changing members or k

Facts: the body is fixed per address; ZIP 48 has no rekey ("An update only appends keys. It
MUST preserve the network, format, scheme, threshold, number and order of cosigners").
Unchained and other Bitcoin products handle this as a new wallet plus a sweep; Safe changes
owners in place through a queued transaction (section 1); the funds sit in a contract, so its
address does not change (general knowledge, not stated on the linked help page). Old policies never
die: a removed member's
key still signs at the old address, and funds sent there later still need k old keys.

**[proposal] One flow, "Change signers", that says it is a move:**

1. Signers › **Change signers**: add, remove or replace a member, or change Signatures needed.
   The screen states the two real consequences, nothing else: "The vault gets a new address."
   and "Network fee: 0.0006 ZEC" (exact, for the coins that will move). If payments are
   open, it names them: "Ends 1 open payment." (Squads cancels them silently; don't.)
2. New members join by the usual invite; everyone compares four words once (this is a new
   policy, so the setup check is required again); each confirms "2 of 3".
3. The move itself is an ordinary payment of everything from the old address to the new one,
   proposed automatically and approved by k of the **old** members. One Needs you card:
   "Move vault to new signers".
4. After it confirms, the vault keeps its name, history, server and log. Receive shows the new
   address. Home shows one card until dismissed: "New vault address. Share it with whoever
   pays you."
5. The app watches the old address for good. Money that arrives there later appears as a
   Needs you card, "0.5 ZEC arrived at the old address", with **Move it** (k old keys). If
   fewer than k old keys remain, the card says so plainly: "Needs Asha or Ben to approve."

Notes:
- **Everyone gets new keys.** "A cosigner MUST NOT export the key of one account and index in
  batches of two different policies", so each continuing member's device derives a key under
  a fresh account for the new policy. Silent for software members; a hardware member scans
  once more.
- **Replace a lost device** is the same flow with one member swapped; it replaces today's seat
  move, which has no equivalent (no resharing). It costs a new address. This is the largest
  regression against FROST and against Safe, so the app should make it rare: the backup gate
  in setup, the existing backup check, and a second device for the same seat (4.8).
- **Removing someone hostile** is only as fast as k old members can approve the move, and the
  removed key stays valid at the old address. The docs must say "move first, then tell
  payers", and the old-address card covers late payments.
- **2-of-2 and n-of-n**: losing one device with no backup loses the funds; there is no repair
  path any more. Show one real warning when the creator picks k = n: "If one member loses
  their device and backup, the funds are lost."
- Under #1590's delegated issuance a watch-only party could hand out the address; not needed.

### 4.8 Backup, recovery, inheritance

Facts **[sourced]**: "The seed alone does not recover any address, because no cosigner can
derive another cosigner's keys. A cosigner therefore MUST keep a copy of the policy with its
seed backup." Signing is stateless, so a restored copy can sign safely, and the budget is
"counted across every copy of the key".

**[proposal]**
- **Backup = the same two things as today**: the encrypted file and the 12 Backup words. The
  file now carries the member's seed material, the ZIP 48 account number, the complete policy
  (`Z48P` with every origin), the vault's server and the log copy. It no longer needs
  anything excluded: there are no nonces.
- **Words plus server is enough when the server is alive [proposal, unverified]**: the policy
  is in the signed log, so a restore with only the 12 words can fetch it from the vault's
  server and check it against the member's own keys (ZIP 48 requires that check on restore).
  The file matters when the server is gone. If that holds in the design, the backup screen
  can say exactly that and stop treating the file as mandatory. It needs a threat review
  first (what authenticates the log to a device that holds only the seed).
- **Restore no longer needs "Use this phone"**: two devices with the same seat cannot
  hurt each other. The seat guard, `PoolReset`, parked seats and "Your seat is in use on
  another device" can all go. A second device for a seat becomes a supported way to avoid
  ever needing 4.7: restore the backup on a second phone or computer and leave it there.
- **Lost device, has backup**: Restore vault → file and words → done. Nothing for co-signers.
  #1590 recommends comparing the address commitment again after a restore; the device does
  that against the signed log and the other members' signatures, with no screen. If the
  authors mean a human comparison, the existing "Vault address ends in" check fits.
- **Lost device, no backup**: co-signers run Change signers (4.7). Today's seat recovery
  (code to a co-signer, per-co-signer words, helpers, waits) disappears.
- **Each member's backup now reveals the whole vault** (every address and its history) to
  whoever decrypts it, and holds one of k keys. Same sensitivity as today's UFVK; say nothing
  new.
- **Inheritance**: see the timelock answer below. Without timelocks the tool is the
  member list: a 2-of-3 with a family member or lawyer as the third signer. That is a docs
  recipe, not a feature. Do not build a Casa-style service.

#### Timelocks in PQ bodies (the Liana question)

- **Absolute timelocks exist at consensus.** ZIP 273, Transaction lock time: "A body evaluates
  `OP_CHECKLOCKTIMEVERIFY` against the transaction's `lock_time` and the PQ input's
  `nSequence`." Evaluation rule 3: "`OP_CHECKLOCKTIMEVERIFY` is enforced". Its rationale for
  committing to a script: "a key hash cannot express thresholds, timelocks or recovery
  branches". `OP_IF` is available (rule 5), so "k-of-n, or after height H a recovery key" can
  be written as a body.
- **Relative timelocks do not.** ZIP 273 never mentions `OP_CHECKSEQUENCEVERIFY`. Its open
  question lists "`OP_NOP1` and `OP_NOP3` through `OP_NOP10`" as no-ops ("This draft leaves
  those nine opcodes as no-ops"); `OP_NOP3` is the opcode Bitcoin turned into CSV. So Liana's
  model (a recovery path that opens N blocks after each coin last moved) cannot be expressed.
- **No wallet standard or signer supports it.** ZIP 48 revision 1 defines one body, the plain
  threshold. A signer that holds the policy signs only if "the body is the policy's threshold
  body", and hardware would have to parse and display a branch. A timelocked body would be
  Zafe-only, unreviewed and unsignable on hardware.
- **Even if built, an absolute lock expires on a date**, so the vault would have to move to a
  new address before that date to push it out (a fee and a new address each time), and the
  whole recovery policy becomes public at the first spend ("A body with several keys, a
  threshold or a timelock reveals that policy at the time of the spend").
- **Recommendation**: not in v1. If the user wants it, the first step is a ZIP 48 proposal
  for a second body template, not app code.

### 4.9 Moving from FROST vaults

No known real users, and the user decided against a sweep feature. Light path **[proposal]**:
- The Bonsai release creates and joins only Bonsai vaults. Existing FROST vaults keep opening
  and sending for a stated number of releases, with one Home card: "This vault uses the old
  signing method. Move its funds to a new vault." The card opens docs, not a wizard.
- **A FROST vault cannot pay a Bonsai vault directly today**: a PQ receiver needs a v7
  transaction and Zafe's FROST builder makes v6 ([AGENTS.md](../AGENTS.md), "v7 (ZIP 248) and
  PQ transparent receivers … are not supported"). Either add v7 to the old path (real work
  for no users) or document the two-hop: pay a member's own NU8-ready wallet, which pays the
  new vault's address. The two-hop puts funds under one key for a few minutes; say so.
- Backups made from FROST vaults stay restorable in the builds that still carry FROST.

### 4.10 Coinholder voting

Coinholder voting proves shielded notes
([zodl-inc/zcash_voting](https://github.com/zodl-inc/zcash_voting)); PQ transparent coins
cannot vote, and a vault has no shielded key to vote with. A vault user sees nothing: no Vote
entry, no warning. One FAQ line in docs: "Vault funds can't vote in coinholder polls yet."
Moving funds to one member's shielded wallet to vote would undo the multisig for the snapshot
period; do not suggest it in the app.

Sumi ([nikkolasg/sumi](https://github.com/nikkolasg/sumi), `graph.js`) is Nicolas Gailly's
draft of a new voting system. It does not let Bonsai-held coins vote. What it says:
- **Who may vote is a swappable module.** Two are described: "Coin holders" (secret: "The
  nullifier key of the Zcash notes", weight: "The value of the notes") and "Persons". The
  coinholder module proves "that it owned unspent Zcash notes at the snapshot", with keys
  from "the Orchard key derivation". Shielded notes only.
- **Bonsai appears in a different place**: the trustees who run a round publish their records
  on Zcash from a transparent address, and "a Bonsai signature authorizes" those records.
  That makes the published results post-quantum, not the voters' coins.
- **Its own caveat**: "The authentication proof becomes post-quantum when Zcash has a
  post-quantum shielded pool; only the authentication module changes then."
- So a vault's PQ transparent coins could vote only if someone specifies a third module that
  proves ownership of transparent coins (and for a vault, k-of-n control of them). Nobody has.

## 5. The recommended experience, in order

Existing labels are kept wherever the screen survives. Text in quotes is all the text the
step needs.

| Flow | Steps | Words on screen |
| --- | --- | --- |
| **Create** | Create a vault → Invite members → Compare safety words → Confirm → Back up | "2 of 3" · "One public address" · member names · **Create vault**. Only when k = n: "If one member loses their device and backup, the funds are lost." |
| **Join** | Open invite → Your name → Compare safety words → Confirm → Back up | "2 of 3" · "One public address" · member names · **Join vault** |
| **Receive** | One address, QR, copy, share | "Public address: anyone can see its balance." Before backup: "Back up to get your address." |
| **Propose** | New payment → recipients → review → Propose payment | **Network fee** exact. If over one transaction: "Max for one payment: 12.4 ZEC." |
| **Approve** | Needs you → payment → unlock → Approve | Payments · Change · Network fee · "1 of 2". With a Keystone: "Keystone: about 1 min". |
| **Send** | Automatic at the k-th approval | **Sent!**, then Home |
| **Stop a payment** | Before approving: Decline. After: **Make it unsendable**, or wait | "Network fee: 0.0002 ZEC" on the confirm |
| **Change signers / replace a member** | Signers → Change signers → invite → words → confirm → approve the move | "The vault gets a new address." · exact fee · afterwards "New vault address. Share it with whoever pays you." |
| **Recover** | Restore vault → backup file and words | Nothing new. No co-signer step. |

Cut from today's app (nothing left to protect): one-tap pools and top-ups, rounds, "approve
again", Start over, silent signers, leader, seat guard and parked seats, "Use this phone",
seat recovery through co-signers and its per-co-signer words, desktop nonce anchors (TPM
counter, memory anchor, VM gate for signing), the linked computer's "view and draft only"
limit (it could sign), `sk`/`qsk` handling and the ML-KEM layer that protected it.

Not added, on purpose: coordinator role, key-batch or digest screens, address lists and
top-up prompts, coin control, consolidation, signing-budget meter, fee explainer, policy
export UI (keep one "Export vault details" in settings for interop later), shielded inbox,
inheritance, voting.

### Buildable now or waiting

| Piece | State |
| --- | --- |
| Software members, 2-of-3 up to 20 keys, testnet: setup over the relay, approve, send to transparent addresses | **Now.** `pczt` 0.11 (`zip-48`), `zcash_keys` 0.18.1 are released; our testnet run and devtool's regtest test cover it. |
| ZIP 48 byte encodings and policy hash | **In the merged ZIP**, but may change with [zips#1590](https://github.com/zcash/zips/pull/1590) (identifier instead of hash, index 0 only, policy backup). Version our log entries so a change is one decoder. |
| Policy and key-batch types, wallet tracking of vault coins and balances | **Waiting**: [librustzcash#3777](https://github.com/zcash/librustzcash/pull/3777), [#3783](https://github.com/zcash/librustzcash/pull/3783), [#3768](https://github.com/zcash/librustzcash/issues/3768). Until then, ask lightwalletd for the address's unspent coins as devtool does (spent coins need a second fetch). |
| Payouts to shielded addresses from a vault | **Buildable, unproven**: no reference threshold flow shows or signs a shielded part yet. |
| Mainnet | **Waiting**: the ZIP 48 derivation is provisional and devtool refuses Mainnet; ZIP 274 says "An external audit of this scheme is in progress, and deployment depends on its outcome." |
| Keystone as a member | **Waiting**: threshold firmware "is in review and is not public yet". |
| Ledger as a member | **Not started upstream** (no threshold PR). |
| Local regtest | **Waiting or switch**: `ths` 0.5.1 has no NU8; Zebra v8 plus the NU8 lightwalletd build work. |
| Timelocked recovery | **Not specified** for wallets (see 4.8). |
| Coinholder voting for vault funds | **Not specified**. |

## 6. Open questions for the user

1. **Product shape.** Pure PQ transparent vault with shielding only at the edges (the
   recommendation), or still look for a shielded holding? Any shielded balance is one key or
   1-of-n.
2. **One address forever (until signers change)**, Safe-style, or fresh addresses per payer
   once upstream allows more than index 0?
3. **Are four safety words enough** for ZIP 48's batch authentication and policy comparison?
   Recommend asking Kris Nuttycombe and Nicolas Gailly before building; fallback is a longer
   code on the same screen.
4. **One seat on several devices.** With stateless signing, should a member's computer hold
   the key and approve (and the "linked computer" become a full second device), or stay
   view-and-draft?
5. **Lost device with no backup means a new vault address.** Accept that as the only path?
   Allow k = n vaults with the warning, or refuse them?
6. **Hardware members**: design for them from day one (Keystone first, when firmware is
   public), or software-only v1?
7. **FROST vaults**: how many releases keep them sendable, and is the two-hop move acceptable
   or should the old path learn v7?
8. **Mainnet timing**: wait for the Bonsai audit and a final ZIP 48 derivation, or ship
   mainnet behind a caveat as with FROST?
9. **Positioning**: the site says "shielded". What is the new first line?
10. **Incoming payments have no memo.** Acceptable for DAO and grant use, or is a reference
    scheme needed (unique amounts, or later one address per payer)?
11. **Interop with Zodl's vault**: should a Zodl or devtool user be able to be a member of a
    Zafe vault (standard `Z48P` import and export, PCZTs out of band), or is Zafe a closed
    group of Zafe apps for now?

## Sources

- ZIP 48 revision 1: <https://zips.z.cash/zip-0048>, merged by
  [zcash/zips#1542](https://github.com/zcash/zips/pull/1542); open follow-up
  [zcash/zips#1590](https://github.com/zcash/zips/pull/1590); encodings
  [#1578](https://github.com/zcash/zips/issues/1578),
  [#1579](https://github.com/zcash/zips/pull/1579).
- ZIP 273: <https://zips.z.cash/zip-0273>. ZIP 274: <https://zips.z.cash/zip-0274>.
  ZIP 333: <https://zips.z.cash/zip-0333>. ZIP 280: <https://zips.z.cash/zip-0280>.
- zcash-devtool: [README](https://github.com/zcash/zcash-devtool/blob/main/README.md),
  [#290](https://github.com/zcash/zcash-devtool/pull/290),
  [#297](https://github.com/zcash/zcash-devtool/pull/297).
- librustzcash: [#3783](https://github.com/zcash/librustzcash/pull/3783),
  [#3777](https://github.com/zcash/librustzcash/pull/3777),
  [#3774](https://github.com/zcash/librustzcash/issues/3774),
  [#3768](https://github.com/zcash/librustzcash/issues/3768).
- FROST deprecation: [zcash/pqzcash#49](https://github.com/zcash/pqzcash/issues/49).
- Vizor: [Keystone Bonsai
  notes](https://github.com/chainapsis/vizor-wallet/blob/main/docs/keystone/bonsai.md),
  [Ledger Bonsai notes](https://github.com/chainapsis/vizor-wallet/blob/main/docs/ledger/bonsai.md).
- Our run and mechanics: [bonsai-multisig.md](bonsai-multisig.md).
- Zodl and others: links in section 2. Product docs: links in section 1.
