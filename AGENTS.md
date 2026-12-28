# AGENTS.md

Source of truth for agents working on Zafe. Read it before changing code; update it when you
learn something a later run would otherwise rediscover (a gotcha, an invariant, an upstream
change). **Keep entries short**: the rule, its reason in a clause, where it lives. History,
measurements and UI detail go in `docs/` (Flutter app, Android, art, site:
**`docs/app-notes.md`**). `CLAUDE.md` only contains `@AGENTS.md`.

Zafe is a Safe-style **multisig for Zcash**: k of n members approve payments from their phones. Vaults
are ZIP 48 scripts with post-quantum (Bonsai) keys and an optional spending policy. Spec: `spec.md`.
Keep it a plain multisig (user): no features built around an imagined person.
**Tracker: `docs/tracker.md`** (what's left, deferred, ideas): read it at the start of a task and
update it in the same change when you defer, discover or finish something. 

## Commands

```bash
cargo fmt --all && cargo clippy --workspace --all-targets     # must be clean
# CI uses latest stable with -D warnings (`rustup update stable` first: new deprecations);
# local default is pinned older (1.97):
CARGO_TARGET_DIR=target/stable-check cargo +stable clippy --workspace --all-targets -- -D warnings
cargo test --workspace
# One dishonest member logs anything (docs/log-records.md); run it longer after a change to the log's rules
ZAFE_LOG_SEEDS=50 ZAFE_LOG_FIRST_SEED=100 cargo test -p zafe-core --test members any_entry -- --nocapture

# Bonsai keys, addresses and payments rebuilt in Python from the ZIPs (stdlib only, under a minute).
# After a change to what vaults or payments look like: `--write`, then read the diff of the vectors
python3 scripts/check_bonsai_vectors.py

# Three `zafe` processes, a relay and NU8 regtest (offset 30500). Needs the NU8 build of `ths`: `THS`,
# `THS_RUNTIME_DIR`. Builds the CLI with `test-delay`: a day of delay is 12 blocks, debug builds only
scripts/vault-e2e.sh
scripts/bridge-e2e.sh                   # the app's bridge calls, two members (offset 30600, same `ths`)
scripts/members-e2e.sh                  # replace a member with a policy set, late coin, restore (offset 30700)
# The e2e scripts read ZAFE_REGTEST_NAME, ZAFE_REGTEST_PORT_OFFSET and ZAFE_E2E_RELAY_PORT: set all three to run two at once

cargo test -p zafe-core --test tls -- --include-ignored   # TLS clients + live testnet lightwalletd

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
vendored `app/rust_builder/` and `app/third_party/` are exempt, and a new file type fails until the check knows
its syntax. Meaning lives in names, types and tests; reasons live in `docs/`. No lint or
check is silenced where it fires (`#[allow]`, `// ignore`): fix the code, or change the
rule once, centrally (`clippy.toml`, `analysis_options.yaml`, the check script).

**App flows** (`scripts/appflows/flows.py`, run `python3 scripts/app-flows.py [name ...]`):
the essential paths (join, receive, propose, approve a CLI payment, back up and restore,
create) driven on the `zafe` emulator against the regtest harness, checking the payee's
balance, not just the screen. Needs the testnet app installed: flows read the app's
clipboard by pasting into its join field (adb can't read the clipboard on this image).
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
crates/zafe-bonsai  offline vault core: keys, payment checks, signing, policy, history (no I/O)
crates/zafe-core    vault (descriptor, log events, replay), node (setup, messages, log;
                    node/setup, node/relay_move), payments, chain_access, moves, log_cache, relay_client, backup, history, sas (four
                    words), pq (ML-KEM), lightwalletd, tor, net, price, link (linked computer), view
crates/zafe-install the elevated desktop update helper
crates/zafe-update  desktop update feed: format, `FEED_KEYS`, signature, version, expiry
                    (no Zcash deps: the elevated helper checks feeds too)
crates/zafe-proto   identities, signed/HPKE envelopes, vault log, relay API types, `version`
                    (no Zcash deps, so the relay can use it)
crates/zafe-relay   blind axum relay on SQLite (ZAFE_RELAY_DB): FCM push, long polls,
                    limits, quotas, expiry, pruning
crates/zafe-cli     `zafe` binary: headless member for tests (dev-only plain-file state);
                    `zafe link`: either end of a linked computer
app/                Flutter app; app/rust = bridge crate `rust_lib_zafe` (workspace member)
infra/regtest       regtest through `ths` (up.sh / fund.sh / down.sh)
infra/relay         Dockerfile, vps/ (Compose + Caddy + backups, bootstrap.sh, deploy.sh)
infra/site          website and user docs (Astro)
scripts/            e2e scripts, app-harness.sh, CI checks (check_*), brand/, illustrations/,
                    sounds/
```

State dir names live in `zafe_core::state_dir`; CLI home files are consts at the top of
`zafe-cli/src/main.rs`. Never spell a path name inline.

## Protocol invariants (breaking these is a security or funds bug)

### Vault, payments and policy
The rules are in [spec.md](spec.md) and in the refusals of the vault crate; read them before touching
either. The ones that lose money when broken:
- **Every app checks a payment itself** before signing: this vault's coins with its exact script, every
  output accounted for, shielded outputs recomputed, the exact fee, `zip233_amount` zero. Never trust a
  field the proposer filled in.
- **A payment over the limit is signed only with the delay**: `lock_time ≥ View.wait_from + delay` and input
  sequence `0xFFFFFFFE`. With `0xFFFFFFFF` on every input nodes ignore the lock.
- **The weekly count includes any live payment logged earlier (`Live.order`) or approved by someone other
  than its proposer**, not only fully approved ones. A new payment that passes the limit only because of
  someone's open one spends one of its coins (`Desk::rivals`), so only one of them can be mined.
- **The network enforces the delay, the apps enforce the limit.** No text may claim more.
- **Bonsai signatures are stateless**: a key may be copied or restored. Payments sign under context
  `ZcashT`, everything else under its own context.
- **ZIP 48 forbids reusing one account's key in two policies**: a new member set means new accounts, a
  new address and a move of the money.
- **An address is shown only after the member confirmed k and n and has a backup** (ZIP 48, a MUST; user
  decision 2026-12-28). This device's own saved backup counts at once (`vault_address(.., saved_here)`), before
  the log has its `BackupVerified`; a linked computer waits for its phone's.
- **Safety words** (`zafe_core::sas`): commit, then reveal only while holding, and having stored, every
  other commitment. A revealed value is never used again. **The count comes from core** (`SETUP_WORDS` and
  `LINK_WORDS` 4: one pinned run; `PAIR_WORDS` 6: a signer change runs many pairs); the app splits the string
  and never assumes a number. **At most `pairs::MOST_PAIRS` (256) unnamed pairs per change and phone**, counted
  from the pins on disk, so N x M / 2^66 stays under 2^-50 (docs/member-changes.md "Odds"). Raising either
  number needs that sum again.
- **A joiner's name leaves only after their person confirmed the proposer's words**, to the proposer and
  the members the proposer's signed description names (`join::say_my_name`); names from others are dropped.
- An invite is a bearer credential until membership is locked.
- **Once this device's setup signature goes out, its key is never deleted by leaving** (`setup::vault_may_exist`,
  written before the send): the others may hold a vault that needs it. Only Manage vaults
  deletes it, behind the unlock and a warning. `ZafeSecureStore` refuses to write over a signer key
  (`KeyIsHere`), whoever calls. "Checking" or "couldn't check" never counts as everyone having the vault (docs/app-notes.md "Leaving a setup").

- **Setup** (`node::setup::setup_step`, one step per call): key records, then signatures over the
  descriptor, then the first log entry, then the log key. Whatever a message covers is on disk before it
  is sent. The words bind keys, k, n and policy (`Invite::agreed_bytes`, `sas::bound`).
- **Payments** (`payments::Desk`): the log says what members want, only the chain says what happened.
  Replay never reads the chain or a clock; `Sent` in the log is a note and proves nothing.
- **Checked and signed in one call** (`approve`), and `append_event_if` checks again when another entry
  got in first.
- **A new payment never picks a held coin** unless it names the payment it replaces.
- **The log has no trusted time.** Each phone notes the height at which it first saw a policy change
  complete (`VaultFiles::changes_seen`); a loosening waits a full old delay from there.
- **The height is held against a line** (`zafe_bonsai::chain::Line`, `chain_access::Clock`; spec "The
  height"): moved at most once a day and within 3%, slack never added up. `Ahead` cuts the tip to the line
  and refuses payments and change approvals; `Behind` (a halt or a low lie) only makes waits longer. **Every
  new wait counts from `wait_from`, never from the tip**; anything dated by a height needs
  `ChainView::is_sure` (a copy is never sure). Cancels never ask the clock. Only `confirm_height` (two servers) moves the line at once.
  Regtest is exempt (`NotChecked`).
- **Two heights, a type each** (`Facts::height`/`Tip`, `Facts::known_to`/`KnownTo`; table in
  docs/bonsai-spec.md "Two heights"): `height` builds transactions; whatever says what happened (deep, unspent,
  expired, over, settled) uses `known_to`, never the server's height. A change of members also needs
  `has_read_everything` before it is previewed, proposed or approved: an unread deposit would be stranded.
- **Text a member wrote is shown through `message::shown_message`** (hidden characters, blank lines); what is
  signed and compared stays the raw bytes.
- **A history of any size only takes time** (`read_chain`, docs/log-records.md "The chain's history"): blocks
  are read in ranges that are halved when they are too large, only what the vault needs of a transaction is
  kept, and the old copy serves until a new read is complete and adds up. The whole history is checked again
  after a change of server, a history error, a lower height with a later time, a big drop, and once a day, at
  most `CHECK_BYTES` a visit (`chain-check.bin`). It starts at NU8 (`Chain::first_vault_height`), **never at a
  height someone tells us**: too late a start hides deposits for good. A payment is surely past only up to `read_to`. Files are
  written only while the clock is sure.
- **The Zcash server is reached over https** except on this machine (`lightwalletd::check_encrypted`, before Tor too).
- **A proposer's old rooms make place for new ones**: refused with `TOO_MANY_VAULTS`, `open_the_room` closes the
  rooms of changes they took back, never of another. Until then a room stays, so a joiner reads "over" there.
- **Strangers write part of the history** (`zafe_bonsai::history`; spec "What strangers can put on the
  chain"): an input is ours only if its scanned `body()` equals our script, never by searching bytes. What
  can't be read goes to `History.set_aside`; only what no honest server could show is an error.
- **What someone states is a claim until it is proven, and a proof is a type** (four reviews in a row found one
  believed): a spend of a vault coin is a `signed::ProvenSpend`, which only `Verdict::proves` builds after every
  input's signatures verified against the vault that owns the coin. `History::{mined_at, spender_of}`,
  `Movement.spends` and the limit take nothing else. The rest is `History.unproven`: told, never acted on (no
  end, no freed coin, no balance, no error). A new value from a server, a link or a signer gets a line in
  docs/bonsai-spec.md "What the Zcash server says" or the security review's table: who states it, what proves it,
  what a false one does.
- **A payment with k approvals or mine counts until it is mined, proven spent or surely over** (`Facts::stands`,
  `Live.stands`), whatever the server shows of its coins. `is_possible` (coins seen) is only for payments others
  proposed.
- **"Mined" is one server's word** (spec "A payment that ended because another was mined"): a payment with k
  approvals or mine that lost its coins is `spending::Ended`, not gone, until `is_surely_past`. A new one to the
  same payee spends a coin that exists only if the first didn't go out, or the phone warns, and the limit
  counts both unless it does. Planner and check read the same `Facts::ended`; never lift it by log order (a proposer
  picks that) or the server's height. `second_server` asks another operator by transaction ID: a hint that lifts the
  same-payee rule and the words, never the limit, never awaited by a tap, none for a custom server
  (`secondServerFor`). **Compare payees by `PayeeId`, in Dart `isSamePayee`/`PayeeKey`, never as
  text.** `TestChain::send` refuses missing inputs like a real node; keep it so.
- **Only `ChainView::is_surely_past` ends a cancel**: `send_kept`, `back_cancels` and `cancel` never
  forget or skip one by a server's height or history. `check_cancel` judges it against the payment
  (`Cancels`), not the tip. `refused: None` means a server took it.
- **Reuse a logged way out only if this phone's check passes against its own list of what is replaced**
  (`Desk::way_out_of`, `StillFine::Backing`), else propose a new one.
- **A transaction ID names no record** ([docs/log-records.md](docs/log-records.md)): it doesn't cover coin
  values, purpose or cancel, and any member can log it first. Records are never replaced, removed or refused
  because of an earlier one. Consent (`Approval`, `TakeBack`) names a record; a stop (`Cancel`, `Decline`)
  counts for the transaction; safety reads the union (`Facts::live`, `Facts::every_record`); every phone acts on the same record
  (`Facts::shown`, first true one). Never look a payment up by ID in `state.payments` or decide by
  `state.payment` where `Facts` is at hand.
- **The limit reads `Facts::left`**, which dates a payment by its own evidence (`Movement::at_least_at`) and
  adds approved ones of the earlier log.
- **One member's entry never blocks the others' payments**: it warns (`MayPayTwice`), and a tap on Pay anyway goes on.
- **A cancel goes to the chain first, the log second** (`Desk::cancel`, `open_to_cancel`, `log_kept_cancels`):
  no relay, full log or bad chain copy may stop it, nor a server that never finishes answering
  (`LONGEST_READ_BEFORE_THE_COPY`, for the log and for the chain). Due payments go out from the log copy too
  (`open_with_or_without_the_relay`); such a desk refuses to write (`NoLog`).
- **One read per refresh**: a `Desk` reads a change's room once (`Desk::room`, `RoomMail`) and every step
  takes it from there; nothing is asked once its answer is settled (`compared`, `room-cleared`, `renewed`
  records). `a_refresh_asks_the_relay_only_what_may_have_changed` pins the requests per stage. A refusal
  while tending a change is kept (`note_refusal`) and `changes_of` returns it, never a view that says
  "waiting for someone". A busy server never stops a cancel: from the copies to the chain, and a cancel that
  needs others waits a few seconds for room in the log (`append_when_there_is_room`).
- **Notes** (`zafe_core::contact`, relay `/v1/notes/*`): one signed log head per member a day, the latest
  only, no push. A sign of life, never proof: nothing may be refused or allowed because of one.
- **Mining rewards are never coins** (`History::mining_rewards`): nodes refuse them beside vault change.
- **One member cancels a waiting payment alone** (`ReadyCancel`; spec "Cancelling"): the cancel is logged
  with the payment, approving signs both or neither (`approve_with_cancel`), and replay drops an approval
  without its cancel signature. The cancel is never a `LoggedPayment` (it would hold the coin and send
  itself) and goes out only after a `Cancel` event. Its expiry equals the payment's. An approver on other
  software can keep back the signature, so never call the cancel guaranteed. **The one signature made without
  a tap**: `back_cancels` signs a cancel another member asked for while signatures are missing; it can only
  return a coin to the vault. Until the cancel is mined the payment keeps its coins: a new payment that needs them
  has to wait, and one to the same address warns (`MayPayTwice`);
  only its proposer may pay again at once, while nobody else approved (`is_corrected`). `TakeBack` is only for payments
  that don't wait. Changes of members or policy
  must stay at k, or a member could block their own removal.
- **Changing members** ([docs/member-changes.md](docs/member-changes.md); `zafe_core::{changes, join}`, replay in
  `vault.rs`): the old log gets `ChangeProposed` (its own set number each), `ChangeJoined` (proposer only: joiners'
  keys, the new log key's hash and the key sealed to each stayer), `ChangeReady`, `ChangeMove`/`ChangeApproval`,
  `ChangeTakeBack`. `ChangeDecline`/`PolicyDecline` are information: shown (`Reading::declined`), read by no rule
  that blocks, ends or delays a change; the member's own approval replaces one. The new vault's description is derived in replay (`Formed`), never taken from a message.
  **An app signs the move only after** its own four-word check with every joiner (pairwise, `join::compare_with`),
  `ready` from every joiner and at least k' members (signed with the new key over the new description's hash),
  its own next material saved (`VaultMaterial.next`), the policy unchanged, and `check_move`. Approval is one
  entry: a `ZafeMembers1` statement plus every payment's signatures. **No one-member cancel, no take-back after
  another signature**; `Approval`/`Decline`/`TakeBack`/`Cancel` on a move payment are refused in replay
  (`PartOfAChange`). **Every cancel is signed and completed, always** (user decision: any one member cancels a
  payment that can still go out); never add a case that refuses one (`Desk::cancel`, `back_cancels`). The move's
  shape makes a cancel harmless instead (`Facts::is_risky`: do fewer than the old k members stay?). **Enough
  stay**: one payment per coin (`propose_move`, up to 64, one output each), approvals sign every payment also
  when its coin is already spent (`check_move_on` reads spent coins from `received`), a set is checked as of
  its log position (`Moving.logged_at`, `payments::AsOf`: later payments count only with k approvals, later
  cancels not at all), sets of one change may share payments, and the change is done when a payment of a set
  with k approvals is mined **or** every coin of such a set was spent by something else, 30 deep, and its date
  passed (`Facts::standing`; not when called off). **Too few stay**: one transaction (`propose_whole_move`,
  `most_coins_at_once`), checked against the chain as it is at each signature (`MoveTerms.is_whole`), and
  **one stranding rule** at proposal and every signature, the append re-check included (`Facts::in_the_way`;
  `PayError::PaymentsInTheWay(InTheWay)` passes through the guard typed), for the current address only: no
  coin worth moving 30 deep stays (up to 1% of what moves may, `check::may_stay_behind`) and nothing may
  still land (`Facts::may_land`, one function over log and chain: k approvals, a cancel asked, anything mined
  or spent less than 30 deep whatever the log says, shallow coins our own transactions paid). **Money at an
  earlier address warns and never blocks** (user decision 2026-12-24; `stuck_at_earlier`,
  `Desk::approve_change_seeing` refuses with `StuckAtOldAddresses` when more is there than the person saw).
  Members who left never help move money. **No payment counts as proposed again**: a cancel is completed
  whatever came after it, and paying again warns (`MayPayTwice`). **After the switch the old vault stays a
  desk** while a payment there can still go out (paying the same payee in the new vault warns:
  `read_log_before`, `Facts::before`; `Desk::resend_earlier` syncs it, `Desk::cancel` reaches it,
  `Overview` lists it). An app signs a set only with a quarter day of signing time left
  (`LEAST_SIGNING_BLOCKS`, `Facts::has_time`) and, when enough old members stay, only one payment per coin
  (`MoveTerms.one_coin_each`); the second done path needs `Clock::is_sure`.
  **A new member takes a vault only with the proposer's signature** over change, vault ID, description hash and
  log key hash (`vault::formed_message`; in `ChangeJoined`, checked in replay, forwarded unchanged in every
  `Formed` message). An address counts as ours only once its change is done (`moved-to.bin`). Signers converge
  on the passing set with the most approvals, one they signed already last (`Desk::pick`); screens show that
  set (`Desk::tap`). Replay bounds: 20 proposals a member per vault (`MOST_PROPOSALS_EACH`,
  `PayError::TooManyProposals` before a room is made), `SetsUsed` up to `descriptor.sets_limit`, one
  `ChangeKey` blob per sender and receiver; keys ahead go 20 to an entry. Replay takes a move only if every
  output pays the new vault and every payment it names shares a coin with it. Phones switch from the chain
  (`Desk::follow`), never from the log alone, except an approved move with no payments. Late money:
  `Purpose::FromOld` in the current log, old keys, old k, in batches (`Desk::move_late_coins`). Calling off is
  one payment back per `most_coins_at_once` coins. The new mailbox is made with the relay's reseed call and
  its label is a hash of the new log key. What is in the way is a list of typed items (`changes::Blocker`:
  kind, payment or address, amount, state, `clear_at`), also from `Desk::preview_change` before proposing;
  `Desk::combine_coins` is the way out of too many coins. A new member's phone learns that it is a signer
  from the chain (`Desk::is_in_effect`) and from signed room notes (`join::what_the_room_says`, counted only
  from members the proposer's signed description names), never from its own log. Durations for the app come from blocks and `chain::BLOCK_SECS` (25 s). `tests/members.rs`
  has seeded runs (`seeded_runs_keep_cancels_working_and_strand_nothing`, `ZAFE_MEMBER_SEEDS`,
  `ZAFE_MEMBER_FIRST_SEED`): seven scenarios, and the default seven seeds fail when one of their rules is
  switched off. Add a scenario with each new rule and check that.
- **A payment that looks over can still be mined until its expiry** (taken back, declined, late or being cancelled),
  because other software can add the missing signatures. **Paying its payee again has one rule**
  (`Facts::earlier_to`, `may_pay_twice`; spec "Paying the same payee again"): the new payment spends a coin of
  each where it fits, every approver's phone asks its own list, and what isn't ruled out is one sentence with Wait or
  Pay anyway. Warn, never refuse; an approval is final, so nothing may need an earlier approver's phone again.
  A signed payment that expired leaves the list only once it is mined or a second server past that height lacks it
  (`ran_out_unconfirmed`); one server's word never ends it.
  The list counts signatures of the transaction, never one record's author or approvals. Never show such a payment as safe.
  `Facts::still_replaced` drops replaced payments that expired, or later approvals fail. After changing the planner run
  the adversary test with more seeds: `ZAFE_TWICE_SEEDS=240 cargo test -p zafe-core --test paid_twice` (`ZAFE_TWICE_FIRST_SEED`,
  `ZAFE_TWICE_SHRINK=1` for a short story). Known to fail: `Stuck` where a dishonest combine claims every coin.
- **New payments avoid coins of open ones** (`coins_for_payment`), or two proposals made at once collide. So does the
  coin that rules out an ended payment, if there is a choice; a replaced payment's coin is always the largest, so that
  two repeats of it collide on purpose.
- `test-faults` (zafe-core, on only in its own dev-dependencies) lets a test make a proposer seal a wrong log
  key. Nothing else may read it.
- `test-delay` shortens only the delay. It doesn't compile in release and is refused on mainnet.

- **Lookalike addresses** (`zafe_core::payees`; spec "Lookalike addresses"): a payee is the receiver the vault
  would pay (`PayeeAddress`, same choice as `read_payee`), never "shares a receiver" or string equality.
  **Known = paid by a logged, still wanted, mined payment.** The book reads only the log and the vault's own
  addresses, never what a chain transaction pays: that is how a stranger would plant one. Phone
  and computer pages use `check_payees` with `ProposalsState.payees` and the sentences in
  `payee_words.dart` (`LookalikeCard`, `DeskLookalikes`); `trust_parity_test.dart` compares both.

**Where the app plugs in:** `app/rust/src/api/vault_ops.rs` takes a `VaultSource` and a lightwalletd URL and
goes through `app/rust/src/desk.rs`: `at_desk` runs one job at a time per vault and member, `overview`
syncs (which also sends what is approved and due) and `recent_overview` reuses it for 30 s. A read
that began after a waiting `overview` was asked for answers it too (`kept_read`): full reads take a dozen
round trips and used to queue. What a screen
shows is decided in `zafe_core::overview`, not in the bridge or Dart. `last_seen` rebuilds
the same overview from the phone's log copy and chain copy, with no network: the app shows it at launch and
offline, dated by the last sync, and never signs from it (`payments::last_seen` ends in an `Overview`). State files live in
`<vaults dir>/<vault id>/state/<member key>`, set once by `init_storage`. A linked computer
reads through `linked_seat.rs`; every acting call answers `OnYourPhone` (`VaultSource::acting_seat`).

### Vault log and versions
- **Replay is lenient after creation**: invalid entries go to `VaultState.ignored`
  (deterministic); only "Created first + all descriptor signatures" is fatal. Check
  `VaultState::check` before appending. Use the replayed state (`members_by_pk(state)`),
  never `material.descriptor`. Log chains accept entries signed by former members; replay ignores them.
- **Every format is versioned** (`zafe_proto::version`: one constant per format, leading LE
  `u16` tag). Decoders accept only known versions and fail with `UnsupportedVersion` (never
  garbage). Covered: envelopes and their payloads, log entries, vault events, descriptor, relay
  API bodies (HTTP 426 + `zafe-supported-version` → `UpdateRequired`/`RelayOutdated`), relay DB
  (`PRAGMA user_version`), invites, identity seeds, vault material, backups, log cache.
  Not ours: PCZTs, Zcash encodings, app JSON caches. The FROST removal raised `ENVELOPE` 2,
  `RELAY_API` 3, `INVITE` 4, `BACKUP` 4, `VAULT_EVENT` 13 (14: one-member cancel), `DESCRIPTOR` 2 and `VAULT_MATERIAL` 3 and
  dropped the older decoders: **a relay from this branch locks out every shipped app**, and testnet's
  deploys on push to `main`. The ZIP 48 vault filled in those same unshipped versions and added
  `SAFETY_REVEAL`, `SETUP_MESSAGE`, `SETUP_LOG_KEY`, `CHAIN_COPY`, `READY_PAYMENT` and `CHANGES_SEEN` (1).
  Changing members (2026-12-23) raised `VAULT_EVENT` 15 (the `Change*` entries, `Purpose::Move`/`FromOld`),
  `DESCRIPTOR` 3 (`previous`, `earlier`, `sets_used`; a description with `previous` needs only its author's
  signature in `Created`) and `VAULT_MATERIAL` 4 (`next`, `before`), added `CHANGE_MESSAGE`, `CHANGE_FILE` and
  `JOIN_INVITE` (1) and the envelope kind `Change` (appended, no `ENVELOPE` bump). Older vault files don't load.
  `ChangeKey` (a staying member sends the new log key again) was appended under the same `VAULT_EVENT` 15,
  which never left this branch; from the first build testers get, a new entry kind needs a bump and a gate.
  The same holds for `SetsUsed` and the replay rules changed on 2026-12-24 (approvals after a take-back ignored,
  a repeated set merges, a joiner's fingerprint must be new): docs/member-changes.md lists them. Changed in
  place the same day, still unreleased: `JoinInvite.policy` (`JOIN_INVITE` 1), the room notes
  `ChangeMessage::{Over, Done, Name}`, `ChangeJoined.vouch` and the `Formed` message's `vouch`
  (`CHANGE_MESSAGE` 1), `VaultDescriptor.sets_limit` (`DESCRIPTOR` 3), the `SetsUsed` and `ChangeKey` rules and
  the proposal cap (`VAULT_EVENT` 15). Logs and messages written before that don't read.
  2026-12-25, ZIP 48's `start` and policy identifier (`VaultDescriptor.policy_id` and `commitment` replace
  `policy_hash`): `VAULT_EVENT` 16, `DESCRIPTOR` 4, `VAULT_MATERIAL` 5, `VIEW_MATERIAL` 4, `SETUP_MESSAGE` 2
  and `CHANGE_MESSAGE` 2, no older reader. `Z48P` itself stayed at version 1, so only our versions tell them
  apart.
  2026-12-25, pair words: `JOIN_INVITE` 2 (pair terms v2, six words: an older build must not join),
  `MOVE_MESSAGE` 2 (sealed under ML-KEM like setup's log key, since it carries the create token).
  2026-12-25: `RELAY_API` 3 changed in place (route and server in every signature; an older signature is
  refused). `CHAIN_COPY` 4 (what the vault needs of each transaction, with the one address a payment
  left for; 3 was a branch without that; older ones are read again from the
  chain; also the format of `chain-check.bin`), records in the log under `VAULT_EVENT` 17 (`Approval`, `Cancel`
  and `TakeBack` name a record, `moves_id` hashes records; 2026-12-26: `ChangeDecline` and `PolicyDecline`
  appended in place, unreleased), `CHAIN_CLOCK` 1
  (the line), `RELAY_DB` 11 (`notes`, new table, in `delete_mailbox`; 7-10 migrate), 12
  (`mailboxes.restored_bytes`; 7-11 migrate).
  Linked computers (2026-12-25): `before` in `ViewMaterial` (it was `VIEW_MATERIAL` 3 on its own
  branch; 4 has it and the new descriptor), new `LINK_READER` 1, and `NextVault` appended to
  `LINK_MESSAGE` 1 (no desktop build has shipped, so `Draft` became ML-KEM-sealed without a bump, 2026-12-28; nothing sends `Sync`).
  2026-12-26, no start height any more (`birthday_height` left `Terms` and `VaultDescriptor`): `INVITE` 5,
  `DESCRIPTOR` 5, `VAULT_EVENT` 18, `VAULT_MATERIAL` 6, `VIEW_MATERIAL` 5, `CHANGE_MESSAGE` 3, no older reader;
  `CHAIN_COPY` 5 has the same layout, but an older copy or check may have started too late, so it is read again; 6 keeps each spend's verdict (never written before its signatures were checked).
  2026-12-26: `SECOND_WORDS` 1 (`second-server.bin`: what the second Zcash server said about a transaction).
  `VAULT_EVENT` 18, changed in place the same day: a change of signers carries the names members gave themselves
  into the new descriptor; a name cleared since is dropped, not brought back. No gate: no Bonsai build had testers.
- **Replay and versions**: an unknown-version event after `Created` is ignored and counted
  (`newer_version_entries()`); unknown version in `Created`/descriptor is fatal; an unknown log
  entry version stops catch-up.
- **Bumping a version**: change the constant, append new variants (postcard index), keep the old decoder
  once testers exist, and gate rules that change replay on every member having updated. New relay routes
  need no `RELAY_API` bump (404 = older relay).

### Relay and client
- **A signed request names its route and its server** (`relay::RelayRequest::ROUTE`, `Signed.server`): one payload
  type per route, never one for two. The name is the vault's own address before any alias (`RelayClient::name`),
  never something the server said; the relay checks it against `ZAFE_RELAY_NAMES` (421; unset = loopback and
  `10.0.2.2` only). Members compare it too, in the notes they read (`contact.rs`).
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
  the log, waits, members, info, notes, `/v1/mailboxes` and its own inbox, and sends only to its
  member (and the member only to its own readers; `Recipient::All` skips them). Never:
  append, leave a note, reseed, push, grant. Readers never `touch` (`Access::keeps_alive`);
  their own `last_seen_day` moves once a day and `prune` drops them after 90 days unseen. A
  revoke (the member or the reader) leaves a tombstone answering `READER_REVOKED` (at most 8
  per member) and takes the reader's inbox, **its own sends** and its seq with their
  counters (as does prune), so churning readers can't fill a vault; a reader's
  sends count against its member's half (`charged_sender`). A grant never moves a key to another member or revives a
  tombstone. The computer holds `ViewMaterial` only (no key, no create token),
  and `view.rs`, `link/computer.rs` and `link/watch.rs` never name `VaultMaterial`, a seed or
  `Desk` (`tests/link.rs`). It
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
- **Linked computers on ZIP 48 vaults** (`docs/desktop/linking-bonsai.md`; `reading.rs`,
  `link/watch.rs`): `Reading` is everything a vault shows without a key; `Desk` derefs to it and
  adds what acts. A computer opens only a `Reading`, never syncs or sends. Put a new read on
  `Reading`, a new act on `Desk`. Once its own chain shows a member change mined it stops showing
  the address and drafting; 30 deep it is `PhoneFirst` (no
  button), `NewMembers` once the phone's `NextVault` is in the inbox (`LinkedVaultChanged`, a button), or `OwnerLeft`.
  It follows only a view from its pinned phone that matches the change in **its own** old log
  (description, log key hash, mailbox, server) and its own chain. The phone sends that view
  (`NextVault`) sealed to the ML-KEM key kept at linking (`LINK_READER`), never one the server
  names. That kept key is the phone's own record: a member change or a server move takes along
  only computers that have one and unlinks the rest; unlink deletes it before asking the server, so a
  server that forgets an unlink can't bring a computer back. Unlink covers the earlier mailboxes too.
  While the log holds a member change with k approvals an address needs a reading made for that question
  (`address_by`); the chain copy never answers then. `vault_address` takes the Zcash server for that, and the
  app shows no address while `linkProblemProvider` holds a problem. Telling tries every step and looks for the kept key again after each grant.
  A computer keeps the same height line and chain copy rules as a phone (`Reading::open`): the line is taken
  along at Follow (`Computer.earlier_files`), and an address, `follow` and "has moved" need `Clock::is_sure`.
  It reads the members' notes (`contact::listen`; the one route added for readers) and never leaves one.
  The app writes `movedFrom` before the material and clears it only for the material it told of.
- **Linked computers in the app** (`app/rust/src/api/link.rs` phone, `linked.rs` computer;
  `features/link/`; `docs/desktop/linking-ux.md`): `linked.rs` and `linked_seat.rs` never name `VaultMaterial`
  (`tests/link_bridge.rs`), and a linked vault keeps its view in its own store field, never
  `material`. **One gate, `canSign`** (the active vault holds `material`, never "is desktop").
  The phone keeps its own record of computers it linked (`LinkRecords`, written pending
  before the grant): a listed reader not in it is "a computer you didn't link" (a Home
  warning, never a one-tap Unlink); pending ones are never unknown. **Link codes are taken
  only by `ScanLinkScreen`**; every other scanner and paste field answers "Open Signers ›
  Link a computer to scan this." (`QrScanScreen.linkCodes`). **Drafts** (`link::draft`): read
  only from readers in that record, 10 minutes on the phone's clock, shown as a Needs you
  card that opens Payment request; never acked, proposed or approved in the background
  (only Discard or a proposal clears one, and `HandledDrafts`
  remembers it until it expires: the server may miss the clear). A scanned request with an amount opens Payment
  request too. **Removing a vault** unlinks its computers first (`unlinkEveryComputer`) and asks again when one
  stays linked: never remove silently past that. The words button says what was done (`kComparedAndMatch`) and
  waits until the words were on screen. On the computer `ReaderRevoked`/`OwnerLeft` is `Unlinked`; a plain 403, an
  unknown or lost mailbox is `NotLinkedHere` (keep everything); `Moved` is `LinkedVaultMoved`.
- **Envelope seqs** (`node::SeqCounter`): microsecond clock but never below the last seq this
  process issued (clocks step back). Keygen, safety-word and signing-reply sends go through
  `node::send_fresh` (re-seal with a fresh seq on 409, then up to 330 s ahead: a clock that was fast and got
  corrected). The relay refuses a seq over 10 minutes ahead of its clock, so a wrong clock can't lock its
  phone out for longer.
- **Rollback and loss** (spec §6.3, `log_cache`): each device keeps the verified log
  (`<dir>/<vault id>.log`, keyed by vault id, never the label; grows only). `load_log`
  rebuilds from it and refuses a relay missing our last entry (`RelayRolledBack`), with
  another one (`RelayForked`) or no mailbox (`RelayLostVault`). `<vault id>.head` keeps the last length and hash.
  A copy that doesn't verify, is damaged, gone or behind that is `LogCopyInvalid`, never a silent first load:
  `node::reload_log` replaces it only with a log holding the readable part, the head and the members' notes;
  delete both files together (`LogCache::remove`, `ZafePaths.deleteVault`). Call `log_cache::configure` once per
  process/isolate (the bridge's `identity()` fails closed otherwise). Restore with
  `reseed_relay`; leave a fork only via `node::follow_relay` (behind a dialog + unlock).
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
  the history it must follow from. **Unknown means stop** (rule 6): an unreadable move record
  (`MoveRecordUnreadable`, never "no move"; only a restore removes it), unreadable notices, or
  an arrived phone that can't read its new relay, write nowhere (`MoveUnconfirmed`; the way
  out is Cancel move or the 14-day expiry). **The mover is named by the move id**
  (`moves::move_id_for(mover, label)`); a move is on while the mover's own arrival stands.
  **A cancel is final and goes to both relays**; an arrival from a member whose cancel any
  relay shows never counts (relay retention > `MOVE_LIFETIME_SECS`, pinned by a test), and
  a cancelled phone never follows without a tap. **Before a switch the copy never takes
  new-relay entries** past it; a new-relay entry that conflicts with the old relay is
  `MoveConflict` (the switch refuses; writes stay on the old relay, never frozen). Following a switch voids the copy's entries after the point they part
  only if `relay_move::droppable` allows (intent only, nothing possibly signed lost), else `RelayForked`. A move state
  keeps the relay it left from (`MoveState.from`), so starting the next move before the
  app saved the last switch never sends the phone back to an older relay.
- **Relay membership check**: `reseed` lets the restorer pick members, so
  `node::check_relay_membership` compares the relay's list with the replayed log (`RelayMembership`).
  Only the member list is compared.
- **Relay hardening** (rule 7: verify and bound before the lock, charge before the work):
  signatures (requests, envelopes, entries, approvals, cancels) are checked **before** the
  DB mutex; under it only membership and bounded row work (no `COUNT(*)` walks: log length
  is `log_len`, quotas read `inbox_counts`). `log_append` verifies and charges **before**
  answering `Conflict`; only the creator writes entry 0. Reseed takes at most
  `RESEED_MAX_ENTRIES` per request (clients continue from `len`). Pages stop at
  `READ_BUDGET_BYTES` of stored items (`zafe_proto::relay::page_bytes`, at least one item);
  a client ends a log read only when `page_may_continue` says so. The client reads at most
  64 MiB per response and never follows redirects (`http_builder`). Caddy's `max_size` is
  `1MiB` (= `MAX_BODY_BYTES`; `1MB` is SI).
- **Relay limits/quotas** (`zafe_relay::{limits, quota}`): off in `Relay::new()` (tests), on in
  the binary. **Charge a key only after its signature verifies**, and only the key that
  asked (a relayed signed object charges its signer only when it changes something). Byte counters on `mailboxes`, `inbox_counts` and
  `log_counts` must change in the same transaction as every write/delete of
  `deliveries`/`log_entries`. **No one member may fill a vault for everyone**: fixed caps
  per (sender, recipient) pair, a sender at most half the vault's messages, an author at
  most half the log (`quota::author_log_cap`, appends only; reseed takes a signed history
  whole but counts it per author, so a move gives no fresh share). Only a pair's 507 names
  one recipient (`RECIPIENT_FULL`).
  Stored items are at most `MAX_ENTRY_BYTES` (< `MAX_BODY_BYTES`, so a reseed fits one).
  `db_bytes` (`ZAFE_RELAY_MAX_DB_MB`) is `max_page_count`; from `NEARLY_FULL_PERCENT`
  creations stop and mailboxes younger than `YOUNG_MAILBOX_DAYS` can't write; creations
  check room **before** the creation charge. Without a create token a mailbox earns `Quotas::young_bytes` a month
  (`Relay::allowance`; `restored_bytes` come on top) and an address, or a /48, has a daily budget for young ones
  (`charge_write`, after the quota checks, before the row): a new write path calls both. Past the budget a vault draws
  on `Limits::young_reserve_per_vault`, which no other vault on the address can use. A restore taken over goes on from
  the entries that match (`KeptLog`, `same_entries`, `cut_log`).
  Never put `ZAFE_RELAY_CREATE_TOKEN` under `environment` in Compose: an empty default there beats `secrets.env`.
  A test that work stays bounded counts database steps (`Relay::count_database_steps`), never time: load breaks a clock.
  IP limits need `into_make_service_with_connect_info`; IPv6 counts by /64 (one client owns 2^64 addresses).
  Clients read an inbox only through `RelayClient::inbox_pages` (40 pages at most, cursor must advance), and
  `exchange` refuses plain http except to this machine, whatever an invite, link or log entry names.
  New polling flows must stay under the
  hosted rate (300/min per key). No `--` comments in `SCHEMA` (breaks `DROP COLUMN`).
- **Pushes** (`zafe_relay::push`): at most one per **device token** (one FID serves all a
  phone's vaults) per `PUSH_WINDOW_SECS`, plus one trailing push at the window's end that is
  never dropped (`flush_pushes`, every 5 s in the binary); FCM sends go through a
  token-deduped queue, at most `fcm::MAX_IN_FLIGHT`. New write paths push through
  `relay.push(..)`, never `notifier.notify` directly.
- **Long polls** (`POST /v1/wait`): bump the per-mailbox watch **after commit and after dropping
  the DB mutex**; waiters subscribe before reading and never hold the mutex. Caps per key, per address (a /48 four times that) and in all. Unknown mailbox is
  403 here so 404 means "old relay". New write paths that should wake apps call
  `relay.waiters.signal(&mailbox)`.
- **Inbox ack** (`POST /v1/inbox/ack`): delete by cursor, never by range; clients always read from cursor 0.
- **Labels** (`docs/relay-move.md` §4.6): a relay mailbox id is a label; `mailboxes.vault_id`
  (from the first entry) must match every entry's `EntryHeader.mailbox` (appends and reseed).
  `/v1/log/append` only reaches label == vault id; labelled vaults use `/v1/log/append-labelled`
  (`RelayClient::append_log_to`). New routes answer 404 only for
  "unknown mailbox" (`UNKNOWN_MAILBOX`): a bare 404 is an old relay (`RelayTooOld`).
- **Vault ids vs labels in clients** (`node::VaultIds`): the vault id binds keys, safety words, the descriptor and `EntryHeader.mailbox`/`Chain`/log copy;
  the **label** addresses the relay (envelope `Header.mailbox`, every signed request, appends,
  inbox, membership check). New vaults get a random label ≠ vault id (`create_vault`, which
  refuses a relay without `/v1/info`); legacy vaults have label = vault id. Never pass
  `descriptor.vault_id` to a `RelayClient` method: use `material.label()` / `ids()`.
- **Per-vault relay** lives in `VaultMaterial.relay` (`VaultRelay { url, label,
  create_token }`; secure storage, CLI `vault.bin`, backups). A vault always names
  its relay; there is no app-wide fallback. The CLI always uses `--relay`. The create token reaches members only sealed (with the log key at setup) and in backups, never in invites; the creator's `setup_step`
  needs it on **every** call (it goes out once, with the log key).
- **Anchors**: a restore installs the backup's log copy (`node::install_log_copy`, verified)
  before the first relay load. Relay
  reachability per vault: `LogCache::relay_status` (`<vault>.status`, written by `load_state`
  and the bridge watch, at most once a minute while reachable).
- **Expiry** (`zafe_relay::expiry`, off in `Relay::new()`): every authenticated mailbox
  request calls `relay.touch` after its membership check (writes at most once a day), except
  leaving (`/v1/push/forget`) and readers. Deletion goes through `delete_mailbox`: add any new
  per-mailbox table there. `GET /v1/info` is JSON so fields can be added without a bump.
- **Create token** (`ZAFE_RELAY_CREATE_TOKEN`): header `zafe-create-token`, checked only in
  `charge_creation` (create, reseed's create branch), after the per-IP creation bucket.
- **Performance**: the bridge pools relay (`RelayClient::pooled`) and lightwalletd
  (`lightwalletd`) connections; CLI/tests use `RelayClient::new` (pools are per
  runtime). Run independent requests together (`tokio::join!`, wrapped in `Box::pin` in deep
  async fns or rustc hits its query depth limit).
- **No telemetry**, ever (`scripts/check-no-telemetry.sh`, CI): no analytics, crash-reporting or
  tracking SDK. Bugs go to the local scrubbed diagnostic log the user shares by hand. Log lines
  never include secrets.

## Desktop (Windows, Linux, macOS; plan and decisions: `docs/desktop.md`)

- **Not shipped**: desktop releases wait for the member app *and* the linked computer
  (user decision 2026-12-06). App ID `cash.zafe.Zafe` (`.Testnet`, `.Regtest`), picked from
  `ZAFE_NETWORK`: CMake decodes the dart-defines (`app/desktop/zafe_network.cmake`), macOS
  needs `app/desktop/macos-network.sh <net>` before building; Dart has `kDesktopAppId`.
- **Firebase never ships on desktop**: `app/desktop/use-desktop-deps.sh on` writes
  `pubspec_overrides.yaml` (gitignored) swapping in stubs (`app/desktop/stubs/`);
  `firebase_core`'s Windows CMake would otherwise download the C++ SDK. Run `off` before an
  Android build. Push registers on Android/iOS only.
- **Secrets on a computer** live in one sealed file (`desktop_store.rs`, `DESKTOP_SECRETS`
  1: Argon2id with the backup parameters + XChaCha20-Poly1305, `durable` writes), opened by
  a password at launch (`openSealedStore` in `main.dart`, before anything reads
  `ZafeSecureStore`); the key stays in memory until quit, the lock is a UI gate that
  re-checks the password. macOS too: its data-protection keychain needs a provisioned
  signature, which our ad-hoc build lacks. A desktop never runs gated actions
  without a password or OS auth (`PasswordAuthenticator`).
- **Linux file dialogs** (`linux_file_dialogs.dart`): the process is undumpable, and the
  desktop portal refuses a caller whose `/proc/<pid>/root` it can't open. `PortalClient` makes
  Zafe dumpable for each portal call only; a new portal user goes through it.
- **Windows setup carries the Visual C++ runtime** (`app/desktop/vc-runtime.sh`): every DLL of
  ours needs it, and PCs with Visual Studio hide its absence.
- **Elevated helper** (`zafe-install`): runs only from an admin-only
  path and writes nothing a user can write. Windows is a **per-machine install** (Program
  Files, folder page off, helper run only when `{app}` is under `{commonpf}`). Linux
  `.deb` keeps it in `/usr/lib/<pkg>/`. The AppImage has no elevated step.
- **Paths**: Windows state is in `%LOCALAPPDATA%\Zafe\<app id>` (`ZafePaths`), never
  Roaming AppData (it syncs between PCs).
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
  approve, send or unlock paths. **Every route a computer can open has its own computer
  layout** (`page(.., desk: true)`): `test/desk_layout_guard_test.dart` opens each one on
  Linux and fails on a route missing from its list or on `DeskSubPage`/`DeskLegacyPage`
  (the phone's content in a column, a fallback that must never show). Check a screen's
  empty, loading and error branches too: each needs a computer layout and a way out
  (`DeskNothingHere`, `DeskLoading` in `desk_group.dart`). Onboarding
  screens use `DeskSplit` (art left, 440 px panel). QR codes from an image or webcam
  decode in Rust (`app/rust/src/api/qr.rs`: `rqrr`, then `rxing` for the phone's dots),
  desktop targets only. The lock screen sits above the navigator: it brings its own
  `Overlay` for its text field.
  A pushed page keeps its own `FocusScope` below its shortcuts (`DeskPushedPage`): when a
  focused control is removed, focus falls back to the nearest scope, and one above the
  shortcuts leaves Esc and Ctrl+Enter dead.
  Visual checks: `tool/screens/desk_*_test.dart` (every state through the real router, 940
  to 1480 wide, both themes, 200% text; `DESK_OUT`, `DESK_ONLY`, `DESK_SIZES`,
  `DESK_THEMES`; run with `--dart-define=ZAFE_NETWORK=mainnet`) and `desktop_*_test.dart`
  (`DESKTOP_ONLY`, `DESKTOP_PREVIEW_OUT`). Both fail on overflow.
  Desktop routes are `DeskRoutePage` (fade + rise): `CupertinoPage` ignores
  `pageTransitionsTheme` and always slides. Large desktop art draws with
  `RenderingStrategy.raster` under `RasterScale` (`DeskRasterArt`, `WelcomeArt(raster:)`):
  Impeller has no picture cache, so vector art redrawn per frame made transitions lag.
  Desktop gradients go through `GradientFill` / `paintGradient` (`gradient_fill.dart`, pinned by
  a test), never `BoxDecoration(gradient:)`: Impeller's desktop shader multiplies pixels at 16
  bits on some drivers (llvmpipe: VMs, no GPU), so a wide gradient turned solid after ~60 px.
  Test desktop builds locally before pushing (Linux under WSLg: `docs/app-notes.md`).
- **Payment drafts** (`features/send/payment_drafts.dart`): one per stored vault, in memory only, never
  written to disk; the composer writes every change through (`_deskKeep`), since a sidebar click calls
  no handler. It leaves the store while a proposal is being made (coming back can't propose twice) and
  returns if that fails. A provider nobody watches is paused in Riverpod 3, its `ref.listen` too:
  `DesktopFrame` listens so a draft sent to the phone is dropped once proposed.
- **Something waits** (dot, lock screen): both read `VaultSummaries.anyWaitingHere`, the plain
  `summary.json` of each vault folder, so they work before the sealed store opens. Anything new that
  needs the person must reach `actionableCount`. For a linked vault pass `phoneOf` (its owner's key):
  its changes carry no action, so `features/link/on_the_phone.dart` derives the step. `VaultFacts.isLinked`
  picks the notice text. `flutter_local_notifications` on Windows can't cancel one toast of an
  unpackaged app (only `cancelAll`), and macOS shows none until `requestPermissions`.
- **Selectable text**: a page that shows an address, message or Tx ID wraps it in `DeskSelectable(addresses:)`
  (`DeskDocument` does): a plain `SelectionArea` copies the display spaces into the address. A page's bar note
  goes through `DeskBarRow` with `takesNote`, so it moves into the page at large text and must be seen there.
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
  Sounds ([docs/sounds.md](docs/sounds.md): six moments, nothing else): Linux plays the Android
  `.ogg` files (GStreamer); Windows and macOS builds copy the WAVs (`scripts/sounds/sounds.py`, Python 3).
- **Updates and releases** ([docs/desktop/release.md](docs/desktop/release.md)): tags
  `desktop-v*` / `desktop-mainnet-v*` make a **draft** release (a human publishes). The feed
  (`zafe_update`, re-exported by `zafe_core::update`) is checked against compiled-in
  `FEED_KEYS` (empty = updates off),
  the network, a never-lower sequence and each file's sha256; it never offers an equal or
  older version. Its fetch and downloads go through the Tor route (`Purpose::Update`). **Zafe
  never restarts itself**: it checks and downloads in the background (locked too), and only
  the person's click on **Relaunch to update** (`desk_update_line.dart`, Settings, the
  required dialog) applies it, because a relaunched Zafe waits at the password and warns
  nobody. One rule says when (`services/relaunch_guard.dart`): wrap new work that must not be
  cut short in `hold(..)`, add a new typed-in page to `_pagesThatHold`. Zafe is undumpable,
  so its `/proc/<pid>/exe` looks gone while it runs: wait on `/proc/<pid>/stat`. On Windows
  the elevated `zafe-install-update install-update`
  takes the setup **and the signed feed**, copies them into an admin-only
  `{app}\update\<random>`, and runs the setup only if the feed verifies there, is for the
  installed network (`{app}\zafe-release.txt`, written by the setup), names a newer version,
  hasn't expired and lists that setup's sha256 (never run a user-writable or unsigned-for setup
  elevated: the prompt names our helper). The setup's folders and `Path` come from Windows
  (`trust::windows_folders`), never from the caller's environment. It reopens Zafe with the shell's unelevated token
  only when that token is unelevated and the session user's. Release secrets live only in the `desktop-release`
  environment; the apt public key is committed (`app/desktop/zafe-archive-keyring.asc`).
- Build Linux in a container when the host lacks GTK headers; Windows and macOS build in CI
  (`desktop-build.yml`). No privacy cover on focus loss on desktop; idle lock instead
  (`lockWhenIdle`, at least 1 minute).

## Dependency gotchas

- `zafe-core` depends on `rusqlite` only for its `bundled` feature: Tor needs SQLite, Android has none to link,
  and Linux hides the gap by linking its own.
- Exact pins live in `Cargo.toml`. All librustzcash crates come from crates.io; move them together.
- Messaging crypto is the previous generation (`ed25519-dalek` 2, `hpke` 0.12,
  `chacha20poly1305` 0.10). Newer ones need `sha2` 0.11, which used to clash with `bip32`;
  `bip32` 0.6 is on 0.11 now, so the upgrade is open (tracker, Tech debt).
- `rusqlite` uses `bundled`. The relay DB is unencrypted on purpose (public data only).
- `[profile.dev.package."*"] opt-level = 3` (Halo 2 is unusable unoptimized).
- **TLS**: rustls + **ring** + **webpki-roots** everywhere; keep only one rustls provider.
  `tonic::Channel::from_shared("https://…")` does **not** enable TLS (`lightwalletd` sets
  `ClientTlsConfig`). Bundled roots don't see CA distrust: bump `webpki-roots` when a CA is pulled.
- **Tor** (`zafe_core::tor`, arti via `zcash_client_backend`): **fail-closed** process-wide
  policy; once `tor::request()` runs nothing connects directly. Choke points:
  the `lightwalletd` connector and `RelayClient::exchange`; route every new network path through them.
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
- Compose's `environment:` beats `env_file`: a setting people may change is `${NAME:-default}` there and is set
  in `.env`; `secrets.env` only reaches settings `compose.yml` doesn't name.
- **Two hosted servers on one VPS** ([docs/two-servers.md](docs/two-servers.md)): the old one (`infra/relay/vps`,
  `relay.zafe.cash`, relay API 2) deploys only from the branch `old-vaults`; the new one (`infra/relay/bonsai`,
  the name in `bonsai/name.txt`, relay API 3) from `main`. **Never put this branch's relay on the old
  database**: the change is one way. Separate images, Compose projects, users, secrets and disks; each deploy
  refuses the other's image by `/v1/info`. They share only Caddy, which the old project owns: service names
  on its networks must differ between the two, or Docker's DNS mixes them up. **Never deploy by
  hand**: testnet on push, mainnet by workflow (soaked digest, reviewer). CI sends the new server a digest
  and secrets only; its files change by the owner running `bonsai/bootstrap.sh`. Proof:
  `scripts/two-servers-e2e.sh`. **`docker image prune -a` in the deploy scripts is machine-wide**: never run
  them on a dev machine without removing it.
  DNS must stay **DNS only** in Cloudflare. Publish no Docker port but Caddy's (bypasses ufw).
  Compose variables need defaults. Details: `infra/relay/README.md`.
- **Site** (`zafe.cash`, `testnet.zafe.cash`, www redirect): Cloudflare Workers static
  assets (`infra/site/wrangler.jsonc`, `www/`), deployed by `site.yml`; static requests are
  free, only `run_worker_first` paths run code. Keep Email Address Obfuscation, Rocket
  Loader and Bot Fight Mode off in the zone (they inject scripts the CSP blocks).
- **Promote the relay before an app that needs it ships** (e.g. FCM FIDs, `PushPlatform::FcmFid`).
- Public lightwalletd: testnet `https://testnet.zec.rocks:443`, mainnet `https://zec.rocks:443`.

## Regtest (infra/regtest)

- Regtest blocks carry times from 2011: the CLI takes the tip's time as the clock there, so the stale-tip
  check is only tested in `tests/pay.rs`.
- Regtest is `ths` (thus-spoke-zakura), pinned `THS_VERSION` in `up.sh` (0.5.1: native
  runtime by default, no Docker; NU5..NU7 at height 1, no NU8); keep it on the latest
  release. Install:
  `curl --proto '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/zcashlabs/thus-spoke-zakura/main/install.sh | THS_VERSION=0.5.1 sh`;
  from 0.4.x, `THS_SKIP_IMAGE_PULL=1 ths update 0.5.1` (else it pulls Docker images).
- `up.sh` runs ths under `setsid nohup` (pid + log in `~/.cache/zafe-regtest/`). Ports: RPC 18232, lightwalletd 9067, +
  offset (multiple of 10). `down.sh` stops it. Unused until the new vault's end-to-end test, which needs
  NU8 (`feat/nu8` in `~/zcash/thus-spoke-zakura`).
- Fund with `fund.sh <ua> [notes]` (5 ZEC each, + 12 blocks); one note per concurrently open
  proposal. Mine with `ths --name <name> mine N`. With ztreamer (ths after 0.5.1) keep N
  under 1,000: a larger batch jams its index for good ("canonical head source is stale"). Every start is a fresh chain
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
  the typed error); `scripts/check_bridge_errors.py`, CI). Streams report failures as events, not `Err`.
- New in-vault routes go in the `inVault` list in `app.dart`'s redirect. Switch tabs with
  `context.go`, never `push`.
- **One gate deletes keys** (`KeyChanges.remove`, `zafe_secure_store.dart`): the caller passes what the
  person was told (`ToldOfKey`), and inside the store's one queue it is compared with what is stored; a
  vault that got further, another key, a failed save or an unreadable store deletes nothing. Every key
  write runs in `ZafeSecureStore.change`. `resetOnError` stays off (the plugin wipes keys on a read error).
  The plugin is a **patched copy** (`app/third_party`): a missing Keystore key never makes a new pair over
  stored data (`scripts/keystore-test.sh`).
- Secure storage only through `ZafeSecureStore` (`_PatientStorage`): plugin calls can hang on
  Android while a background engine uses it. Endpoints only via `endpointsProvider` /
  `ZafeEndpoints.fromPrefs` (after `prefs.reload()`), never the build consts.
- **The UI and docs say spending limit**, never policy or looser/stricter; code, routes, spec and the docs
  slug `spending-policy` keep the old word.
- **Relays in Dart**: the UI says **server** (relay only in help and docs). There is no
  app-wide relay setting: a new vault's server is picked in Create > More options, and
  `endpointsProvider.relayUrl` is only that default. Show a vault's relay from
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
- **State kept for the run watches `VaultState.vaultKey`, never `activeId`** (a change of
  signers keeps the app's vault id but makes a new vault: address, balance, payments, limit).
  After each `await`, drop the answer if the key changed and ask again. A `FutureProvider`
  keeps its earlier `.value` through loading and errors: make the key a family argument
  (`policyProvider`) or hold the state yourself (`vaultAddressProvider`).
  Tests: `test/vault_switch_test.dart`, `test/vault_address_test.dart`.
- **No block explorer links** (privacy): opening a txid outside the app ties the user's IP
  to the payment and skips Tor. Chain facts come through the bridge (`tx_chain_facts`); Tx ID copies. **Receipts** (`features/receipt`, shared as PNG +
  text) carry only the payment's own facts: never the vault name, members or balance.
- **Notifications** (`notifications/notices.dart`, pure; table: `ui3/DESIGN.md` 5.8): a new event is a
  step of an item there, with a test, never a `show` call elsewhere. Phones post only `Notice.locked`: no
  amount, payee, person or vault. Seen means in view and unlocked (`seen.dart`).
- **Notifications on a computer** (`DesktopWindow.check`, every 2 min): the open vault is skipped only while the
  person looks at it (lifecycle `resumed`, window focused, unlocked: `isLookingProvider`); while Zafe is locked
  the text is the phone's lock-screen one.
- **Due payments go out from any sync**; the 15-minute check is the only timer, no alarm (`spec.md`,
  "Sending when the delay ends"). Keep the vault's first read, which syncs, ahead of everything else.
- Gated actions call `confirmUnlock` first; background checks act only on approvals already given.
- **Member names are claims** (`SignerNames`): a name a member gave itself always shows
  with its short key (`memberLabel`), a label this phone gave shows alone; never
  ellipsize text that holds a member label (the key must stay in view). Rust
  `plain_name` limits shown claims to letters, digits, single spaces and `- ' ’ &`, and drops one with a hidden
  letter (`message::is_hidden`; U+3164 counts as a letter). Entry refuses those too (`hides_nothing`); **replay
  doesn't** (`valid_name`), or members would disagree.
- **Vault payment, Home and policy screens** (phone; design and the field behind every
  line: `ui3/DESIGN.md`): a payment's title, next line and buttons come only from
  `features/payments/payment_page_model.dart` (pure, one test per stage), Home's sections
  from `features/home/home_model.dart`, policy words from `features/policy/policy_words.dart`.
  A height becomes a day only through `ChainClock` (`kBlockSeconds`, the one constant);
  screens read `chainClockProvider`, tests set `nowProvider`. Core's refusal text
  (`ReviewInfo.problem`) is never shown on the phone. Cancel confirms use
  `showCancelConfirm` (both buttons stay in view at 2.0 text), not `AppConfirm`.
  `flutter test tool/screens/vault_screens_test.dart` renders the real screens
  (`VAULT_SHOTS_OUT`, `VAULT_SHOTS_ONLY`) and fails on overflow; widget tests of these
  screens need a tall surface (the test font is wide, so lists build fewer rows).
- **Signer change screens** (phone; `ui3/DESIGN.md` §5.6, what is still missing:
  `ui3/CORE-NEEDS.md`): every fact is the bridge's. `MemberChangeInfo.action` names the one
  next step and `features/signers/change_model.dart` only words it; what is in the way is
  `blockers` (and `preview_member_change` on the plan screen), never an error's text; the
  wait is `wait_secs`; the switch shows only with `can_follow`. A new signer's vault is not
  shown as working until `seat_in_effect` or `join_room_says.is_done` (`seatProvider`, asked
  only for a vault joined by a change invite: `is_in_effect` is true for ordinary vaults and
  false for a change that moved no coin). **Build fixtures from the `action` match in
  `overview.rs`**: the signer who leaves is asked to compare and approve like the others
  (`Left` only after the move); lapsed and called off are still actionable. Safety words are
  per pair, so the newcomer's screen lists every signer's pair, and `join_step` is called
  again after the vault formed so late signers can compare. Only the proposer can dismiss a
  stranger, and only before the change is formed. Stayers keep their store id and swap
  material (`replaceMaterial`); the newcomer is a new stored vault. The backed-up read goes
  through `MemberChangeActions.backedUp` so the backup step can be tested.
- UX rules (user): minimal text, exact values, no toasts (`ActionButton` + `appNoticesProvider`),
  no dead ends; check 360x640 at 1.0 and 2.0 text scale and both proposer and approver flows.
- **Seen before commit** (phone and computer): on a page whose tap commits money or signers
  (`ZafeScreen(commits: true)`, `ActionButton(afterSeen: true)`), wrap what must be weighed
  (warning, amount, address, each payee, the whole message, stuck money) in `MustSee`; `AlertCard`,
  `PayeeChip`, `PaymentHero`, `PaymentMessage` and `RecipientsCard` already are. Something taller than
  the screen counts once every part was shown, not only its ends. Until all of it was on screen the button reads
  **See the rest** and only scrolls (`seen_gate.dart`); a second way to approve (**Approve and leave
  … behind**) stays off the bar until then (`SeenGate.allSeenIn`, `DeskOnceSeen`), and how to object is a
  card in the page (`SayNoStrip`), never a note in the bar. `MustSee.what` carries the value: a new
  value must be seen again. Pages there build eagerly: a lazy list hides what it hasn't built.
- **Expired comes only from the stage** (`ProposalStage.expired`). A payment past its height by the clock alone is
  "Can't tell yet" (`pastExpiry`), without Propose again: it may have gone out. `Balance.height` is the chain's
  height, never how far the vault was read (`ChainClockInfo.readToHeight`, `readingWordsProvider`).
- `pubspec.yaml` has a single `flutter:` key; font names match it exactly.
- Android themes keep `android:defaultFocusHighlightEnabled=false`: the FlutterView is
  focusable, so after any key press (keyboard, D-pad, `adb input`) Android leaves touch mode
  and veils the whole app in 12% white (`res/values*/styles.xml`).
- Local release builds use `--build-number=1`: a higher code than CI's (4100 + run) blocks
  every later release on that phone (Android refuses downgrades; only uninstalling helps).
- `shared_preferences_android` pinned to 2.4.23 (2.5 breaks minified release builds).
  Release APKs: always `--split-per-abi` with one `--target-platform`.
- Testnet builds are a separate Android app (`cash.zafe.app.testnet`); the harness and adb
  commands use `cash.zafe.app`. Reset test devices with `adb shell pm clear cash.zafe.app`.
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

- **FROST is gone** here (2026-12-22). Upstream deprecated it (zcash/pqzcash#49) and Zafe removed it. The old
  code is in the tag `mainnet-v0.1.31`, and old vaults open in the old app (branch `old-vaults`). Don't bring back DKG, nonces, signing
  rounds, one-tap pools or seat repair.
- **Two apps, two lines** ([docs/two-servers.md](docs/two-servers.md), [docs/releasing.md](docs/releasing.md)):
  this app is `cash.zafe.app` ("Zafe"); the released FROST app is `xyz.zafe.zafe`, built from `old-vaults`.
  They share no key, storage, server, tag, signing key or link. **The old app owns `zafe://`,
  `zafe-testnet://` and `https://<host>/join` and `/move` for good; this one owns `cash.zafe.app://`,
  `/invite` and `/move-server`.** Two apps verified for one path make Android open the last one installed, silently, so never
  claim a path of the other (`test/android_manifest_test.dart`). Old invites, seat codes and backups get one
  sentence (`core/storage/old_vault.dart`); this app never reads old formats. The old app links to
  `/docs/old-vaults`: that page has to serve both.
- **Bonsai multisig** (ZIP 48 rev 1, draft): the released crates have the policy, its PCZT check, signing
  and finalizing. The audit is open. ZIP 48's policy encoding and identifier (zips#1590, merged 2026-12-22) are
  ours, in `zafe-bonsai/src/vault.rs`: drop them once a `zcash_keys` release has `PqWalletPolicy::identifier`
  (librustzcash#3777, merged) and `PolicyExport` (#3852, open); `check_bonsai_vectors.py` must still pass.
- **The policy identifier covers no keys**: never look a vault up, compare or sign by it alone. What binds
  the keys is `VaultDescriptor.commitment` and the descriptor's hash (every `KeyRecord`, keys ahead too).

- **NU7**: active on testnet since 4,465,026 (branch id `0x77190AD9`); mainnet at
  3,543,405.
- **NU8**: live on testnet since 4,726,000; mainnet at 3,685,000 (~2026-12-17), branch id
  `0x42E13092` (ZIP 280); heights come from `zcash_protocol`.
  Payments from the new vaults are v7 (ZIP 248). Since ZIP 2009 the ZIP 317 fee is
  1,000 zat per action (mainnet 3,590,000, testnet 4,465,026, regtest at NU7).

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
