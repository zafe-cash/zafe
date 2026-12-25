# AGENTS.md

Source of truth for agents working on Zafe. Read it before changing code; update it when you
learn something a later run would otherwise rediscover (a gotcha, an invariant, an upstream
change). **Keep entries short**: the rule, its reason in a clause, where it lives. History,
measurements and UI detail go in `docs/` (Flutter app, Android, art, site:
**`docs/app-notes.md`**). `CLAUDE.md` only contains `@AGENTS.md`.

Zafe is a Safe-style **shielded multisig for Zcash** (Ironwood pool) using re-randomized FROST.
Spec: `spec.md`; review: `spec-review.md`; open questions upstream: `upstream-asks.md`.
**Tracker: `docs/tracker.md`** (what's left, deferred, ideas): read it at the start of a task and
update it in the same change when you defer, discover or finish something. **Stack plan:
`docs/stack-plan.md`** (+ `docs/stack-design.md`): read before restructuring crates or
contributing upstream.

## Commands

```bash
cargo fmt --all && cargo clippy --workspace --all-targets     # must be clean
# CI uses latest stable with -D warnings (`rustup update stable` first: new deprecations);
# local default is pinned older (1.97):
CARGO_TARGET_DIR=target/stable-check cargo +stable clippy --workspace --all-targets -- -D warnings
cargo test --workspace

# ZIP 2005 vectors: regenerate, then check independently in Python
ZAFE_REGEN_VECTORS=1 cargo test -p zafe-core --test zip2005_vectors
python3 scripts/check_zip2005_vectors.py

# Live regtest (Docker + `ths`): in-process end-to-end spend
cargo test -p zafe-core --test regtest_e2e -- --ignored --nocapture
scripts/m0-e2e.sh                       # three `zafe` CLI processes through the relay
scripts/move-e2e.sh                     # the same three move the vault between two relays
scripts/link-e2e.sh                     # a CLI member links a CLI computer, pays by ZIP 321 text
cargo test -p rust_lib_zafe --test bridge_e2e -- --ignored --nocapture   # app flow via the bridge

# Cross-check against frost-tools zcash-sign (build it from ZcashFoundation/frost-tools)
ZCASH_SIGN_BIN=/path/to/zcash-sign cargo test -p zafe-core --test zcash_sign_crosscheck -- --ignored
# Interop with OpenPGP-Wallet/frost-zec (`zafe interop`, its v0 files): keygen + both signing roles
FROST_ZEC_BIN=/path/to/frost-zec cargo test -p zafe-cli --test interop -- --ignored --nocapture
scripts/android-bench.sh                # phone benchmark over adb
cargo test -p zafe-core --test tls -- --include-ignored   # TLS clients + live testnet lightwalletd
# TPM anchors on the Windows host (standard user; `define`/`undefine` need UAC, run by the user)
cargo build -p zafe-tpm --example tpm_smoke --target x86_64-pc-windows-gnu
cp target/x86_64-pc-windows-gnu/debug/examples/tpm_smoke.exe /mnt/c/Users/Public/
powershell.exe -NoProfile -Command 'C:\Users\Public\tpm_smoke.exe exercise C:\Users\Public\zafe_tpm_test'

# Relay image (repo root); use a spare port, never 8787 (emulator harness)
docker build -f infra/relay/Dockerfile -t zafe-relay:dev .
docker run -d --name zr -p 18899:8080 zafe-relay:dev && curl localhost:18899/health; docker rm -f zr
```

Docs (`infra/site`, served at `/docs`, page list in `infra/site/src/docs/pages.ts`): **a
change to an app label, flow, screen or server setting updates the docs in the same
change.** `python3 scripts/check_docs_sync.py` (CI) fails when a `<strong>` label isn't in
`app/lib`, a `ZAFE_RELAY_*` setting isn't read by the relay, or a `<Shot>` screen is
missing from `assets.py`; `<b>` is plain emphasis. App links to the site live only in
`app/lib/src/core/config/docs_links.dart`; `scripts/check_docs_links.py` (site CI, after
`infra/site/build.sh`) checks each one resolves. A path a shipped build links to never
dies: redirect it (`/relay` → `/docs/run-a-server`, in `public/_redirects`). The live
docs follow `main` (the site deploys on push to Cloudflare Workers; `infra/site/README.md`
"Deploy": never `wrangler deploy` by hand, it attaches the domains).
`python3 scripts/check_md_links.py` (Docs workflow) fails on a relative Markdown link to a
missing file or heading: rename a doc or heading, fix its links in the same change.

**Code carries no comments.** `python3 scripts/check_no_comments.py` (CI, every push)
tokenizes every file we write (Rust, Dart, Python, shell, YAML run blocks, TOML, JS/TS,
Astro, CSS, XML, Kotlin, Gradle, Docker, Caddy, ignore files) and fails on any comment,
doc comment or docstring; only generated files (by their generator's header) and the
vendored `app/rust_builder/` are exempt, and a new file type fails until the check knows
its syntax. Meaning lives in names, types and tests; reasons live in `docs/`. No lint or
check is silenced where it fires (`#[allow]`, `// ignore`): fix the code, or change the
rule once, centrally (`clippy.toml`, `analysis_options.yaml`, the check script).

**App flows** (`scripts/appflows/flows.py`, run `python3 scripts/app-flows.py [name ...]`):
the essential paths (join, receive, propose, approve a CLI payment, back up and restore,
create) driven on the `zafe` emulator against the regtest harness, checking the payee's
balance, not just the screen. Needs the testnet app installed: flows read the app's
clipboard by pasting into its join field (adb can't read the clipboard on this image). Build it
with `--dart-define=ZAFE_NEW_VAULTS=true`: releases can't create or join vaults (`kNewVaults`). An emptied vault is called
removable only by `oldVaultRestProvider` (synced, nothing waiting, sendable or under 10 confirmations).
Add a flow when a wiring bug ships, not ahead of one.

Type: `python3 scripts/check_typography.py` (CI) fails on a `fontSize`/`fontFamily`
outside `app_typography.dart` and `material_theme.dart`, a size under 14, the no-op
`lnum`/`case` features, or a font name that isn't bundled. Use the roles (`hero`, `title`,
`heading`, `amount`, `amountTicker`, `mono`, body/label styles) and `copyWith` only for
colour or weight. One token set for phone and desktop (no desktop set). Research: `docs/brand.md`
"Type".

Theme colours: `python3 scripts/check_theme_pairs.py` (CI) flags a token whose dark and
light values differ in ramp, read grey in one theme, or differ in hue. A label on its own
fill (a set with `bg`) is checked instead for WCAG contrast 4.5 against that fill in each
theme; disabled sets keep the pairing rule (WCAG 1.4.3 exempts inactive controls).

App (from `app/`, after `source ~/android/env.sh`): `flutter_rust_bridge_codegen generate` after
changing `app/rust/src/api`; `flutter analyze lib test` (must be clean; a fresh worktree needs
`dart pub get` in `rust_builder/cargokit/build_tool` before a plain `flutter analyze`);
`flutter build apk --debug --target-platform android-arm64` (the `zafe` emulator is x86_64:
`android-x64`); `adb install -r
build/app/outputs/flutter-apk/app-debug.apk`. Screen previews: `flutter test tool/screens/<x>_render_test.dart`;
overflow check: `flutter test tool/screens/size_sweep_test.dart`.

Commits end with the attribution lines the harness gives. Never commit unless the user asked.

## Layout

```
crates/zafe-core    keys (ZIP 2005), keygen (DKG + sk), signing, tx (PCZT), verify (§9.3),
                    session, vault (descriptor, events, replay), wallet (zcash_client_sqlite),
                    relay_client, node (orchestration; node/relay_move), moves, log_cache,
                    backup, spend_watch, mempool, repair, sas, tor, net, price, link (linked
                    computer: code, words, view material; link/phone, link/computer), view
crates/zafe-tpm     TPM anchors (no Zcash deps, cross-builds for Windows): TPM2 marshalling,
                    TBS / `/dev/tpmrm0` transport, NV counter + install id, wrapped store
                    secret (PCP key / sealed object), `anchor` traits, `durable`
crates/zafe-update  desktop update feed: format, `FEED_KEYS`, signature, version, expiry
                    (no Zcash deps: the elevated `zafe-tpm-setup` checks feeds too)
crates/zafe-proto   identities, signed/HPKE envelopes, vault log, relay API types, `version`
                    (no Zcash deps, so the relay can use it)
crates/zafe-relay   blind axum relay on SQLite (ZAFE_RELAY_DB): FCM push, long polls,
                    limits, quotas, expiry, pruning
crates/zafe-cli     `zafe` binary: headless member for tests (dev-only plain-file state);
                    `zafe interop`: a vault shared with frost-zec through its v0 files;
                    `zafe link`: either end of a linked computer
app/                Flutter app; app/rust = bridge crate `rust_lib_zafe` (workspace member)
infra/regtest       regtest through `ths` (up.sh / fund.sh / down.sh)
infra/relay         Dockerfile, vps/ (Compose + Caddy + backups, bootstrap.sh, deploy.sh)
infra/site          website and user docs (Astro)
scripts/            e2e scripts, app-harness.sh, CI checks (check_*), brand/, illustrations/,
                    sounds/
```

State dir names live in `zafe_core::state_dir`; CLI home files are consts at the top of
`zafe-cli/src/main.rs` (`interop/` files: top of `interop.rs`). Never spell a path name inline.

## Protocol invariants (breaking these is a security or funds bug)

### Keys and setup
- **Vault keys (ZIP 2005, `use_qsk = true`)**: `ak` from the FROST DKG; the rest from the shared
  vault secret `sk`: `nk = ToBase(PRF^expand_sk[0x07])`, `qsk = trunc32(PRF^expand_sk[0x0C])`,
  `qk = BLAKE3.derive_key("Zcash ZIP 2005 qk-derivation v1", qsk)`,
  `rivk_ext = ToScalar(PRF^expand_qk[0x0D] || ak || nk)`; FVK via `FullViewingKey::from_bytes`.
  Never use frost-tools' `from_sk_ak_incompatible_with_quantum_recoverability...`.
- **DKG**: safety words confirmed out of band first; round-1 echo hashes must all match;
  round-2 packages and `sk` contributions are HPKE-sealed; every member signs the descriptor.
  Each `sk` contribution is committed in round 1 (`Round1Msg.sk_commitment`, part of the echo);
  a reveal that doesn't match aborts. `reddsa` 0.5.2's `post_dkg` normalizes `ak` to even Y.
- **`sk` never crosses the relay under X25519 alone** (spec §7.6, `zafe_core::pq`): setup
  contributions and recovery sigmas get an inner ML-KEM-768 seal, with the key derived from
  the identity seeds. Setup carries the key in signed round 1, and the echo binds it.
  Recovery keys come from `/v1/seat-check/pq`, signed by their owner. A helper with no key
  for `r.new` waits; there is never a classical send. The recovering phone commits only
  to co-signers that published a key; `retry_repair` names a stand-in only if it has one.
  `REPAIR` 4 also retags deltas on purpose, so an older helper can finish a classical sigma
  only when every helper is old (pinned by a test; keep the deltas on tag 4).
  A new message that carries `sk`, `qsk` or `qk` needs the same layer.
- **Safety words** (`zafe_core::sas`): after sealing, `Kind::SafetyCommit`, then (only holding
  every other commitment) `Kind::SafetyReveal`; 4 BIP-39 words hash every key and value, so a
  relay gets one guess (2^-44). The setup value is **random per attempt**
  (`state_dir::SAFETY_SECRET`, sealed, `durable::create_new` before the first commit): a
  revealed value never comes back, even after leaving and opening the same invite again.
  **A reveal is pinned first**: any commit-then-reveal needs the revealer to durably keep
  what it revealed against. Setup: `state_dir::SAFETY_PIN` (sealed member list + every other
  commitment, `durable::create_new`, sealed with the `NonceKey`) before `SafetyReveal`; then
  any other list or commitment is a hard stop. `forget_keygen` deletes value and pin. Keygen takes the
  confirmed words and re-derives them. Seat recovery runs one check **per co-signer**
  (announce, commit, challenge, reveal; a secret per co-signer): `repair::recovery_checks`
  pins each co-signer's commitment + challenge (`state_dir::RECOVERY`, a file per (new
  identity, co-signer)) before revealing and shows words only over the pin; relay
  `/v1/seat-check/put|read`. Unreadable pin = error, never a fresh start.
- **A live seat doesn't move** (`VAULT_EVENT` 12; security review "Seat moves"): t
  approvals (signed over `SeatMoveApproval` with the seat's round) make a move *pending*;
  the seat switches only once every helper of the current attempt logged `RepairHelped`.
  Helpers send deltas at once, `RepairHelped` after `repair::SEAT_MOVE_WAIT` from their own
  first sighting (`<move id>.seen`, sealed; lost = restart, never an entry timestamp), and
  the **sigma only after the switch** (so a valid keep means no honest sigma left). A
  **keep is one signed object** (`SeatCancel`, label inside): `KeepSeat` in the log (any
  member may log it, replay checks the old key's signature, round 0 only) and the relay's
  cancel (any member may post it); `repair::sync_seat_moves` carries it either way. **Only
  the old phone's tap creates the signature.** `StopHelping` (logged, for good, rekeyed
  with seat moves) blocks a helper's part and any restart naming it. One pending move per
  seat and per new key; the old key never helps its own seat; a helper's seat switching
  bumps the attempt of every repair it helps; one move's error never stops another's.
- **Recovering phone trusts only a confirmed co-signer** (`repair::try_recover(.., confirmed)`):
  the person taps **Words match** per row (kept in `ZafeSecureStore` with the recovery
  identity); log key and vault id come from that co-signer's sigma, never another sender's,
  and it must be a current member who approved this seat move, with an anchor that checks.
- **Derive the address**: a descriptor's `address` must be its UFVK's (`node::check_address`,
  in `start_chain` and backup `validate`); screens show `node::ufvk_address`, never the field.
- **Keygen is a step function** (`node::keygen_step`; bridge `setup_step`; CLI/tests
  `node::run_keygen`, 1 step/s to stay under the hosted rate). State in `state_dir::KEYGEN`,
  sealed with the vault's `NonceKey`, **written before anything it covers is sent** (round 1
  is never generated twice; the rest is recomputed deterministically; receivers keep the first
  copy). Unreadable state is an error, never a fresh start. Created once via
  `durable::create_new` under a process-wide lock (**Android forbids hard links** in app
  storage). No new round 1 once the vault log has an entry. `KeygenProgress::Done` repeats
  until the caller saved the material and called `forget_keygen`. Tests: `tests/keygen_async.rs`.
- **Setup lifecycle on the relay**: the creator can cancel (`POST /v1/mailbox/cancel`) until
  the first log entry; invites admit **new** members for 72 h (`relay::INVITE_TTL_SECS`, 410 →
  `InviteExpired`), renewed by the creator (`/v1/mailbox/renew`) until sealed. Stalled waits
  fail with `NodeError::KeygenStalled { stage, missing }`. An invite is a bearer credential
  until membership is locked.

### Signing
- **Randomizer** = the PCZT's own `alpha` (fixed before round 1 because `rk` feeds the
  sighash). Deviates from ZIP 312 (accepted by ZF, frost#1094, and Daira-Emma Hopwood; spec
  §9.5.1). **`alpha` links `rk` to `ak`: it never leaves the vault's key holders (members and
  their linked computers)**; anything exporting a PCZT or signing package must strip it. A
  linked computer reads every PCZT in the log, but it holds the UFVK, which already marks
  every vault action (user decision). Uses deprecated `frost_rerandomized::sign` in one wrapper.
- **What to sign**: every Ironwood action whose `spend_auth_sig` is `None`; never filter by
  value (zero-value vault spends exist). Reject any unsigned Orchard-pool spend.
- **Member verification** (`verify::verify_pczt`) before approving and again before signing:
  v6 + branch id + expiry; Ironwood only; **all spends checked before any output**; each spend
  is a vault note (nullifier/rk vs vault FVK) or a zero-value pre-signed dummy; no spend's
  `alpha` is zero or shared with another spend, and no spend carries a `dummy_sk`
  (`tx::spends_to_sign`, so every signing path checks it; local only, never in replay);
  every output's `user_address`, when present, has the output's recipient as its Orchard
  receiver (ZIP 374 Signer rules; Ironwood shares that receiver); each payment
  output recovered with the vault **external OVK** and matched exactly (recipient, amount,
  memo); every output to the vault (zero-value too) must **trial-decrypt** with its IVK and be
  recovered with the **internal OVK** as exactly the change address (internal, 0), its value
  and an empty memo (no data in change); fee must **equal** ZIP 317 (`Expectations.marginal_fee_zat`
  × max(2, actions); the marginal fee at the proposal's tip + 1, `wallet::marginal_fee`: 1,000
  since ZIP 2009, 5,000 before; history reads each sent fee from its PCZT),
  equal the Ironwood `value_sum`, other pools' value sums 0, flags exactly
  `ironwood_v3().default_flags()`; actions ≤ max(2, vault spends > the marginal fee, payments + change
  outputs ≤ 4) so padding can't raise it (`TooManyActions`; local only, never in replay).
  Zero-value/dust vault spends are signed but never counted: a zero-value note needs no Merkle
  path, and upstream selection never spends dust in its own action; sighash computed locally.
  The anchor must be present (`DeferredAnchor`; orchard 0.17 PCZTs may defer it, ZIP 374) but
  isn't checked against the chain (the wallet keeps 100 checkpoints, windows are days: a bad
  anchor only makes an unmineable tx). Before a vote also `node::check_vote` (`ChainView`: synced tip +
  vault spends): claimed tip ≤ ours + 10 (× scale; else "sync first") and ≥ ours − window; and
  a note of every `still_sendable` proposal is spent (below).
- **Proposals use `OvkPolicy::Custom`** (`VaultWallet::ovk_policy`: external OVK for payments,
  internal for change; sweeps internal for both) and Ironwood change, or verification fails:
  `Sender` sets no internal OVK, so change's `out_ciphertext` was random. A vault can
  never pay its own addresses (`node::propose` refuses). Change is split into up to 4 notes
  (`wallet::change_split_policy`) while the vault has fewer than 4 spendable notes.
- **Shares are bound to the exact request** (request hash); aggregate only via
  `session::aggregate_request`. Signing requests are deterministic (same approvals → same
  bytes), so re-running `request_signatures` is safe.
- **Nonces**: one pair per spend, keyed by (proposal, pczt hash); check the request's packages
  against stored commitments **before** consuming; delete before sending a share; never reuse.
  Nonce, pool-nonce, kept-vote and leader files go through `zafe_core::durable` (temp + fsync +
  rename + fsync dir; on Windows rename then `FlushFileBuffers`; the temp is `<name>.tmp`). Files are XChaCha20-Poly1305 encrypted with `NonceKey::derive(seeds,
  vault id)`; `put` errors so a failed write never publishes an approval. The directory must be
  excluded from backups/device transfer (Android done; iOS `isExcludedFromBackup` not yet).
  Nonces are **hedged** (`signing::commit_hedged`): the RNG's bytes are hashed with vault id,
  log head, proposal, PCZT hash and spend index (pool: log head + batch position), so a
  replayed RNG on another history still gets another nonce.
  Interactive replies are kept (`keep_reply`) until the relay accepts them; `respond` skips
  closed/expired proposals. `FileNonceStore::take` claims by **renaming** to
  `<file>.<random>.taking` (one of two racing processes wins), reads, then deletes; a leftover
  claim counts as released (`NonceStore::claimed`), never read or renamed back.
- **A share leaves only for its sealed round** (`docs/desktop/nonce-rollback.md` R1-R3;
  `node::check_request_canonical`, in `respond` and `sign_own_shares`): replay groups counted
  approvals (commitments that parse, one per spend, not logged before by that author) into
  `ProposalState.rounds` in log order; each joins the earliest round that isn't sealed and
  lacks its author; t members seal it. A request must be exactly the package of the sealed
  round holding this member's commitments, the proposal Approved, every round member still
  approving (a dead round still signs: the nonce signs its own round or nothing). So a
  signature implies the log reached Approved (rule 5); never a failed append, a vote replaced
  by a reject, or a pool commitment. Derived state only: no replay or version change. An
  approval whose append failed reposts its stored commitments byte for byte (`approve`).
  **An approval that seals its round pins the nonce** (`NONCES` 3 stores the package hash;
  `Member::sign` refuses any other package, `PinnedElsewhere`). A round is **dead** once a
  member logs another approval, rejects, or loses its seat (`move_seat` rekeys it and sets
  `seat_moved`: such a round never signs).
  **The log copy must be on disk before a share leaves** (`save_copy` errors: `respond`,
  `sign_own_shares`, one-tap `approve`); `keep_copy` only logs, for everything else.
- **Reject never follows a released signature** (`node::reject` → `AlreadySigned`, nothing
  logged): not with one-tap shares (logged or kept), a kept or sent reply (an interactive
  approval in the log whose nonces aren't here, once the proposal is possibly signed: a
  restored phone may reject before that), or a claimed nonce file. It `take`s this
  phone's nonces first.
- **Leader**: never messages itself (relay 403); when it is a signer it signs locally
  (`node::sign_own_shares`, keeps `<id>.own` until broadcast). **Asks only sealed, live
  rounds, in log order** (`request_signatures`; rounds without `SilentSigners` first), never
  another signer set. **Steps out** when its own round can't complete (sealed but refused,
  used or dead, or pinned elsewhere; or holding a silent member while its new approval would
  seal another round): drops its unreleased nonce and approves again, no tap. Members whose
  round died approve again in the background (`refresh_dead_rounds`, bridge
  `answer_signing_requests` when the local copy says `refresh_due`, CLI `respond`). An
  automatic approval may **add** a fresh nonce after a released share; it never **replaces**
  one (it replaces only a nonce still held). Two background adds, both charged as usual:
  **a lost, unreleased nonce** (`approval_lost`: my round is sealed or dead, the store holds
  nothing, and `NonceStore::lost_unreleased` proves it made exactly those commitments and never
  released them) approves again, and `request_signatures` does it before asking a round; the
  **phone rule** (`commitments_wanted`: my vote stands with one-tap shares only, no ready
  group, and the round my approval would join is live, holds another member and isn't mine)
  adds interactive commitments, reposting a held unlogged nonce byte for byte. Both stay
  under the cap; only the lost nonce skips `may_approve_again`. A restored copy whose release
  mark rolled back may end a round that already has its share: liveness only, bounded by the
  cap, and the new approval is a fresh nonce, never a reuse. On a tap the phone rule never
  changes the answer: if the add fails, the vote stands and the background retries.
  File stores answer `lost_unreleased` no, so phones
  never re-approve a lost nonce on their own (fail closed: a tap). **Whoever ends a round pays for it**
  (`Round.ended_by`, `ProposalState.charged`): an approval counts against its author's cap
  `approval_cap` = t + 2 per proposal, except one made because another member ended the
  author's round, which is free. Past the cap an approval neither joins nor ends a round, so a
  member voting again in a loop can't veto a payment or exhaust anyone else's cap; then
  `needs_reapproval` asks. A charged approval again is made only if it seals a round now or every
  other member is in the round it leaves (`may_approve_again`); otherwise "wait for another
  approval", so silence plus Start over can't drain the sender's cap. An approval whose post failed is posted again (`approval_unlogged`);
  the automatic path takes the old nonce only after the vote checks and stops if it is already
  gone. Approving again over a live round needs intent: `node::approve_again`, bridge
  `approve_proposal(.., again)`, CLI `zafe approve --again`; the UI offers it from
  `ProposalInfo.can_approve_again`; plain `approve` stays `AlreadyApproved`. A kept `.req`
  that is no longer a signable round is dropped with its `.own` (`request_is_live`). Persists each
  request (`<id>.req`) and used commitment sets; **Start over** deletes only `.req`/`.own`,
  so the next round needs t fresh approvals. A member can re-approve when it holds no nonces
  for (proposal, pczt hash), or when its round is dead or pinned elsewhere (`approval_stale`).
  `used_commitments.bin` unreadable is an **error**, never empty.
  A share that doesn't verify ends the round (`NodeError::InvalidShares`, FROST names the
  culprit): callers mark it silent and drop `.req`/`.own`; unusable logged commitments are
  skipped and marked silent in `request_signatures`.
- **Proving runs in parallel with share collection** (`node::finalize`): the proof doesn't
  depend on signatures. Proving keys are process-wide `OnceLock`s.
- **One-tap signing** (spec §9.5.2): members pre-publish commitments (`VaultEvent::Commitments`,
  nonces stored *before* appending); replaying a `Proposal` assigns each (group, spend, member)
  the member's next pool commitment, never reusing one, and only to groups whose **every**
  member has a pool (event v6+). **A vote with shares can't be withdrawn or replaced**; from
  v12 it may add interactive commitments (shares kept). `sign_groups` checks every
  commitment is ours and present **before** taking any nonce. The first complete group is
  `ready_group`; anyone can send it (`send_ready` tries every complete group). Falls back to
  interactive when pools are short or C(n, t) > 64. Pools are published at the end of keygen,
  refilled below half by `top_up_pool` (run on every `list_proposals`), and drain when a
  proposal **enters the log**. A signed vote is kept (`PoolStore::keep_vote`) before appending
  and reposted on retry; a failed keep aborts the vote (2026-12-08, phones too). Once no group can complete (`ProposalState::one_tap_blocked`: someone
  approved interactively), members with shares approve again with commitments
  (`needs_reapproval`), so a lost pool never strands a payment. An interactive request may use
  only commitments logged in votes, never a pool commitment.
- **Seat guard** (`seat_guard`, `node/seat.rs`; [desktop.md](docs/desktop.md) blocker 4): the
  hash of every own `LogEntry` goes into `<log dir>/<vault id>.journal/` (one empty file per
  hash, shared by app and background engine without a lock) **before** each `append_entry`
  attempt, through `journal_own` only (`append_on`, keygen's `Created`, `VaultMoved`); a new
  creation site must call it. A verified load (`load_state`) seeds the journal with every own
  entry once (`.seeded`; restore and **use this device** remove it, so the next load seeds),
  then any own entry not in it writes `.parked` (seat in use elsewhere, data in
  `load_vault`). Parked or unreadable (`.seeded` without a journal) = no write, `respond`,
  approval, own shares or top-up; parking discards with `discard_every`/`forget_every`
  (never `take`: `claimed` stays exact). Never a fresh journal for an unreadable one
  except through **use this device**. A seeding failure (disk full) loads as Here; a journal
  write that fails is `SeatJournalFull`, never a park. Reset the guard only after a restored
  copy is written.
- **Restore vs one-tap**: backups never carry nonces, so a restore logs `VaultEvent::PoolReset`
  (retires the author's *unassigned* commitments; only on restore, via the `POOL_RESET` marker,
  CLI `zafe pool --reset`). Open proposals already assigned dead commitments need
  `node::propose_again` (`ProposalInfo.needs_new_proposal`).
- **Possibly signed** (rule 5, `ProposalState::possibly_signed`): set for good once a proposal
  reaches Approved or a vote carries shares; cancel/reject never clear it. It, not status,
  drives holds, "still sendable", the spend alert and `check_vote`, never `NotesInUse`
  (replay doesn't verify shares). A possibly-signed proposal is live (`node::still_sendable`)
  when cancelled/rejected, or broadcast but dropped (not mined, and not in lightwalletd's
  mempool when `ChainView::with_mempool` read it whole: `ChainView.dropped`; a send after
  that read is never taken for dropped), while tip < expiry + 10 × scale and no spend of its
  notes is that deep. Members approve a new proposal only if it spends one of the notes of
  every live one **earlier in the log** (a later one can't stall logged proposals; it may
  duplicate one). `propose` spends a wallet note of each: `wallet::ForcedInputs` adds them to
  every `select_spendable_notes` result, fee recomputed; all spent shallow → `NotesSpent`
  ("try again in about 15 minutes"). **Trust `dropped` only in a `settled` view** (server height
  = the wallet's scanned tip before and after the mempool read): `node::settled_view` syncs and
  retries, `check_vote` says sync first.
- **Sweeps**: a `Proposal` with **no payments** spends a cancelled proposal's notes back to the
  vault so a signed cancelled tx can never mine (`invalidate` also takes every other live
  one's). UI must handle `payments.isEmpty`. A proposal's `nullifiers` include padding spends:
  filter to the wallet's notes.

### Notes, expiry, sending
- **Note reservation** (spec §9.1). *Log rule* (`VaultState::apply`, deterministic): a
  `Proposal` spending a note of an earlier open/approved proposal is ignored (`NotesInUse`)
  while that one reserves: up to v11 until `expiry_height > tip`; from v12 only while a member
  ≠ its author approves it, one-tap votes included (t = 1: the author;
  `ProposalState::reserves`), and until
  `VaultState::reservation_end` (min of expiry and its claimed tip + scaled window + 96 + 144)
  > the new one's tip. Broadcast/cancelled ones don't block. Changing this changes replay: gate
  it like an event version. *Wallet holds* (`node::note_holds` → `VaultWallet::reserve`,
  upstream `OutputLockStore`): reserving proposals and this phone's own until
  `reservation_end`, broadcast ones until expiry (until expiry + margin once dropped: neither
  mined nor in lightwalletd's mempool nor resendable), possibly-signed cancelled/rejected ones
  until expiry + margin under their own owner. **Read the whole mempool, never look up a txid** (privacy).
- **Sent transactions**: `finalize`/`send_ready` return `Sent { txid, raw }` and log
  `SignedBroadcast { tx: raw }` (v12; a txid-only `Broadcast` is refused from v12). Replay
  accepts it only for an Approved proposal and if `tx::check_signed` passes (parses for the
  PCZT's branch, no transparent part, txid = the PCZT's sighash, every action's spend-auth sig
  verifies; no proof/binding check). Every member keeps the bytes: `reserve_notes` resends a
  dropped tx from `SentTxs` or the log. A broadcast rejected by the node counts as sent when our
  txid is in the mempool (two senders race).
- **Expiry**: `descriptor.proposal_expiry_blocks` (default 7 days, creator picks 1-30); expiry =
  `vault::expiry_height(target, window)` rounded up to 144 blocks; members accept window + 96 +
  144. Never remove expiry. Counts are **75 s blocks**; from NU7 (25 s) `wallet::block_scale`
  = 3 scales window, rounding and slack. `wallet::proposal_expiry` cuts expiry to before a known
  upgrade height (`UPGRADES_IN_ORDER`). Code takes the network as `ZafeNetwork`; its `Main` now
  just reads `MainNetwork` (the crate has the NU7 and NU8 heights).
- **Unapproved-spend alert** (`spend_watch`): a vault spend whose txid is neither logged as
  sent nor the PCZT-fixed txid of a possibly-signed proposal (any status, any time; no grace
  window). Such a cancelled/rejected one mined shows as **Sent anyway** (`sent_anyway`).
  Never blocks anything.

### Vault log and versions
- **Replay is lenient after creation**: invalid entries go to `VaultState.ignored`
  (deterministic); only "Created first + all descriptor signatures" is fatal. Check
  `VaultState::check` before appending. Membership is **dynamic** (seat moves): use the
  replayed state (`members_by_pk(state)`, `frost_id_of(&state.descriptor, ..)`), never
  `material.descriptor`. Log chains accept entries signed by former members; replay ignores them.
- **Every format is versioned** (`zafe_proto::version`: one constant per format, leading LE
  `u16` tag). Decoders accept only known versions and fail with `UnsupportedVersion` (never
  garbage). Covered: envelopes and their payloads, log entries, vault events, descriptor, relay
  API bodies (HTTP 426 + `zafe-supported-version` → `UpdateRequired`/`RelayOutdated`), relay DB
  (`PRAGMA user_version`), invites, identity seeds, vault material, nonce files, leader files,
  backups, log cache. Unreadable nonce files = missing; `silent.bin` unreadable = empty.
  Not ours: FROST serializations, PCZTs, Zcash encodings, the wallet DB, app JSON caches.
- **Replay and versions**: an unknown-version event after `Created` is ignored and counted
  (`newer_version_entries()`); unknown version in `Created`/descriptor is fatal; an unknown log
  entry version stops catch-up. Once a v9 event is in the log, later events replay under the
  highest version seen.
- **Bumping a version**: change the constant; decode old tags via `version::split` where old
  data must stay readable. Log entries, events and descriptors live forever: keep every old
  decoder once external testers exist. New `VaultEvent` variants are **appended** (postcard
  index) with a `VAULT_EVENT` bump. **Members on different event versions diverge, so gate new
  event rules on every member having updated.** New relay routes need no `RELAY_API` bump (404
  = older relay, client falls back); bump only when an existing body changes. Record bumps here.
  - `VAULT_EVENT`: 2 `Name`, 3 `BackupVerified` (no gate); 4 `ReplaceApproval` (gate: all
    update before a seat move); 5 `RepairRetry`/`RepairDone`; 6 one-tap per fully covered group
    (gate by tag); 7 `Broadcast` must carry the PCZT's txid (gate); 8 `PoolReset` (gate);
    9 highest-version replay + parseable PCZT check (gate); 10 `VaultMoved` (gate: Move is
    offered only once every current member wrote a v10 event, `VaultState::member_versions`;
    each app announces once with `node::announce_version`, an idempotent `Name`); 11
    `RepairRetry` restarts only once every helper it names logged it (`Replacement::retries`;
    gate: `retry_repair` needs v11 from every member but the new key and the stalled helper,
    `VaultState::members_below`), and from v11 only current members' entries raise the floor
    and `member_versions` or count in `newer_version_entries` (an "update Zafe" hint only).
    12 pending seat moves: new approval format with round, `RepairHelped`, `KeepSeat`
    (the old key's signed cancel, with its label), `StopHelping`, sigma after the switch,
    helper-move restarts; and the proposal rules (`PROPOSAL_RULES_FROM`): reservations need a
    second member or possibly signed and end at `reservation_end`, commitments after shares,
    `SignedBroadcast` (appended) with txid-only `Broadcast` refused (gate by tag and floor; no
    member-version gate: relays on `RELAY_API` 2 serve only apps that write it).
  - **Version transitions**: shipped older apps keep acting on the old rules. For repair that
    is a stall, never a leak: messages are keyed by (index, attempt, sender), a re-run of
    part 1 is a fresh additive sharing, and a helper named in a retry learns nothing RTS
    doesn't give it. A v10 app ignores v11-tagged entries entirely, so an older helper bumps
    `attempt` only on tag-10 retries (from other old apps), never on v11 votes, and stops
    matching the others until it updates: still a stall. An older app keeps signing one-tap under the old assignment: a stall, never a
    reuse (`sign_groups` deletes each nonce before sending a share), which is why any change
    to one-tap assignment must be gated on every member. Never make core refuse or fall back
    on a newer tag (one entry would freeze the vault; interactive fallback deadlocks a 2-of-2).
  - `BACKUP` 3 (2: signer names; 3: log copy; v1 and v2 still restore), `RELAY_DB` 8 (4: vault
    id + expiry columns, migrated from 1-3, old rows get `vault_id = id`, seen today, shared;
    5: `recovery_values` per (new phone, co-signer), dropped and made again; 6:
    `seat_moves` + `seat_finishes`, new tables, in `delete_mailbox`; 7: `deliveries.sender`
    (read from each stored envelope), `inbox_counts`, `log_counts` (from each entry's
    author), `deliveries_by_age`; 8: `recovery_pq_keys`, new table, pruned with the
    recovery values; 9: `readers`, new table, in `delete_mailbox`), `RELAY_API` 2 (every
    body; no version 1 read),
    `REPAIR` 4 (3: sigma carries the helper's `LogAnchor` + create token; 4: sigma payload
    ML-KEM-sealed to the new phone; v2/v3 still read, never sent),
    `INVITE` 3 (2: safety words; 3: vault id + label + relay URL, v2 reads as label = vault
    id on the default relay), `VAULT_MATERIAL` 2 (`relay`; v1 reads as legacy),
    `NONCES` 3 (2026-12-07: optional round pin, version in the AEAD data; v2 reads unpinned, v1 plain), `POOL_NONCE` 2
    (encrypted; v1 still read), `RETIRED_NONCES` 1 (`<vault id>.retired.bin` beside the log
    copy), `DKG_ROUND1` 4 (ML-KEM key; v3 refused, so
    there is no classical setup), `LOG_CACHE` 1,
    `LOG_KEY_MESSAGE` 1 (setup log key + create token; the untagged 36-byte payload still
    reads), `SEAT_LINK` 1 (`zafe-seat-v1:`), `RELAY_STATUS` 1, `MOVE_MESSAGE` 1 (arrival /
    notice / cancel payloads, padded to 1 KiB), `MOVE_STATE` 1 (`<vault id>.move`,
    encrypted with a key from the vault secret), `MOVE_LINK` 1 (`zafe.cash/move#` fragment),
    `SAFETY_PIN` 1, `SAFETY_SECRET` 1, `RECOVERY_PIN` 1, `SEAT_MOVE_SEEN` 1 (2026-11-13),
    `DESKTOP_SECRETS` 1 (2026-12-06, the desktop sealed store), `ANCHORED_STORE` 1
    (2026-12-08, `signing/anchored.bin`; plaintext header `g` + install id, also the AAD),
    `NONCE_ANCHOR` 1 (2026-12-08, `anchor.bin`: counter and install id handles + install id,
    whose last 4 bytes are the counter handle),
    `ANCHORED_KEY` 1 (2026-12-08, `signing/anchored.key`: PCP key name + ciphertext, or a
    sealed object's private/public), `RELEASE_MARKS` 1 (2026-12-08, `nonces/<proposal>-<pczt
    hash>.marks`: hashes of the commitments a computer store made and released),
    `SEAT_PARKED` 1 (2026-12-08, `<log dir>/<vault id>.parked`: entry index + time),
    `LINK_CODE` 1 (2026-12-08, `zafe-link-v1:`; the device kind appended before release),
    `LINK_MESSAGE` 1 (hello / key + nonce /
    material / sync / draft, padded to 1 KiB; unreleased, so the key's nonce went in without a
    bump), `VIEW_MATERIAL` 1 (the linked computer's vault data), `LINK_PENDING` 1
    (2026-12-08, `link-pending/<vault id>/<reader>`: a grant the phone made, sealed, until the material
    leaves or the grant is revoked), `UPDATE_FEED` 1 (2026-12-08, the desktop update feed's
    JSON `format` field). Envelope kinds appended: `LinkHello`, `LinkMaterial`,
    `LinkSync`, `Draft`.

### Relay and client
- **Relay is blind**: it sees public keys, ciphertext, metadata. Clients drop envelopes for
  another mailbox, from non-members, badly signed, or with non-increasing seq. **One
  exception, `link::read`**: exactly one sender (the phone: its own granted reader; the
  computer: its pinned member), link kinds only, signature and seq checked, the caller acks
  what it handled. Before pinning, the computer takes only `LinkHello`s whose MAC verifies
  under the code's secret. `read_inbox` still drops readers, so `respond` never acts on or
  acks a link message.
- **Linked computers** (`docs/desktop/research-multidevice.md` §2d; `link`, `view`,
  `zafe_relay::readers`): a reader key granted by one member (`/v1/reader/grant`, signed by
  the member, charged to it), at most 2 active per member (409 `TOO_MANY_READERS`). It reads
  the log, waits, members, info, `/v1/mailboxes` and its own inbox, and sends only to its
  member (and the member only to its own readers; `Recipient::All` skips them). Never:
  append, reseed, push, seat routes, grant. Readers never `touch` (`Access::keeps_alive`);
  their own `last_seen_day` moves once a day and `prune` drops them after 90 days unseen. A
  revoke (the member or the reader) leaves a tombstone answering `READER_REVOKED` (at most 8
  per member) and takes the reader's inbox, **its own sends** and its seq with their
  counters (as do prune and seat finish), so churning readers can't fill a vault; a reader's
  sends count against its member's half (`charged_sender`); a seat finish deletes the old
  member's readers (a plain 403: the computer learns of the move from the log,
  `LinkError::OwnerLeft`). A grant never moves a key to another member or revives a
  tombstone. The computer holds `ViewMaterial` only (no share, no `sk`, no create token),
  and `view.rs` and `link/computer.rs` never name `VaultMaterial` (`tests/link.rs`). Its
  wallet is `AccountPurpose::ViewOnly`; `VaultWallet::propose` refuses it (`ViewOnly`). It
  accepts material only after its own Words match (`Pinned::words_match`), refuses a
  second valid hello until then (`Contested`), and checks the anchor before saving its copy; never without a log copy (`needs_copy`).
  **The words take the computer's nonce** (in its signed `Key`, keyed from its seeds and the
  pinned hello), so they're fixed only after the hello is: someone who saw the code can't
  grind a hello to match, and a phone the computer didn't pin never gets words
  (`phone::await_words`). **No grant is left open**: the phone records it
  (`LINK_PENDING`) before `grant_reader`, clears it once the material leaves or on
  `refuse`, revokes a failed hello's grant, and `revoke_pending` runs at launch; the
  computer lets go with `computer::abandon` (reader-signed, every mailbox it's in).
  Grants live only on the relay: a reseed doesn't carry them; after a move the phone
  re-grants on the new relay and tells each reader through the old one
  (`phone::notify_readers_moved`, `LinkMessage::Moved`), and the computer switches only on
  its person's tap, after the new log's `VaultMoved` checks (`computer::follow_moved`).
- **Linked computers in the app** (`app/rust/src/api/link.rs` phone, `linked.rs` computer;
  `features/link/`; `docs/desktop/linking-ux.md`): `linked.rs` never names `VaultMaterial`
  (`tests/link_bridge.rs`), and a linked vault keeps its view in its own store field, never
  `material`. **One gate, `canSign`** (the active vault holds `material`, never "is desktop").
  The phone keeps its own record of computers it linked (`LinkRecords`, written pending
  before the grant): a listed reader not in it is "a computer you didn't link" (a Home
  warning, never a one-tap Unlink); pending ones are never unknown. **Link codes are taken
  only by `ScanLinkScreen`**; every other scanner and paste field answers "Open Signers ›
  Link a computer to scan this." (`QrScanScreen.linkCodes`). **Drafts** (`link::draft`): read
  only from readers in that record, 10 minutes on the phone's clock, shown as a Needs you
  card that opens Payment request; never acked, proposed or approved in the background
  (only Discard or a proposal clears one). A scanned request with an amount opens Payment
  request too. On the computer `ReaderRevoked`/`OwnerLeft` is `Unlinked`; a plain 403, an
  unknown or lost mailbox is `NotLinkedHere` (keep everything); `Moved` is `LinkedVaultMoved`.
- **Envelope seqs** (`node::SeqCounter`): microsecond clock but never below the last seq this
  process issued (clocks step back). Keygen, safety-word and signing-reply sends go through
  `node::send_fresh` (re-seal with a fresh seq on 409).
- **Rollback and loss** (spec §6.3, `log_cache`): each device keeps the verified log
  (`<dir>/<vault id>.log`, keyed by vault id, never the label; grows only). `load_log`
  rebuilds from it and refuses a relay missing our last entry (`RelayRolledBack`), with
  another one (`RelayForked`) or no mailbox (`RelayLostVault`). A copy that doesn't verify is
  `LogCopyInvalid`, never a silent first load. Call `log_cache::configure` once per
  process/isolate (the bridge's `identity()` fails closed otherwise). Restore with
  `reseed_relay`; leave a fork only via `node::follow_relay` (behind a dialog + unlock).
  **Replacing the copy** (`follow_relay`, a relay-move switch: `node::replace_copy`) first
  records what it drops (`RETIRED_NONCES`): nonces of proposals with dropped votes (unless this
  member's round was sealed in the shared part) or proposals are taken before any signing path
  uses the store (an entry clears only once the nonce is gone), pool nonces a dropped
  proposal took are forgotten, and a dropped `Proposal`/`Commitments` makes the next
  `top_up_pool` log `PoolReset`. Unreadable record = error.
  Don't build anything that changes replay of existing entries without a gate.
- **Relay moves** (`docs/relay-move.md` §4, `node/relay_move.rs`, `moves.rs`): the vault
  switches only by a `VaultMoved` entry carrying m = max(t, n − t + 1) distinct current
  members' arrivals (signatures over `MoveTarget`: vault id, move id, relay URL, label, base
  index + hash, expiry 14 days); replay checks every arrival, the base hash and that the move
  is after the last switch. Write rules live in `append_event` (`write_target`): **no new
  entry on the new relay before `VaultMoved`** (catch-up copies existing entries via
  `catch_relay_up`); a phone that sent its arrival checks the new relay before each write to
  the old one and, once switched, writes the same event bytes there; a phone that only saw a
  verified `VaultMoved` in a notice refuses (`NodeError::VaultMoved`). **Nothing connects to
  a new relay before the member's tap** (`follow_move` only; notices come from the current
  relay). **One move per phone** (`MoveState::open`). Arrivals and notices are sealed per
  recipient and padded; **move notices are never acked** (`respond` skips unknown kinds).
  Two switches from one base = `TwoMoves`, follow neither. The bridge's `material()` applies
  a verified switch (`with_followed_relay`) before anything is built from the material.
  **Every write to the current relay reads its move notices first** (`write_target`): a
  phone that was off during a switch learns of it only there, and one write after it forks
  the history it must follow from. **Unknown means stop** (rule 6): unreadable notices, or
  an arrived phone that can't read its new relay, write nowhere (`MoveUnconfirmed`; the way
  out is Cancel move or the 14-day expiry). **The mover is named by the move id**
  (`moves::move_id_for(mover, label)`); a move is on while the mover's own arrival stands.
  **A cancel is final and goes to both relays**; an arrival from a member whose cancel any
  relay shows never counts (relay retention > `MOVE_LIFETIME_SECS`, pinned by a test), and
  a cancelled phone never follows without a tap. **Before a switch the copy never takes
  new-relay entries** past it; a new-relay entry that conflicts with the old relay is
  `MoveConflict` (the switch refuses; writes stay on the old relay, never frozen). Following a switch voids the copy's entries after the point they part
  only if `relay_move::droppable` allows (intent only, nothing possibly signed lost;
  `node::replace_copy`, which retires what it drops), else `RelayForked`. A move state
  keeps the relay it left from (`MoveState.from`), so starting the next move before the
  app saved the last switch never sends the phone back to an older relay.
- **Relay membership check**: `reseed` lets the restorer pick members, so
  `node::check_relay_membership` compares the relay's list with the replayed log (`RelayMembership`).
  Only the *member* list is compared (log ahead tolerated, never the reverse: any earlier
  key of a seat that moved several times while the relay lagged, Y <- X <- A, may stand in
  for the current one); a relay's
  pending seat keys aren't: one can't write, reads only ciphertext and its own inbox, and
  honest phones address one only for a move pending in their own log.
- **Seat moves on the relay follow signatures** (`RELAY_API` 2): t approvals add a pending
  key (it receives and reads, never writes); t `SeatFinish` from current members ≠ old
  remove the old key, and **members sign a finish only once the log switched the seat**
  (`repair::sync_seat_moves`, oldest move first, re-reading the relay after each finish; a
  switched move the relay never held gets its approvals once its old key is the relay's
  member, then the finish), so one dishonest helper can't take the old key off before the
  log. **Relay seat rules are per move**: the old key's signed `SeatCancel` (posted by
  anyone) takes the pending access of the one move it names (that move id is never taken
  again) and stays readable (`MailboxInfo::cancelled`); finishes count on a cancelled row
  too (a cancel after the switch can't strand the seat); the pending cap is per seat
  (`MAX_PENDING_SEAT_MOVES`, 409 `TOO_MANY_SEAT_MOVES` → `TooManySeatMoves`). Only members
  push approvals. Until the relay's
  finish a recovered phone reads but can't write: `repair::seat_finishing`, only when the
  log says its seat switched and the relay lists it pending for that move.
  Raw `/v1/envelope`, `/v1/log/append` and `/v1/mailbox/replace` answer 426 (old apps must
  update); envelopes go through `RelayClient::send(who, ..)` (`/v1/envelope/send`).
- **Relay hardening** (rule 7: verify and bound before the lock, charge before the work):
  signatures (requests, envelopes, entries, approvals, cancels) are checked **before** the
  DB mutex; under it only membership and bounded row work (no `COUNT(*)` walks: log length
  is `log_len`, quotas read `inbox_counts`). `log_append` verifies and charges **before**
  answering `Conflict`; only the creator writes entry 0. Reseed takes at most
  `RESEED_MAX_ENTRIES` per request (clients continue from `len`). Pages stop at
  `READ_BUDGET_BYTES` of stored items (`zafe_proto::relay::page_bytes`, at least one item);
  a client ends a log read only when `page_may_continue` says so. The client reads at most
  64 MiB per response and never follows redirects (`http_builder`). Caddy's `max_size` is
  `1MiB` (= `MAX_BODY_BYTES`; `1MB` is SI). Joiners refuse a creator birthday above tip +
  leeway; `VaultKeys`'s `Debug` shows only `ak`.
- **Relay limits/quotas** (`zafe_relay::{limits, quota}`): off in `Relay::new()` (tests), on in
  the binary. **Charge a key only after its signature verifies**, and only the key that
  asked (a relayed signed object, e.g. a seat cancel anyone may post, charges its signer
  only when it changes something). Byte counters on `mailboxes`, `inbox_counts` and
  `log_counts` must change in the same transaction as every write/delete of
  `deliveries`/`log_entries`. **No one member may fill a vault for everyone**: fixed caps
  per (sender, recipient) pair, a sender at most half the vault's messages, an author at
  most half the log (`quota::author_log_cap`, appends only; reseed takes a signed history
  whole but counts it per author, so a move gives no fresh share). Only a pair's 507 names
  one recipient (`RECIPIENT_FULL`): a leader marks it silent and tries the next round or
  steps out (`node::undeliverable`; never swaps a signer); any other 507 fails it.
  Stored items are at most `MAX_ENTRY_BYTES` (< `MAX_BODY_BYTES`, so a reseed fits one).
  `db_bytes` (`ZAFE_RELAY_MAX_DB_MB`) is `max_page_count`; from `NEARLY_FULL_PERCENT`
  creations stop and mailboxes younger than `YOUNG_MAILBOX_DAYS` can't write; creations
  check room **before** the creation charge.
  IP limits need `into_make_service_with_connect_info`. A co-signer's seat-check values
  (announce, challenge) take a token from `creates_per_ip`; the new phone's need an announce,
  so no cap per new phone can lock real co-signers out. New polling flows must stay under the
  hosted rate (300/min per key). No `--` comments in `SCHEMA` (breaks `DROP COLUMN`).
- **Pushes** (`zafe_relay::push`): at most one per **device token** (one FID serves all a
  phone's vaults) per `PUSH_WINDOW_SECS`, plus one trailing push at the window's end that is
  never dropped (`flush_pushes`, every 5 s in the binary); FCM sends go through a
  token-deduped queue, at most `fcm::MAX_IN_FLIGHT`. New write paths push through
  `relay.push(..)`, never `notifier.notify` directly.
- **Long polls** (`POST /v1/wait`): bump the per-mailbox watch **after commit and after dropping
  the DB mutex**; waiters subscribe before reading and never hold the mutex. Unknown mailbox is
  403 here so 404 means "old relay". New write paths that should wake apps call
  `relay.waiters.signal(&mailbox)`.
- **Inbox ack** (`POST /v1/inbox/ack`): delete by cursor, never by range (an inbox mixes
  requests and leader shares); clients always read from cursor 0.
- **Labels** (`docs/relay-move.md` §4.6): a relay mailbox id is a label; `mailboxes.vault_id`
  (from the first entry) must match every entry's `EntryHeader.mailbox` (appends and reseed).
  `/v1/log/append` only reaches label == vault id; labelled vaults use `/v1/log/append-labelled`
  (`RelayClient::append_log_to`). Seat-move approvals are signed over the **vault id** (they
  are in the log too): labelled mailboxes use `/v1/mailbox/replace-labelled`
  (`replace_member_at`), which checks the stored vault id. New routes answer 404 only for
  "unknown mailbox" (`UNKNOWN_MAILBOX`): a bare 404 is an old relay (`RelayTooOld`).
- **Vault ids vs labels in clients** (`node::VaultIds`): the vault id binds keys, FROST ids,
  `sk` commitments, safety words, the descriptor and `EntryHeader.mailbox`/`Chain`/log copy;
  the **label** addresses the relay (envelope `Header.mailbox`, every signed request, appends,
  inbox, membership check). New vaults get a random label ≠ vault id (`create_vault`, which
  refuses a relay without `/v1/info`); legacy vaults have label = vault id. Never pass
  `descriptor.vault_id` to a `RelayClient` method: use `material.label()` / `ids()`.
- **Per-vault relay** lives in `VaultMaterial.relay` (`VaultRelay { url, label,
  create_token }`; secure storage, CLI `vault.bin`, backups). `url: None` = a pre-2026-10-25
  vault on the app-wide setting. Bridge calls build clients with `vault::vault_relay(default,
  &m)` / `invite_relay`; the `relay_url` Dart passes is only that fallback. The CLI always
  uses `--relay`. The create token reaches members only sealed (`LogKeyMessage` at setup,
  repair sigma) and in backups, never in invites or seat links; the creator's `setup_step`
  needs it on **every** call (it goes out once, with the log key).
- **Anchors**: a restore installs the backup's log copy (`node::install_log_copy`, verified)
  before the first relay load; a recovering phone checks every sigma's `LogAnchor` before
  trusting the log and saves its copy only after (`node::read_log_verified`). Relay
  reachability per vault: `LogCache::relay_status` (`<vault>.status`, written by `load_state`
  and the bridge watch, at most once a minute while reachable).
- **Expiry** (`zafe_relay::expiry`, off in `Relay::new()`): every authenticated mailbox
  request calls `relay.touch` after its membership check (writes at most once a day), except
  leaving (`/v1/push/forget`) and readers. Deletion goes through `delete_mailbox`: add any new
  per-mailbox table there. `GET /v1/info` is JSON so fields can be added without a bump.
- **Create token** (`ZAFE_RELAY_CREATE_TOKEN`): header `zafe-create-token`, checked only in
  `charge_creation` (create, reseed's create branch), after the per-IP creation bucket.
- **Performance**: the bridge pools relay (`RelayClient::pooled`) and lightwalletd
  (`wallet::connect_pooled`) connections; CLI/tests use `RelayClient::new` (pools are per
  runtime). Run independent requests together (`tokio::join!`, wrapped in `Box::pin` in deep
  async fns or rustc hits its query depth limit). Don't take the wallet lock across network reads.
- **No telemetry**, ever (`scripts/check-no-telemetry.sh`, CI): no analytics, crash-reporting or
  tracking SDK. Bugs go to the local scrubbed diagnostic log the user shares by hand. Log lines
  never include secrets.

### Wallet
- **A payment spends at most `MAX_NOTES_PER_PAYMENT` (50) notes** (plus forced ones): proving takes ~15 MB
  per action, and a log entry must fit the signed transaction. `largest_payment` (Send all)
  is the oldest 50 spendable notes minus their exact fee, confirmed by one proposal: upstream picks the
  oldest first and refuses change of 1-999 zat, so searching for the amount stops short of it.
- Import the vault UFVK as `AccountPurpose::Spending { derivation: None }` (`ViewOnly` can't
  spend). Birthday ≥ 2. `VaultWallet::create` does network calls before creating the DB file;
  `open` runs `init_wallet_db` (migrations).
- **Wallet DB is SQLCipher**: every connection goes through `wallet::open_connection` (raw key
  pragma, refuses if `cipher_version` is empty, `SQLITE_NOTADB` → `WrongKey`). The key is
  **derived**: `WalletKey::derive(identity_seeds, vault_id)`. Not in backups: a DB the key can't
  open is deleted and resynced. Access is serialized by the bridge's `wallet_lock()`.
- **Chain changed below the checkpoints** (testnet NU8, 2026-12-18): `sync::run` rewinds only
  with `truncate_to_height` (100 checkpoints kept), so a deeper fork wedges every sync with
  `TruncateCommitmentTree`/`CheckpointPruned`. `VaultWallet::sync_reporting` then rewinds with
  `truncate_to_chain_state` from the server's tree state (10 << n blocks, up to 16 steps,
  keeping everything below, memos included); a fork below the birthday or past the steps is
  `ReorgTooDeep`, and the bridge's `sync_pass` rebuilds the wallet (`VaultWallet::rebuilt`):
  received memos seen only in the mempool are then lost (we never fetch a mined txid).
  `check_server` refuses a server whose branch ended before its tip (`ServerOnOldChain`,
  shown as "server behind"): that is how a wallet scans a dead fork.
- Don't add unmined receipts on top of `get_wallet_summary`: it already counts them once a sync
  recomputes it (0.1.20 double-counted).

## Desktop (Windows, Linux, macOS; plan and decisions: `docs/desktop.md`)

- **Not shipped**: desktop releases wait for the member app *and* the linked computer
  (user decision 2026-12-06). App ID `cash.zafe.Zafe` (`.Testnet`, `.Regtest`), picked from
  `ZAFE_NETWORK`: CMake decodes the dart-defines (`app/desktop/zafe_network.cmake`), macOS
  needs `app/desktop/macos-network.sh <net>` before building; Dart has `kDesktopAppId`.
- **Firebase never ships on desktop**: `app/desktop/use-desktop-deps.sh on` writes
  `pubspec_overrides.yaml` (gitignored) swapping in stubs (`app/desktop/stubs/`);
  `firebase_core`'s Windows CMake would otherwise download the C++ SDK. Run `off` before an
  Android build. Push registers on Android/iOS only.
- **Anchored nonces** (`anchor`, `anchored_store`; spec `docs/desktop/rollback-parity.md`
  §4.3; stage 1 built 2026-12-08, not wired into the bridge): one store per computer, a
  sealed scope per vault (scope key = wrapped secret + that vault's identity seeds: seeds are
  per vault); a scope that won't decrypt is dropped alone and marked lost. The fakes
  (`MemoryCounter`, `MemorySecret`, `image_generation`) need the `test-util` feature, on only
  in zafe-core's own dev-dependencies. Fix 9 (`approval_lost`) is built. Every take and put moves the counter first and reads back exactly `g + 1`,
  then writes; anything else destroys (empty store at the counter's value, sticky
  `destroyed`, `claimed` yes until `settle_destroyed` stamps the log length). A transient
  error before the increment never destroys; after it the read-back and write are retried
  (`TRIES`), then the next open destroys, as after a crash there. Removing a nonce without a share is `discard`/`forget`
  (no step, `claimed` stays exact), never `take`. Pool takes are one `take_batch` per
  signing step, puts one `put_batch` per pool batch. Queries that can't open answer the
  stopping way (`contains` yes, `claimed` yes, `held` none). `PoolStore::reset_needed`
  logs `PoolReset` from state (anchored only; phones keep the marker). Pending the user's
  review: a missing file counting as destroyed, no pruning of the taken list.
- **Memory anchor** (`session_store`, stage 4 core built 2026-12-08, not wired;
  rollback-parity §4.2, fixes 5-8, 12): one `SessionStore` per process, a scope per (vault,
  identity seeds); nonces and pins only in memory (zeroized on drop), a computer's nonces
  never touch disk; kept votes, replies, `.req`, `.own` stay files. `wipe()` seals it (empty,
  epoch + 1); a handle remembers the epoch and the sleep clock when it is built, and its
  `put`/`take` refuse while sealed or once either moved, so build handles per call. Only
  `unseal_after_wake()` (wipes again) unseals. **Sleep backstop**: every access compares
  `SleepClock` (boot minus awake clock: Linux `CLOCK_BOOTTIME` − `CLOCK_MONOTONIC`, Windows
  `QueryInterruptTime` − `QueryUnbiasedInterruptTime`, macOS `mach_continuous_time` −
  `mach_absolute_time`; `zafe_tpm::sleep`) with the value at the last wipe and drops every
  nonce if it moved by more than `SLEEP_TOLERANCE_NANOS`; no clock, no nonce. Every loss
  resets `destroyed_at` (claimed yes until settled), like the anchored store. **Release
  marks** (both computer stores, `nonce_store::ReleaseMarks`): `put` marks the commitments
  made and `take` marks them released before the nonce leaves the store (the memory store
  writes the mark outside its lock, then re-checks epoch and sleep); unreadable = not
  provably unreleased. They only allow approving again, never `reject` (a disk restore rolls
  them back). Fake clock `ManualSleepClock` (`test-util`). Tests: `tests/reapproval.rs`.
- **TPM backends** (`zafe-tpm`, stage 2 built 2026-12-08, not wired): `TpmCounter` and
  `TpmSecret` implement the `anchor` traits; core re-exports `anchor` and `durable` from it.
  **The counter handle is bound**: the write-locked install id is 28 random bytes + the
  counter handle, `anchor.bin` (user-writable) must name that counter, and both handles are
  in the store's associated data, so pointing `anchor.bin` at another counter destroys.
  **`NV_Read`/`NV_Increment` run under an unbound, unsalted HMAC session** whose cpHash holds
  the index Name computed from an `NV_ReadPublic` just before (shape checked, Name checked
  against the TPM's), so an index swapped after the check fails auth (`BAD_AUTH`, fatal).
  Errors: transient (only codes that prove nothing ran are repeated: `NV_RATE` bounded,
  `RETRY`, `TESTING`, `NV_UNAVAILABLE`; an ambiguous `NV_Increment` is never repeated), gone
  (`TPM_RC_HANDLE` in a handle slot, not a session; a foreign index; another install id) or
  fatal (`AnchorError::Fatal`: stops, never destroys; also a missing TPM or device, which
  proves nothing about the indices). Unwrap is gone only for a missing key, bad data or
  `INTEGRITY`/`VALUE`; lockout is transient. Indices are random in the TCG owner range
  `0x01800000-0x01BFFFFF`; define tries each once, logs, undoes a half define; uninstall
  removes a counter only with its bound install id. The elevated step writes only
  `anchor.bin`; the PCP key (`PCP_NO_DA_PROTECTION`, never reused: delete first) and
  `anchored.key` are per user. `NCryptDeleteKey` refuses `NCRYPT_SILENT_FLAG`. Linux
  sealing is untested on hardware.
- **Secrets on Windows/Linux** live in one sealed file (`desktop_store.rs`, `DESKTOP_SECRETS`
  1: Argon2id with the backup parameters + XChaCha20-Poly1305, `durable` writes), opened by
  a password at launch (`openSealedStore` in `main.dart`, before anything reads
  `ZafeSecureStore`); the key stays in memory until quit, the lock is a UI gate that
  re-checks the password. macOS keeps the Keychain. A desktop never runs gated actions
  without a password or OS auth (`PasswordAuthenticator`).
- **Signing stores on a computer** (`app/rust/src/signing.rs`, `zafe_core::signing_store`):
  phones (cfg android/ios) keep the file stores. A desktop needs a physical machine verdict
  (`zafe_tpm::machine`; VM or uncertain refuses every computer store, `select`), then one
  process-wide store with a scope per vault: the anchored store when the anchor record opens
  (`open_anchor` creates the per-user wrapped key on first use), the memory `SessionStore`
  only when the record is absent or its counter or key is gone; a busy or failing TPM is
  unavailable and retried, never cached as memory. Never the file stores, and nothing until
  Dart calls `initSigning`. Build stores only through `signing::stores` (keygen too); `info()`
  reads one `snapshot`. The memory pool publishes only while the runner's sleep hooks are armed
  (`zafe_signing_hooks`, C ABI in `power.rs`, the same library instance Dart loaded) and the
  window is focused and unlocked (fix 7); runners call `zafe_signing_wipe`/`zafe_signing_wake`
  from the OS sleep callback, never over a channel.
- **Elevated helper** (`zafe-tpm-setup`, rollback-parity §6b): runs only from an admin-only
  path and writes nothing a user can write. Windows is a **per-machine install** (Program
  Files, folder page off, helper run only when `{app}` is under `{commonpf}`); anchor records
  live in the install folder, `{app}\anchors\<user SID>-<app id>.bin` (Program Files ACL;
  `anchors::trusted_folder` checks owner and DACL before the helper writes or the app reads),
  never in ProgramData or the user's folders, and no `icacls`. Linux `.deb` keeps it in
  `/usr/lib/<pkg>/` and the helper drops to `PKEXEC_UID` before writing. The AppImage has no
  elevated step and runs on the memory anchor.
- **VM gate**: anything that makes a seat (create, join, restore, recover before its identity)
  or signs (approve, propose, send) calls `seatAllowedHere`/`deskSeatGate`
  (`desk_machine_gate.dart`) first; phones skip it without a bridge call.
- **Paths**: Windows state is in `%LOCALAPPDATA%\Zafe\<app id>` (`ZafePaths`), never
  Roaming AppData (it syncs between PCs; nonce files must not).
- **One process**: Linux GApplication unique + Windows named mutex focus the open window;
  a Dart file lock (`instance_lock.dart`) is the backstop on every OS.
- **Desktop look**: build from [docs/desktop/design.md](docs/desktop/design.md) and its
  approved mockups (`docs/desktop/mockups/index.html`): one focus per screen, no panes side
  by side, no tables or count badges, art at window size, desktop dialogs (never a sheet),
  the lock-screen keeper made only of the logo's own parts. New desktop visuals are mocked
  and iterated by rendering them first; agents build only from approved frames.
- **Desktop shell** (`app/lib/src/desktop/`): in-vault routes sit in a desktop-only
  `ShellRoute` (`desktop_routes.dart`) under `DesktopFrame`, so the sidebar stays on pushed
  pages; dialogs and popovers use the root navigator and cover it. The current path comes
  from `GoRouter.state` (pushes don't change `currentConfiguration.uri`). Colours live in
  `AppDesktopColors` (`colors.desktop`), type in `DesktopType`; nothing wraps in
  `AppColumn` on desktop. With the sealed store the launch password is the only unlock (no second lock).
  A desktop screen branches at the top of the phone screen's `build` (or a `part` file
  under `desktop/` when it needs the State's private handlers) and never reimplements
  approve, send or unlock paths. Desktop-native routes pass `page(.., desk: true)`; any
  other route is a phone screen whose `ZafeScreen` renders as a desktop sub-page
  (`DeskSubPage`: back chip, title, content and button in a 720 px column). Onboarding
  screens use `DeskSplit` (art left, 440 px panel). QR codes from an image or webcam
  decode in Rust (`app/rust/src/api/qr.rs`: `rqrr`, then `rxing` for the phone's dots),
  desktop targets only. The lock screen sits above the navigator: it brings its own
  `Overlay` for its text field.
  Visual checks: `tool/screens/desktop_render_test.dart`, `desktop_states_test.dart`,
  `desktop_pages_test.dart` (fails on overflow; `DESKTOP_ONLY`, `DESKTOP_PREVIEW_OUT`).
  Desktop routes are `DeskRoutePage` (fade + rise): `CupertinoPage` ignores
  `pageTransitionsTheme` and always slides. Large desktop art draws with
  `RenderingStrategy.raster` under `RasterScale` (`DeskRasterArt`, `WelcomeArt(raster:)`):
  Impeller has no picture cache, so vector art redrawn per frame made transitions lag.
  Test desktop builds locally before pushing (Linux under WSLg: `docs/app-notes.md`).
- **Never change phone behaviour for desktop** (user rule): desktop layouts, copy and
  behaviour sit behind `isDesktopPlatform` (UI: `defaultTargetPlatform`, so `flutter test`
  runs as Android unless a test overrides it) or `isDesktopOs` (native plugins, storage:
  the real OS). Before merging desktop work: the phone tests, the size sweep at phone sizes
  and an Android build.
- **Plugin and native gotchas**: the app depends on `local_auth_android`/`_darwin` directly,
  not `local_auth` (its Windows part compiles with `/await`, which Visual Studio 2026 rejects;
  Windows unlocks with the password anyway). `liblzma-sys` is forced `static` in the bridge
  crate: on macOS it otherwise links Homebrew's dylib, which a cargokit static lib can't carry.
  Tray/window plugins stay on `tray_manager` 0.5 / `window_manager` 0.5 (later lines build
  C++ through `nativeapi` hooks).
  Payment sounds: Linux plays the Android `.ogg` files (GStreamer); Windows and macOS get
  WAVs (Vorbis isn't a built-in codec there) from `scripts/sounds/sounds.py` at build time (Python 3).
- **Updates and releases** ([docs/desktop/release.md](docs/desktop/release.md)): tags
  `desktop-v*` / `desktop-mainnet-v*` make a **draft** release (a human publishes). The feed
  (`zafe_update`, re-exported by `zafe_core::update`) is checked against compiled-in
  `FEED_KEYS` (empty = updates off),
  the network, a never-lower sequence and each file's sha256; it never offers an equal or
  older version. Its fetch and downloads go through the Tor route (`Purpose::Update`). An
  update never starts during a send. On Windows the elevated `zafe-tpm-setup install-update`
  takes the setup **and the signed feed**, copies them into an admin-only
  `{app}\update\<random>`, and runs the setup only if the feed verifies there, is for the
  installed network (`{app}\zafe-release.txt`, written by the setup), names a newer version,
  hasn't expired and lists that setup's sha256 (never run a user-writable or unsigned-for setup
  elevated: the prompt names our helper). It reopens Zafe with the shell's unelevated token
  only when that token is unelevated and the session user's. The setup skips the TPM step
  when an anchor record exists. Release secrets live only in the `desktop-release`
  environment; the apt public key is committed (`app/desktop/zafe-archive-keyring.asc`).
- Build Linux in a container when the host lacks GTK headers; Windows and macOS build in CI
  (`desktop-build.yml`). No privacy cover on focus loss on desktop; idle lock instead
  (`lockWhenIdle`, at least 1 minute).

## Dependency gotchas

- Exact pins live in `Cargo.toml` (spec §4.4): `reddsa =0.5.2` (`frost`; 0.6 removed FROST),
  `frost-core`/`frost-rerandomized` 3.0.0, `orchard =0.17.0`, and the NU8 line
  (`zcash_protocol =0.12.0`, `zcash_primitives =0.32.0`, `zcash_keys =0.18.0`). `pczt`,
  `zcash_client_backend`, `zcash_client_sqlite` and `zip321` had no NU8 release, so
  `[patch.crates-io]` pins every librustzcash crate to one `main` commit (2026-12-16); patch
  them all together (a partial patch gives two `zcash_protocol`s) and drop the patch once
  crates.io has the releases.
- The Zcash APIs take `rand_core` 0.10 (`zafe_core::zrng`); our crypto stays on 0.6. `alpha`
  crosses pasta_curves 0.5 ↔ 0.6 through canonical bytes.
- `zcash_client_sqlite` needs `transparent-inputs` **and** `serde`; `zcash_keys`
  `unstable-frost` gives `UnifiedFullViewingKey::from_orchard_fvk`; `propose_transfer` /
  `create_pczt_from_proposal` need explicit error type params.
- Messaging crypto is the previous generation (`ed25519-dalek` 2, `hpke` 0.12,
  `chacha20poly1305` 0.10). Newer ones need `sha2` 0.11, which used to clash with `bip32`;
  `bip32` 0.6 is on 0.11 now, so the upgrade is open (tracker, Tech debt).
- `rusqlite` uses `bundled` workspace-wide; only `zafe-core` adds
  `bundled-sqlcipher-vendored-openssl` (needs `perl` + `make`). The relay DB stays unencrypted on
  purpose (public data only).
- `[profile.dev.package."*"] opt-level = 3` (Halo 2 is unusable unoptimized).
  `zcash_primitives/non-standard-fees` is a dev-dependency only.
- **TLS**: rustls + **ring** + **webpki-roots** everywhere; keep only one rustls provider.
  `tonic::Channel::from_shared("https://…")` does **not** enable TLS (`wallet::connect` sets
  `ClientTlsConfig`). Bundled roots don't see CA distrust: bump `webpki-roots` when a CA is pulled.
- **Tor** (`zafe_core::tor`, arti via `zcash_client_backend`): **fail-closed** process-wide
  policy; once `tor::request()` runs nothing connects directly. Choke points:
  `wallet::connect` and `RelayClient::exchange`; route every new network path through them.
  arti refuses local addresses (regtest can't use Tor). Full notes: `docs/app-notes.md`.
- `cargo build -p a -p b --examples` builds only examples. Killing `cargo` leaves `rustc`
  children running: stop builds with Ctrl-C/`TaskStop`; run one cargo at a time (`nice -n 15
  cargo ... -j 4`). Never `pkill -f` a pattern in your own command line, and never wait with `until ! pgrep -f <pattern>`: the waiting shell's own command line matches, so it loops forever (two such loops ran 48 min, 2026-12-08). Wait on a PID or a task notification instead.
- A `CARGO_TARGET_DIR` shared between worktrees races (same rlib names): use a private target
  dir when others build. Building `zafe-cli`/`zafe-relay` into `target/` replaces the binaries
  `scripts/app-harness.sh` runs.
- Disk: stale test binaries pile up in `target/debug/deps` (`<name>-<hash>`), but one name
  can hold several live ones (a crate's lib test, bin test and bin): after deleting all but
  the newest of each, `touch` the workspace crates' `src/lib.rs`/`main.rs`, or cargo thinks
  them fresh and fails "never executed".
- Disk: test executables in `target/debug/deps` are 0.7-0.9 GB each, ~50 of them, all current:
  deleting every executable there (keep `.rlib`/`.so`/`.rmeta`) plus `target/debug/examples`
  frees ~35 GB and costs only re-linking (then `touch` the crates' `src/lib.rs`/`main.rs`).
- Disk: `target/` grows past 60 GB (delete `target/debug/incremental`); in CI a bus error or
  "No space left" in a link step means disk, not code.

## Infrastructure

- **Relay deploy**: `GET /health`; `PORT`/`ZAFE_RELAY_LISTEN`; FCM key from
  `ZAFE_FCM_SERVICE_ACCOUNT(_JSON)`. Docker context must contain every workspace member.
  One machine per SQLite file, never scale out.
- **Hosted relays**: testnet `testnet.relay.zafe.cash`, mainnet `relay.zafe.cash` (same VPS,
  compose profiles). **Never deploy by hand**: testnet deploys on push to `main`; mainnet only
  via `relay-mainnet.yml` (promotes a soaked testnet digest, reviewers required). Separate
  forced-command deploy users per network (`vps/zafe-deploy`, change it via `bootstrap.sh`).
  DNS must stay **DNS only** in Cloudflare. Publish no Docker port but Caddy's (bypasses ufw).
  Compose variables need defaults. Details: `infra/relay/README.md`.
- **Site** (`zafe.cash`, `testnet.zafe.cash`, www redirect): Cloudflare Workers static
  assets (`infra/site/wrangler.jsonc`, `www/`), deployed by `site.yml`; static requests are
  free, only `run_worker_first` paths run code. Keep Email Address Obfuscation, Rocket
  Loader and Bot Fight Mode off in the zone (they inject scripts the CSP blocks).
- **Promote the relay before an app that needs it ships** (e.g. FCM FIDs, `PushPlatform::FcmFid`).
- Public lightwalletd: testnet `https://testnet.zec.rocks:443`, mainnet `https://zec.rocks:443`.

## Regtest (infra/regtest)

- Regtest is `ths` (thus-spoke-zakura), pinned `THS_VERSION` in `up.sh` (0.5.1: native
  runtime by default, no Docker; NU5..NU7 at height 1, no NU8); keep it on the latest
  release. Install:
  `curl --proto '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/zcashlabs/thus-spoke-zakura/main/install.sh | THS_VERSION=0.5.1 sh`;
  from 0.4.x, `THS_SKIP_IMAGE_PULL=1 ths update 0.5.1` (else it pulls Docker images).
- `up.sh` runs ths under `setsid nohup` (pid + log in `~/.cache/zafe-regtest/`). Ports: RPC
  18232, lightwalletd 9067, + offset (multiple of 10). Offsets: harness 0, `regtest_e2e`
  30000, `bridge_e2e` 30100, `m0-e2e.sh` 30200, `move-e2e.sh` 30300, `link-e2e.sh` 30400, `regtest_e2e`'s Send all test 31700, `send_all_e2e` 31800. `down.sh` stops it.
- Fund with `fund.sh <ua> [notes]` (5 ZEC each, + 12 blocks); one note per concurrently open
  proposal. Mine with `ths --name <name> mine N`. Every start is a fresh chain
  (`app-harness.sh resume` refunds). Restarting the node rewinds the last ~100 blocks.

## App essentials (details: `docs/app-notes.md`)

- Flutter (fvm, **3.50.2**; 3.47 crashed macOS AOT, flutter#191575) + `flutter_rust_bridge`
  2.11.1 + Riverpod + go_router, built on
  Vizor (chainapsis/vizor-wallet, Apache-2.0) with **Zafe's own look**: keep attribution in
  `app/NOTICE`; no Vizor references in code; never copy Vizor's art, name or IDs.
- **Material comes from `package:material_ui`, Cupertino from `package:cupertino_ui`**
  (pinned in `pubspec.yaml`; the framework copies are deprecated from 3.50). They are
  separate classes, not re-exports: never import `package:flutter/material.dart` or
  `cupertino.dart` in our code, since a mix fails ancestor lookups (`Material`, `Theme`).
  `flutter analyze` flags them as deprecated.
- FRB: write `Result<T, ZafeError>` in public signatures (a type alias becomes anyhow and drops
  the typed error). Streams report failures as events, not `Err`.
- New in-vault routes go in the `inVault` list in `app.dart`'s redirect. Switch tabs with
  `context.go`, never `push`.
- Secure storage only through `ZafeSecureStore` (`_PatientStorage`): plugin calls can hang on
  Android while a background engine uses it. Endpoints only via `endpointsProvider` /
  `ZafeEndpoints.fromPrefs` (after `prefs.reload()`), never the build consts.
- **Relays in Dart**: the UI says **server** (relay only in help and docs). There is no
  app-wide relay setting: a new vault's server is picked in Create > More options, and
  `endpointsProvider.relayUrl` is only that default and the bridge fallback (Home pins it
  into pre-per-vault vaults once: `pinLegacyRelays`). Show a vault's relay from
  `activeVaultRelayProvider`. A vault's server and its moves live on one screen
  (`/vault-server`); a move another member started is a Needs you card (`moveRequest`),
  never a link step. The creator's create token stays in `ZafeSecureStore` with the
  invite until the material is saved; `stepSetup` passes it on every step. The server
  list checks only the selected server, never the whole list. Detail:
  `docs/app-notes.md` "Relay move".
- **Sheets** (user: no sheet on a sheet): a pushed screen for typing, for a list with live
  status, or for more than one step; `AppMenu` for a few short choices; `showAppConfirm`
  for what can't be undone (the only surface allowed over a sheet or screen); a sheet
  only for a quick pick, info, or one short field opened from the screen it changes.
  Settings' first level keeps discoverable features (Tor first).
- Never drop a refresh request because work is running (`CoalescedRun`, `refreshSoon`).
- **No block explorer links** (privacy): opening a txid outside the app ties the user's IP
  to the payment and skips Tor. Chain facts come from the local wallet (`tx_chain_facts`,
  `linked_tx_chain_facts`); Tx ID copies. **Receipts** (`features/receipt`, shared as PNG +
  text) carry only the payment's own facts: never the vault name, members or balance.
- **Sync percentage** (`wallet::SyncProgress`, bridge `sync_progress`, polled every 500 ms
  while syncing): blocks done over the birthday-to-tip span, counted as the scanner reads each
  block (`MemBlockCache::with_blocks`; `sync::run` awaits deletes only at the end of a pass);
  shown only when at least 1,000 blocks remain, capped at 99%.
- Gated actions call `confirmUnlock` first; background checks act only on approvals already given.
- **Member names are claims** (`SignerNames`): a name a member gave itself always shows
  with its short key (`memberLabel`), a label this phone gave shows alone; never
  ellipsize text that holds a member label (the key must stay in view). Rust
  `plain_name` limits shown claims to letters, digits, single spaces and `- ' ’ &`.
- UX rules (user): minimal text, exact values, no toasts (`ActionButton` + `appNoticesProvider`),
  no dead ends; check 360x640 at 1.0 and 2.0 text scale and both proposer and approver flows.
- `pubspec.yaml` has a single `flutter:` key; font names match it exactly.
- Android themes keep `android:defaultFocusHighlightEnabled=false`: the FlutterView is
  focusable, so after any key press (keyboard, D-pad, `adb input`) Android leaves touch mode
  and veils the whole app in 12% white (`res/values*/styles.xml`).
- Local release builds use `--build-number=1`: a higher code than CI's (4100 + run) blocks
  every later release on that phone (Android refuses downgrades; only uninstalling helps).
- `shared_preferences_android` pinned to 2.4.23 (2.5 breaks minified release builds).
  Release APKs: always `--split-per-abi` with one `--target-platform`.
- Testnet builds are a separate Android app (`xyz.zafe.zafe.testnet`); the harness and adb
  commands use `xyz.zafe.zafe`. Reset test devices with `adb shell pm clear xyz.zafe.zafe`.
- Device testing: emulator AVD `zafe` (`emulator -avd zafe -gpu host -no-snapshot -no-audio`,
  emulator ≥ 37.3.10: 37.2.12 crashes on Flutter app relaunches): never `swangle_indirect`/`swiftshader`, Flutter 3.47's Impeller crashes
  them (setup and history: `docs/app-notes.md` "Device testing and toolchain").
  `scripts/app-harness.sh` runs the relay + CLI members B and C (state in
  `~/.cache/zafe-harness`; `cargo build -p zafe-cli` after core changes). WSL2 has no USB:
  `adb pair IP:PORT CODE` on one line. Record with `adb shell screenrecord` as a
  background task.
- Toolchain: `~/android/install-toolchain.sh`, `source ~/android/env.sh`. env.sh puts
  `~/flutter` (3.41, too old for `pubspec.yaml`) first: then `export
  PATH=$HOME/flutter-3.50/bin:$PATH` (no `fvm` binary here).

## Upstream status (check before relying on it)

- **NU7**: active on testnet since 4,465,026 (branch id `0x77190AD9`); mainnet at
  `MAINNET_NU7_HEIGHT` = 3,543,405 (~2026-11-05; supplied by `wallet::ZafeNetwork::Main` until
  a crate release has it). Guards: `wallet::ensure_current_branch` in `node::propose` (→
  `UpdateRequired`; sync still works), branch-id broadcast rejections map to the same error,
  expiry cut before the upgrade. v6 transactions stay valid.
- **NU8**: live on testnet since 4,726,000; mainnet at 3,685,000 (~2026-12-17), branch id
  `0x42E13092` (ZIP 280); heights come from `zcash_protocol` 0.12 (no override of ours). v5
  and v6 stay valid and v6 is the builder default at NU8; v7 (ZIP 248) and PQ transparent
  receivers (Bonsai, UA typecode 0x04, which needs v7) are not supported. Builds before the
  port can't send after activation ("update required"). Since ZIP 2009 the ZIP 317 fee is
  1,000 zat per action (mainnet 3,590,000, testnet 4,465,026, regtest at NU7).
- **Cleared with ZF** (frost#1094, 2026-10-01): U1 (own `sk` agreement), U5 (builder-chosen
  `alpha`, kept secret), U3 (redpallas moves to the FROST repo). Mainnet beta waits on the audit
  caveat in README/site/release notes.
- Contributing to frost-tools: fork `zafe-cash/frost-tools`; Conventional Commit PR titles;
  CI = fmt, clippy -D warnings, test.
- Post-quantum: every member holds `qsk`, so one member's `qsk` suffices (ZIP 2005; spec §2.3).
- COCKTAIL-DKG (frost#1033) not ready; align when it ships with Pallas. RedPallas FROST moving
  out of `reddsa` (frost#963): stay on 0.5.2. Changing t (frost#1082): resharing prototype in
  `tests/reshare.rs`, not shipped.

## Machine hygiene

- **Never run `docker system/volume/image prune`**: other projects' data live here. Remove only
  what you created, by name.
- After a WSL restart run `scripts/app-harness.sh resume`.
- WSL has 12 GB: run the size sweep and big cargo builds under `systemd-run --user --scope -p
  MemoryMax=5G` (an uncapped sweep beside other work restarted WSL, 2026-12-07).

## Fixing a bug

Learned from the 0.1.20 double count (a diagnosis from our own stale comment shipped a fix that
counted a payment twice; the code has no comments since):
- Write down at least two causes that fit what you saw, and find the observation that tells
  them apart.
- A dependency's behaviour comes from its pinned source (`~/.cargo/registry/src/*/<crate>-<ver>/`,
  `~/.pub-cache/hosted/pub.dev/<pkg>-<ver>/`) or a call to it, never from names or
  memory. Quote file:line in the commit.
- Test the outcome the user sees through the real dependency, and make the test fail on the
  broken code first.
- See it work (phone, emulator or harness) before tagging a user-facing fix.

## User preferences

- Research primary sources (repos, ZIPs, issues) before asking or relying on memory; Zcash
  moves fast.
- Record durable learnings as you go: rules here, detail in `docs/`.
