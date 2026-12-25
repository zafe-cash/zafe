# Zafe tracker

What's left, what's deferred, and ideas worth keeping. Read it at the start of a task and
update it in the same change when you finish, defer or find something. `§` refers to
`spec.md`.

- Open items say exactly what is left. Done items are one line: what, when, where the
  details live. Never delete a done item: shorten it.
- Each fact lives in one item; link to it instead of repeating it.
- Legend: `[ ]` open · `[x]` done · **(you)** needs the user · *(idea)* not decided ·
  *(check)* not verified, look before relying on it.

Last updated: 2026-11-16.

## Now: relay moves (merged 2026-10-27)

`relay-client` was merged into `main` on 2026-10-27 (`9724b0c`): the testnet relay
(`RELAY_DB` 4, `/v1/info`) and the site are deployed. Details: `docs/relay-move.md` §7.

Ship order (relays decode envelope kinds, so an old relay rejects move messages):
- [x] Merge `relay-client` into `main` (2026-10-27). Testnet relay and site deployed.
- [ ] **The live docs are ahead of the app**: zafe.cash/docs shows the Server screen,
      server moves and the new Settings, which 0.1.22 doesn't have. Release the app soon.
- [x] Mainnet relay promoted 2026-10-27 00:00 UTC (digest `sha256:82be41cd…`,
      `min_soak_hours` 2 at the user's request instead of 24; testnet had run it 2 h 45 min).
      `RELAY_DB` 3 -> 4 ran: `/v1/info` answers, an existing mainnet vault still loads.
- [x] `v0.1.24` testnet dry run passed on a phone (Android 16), 2026-10-27: in-place update,
      create 2-of-2 with a CLI member, safety words, backup, wipe + restore, receive 1 TAZ,
      propose 0.1 TAZ with a memo, CLI verifies and approves, Send now, mined (txid
      `f966e885…`). 0.1.23 had failed it: one key press veiled the app in grey (fixed).
- [x] `v0.1.26` (`65c1211`; 0.1.24 + menus that stay on screen and close on Back, restore
      Paste, clipboard countdown) checked on the phone 2026-10-27: in-place update, menu at
      1x/2x, Back, empty-clipboard Paste, countdown, a 0.01 TAZ send (txid `72d989da…`).
- [x] `mainnet-v0.1.26` on `65c1211` (2026-10-27; 0.1.24 and 0.1.25 stay testnet only):
      APK published, Play internal, promoted to production (code 3007, essential, 100%),
      sent for review.
- [x] `mainnet-v0.1.28` on `9abf6b2` (2026-11-10; testnet 0.1.27 and 0.1.28): the "New vault"
      back fix. APK published, Play internal, promoted to production (code 3008, optional,
      100%), in review. Managed publishing is off, so it goes live once Google approves it.
- [x] Restore: **Paste** says when the clipboard is empty or holds something that isn't a
      backup (and never pastes that into the field); it used to do nothing (2026-10-27).
- [x] Backup **Copy as text** and **Copy words** show "On the clipboard for 42 s", then "No
      longer on the clipboard" (`ClipboardCountdown`, 2026-10-27).
- [x] Menus (`AppMenu`) place themselves: hang from the anchor's trailing edge, inside 16 px
      margins on any screen and text size (MenuAnchor ran past the margin, or off a small
      phone at 2x). Manage vaults' ⋯ no longer repeats "How it's protected" (2026-10-27).
- [ ] *(upstream)* The Valar testnet faucet pays nobody since 2026-10-23 ("the wallet
      cannot pay this address" for t- and shielded addresses):
      https://github.com/valargroup/valar-testnet-faucet/issues/5. Testnet release notes and
      releasing.md now point at Fauzec (https://fauzec.com/, 1 TAZ per address per day).

Done on the branch:
- [x] Relay: labelled mailboxes, `GET /v1/info`, `/v1/push/forget`, mailbox expiry,
      create token, `RELAY_DB` 4 (2026-10-25).
- [x] Client foundations (phase 2a): per-vault relay in `VaultMaterial` 2, random labels,
      `INVITE` 3, `BACKUP` 3 with the log copy, `REPAIR` 3 anchors, seat links (2026-10-25).
- [x] App (phase 2b): server picker, per-vault server, create token, outage status, seat
      links (2026-10-25; `docs/app-notes.md`).
- [x] Moving a vault (phase 3): `VaultMoved` (`VAULT_EVENT` 10, gated), sealed arrivals,
      notices and cancels, CLI `move`/`follow`, app screens; tests `tests/relay_move.rs` (16),
      `scripts/move-e2e.sh` (2026-10-25).
- [x] Emulator end to end, the app as member A with harness members B and C on six relays:
      setup, follow, move, payments across switches, restore onto the moved relay, seat
      recovery by link, create on a picked relay. Four bugs fixed (2026-10-26; `e1def69`,
      `53e7e54`).
- [x] UX rework: "server" in the UI; one Server screen per vault with Move and a waiting
      room (Nudge per member); moves arrive as Needs you cards; a Status screen that
      suggests a listed server after 6 h down; Settings first level (Privacy, Security, the
      vault, This phone, App); full screens instead of stacked sheets; `AppMenu`,
      `showAppConfirm`; Home pull to refresh (2026-10-27; `ee60bab`).
- [x] Plain balance and payment cards; sync status green when synced, orange on failure,
      purple for Tor (2026-10-27; `c4130d5`).
- [x] Theme pair lint `scripts/check_theme_pairs.py`, CI job `theme-pairs` (2026-10-27).
- [x] Six-size type scale with tabular amounts; `scripts/check_typography.py`, CI job
      `typography`; rules in `docs/brand.md` "Type" (2026-10-27).
- [x] Site docs: 17 pages under `/docs` (`infra/site/src/docs/pages.ts`), including
      `/docs/run-a-server`; `/relay` redirects there for good; one nav (Docs, Security |
      mark | Support, Get Zafe); `scripts/check_docs_sync.py` and
      `scripts/check_docs_links.py` in CI (2026-10-27; `docs/site.md`).

Open from moves:
- [x] Leaving a fork after a move: following voids the copy's old-relay entries after the
      point the histories part when they are intent only (security review 2026-11, batch 5).
- [ ] A fork after a move that holds evidence (shares, seat moves) still ends in
      `RelayForked`, and no screen offers `node::follow_relay` for the new relay.
- [ ] The mover's waiting room updates only on the next vault refresh (up to a minute in
      the emulator run): refresh it when an arrival lands.
- [ ] Site page `zafe.cash/move` (opens the app with the fragment; explains a move to
      someone without Zafe), plus verified App Links and Universal Links for `/move`.
      Today the link opens the app through an unverified intent filter.
- [ ] A second listed server per network (a standby relay at another provider, with a
      restore drill; `docs/relay-move.md` §5). With one preset per network in
      `relay_presets.dart`, the Status screen's 6-hour move suggestion
      (`suggestedServer`) never finds another server, so it never shows.
- [x] A recovered seat without a pool (seen 2026-10-26: C one-tap, B2 interactive, no
      round possible): from `VAULT_EVENT` 12 C approves again with commitments (**Approve
      again**; CLI `zafe approve`), shares kept (security review batch 3, 2026-11-14).
- Known limit: after a switch a phone stops reading the old relay's notices, so only
  stragglers and followers detect `TwoMoves` (`docs/relay-move.md` §9).

## Mainnet and releases

State on 2026-10-27: mainnet beta on Google Play (live since 2026-10-16) and as GitHub
APKs (newest `mainnet-v0.1.22`, 2026-10-22); `relay.zafe.cash` last promoted 2026-10-22;
no external audit yet.

- [ ] **(you)** External security audit (`docs/audit-scope.md`); record the audited
      commit here. It is the last mainnet gate; the beta label stays until then.
- [ ] Post-quantum `sk` transport (zips#895; spec §7.6). Built 2026-11-20: a hybrid
      ML-KEM-768 layer under the X25519 envelope for setup contributions (`DKG_ROUND1` 4)
      and recovery sigmas (`REPAIR` 4).
      - Recovery keys travel on the relay's `/v1/seat-check/pq` (`RELAY_DB` 8).
      - The gate: the recovering phone commits only to co-signers that published a key,
        and retries name only helpers that have one.
      - To finish:
        - promote the relay before the app ships (older relays answer 404, and recovery
          says "update the server");
        - an independent audit.
      - What stays open: vaults set up or recovered with 0.1.29 or earlier stay exposed
        (`sk` is fixed). An older app that writes a retry naming older helpers can still
        send classically. The FROST shares and the setup log key stay classical (§7.6
        item 6).
      - Retention: `respond` acks the setup envelopes after keygen, so the relay doesn't
        keep them the full 30 days.
- [ ] **NU8 port** (found 2026-12-15). NU8 is live on testnet since 4,726,000 (2026-12-11)
      and activates on mainnet at 3,685,000, about 2026-12-17 03:20 UTC (ZIP 280, branch id
      `0x42E13092`). Shipped builds pin `zcash_protocol` 0.11.0-pre.0, which has no `Nu8`.
      They keep syncing, but they can't propose or send ("update required" from
      `check_branch`; nodes refuse NU7-branch txs). `parse_mempool_tx` can't read post-NU8
      txs (the v6 header carries the new branch id), so pending receipts and mempool alerts
      wait for a block. Testnet sends are blocked now.
      - Ported 2026-12-16: every librustzcash crate patched to `main`
        `50f1b71`, `orchard` 0.17, expiry cut before any known upgrade, fee from
        `wallet::marginal_fee`, deferred anchor refused, history fees read from the PCZT,
        app `minimumFeeZat` 1,000, site copy for NU8 (names 0.1.31). 0.1.31 also brings
        the sync percentage, chain facts on sent payments, Share receipt, and drops the
        zecblock link. Phone run 2026-12-21 on testnet (new vault "Dry run 0.1.31": the
        phone joined, co-signers B and C in `~/.cache/zafe-dry131`): faucet receipt seen
        pending then mined, a 2-of-3 send mined (block 4768905), block facts and Share
        receipt on both. `mainnet-v0.1.31` tagged on `6ce59a3`. To do: swap the patch for
        crates.io releases when they exist.
      - 2026-12-18: the testnet phone on 0.1.30 shows "Storage problem":
        `TruncateCommitmentTree { pool: Sapling, height: 4727808, error: CheckpointPruned }`.
        Not a parse error (0.1.30 synced a fresh wallet through NU8 fine): the wallet scanned a
        chain that its Zcash server later dropped (likely a server still on the pre-NU8 rules,
        1,808 blocks past activation), and `sync::run` can only rewind inside the 100 kept
        checkpoints, so every sync failed. Fixed for 0.1.31: servers on a finished branch are
        refused, deeper rewinds use the server's tree state, a fork below the birthday rebuilds
        the wallet. Vizor, the Android SDK and Zodl would wedge the same way (Zodl offers a
        manual Resync).
      - Blocked upstream: `zcash_protocol` 0.12, `zcash_primitives` 0.32, `orchard` 0.17,
        `zcash_keys` 0.18 and `zcash_address` 0.15 shipped 2026-12-14. `pczt`,
        `zcash_client_backend` and `zcash_client_sqlite` have no NU8 release or pre-release
        (0.25.0 needs `zcash_protocol` ^0.11). librustzcash `main` already builds them on
        the new crates, with version numbers not yet bumped. Either wait, or pin the family
        to one librustzcash rev.
      - Port: `LocalNetwork::new` (fields are private now); drop `MAINNET_NU7_HEIGHT`;
        `proposal_expiry` cuts before the next upgrade, not only NU7; the orchard 0.17 PCZT
        anchor is an `Option` (refuse a deferred anchor, with a test); stay on v6 (the
        builder default at NU8); tx read and sighash API changes in `tx.rs`, `mempool.rs`.
      - Fee: in 0.32 `StandardFeeRule::Zip317` charges 1,000 zat per action from mainnet
        3,590,000 and testnet 4,465,026 (ZIP 2009). `verify.rs` (`ZIP317_MARGINAL_FEE`
        and the dust count) and `history.rs` require exactly 5,000, so after the bump every
        proposal fails until they use `zip317::marginal_fee(params, height)`. It's a local
        check, not replay: a vault on mixed versions stalls, never diverges. Decided
        2026-12-15: 1,000 per action, from `marginal_fee`.
      - Regtest: ths 0.5.0 stops at NU7, so NU8 can only be tested on testnet.
      - Zcash Labs wallet guidance (2026-12-06,
        https://x.com/ZcashLabs/status/2129655462580896142). Phase 1: ship `BranchId::Nu8`
        and keep v6 sends. Phase 2, after the specs freeze: v7, PQ transparent receivers
        (typecode 0x04). The post's runtime height quorum over several lightwalletd servers
        is moot now that the height is compiled into `zcash_protocol` 0.12.
      - A proposal made on NU7 and not mined by activation can never mine; its notes stay
        held until expiry plus margin.
- [ ] NU7 activates on mainnet at block 3,543,405 (about 2026-11-05). Watch the first
      vault sends after it. Releases from 0.1.18 support it (`/docs/updates`).
- [ ] *(check)* Record the Play update test 0.1.16 → 0.1.21 planned on 2026-10-22.
- [ ] *(check)* See a real "needs your approval" push on mainnet.
- [ ] Restore the mainnet relay DB from R2 on another machine and open it. The
      2026-10-12 restore ran on the VPS only, and the image has no `sqlite3`.
- [ ] A separate host for mainnet (testnet and mainnet share one VPS).
- [ ] **(you)** Delete the local relay key copies in `~/.config/zafe/relay-keys`
      (`shred -u`).
- [ ] **(you)** *(check)* Back up the upload key and its password in a password manager.
- [ ] Testnet invite page: "Open in Zafe" still opens `zafe://`, which both apps claim.
      Testnet builds have read `zafe-testnet://` since at least `v0.1.17` (2026-10-16), so
      this can ship: in `JoinPage.astro` add `data-scheme={testnet ? 'zafe-testnet' :
      'zafe'}` to `<a id="open">`, and in `public/assets/join.js` build the link from that
      attribute instead of `'zafe://join?invite='`.
- [ ] Built-in Kotlin, once `firebase_core` and `workmanager_android` stop applying KGP.
- [ ] **(you)** Post the preview (Zypherpunk Discord) and a second post.

Done:
- [x] NU7 port (found 2026-10-12, finished 2026-10-21): librustzcash NU7 pre-release
      line, `MAINNET_NU7_HEIGHT` set by us, a propose-time branch check, expiry cut before
      the upgrade; testnet send verified on a phone 2026-10-13; `mainnet-v0.1.21`
      (essential) promoted to Play production 2026-10-21; heads-up in the site FAQ and
      release notes. AGENTS.md "Upstream status".
- [x] Mainnet relay (2026-10-12): `relay.zafe.cash`, Litestream to an EU R2 bucket,
      `relay-mainnet` environment with a reviewer, separate deploy users and keys; FCM key
      added 2026-10-12; installation-ID pushes (`FcmFid`) promoted 2026-10-22 (the last
      testnet deploy before it was `57876ab`). `infra/relay/README.md` "Mainnet".
- [x] Mainnet dry runs with real funds (2026-10-12): CLI co-signer, then two phones;
      backup, remove, restore; the `PoolReset` fix shipped as `mainnet-v0.1.2`. Not
      covered: a 3-of-5 vault, sending through Tor on mainnet, iOS.
- [x] Seat move and share repair on a phone (testnet, 2026-10-16/17), the phone as helper
      and as the new device. A repaired share signed in the emulator run (2026-10-26),
      not yet on a phone.
- [x] Release pipeline: `release.yml` (testnet `v*`), `release-mainnet.yml` (`mainnet-v*`:
      APK and Play internal AAB), `play-promote.yml` (production; the update priority
      comes from `docs/releases/<version>.md`). `docs/releasing.md`.
- [x] Google Play listing live (2026-10-16); `zafe.cash/.well-known/assetlinks.json`
      lists two certificates per package (checked 2026-10-27).
- [x] Testnet app `xyz.zafe.zafe.testnet` with invite links on `testnet.zafe.cash`
      (serves `assetlinks.json`, checked 2026-10-27).
- [x] Flutter 3.47.7, AGP 9.1.1, FCM installation IDs, edge-to-edge, large screens and
      foldables (merged 2026-10-22, shipped in 0.1.22). Seen on Android 14/15 and Pixel
      Fold emulators; not on a real Android 14 phone or Fold/Flip hardware.
- [x] First-sync stall on phones (2026-10-12): the wallet key is derived from the identity
      seeds, not read from secure storage; the sync animation runs at about 16 updates/s
      (0.1.8-0.1.10).
- [x] Cancel a vault setup (2026-10-12): the creator deletes the mailbox; joiners leave.
- [x] Mainnet beta: a "beta" label, no vault or fund cap (decided 2026-10-07).

- [ ] **(you)** Money out of the old vaults: release 0.1.33 now
      ([old-vaults-plan.md](old-vaults-plan.md); branch `old-vault-notice`, 2026-12-25). Home card and
      page while a vault holds money (hidden for a week at most), a notification per vault that repeats
      monthly while money stays, **Send all** (`VaultWallet::largest_payment`, at most 50 received
      payments at a time), create and join stopped (`kNewVaults`), a way out of an unfinished setup. Restore, Send all
      and an emptied vault ran on the emulator (2026-12-25). All six app flows passed
      on the emulator with the release code (`b9ea535d`, 2026-12-25). A date from upstream goes in `kOldVaultsEnd` (`old_vault_words.dart`).
- [x] A payment proposed while the last one was being mined was refused as a double spend (found in
      0.1.32's testnet dry run, 2026-12-25; `tests/send_all_e2e.rs`). 0.1.32 stays a testnet tag;
      mainnet gets 0.1.33. A missing payment counts as dropped only when the server's height is the
      wallet's scanned tip before and after the mempool read (`ChainView.settled`).
- [ ] The site's hero loops, showcase and social image still present Zafe as a wallet to start with;
      the home and download pages' words don't any more (2026-12-25).

## App

- [ ] **Faster sync** (2026-12-21; not in 0.1.33): `sync::run` waits on every request in turn:
      three subtree-root RPCs per pass, then per 1,000-block batch `GetBlockRange`, then
      `GetTreeState`, then the scan. Measured on a PC: fetch 0.5-0.95 s per batch vs scan
      0.04-0.15 s; a pass with one new block 1.5-2.7 s; about 10 s per pass on the phone.
      Zodl's SDK runs its own loop on the same crates (one batch downloaded ahead, tree
      state with the blocks, roots once per session); Vizor goes further on forked crates.
      Plan: our own loop on public steps, keeping the deep-rewind recovery; measure on
      testnet and mainnet and on the phone.
- [ ] **Receipt share text** (user, 2026-12-21): the text beside the image is one short
      "try Zafe" line with the zafe.cash link, not the payment details (the image has them;
      the text also printed "taz" in lower case).

- [ ] Android Back with the keyboard open pops a pushed screen (seen on Send and the server
      list over adb). Check with a real gesture before changing anything.
- [x] Replace lost phone (1080x1920): "Their new phone shows these words" isn't under the
      **Approve move** bar (`ZafeScreen` pins it below the list, measured 2026-11-16); the
      row is below the fold and toggles once scrolled into view. Not a bug.
- [x] A sweep (**Make it unsendable**) read "0.00 TAZ": the request shows its checked change
      (the amount it moves back), nothing until checked (security review batch 6).
- [ ] Proposals refresh takes 6-11 s over Tor (pool top-up and log read are sequential
      round trips): batch or parallelise the relay requests.
- [ ] The vault's approval window isn't shown anywhere after creation.
- [ ] Zcash server failover: switch back to the chosen server when it recovers; fail over
      in background checks too (`docs/app-notes.md` "Zcash server list").
- [ ] Background checks don't watch the mempool (only the foreground does).
- [ ] A member whose phone lost its pool nonces approves interactively; show that their
      approval still needs a signing round.
- [ ] Rename a vault: carry the local name in backups. A vault-wide name needs a signed
      event and a `VAULT_EVENT` bump *(idea)*.
- [ ] Batch payments: edit a recipient in place (today: remove and re-add).
- [ ] "Check my backup" later (type the passphrase again).
- [ ] Import a vault as view-only (auditor mode from a UFVK).
- [ ] Address book via `ADDRESS_BOOK` proposals (t approvals, no FROST); warn on unknown
      recipients (§11.2).
- [ ] Rules via `RULES` proposals: per-transaction and per-period limits, allowlist-only,
      extra approvals for large payments; apps enforce them before voting and signing
      (§11.1).
- [ ] Transparent and TEX recipients with a warning (the spec allows them; `verify` is
      Ironwood-only).
- [ ] Onboarding P2: guided test payment, one-time tips and a help hub, a practice vault
      (test with users first). The notification primer isn't on the Signers tab yet
      (`docs/onboarding.md`).
- [ ] The unlock gate is UI only: key material isn't bound to user authentication.
      Binding it (Keystore `setUserAuthenticationRequired`, Keychain `.userPresence`)
      conflicts with background round-2 signing (V8).
- [ ] Wallet DB key: derived from the identity seeds, which sit in the same secure storage
      as the vault material, so SQLCipher protects against file copies, not against
      someone who can read the Keystore.
- [ ] Low-end device benchmark (V7: a Cortex-A55-class phone).
- [ ] Play in-app update from the production track, end to end (checked on the internal
      track only).
- [ ] The Nothing launcher files Zafe under "Other" (`appCategory` has no finance value);
      it may follow the Play category *(check)*.
- [ ] Agent-device flows are manual: script them (`scripts/app-harness.sh` covers the
      backend). Model: Vizor's `integration_test/payment_uri_prefill_test.dart`.

Never checked on a real phone:
- [ ] Invites: cold-start deep link, the camera permission-denied state, live camera QR
      scan (invite and recipient), an https invite link with Zafe not installed.
- [ ] Payment sounds and haptics (the emulator runs `-no-audio`); proving time from logs.
- [ ] Tor in background checks (WorkManager and FCM time budgets), dormant/resume,
      battery.
- [ ] Viewing key, history CSV export, CSV recipient import, app lock.
- [ ] Diagnostic report: a Rust panic and a background-engine error.
- [ ] A TalkBack pass.
- [ ] Launcher icon (themed), splash and notification tint.

## iOS (never built)

- [ ] Build and run at all.
- [ ] Associated Domains (`applinks:<host>`) and the team's app ID in the AASA
      (`ZAFE_IOS_APP_IDS`).
- [ ] Exclude the nonce directory and `<appSupport>/tor` from backups
      (`isExcludedFromBackup`).
- [ ] Platform channels: `xyz.zafe/payment_feedback` (AVAudioPlayer; the ringer switch
      silences it) and `xyz.zafe/modal_corners` (port Vizor's `NativeModalCorners`).
- [ ] Clipboard sensitivity flag, screen-capture shield, screenshot warning, app-switcher
      privacy overlay.
- [ ] APNs sender on the relay and a notification service extension.
- [ ] An update prompt from the App Store version.
- [ ] `permission_handler` needs `PERMISSION_CAMERA=1` in the Podfile's
      `GCC_PREPROCESSOR_DEFINITIONS` if we ever request through it (today only
      `openAppSettings`; `mobile_scanner` asks itself).
- [ ] When iOS ships: email the iPhone waitlist, then delete the `zafe-waitlist` store (the
      privacy policy promises it).
- *(idea)* CommonCrypto instead of vendored OpenSSL for SQLCipher (smaller binary).
- *(idea)* Keychain `first_unlock_this_device` for shares from day one (Vizor's
      `KeychainAccessibilityMigrator.swift`).

## Relay

- [ ] `catch_relay_up` across seat moves (open since the 2026-10-07 audit, §9).
- [x] Other members resend a dropped transaction from the signed bytes the log's
      broadcast carries (`SignedBroadcast`, `VAULT_EVENT` 12, 2026-11-14).
- *(idea)* Compact the log (old commitment batches); hide the author key in entry headers.
- *(idea)* The leader polls its inbox twice a second while collecting shares; it could use
  `/v1/wait`.
- *(idea)* Paid hosted tiers (D3 limits).
- *(idea)* Relay as a Tor onion service; per-vault Tor circuits; pooled relay connections
  over Tor (needs the arti client, which upstream's `Client` doesn't expose).

## Site

- [x] Moved to Cloudflare Workers (2026-10-29; a `site-watch/1.0` monitor fetching every
      page every 46 s set off Vercel's usage alert). Live on zafe.cash, testnet and www;
      every route, header, app-link file and the waitlist checked.
- [x] Vercel project, its empty Blob store and the `VERCEL_*` GitHub settings deleted
      (2026-10-29).
- [ ] `/showcase` reports no LCP (its title card fades in); re-measure the two ~42 ms
      hitches that sat at the old island switches.
- *(idea)* Double opt-in for the waitlist.
- *(idea)* Show a second real payment (with a memo); a changelog or "last updated".
- *(idea)* An illustrator's painted textures and paint-over for the loops.

## Upstream and waiting on others

- [ ] librustzcash: a PR for #3372 (make the sync steps public; #1566 did it in 2024, never
      reviewed), a comment on #3035 with the testnet NU8 deep-fork case, and a new issue for
      `sync::run` repeating "rewinding to h-10" forever when `truncate_to_height` is a
      no-op. Drafts for the user's review first.

- [ ] **(you)** Post the Discord pointer in `#frost` (`upstream-asks.md`); follow up.
- [ ] **(you)** Answer Daira's question on how ZIP 2005 could be clearer (draft in chat,
      2026-10-01); offer a zips PR.
- [ ] ZIP 2005 vectors cross-check: frost-tools#609 and PR #610 (2026-10-04), open,
      awaiting review (checked 2026-10-27).
- [ ] FROST book `book/src/zcash/technical-details.md` says to throw `sk` away and that the
      key share is the only secret (against ZIP 2005): send a docs PR.
- [ ] U4: COCKTAIL-DKG with Pallas (frost#1033). Align our `sk` agreement with the ZIP 312
      draft (zips#895, "Contributory Generation of sk") when it is usable.
- [ ] RedPallas FROST moves to the FROST repo (frost#963): switch crates when it ships.
- [ ] frost#1082 (resharing): answered the revocation question 2026-10-04
      (https://github.com/ZcashFoundation/frost/issues/1082#issuecomment-5982780783);
      follow up if ZF wants a spec.
- [ ] frost-tools#433 (send the group description and threshold to DKG participants):
      design proposed 2026-10-03; waiting for answers to its two questions before a PR.
- [ ] ZIP 321 link security (zodl-project#60): proposal posted 2026-10-04
      (https://github.com/zodl-inc/zodl-project/issues/60#issuecomment-5982699354);
      nothing built until they answer.
- [ ] `ths start --detach` (thus-spoke-zakura#147, PR #308, open on 2026-10-27): once
      released, `up.sh` runs `ths start --detach` and `down.sh` `ths stop`.
- [x] ths on 0.5.1, native runtime (2026-12-18).
- [ ] Zakura's faster prover (V7): supports Ironwood since zakura-core/common 2.2.0
      (2026-09-30); desktop bench 2.85 s → 0.57 s for a warm 2-action proof. Adopting it
      means the whole `zakura-*` stack (as Vizor did). Next: a spike branch,
      `scripts/android-bench.sh`, regtest e2e and the zcash-sign cross-check.
- [x] frost-zec interop (zafe#8; Khadim's ZCG grant #490, approved 2026-11-09): `zafe
      interop` (CLI) speaks its `frost-zec-interop-v0` files with zafe-core's own keygen,
      signing and `verify_pczt`; `crates/zafe-cli/tests/interop.rs` covers zafe↔zafe and,
      with `FROST_ZEC_BIN`, zafe↔frost-zec. Merged in #9 (2026-11-10).
- [x] Live mainnet 2-of-2 with frost-zec (2026-11-10, vault `3698a4f9…2482`): spend 1
      frost-zec coordinating, Zafe co-signing (`904905d8…fece8`); spend 2 Zafe proposing,
      proving, coordinating and broadcasting, frost-zec co-signing
      (`2e41dc225386fec1625f9b00f52b9ab8e92b7fa56656f854b5ae2bbcea23fa7e`).
- [ ] Stack plan: become the shared multisig layer other wallets build on. Tracked in
      `docs/stack-plan.md` (research: `docs/stack-design.md`), not here.

## Later (M3/M4, §16)

- [ ] Rotation with the same address and t (§10.2): add members by repair toward a new
      identifier (§10.4.2; on our pins 2-of-3 → 2-of-4 signs once members add the new
      verifying share, checked 2026-10-04); remove members by DKG refresh (§10.4.1).
- [ ] Change t on the same key by resharing (§10.4.4): our own code (not in frost-core,
      frost#1082), spec and external audit first; reference test
      `crates/zafe-core/tests/reshare.rs`. Old shares kept by a removed member still sign
      at the old t: rotation is for friendly changes only.
- [ ] One-time ceremony encryption keys (§10.4.4): forward secrecy for DKG, refresh,
      reshare and repair messages; must ship before refresh or reshare.
- [ ] Migration to a new vault (hostile removal; change t until resharing ships) (§10.3).
- [ ] Desktop app (Windows, Linux, macOS): plan and open decisions in
      [desktop.md](desktop.md); research in [desktop/](desktop/research-desktop-ux.md).
- [ ] Linked computer (view and draft, the phone signs): ships with the desktop app ([desktop.md](desktop.md)).
      Backend 2a built 2026-12-08 (relay readers `RELAY_DB` 9, `link`, `view`, `zafe link`,
      `scripts/link-e2e.sh`). Built 2026-12-08: drafts over the relay (2b: `Kind::Draft`,
      `link::draft`), the bridge both sides (`api/link.rs`, `api/linked.rs`), the phone screens
      (Signers entry, intro, scanner, check screen, linked computers list, unknown-computer
      warning, draft card and Payment request, the three notifications), the desktop screens
      (frames 30 to 34) and the site page "Phone and computer". Left: names and read state over
      the relay (`LinkSync`), relay promotion before the app, the live watch for a linked vault
      (it polls every 15 s), the history CSV on a computer, re-granting after a reseed or move,
      and the items under "Open" in [desktop.md](desktop.md#linked-computer-backend-2a).
- [ ] Flake to watch (2026-12-08, `desktop` at 232d332): app flow `backup_restore` failed once in three runs; after Restore vault the "Turn on notifications" prompt was still up 120 s after a "Not now" tap that returned success (tap lost, or the prompt shown twice). Passed twice after. The branch touches restore (seat guard reset).
- [ ] Desktop updates and release pipeline: built 2026-12-08, never run
      ([desktop/release.md](desktop/release.md)). Left: create the update key, apt key and
      `desktop-release` environment; first run of `desktop-release.yml`; a Windows 11 upgrade
      test (card, UAC, relaunch, anchor kept); SignPath after the first unsigned release;
      winget; Sparkle once macOS is Developer ID signed (the card links the release until
      then); zsync for the AppImage (full download today).
- [ ] Nonce rollback: R1-R4 built 2026-12-07 (rounds, `NONCES` 3 pin, copy before share,
      hedged nonces; tests in `crates/zafe-core/tests/nonce_rollback.rs`). Anchored nonces (TPM
      counter at launch, memory fallback, VM refuses a seat) due before any desktop release
      ([desktop/rollback-parity.md](desktop/rollback-parity.md) §4.11 build order). Stage 1
      (core store behind a counter trait with a fake, `tests/anchored_store.rs`) built
      2026-12-08. Stage 2 (`crates/zafe-tpm`: TPM counter + install id, define/undefine,
      PCP-wrapped secret, Linux sealed secret, Windows write-through rename) built 2026-12-08;
      exercised on the Windows laptop as a standard user, the elevated define not yet run;
      Linux untested on hardware. Stage 4 core (memory anchor store with sleep backstop,
      release marks + automatic re-approval of a lost unreleased nonce, the phone rule, a
      one-open anchored snapshot; `tests/reapproval.rs`) built 2026-12-08. Stage 3a wiring
      (desktop store selection, sleep hooks in the runners, `zafe-tpm-setup` and the installer
      step, VM detection, rollback-parity §6g) built 2026-12-08, runners and installers not run.
      Secure this computer and VM screens built 2026-12-08 (design frames 25-27; the decline
      refusal is detected only after a tap: no bridge field says it in advance). Next: the
      AppImage elevated step, key-only
      loss recovery, `one_tap_stuck`, pruning the taken list and release marks, a macOS run
      of the sleep clock and hooks.
- [ ] Windows: a record path that fails `trusted_folder` (install outside Program Files,
      `flutter run`, an MSIX package) makes `signing::chosen` error, so the app has no
      computer store at all instead of the memory anchor (traced from the code 2026-12-08,
      not run; [desktop/msix-store.md](desktop/msix-store.md) §2.1).
- [ ] Microsoft Store (MSIX), for the user to decide: wallets need a Company account (Policy
      10.2.6); the spike recommends the Store later, memory anchor only unless
      `allowElevation` is approved; test build `app/desktop/package-msix.sh` + `windows-msix`
      dispatch job, not run yet ([desktop/msix-store.md](desktop/msix-store.md)).
- [ ] Desktop: tray + keep running, Windows capture exclusion ([desktop.md](desktop.md)).
- [ ] Desktop payment sounds, built 2026-12-08 ([desktop.md](desktop.md) blocker 6): the Linux
      app played to the end through WSLg's PulseAudio, and `PlaySoundW` took every WAV on a
      Windows host (a test exe). Left: listen on each OS; macOS and the Windows runner are
      only built in CI.
- [ ] Seat-on-another-device guard: core, bridge and the Needs you card (desktop and phone,
      frame 29) built 2026-12-08; left: the items under "Open" in [desktop.md](desktop.md)
      blocker 4, and a run on a real second device.
- [ ] Desktop look ([desktop/design.md](desktop/design.md)), built 2026-12-07: shell,
      keeper lock, Home, Activity, Review, composer, Sent, Receive, Signers, Settings,
      Welcome, setup ceremony, scan dialog with webcam, every sheet as a dialog, mock frames
      17-24 (create, join, restore, first-run password, backup, recover, status, received,
      viewing key), 25-29 (security chip, Secure this computer, VM dialog, decline after a
      restart, seat on another device). Unmocked pages (password change, server and move pages, diagnostics,
      replace a device, backup prompt) are phone content in `DeskSubPage`. Not built: drag
      and drop of a backup file (`desktop_drop` also ships Android and iOS code), ghost-text
      word completion in restore (completion runs on space and blur), search. Webcam view
      unverified on a real camera, macOS and Windows.
- [ ] Desktop copy: docs pages for desktop install and the tray. ("Device" for other members'
      devices and lost/new/old devices is done in the app, core errors and docs; the device in
      hand stays `thisDevice`/`yourDevice`. Marketing pages still say phone.)
- [ ] Release note: co-signers on an older app see "Replace a lost phone", while the recovery
      message names "Replace a lost device".
- [ ] Test: a restored phone re-approves a possibly-signed proposal, then rejects it after
      the old phone released a share ([desktop.md](desktop.md) "Found on the way").
- [ ] `app/tool/screens/welcome_render_test.dart:68` taps a stale "Server settings" label.
- [ ] dApp SDK: proposal requests from other apps.
- [ ] Hardware members (Keystone, Ledger) if they gain FROST support.
- [ ] Payment disclosures (ZIP 311-style proofs for auditors).

## Tech debt and gotchas

- [ ] Messaging crypto upgrade (`ed25519-dalek` 2, `hpke` 0.12, `chacha20poly1305` 0.10): the
      `bip32` clash on `sha2` 0.11 is gone (bip32 0.6). Check each crate's wire output with
      the existing vectors before bumping.
- [ ] The bridge serializes wallet DB access with one global lock; revisit for parallel
      syncs of several vaults.
- [ ] A proposal's `created_at` is the proposer's clock (display only, untrusted).
- [ ] *(check)* The live activity watch (`/v1/wait`) and the background-check ANR fix were
      never looked at on a phone.
- Debug-signed builds (`flutter run`, profile) never get verified app links, and
  `flutter run` uninstalls and reinstalls on a signature mismatch, wiping the app's data.
  Use `adb install -r` with the release key when data matters.
- On the emulator the app sometimes shows a ~12% white veil (#262929 instead of #080B0B)
  over the Flutter surface, outside the app's view tree; cause unknown.

## Decisions

- Brand: Verdigris palette and the Seam mark (2026-10-01, `docs/brand.md`).
- Backups are passive copies; moving to a new phone = restore there, then Remove on the old
  one (2026-09-30).
- Member tiles are derived from keys; names are labels shown beside them (2026-10-01).
- One-tap and interactive approvals never mix; a payment no group can complete offers
  "Propose again" (2026-10-15).
- Mainnet beta: label only, no caps (2026-10-07).
- Setup: no threshold presets, no t = n sheet, no "before you invite" brief, no same-room QR,
  no readiness card or Receive interstitial (2026-10-16, user).
- Relays: "one relay per vault, no migration" (2026-10-06) was reopened on 2026-10-25:
  per-vault relays and moves (`docs/relay-move.md`). Push from other relays (UnifiedPush)
  is deferred (§10 there).
- Private transaction-detail lookups via PIR: deferred (checked 2026-10-14). They need the
  Zakura wallet-library forks and a third-party service; nothing leaks today. Revisit when
  those publish releases or the vault needs memos on received notes
  (`docs/vizor-reference.md` 12.6).
- Every old decoder stays once external testers exist (AGENTS.md "Bumping a version").

## Ideas (not decided)

Paths in parentheses are in Vizor's repo (chainapsis/vizor-wallet) unless they start with
`docs/` here.

- N-of-M ring emblem (M segments, T filled) and a Quorum Z splash animation
  (`docs/brand.md` §6).
- Dollar values beyond the balance card (payment amounts, send review).
- "Keep screen awake" while collecting signatures (`sync_keep_awake_provider.dart`).
- Show which signers are online or last seen (relay metadata; a privacy trade-off).
- Explorer links for txids with a custom explorer setting (`zcash_explorer.dart`).
- Comments on a proposal, in the encrypted log.
- Scheduled and recurring payments (Vizor's background outbox of signed transactions).
- "Request ZEC": a ZIP 321 request builder that never emits `label`/`message`.
- "Pay with Zafe" verified link `https://zafe.cash/pay#<zcash: URI>`: only the real Zafe
  opens it. Build when the first dapp or merchant asks.
- Propose from a request: a `zcash:` URI card that prechecks and builds the proposal.
- One intake for `zafe://` invites and `zcash:` URIs (`incoming_link_dispatch.dart`).
- A compact positional invite payload (`docs/compact-gift-links.md` in Vizor).
- Fee breakdown for batches: "per recipient × N + network fee = total".
- Unknown broadcast results: "Check status" (scan only), never a second send.
- Durable checkpoint of the signed transaction before broadcast, with recovery at startup.
- Honest signing stages from protocol boundaries, no timers or percentages.
- Evidence-based payee states ("Confirming", "Unverified" with a reason).
- Contact names on every address surface (basis for the address book).
- Avatar step after creating or joining a vault.
- Android back-exit guard; iOS number-pad Done bar.
- Widgetbook galleries and headless PNG renders for design review.
- Coinholder voting for vaults (`docs/coinholder-voting.md`, revised 2026-11-20): t members
  FROST-sign the delegation. Target: votes FROST-signed too, which needs ZKP2 to witness
  `ak` instead of `vsk` (a small circuit diff, a new verifying key on the vote chain) and an
  external `VoteSigner` upstream; prototype on zafe-cash/voting-circuits
  `threshold-vote-signer`, proposed in
  [valargroup/voting-circuits#145](https://github.com/valargroup/voting-circuits/issues/145). Fallback: the leader's
  per-ballot hotkey, revealed afterwards for members to check. First move to the
  stable librustzcash NU7 releases, then add `zcash_voting` with `lrz` (as ZODL does), then
  a regtest spike. Coinholder grants rounds (a Q3 one ran) are likely to recur.
- Multi-part QR to move a vault between phones without a file.
- Reproducible / F-Droid builds (Vizor's `scripts/build-android-reproducible.sh`).

## Done before 2026-10-25

One line each; the commit history and the linked docs have the detail.

App, M1 (spec §16):
- [x] Flutter + FRB app on Vizor's architecture: create, join, keygen, receive, balance,
      proposals, on-device check, approve/reject, async signing, send (`c07c687`,
      `c508aff`).
- [x] Proposal expiry: per-vault approval window (1/3/7/14 days at creation, 1-30
      accepted), expiry heights rounded to 144 blocks, "Expired" and "Propose again"
      (2026-09-30).
- [x] One-tap approvals and auto-send (§9.5.2); pools published at the end of keygen;
      groups need only their own members' pools (`VAULT_EVENT` 6, 2026-10-07).
- [x] Notifications: relay FCM pushes on every log append, background checks
      (WorkManager, FCM wake-up), dead tokens pruned (2026-09-29 to 2026-10-12).
- [x] Tor: "Use Tor" per phone, fail-closed for lightwalletd and the relay (2026-10-01;
      `docs/app-notes.md` "Tor"). Passed on a phone 2026-10-16.
- [x] Incoming payments and pending receipts from the mempool (2026-09-30; on a phone
      2026-10-17).
- [x] Invites: QR scan, `zafe://` and https links (App Links on `zafe.cash`), invite in the
      URL fragment (2026-09-30 to 2026-10-01); 72 h invite expiry (2026-10-16).
- [x] Testnet dry run on a phone (2026-09-30): txid `e6ccd6b7…0237` at block 4,422,289.
- [x] TLS everywhere (rustls, bundled roots) and relay packaging (2026-09-30).
- [x] Relay hosted on an OVH VPS, deployed by `relay-deploy.yml` (2026-10-06); deploy
      keys split per network (2026-10-11); GHCR image public (checked 2026-10-27).
- [x] Relay rate limits, storage quotas, creation caps, inbox ack, long poll `/v1/wait`
      (2026-09-30 to 2026-10-01).
- [x] Cancel, "Make it unsendable" sweeps, "Start over" with other signers, note
      reservation (log rule and wallet holds), rebroadcast of dropped transactions
      (2026-09-30).
- [x] Member names: local labels and shared `Name` events (2026-09-30 to 2026-10-01).
- [x] Unlock gate, wallet DB on SQLCipher, proving-key prewarm, payment sounds and
      haptics, Play in-app updates, tabs, vault emblems, app icon and splash (2026-09-30 to
      2026-10-06).
- [x] Multiple vaults per phone, one identity per vault, encrypted export/import,
      viewing-key export, backup health in the log (2026-09-30 to 2026-10-01).
- [x] Batch payments (up to 50, CSV import), CSV history export, recipient QR and ZIP 321
      payment links, `zcash:` links from other apps, app lock (2026-09-30 to 2026-10-04).
- [x] Seat repair without a backup (§10.1, §10.4.2), safety words for recovery
      (2026-10-01, 2026-10-15).
- [x] Zcash server list with latency and failover (2026-10-06).
- [x] Unapproved-spend alert (`spend_watch`, 2026-10-07).
- [x] Relay rollback and loss checks, restore onto a relay, "Follow the relay" (2026-10-07;
      AGENTS.md "Rollback and loss").
- [x] Versioned formats with `UnsupportedVersion`, "Update Zafe" notices (2026-09-30).
- [x] No telemetry: CI guard and a local scrubbed diagnostic report (2026-10-07).
- [x] Vizor core resynced to `4bff2e7` (`docs/vizor-reference.md` §11).

Security audit and races (2026-10-14, fixed by 2026-10-15; `docs/audit-scope.md`):
- [x] One-tap vote kept before append, duplicate-send detection, envelope seq re-seal,
      former members' entries accepted (H1), M1-M5 and L1-L10 fixed (commit-reveal safety
      words, `VAULT_EVENT` 9, `SilentSigners`, encrypted nonce files, ...), app hardening.
- [x] `sk` agreement committed in DKG round 1 (`DKG_ROUND1` 3, 2026-10-01).
- [x] Padding could raise the fee (reported by Daniel Gorgonha (DeegaLabs), 2026-11-12, a57718b): `verify_pczt` took the
      action count from the PCZT, so a builder could add dummy actions and take 5,000 zat
      each from change. Now actions ≤ max(2, vault spends, payments + change outputs ≤ 4)
      (`VerifyError::TooManyActions`, spec §9.3 step 4). Local check only, no replay change.
      Follow-up from the same reporter (2026-11-13): zero-value vault spends counted, and
      need no real note (no Merkle check at v_old = 0), so padding still worked. Only vault
      spends > 5,000 zat count now (upstream never spends dust in its own action); all are
      still signed.
      Left: a dishonest proposer can still split change into up to 4 notes when the vault
      already has 4 (≤ 15,000 zat, kept as vault notes; no per-note floor holds for every
      honest builder: zcash-devtool's `--min-split-output-value` goes to 0), or pick extra
      vault notes > 5,000 zat to spend (5,000 zat each; note selection is the proposer's
      choice, the fee row shows it).
- [x] Ship the action bound in the next app release (and `zafe` CLI members): class
      `essential` (security fix), notes credit "@danielgorgonha from @deegalabs"
      (`docs/releases/0.1.29.md`, 2026-11-16). 0.1.29 (a5e8061): testnet dry run on a
      debug build and on the signed `v0.1.29` APK (receive, propose, sign, send, wipe +
      restore, sign after restore; CLI co-signer); mainnet relay promoted (digest
      `4277502e…`, 7.6 h soak by the owner's call); Play production 100%, essential,
      code 3009, sent for review 2026-11-16.

Security review 2026-11, batch 1: safety words, recovery and address
(`docs/security-review-2026-11.md`; not committed yet, 2026-11-13):
- [x] Setup secret bound to the sealed member list (`sas::secret`); seat recovery runs one
      check per co-signer (`/v1/seat-check/*`, `RELAY_DB` 5); the recovering phone takes a
      vault only through a co-signer confirmed with **Words match**; descriptor address
      checked against the UFVK and shown from it; co-signers' seat-check writes charged per
      address; `RepairRetry` needs every named helper (`VAULT_EVENT` 11, **Agree**). Live run on the
      emulator 2026-11-13 (360x640 dp, 2.0 text): phone as new device with CLI co-signers
      (no vault until "Words match", then recovered) and phone as co-signer for a CLI new
      device. Not live-tested: the Agree flow for repair restarts.
- [x] Stateless reveals could be reset by a hostile relay (found 2026-11-13): reveals are
      pinned now (setup `safety.pin`; recovery pin per (new identity, co-signer)), and the
      setup value is random per attempt (`safety.secret`), so rejoining never reuses it.
- [x] Version transitions: from v11 only current members raise the version floor or count
      as newer ("update Zafe" hint only; transition notes in the review doc).
- [ ] Ship with the relay first: the new app needs `/v1/seat-check/*` (an older relay
      answers 404, "doesn't support safe seat recovery yet"), and an older app's seat
      recovery fails on the new relay the same way.

Security review 2026-11, batch 2: seat moves (findings A, B, E; not committed yet,
2026-11-13):
- [x] t approvals leave a move pending; the seat switches once every helper logged
      `RepairHelped` after its 72 h (its own clock, `<move id>.seen`); only the old key's
      `KeepSeat` voids a first-round move, a second round can't be kept (`VAULT_EVENT` 12).
      A helper's seat switching restarts the repairs it helps (new attempt).
- [x] Relay follows signatures (`RELAY_API` 2, `RELAY_DB` 6): approvals add a pending key,
      t finishes from members who read the switch remove the old key, the old key cancels;
      `/v1/envelope`, `/v1/log/append`, `/v1/mailbox/replace` answer 426.
- [x] App: the old phone is told first (push, **Keep my seat** card, every unlocked action
      asks); Signers shows the countdown; second-round approvers see when it was kept.
- [ ] Ship the relay first, and self-hosted relays with the app: an older app gets "update
      Zafe" from the new relay for everything, a new app `RelayOutdated` from an older one.
- [x] Second pass after review (2026-11-14): sigma only after the switch; a keep is one
      signed object (log + relay, carried by any member); `StopHelping`; per-move errors;
      the new phone's pending text and "still finishing"; narrower relay pending check.
- [ ] A pending move's stalled helper: **Help instead of** shows only after this phone's
      countdown ends; a restart then waits again only for helpers who never saw the move.
- [ ] Live emulator run of the second pass (the first pass ran 2026-11-13: keep from the
      old phone, round-2 warning, CLI keep, countdown; recovery to the end not live).

Security review 2026-11, batch 3: proposals (rules 4, 5; findings G, I, J; not committed
yet, 2026-11-14; review doc "Proposals"):
- [x] Possibly signed drives holds, "still sendable", spend-alert grace and votes: a new
      payment must spend a note of every signed cancelled/rejected one that can still mine
      (`check_vote`, `propose` prefers those notes); a share only for logged votes; "sent"
      needs the signed transaction (`SignedBroadcast`); reservations need a second member and
      end at the window from the claimed tip; commitments after one-tap shares; no reject
      after a released signature; change recovered with the internal OVK, value balance and
      flags checked; nonce `take` claims by rename; leaders drop bad shares and commitments
      (`VAULT_EVENT` 12). Follow-up: the spend alert accounts a signed cancelled payment's
      txid at any time (no grace; shown as **Sent anyway**); a restored phone may reject
      what nobody signed.
- [x] Live emulator run (2026-11-16): a signed payment cancelled, a new proposal refused
      ("funds were just moved") until the sweep was deep, **Make it unsendable** (request
      shows 4.9999 TAZ), approved and sent; the cancelled one stops reading "can still be
      sent" once the sweep is 30 blocks deep.
- [x] Live: after a one-tap approval the payment offers no Decline ("You approved and
      signed this payment"), 2026-11-16.
- [ ] Live: **Approve again** after another signer approves interactively (the harness
      CLI approves one-tap while pools last; `tests/one_tap_retry.rs` and `bridge_e2e` cover it).
- [x] Round 2 (zafe-e4): own shares never reserve; a W only blocks proposals logged after
      it; `propose` spends a note of every live W (`wallet::ForcedInputs`); a dropped
      broadcast counts as a W (2026-11-14).
- [x] `zafe interop` against frost-zec still passes (keygen, both signing roles; 2026-11-14).

Security review 2026-11, batch 4: relay server (rule 7, NEW 6-9; not committed yet,
2026-11-14; review doc "Relay server"):
- [x] Signatures before the lock (approvals deduplicated, cancels, envelopes, entries,
      reseed entries); reseed capped at 512 entries per request; log length by `MAX(idx)`;
      16 MiB page budget with a shared end-of-log rule; database cap
      (`ZAFE_RELAY_MAX_DB_MB`); batched prune on an age index; pushes per token per 30 s
      with a trailing push and a bounded FCM queue; cancel replays don't charge the old
      key; only the creator writes entry 0; no client redirects; Caddy `1MiB`; Compose
      memory and pid limits (`RELAY_DB` 7).
- [x] No one member fills a vault for everyone: fixed per-(sender, recipient) inbox caps
      (NEW 6), a sender's part of the vault's messages, an author's half of the log
      (NEW 7); a leader rebuilds the round without a signer it can't reach; stored items
      fit a reseed (NEW 9); above 90% only established vaults write (NEW 8); the app names
      a full log and a full server.
- [ ] Confirm the VPS's RAM and disk (assumed OVH VPS-1: 8 GB, 75 GB) and adjust
      `ZAFE_RELAY_MAX_DB_MB` (2048 each) and `mem_limit` in `vps/compose.yml` if needed.
- [ ] Admission control on the hosted relays (create token or proof of work on create and
      reseed; a body change), an operator alert on database size, and the backup layout
      (14 local copies are why the cap is 2 GiB): operator calls (review doc Residuals).

Security review 2026-11, batch 6: privacy and display (review doc "Privacy and display"):
- [x] N1: a member's own name always shows with its short key, a claim of another key's
      label is dropped, shown claims hold only letters, digits, spaces and `- ' ’ &` (the
      name fields take only those), and lines naming a member are never cut (2026-11-16).
- [x] Envelope kinds and vote sizes stay visible to relays: residuals, with reasons.
- [x] Live emulator run (2026-11-16): with B labelled "Bob" here, C's claims "Bob" and
      "Bob (32552b...c146)" show as C's key only on Needs you, the request and the
      timeline; "Carol" shows as "Carol (6710a8...d386)".

Onboarding (`docs/onboarding.md`):
- [x] P0 and P1 done by 2026-10-16: typed error copy, keygen timeout naming who's missing,
      async setup (nobody online at once), backup first once funded, notification primer,
      per-member safety words, invite expiry, name in setup, recall check. P2 Welcome
      simplification done 2026-10-21.

Site (`docs/site.md`):
- [x] Astro site with a strict CSP, `/join`, SEO (`docs/seo.md`), Vercel deploys from
      `site.yml`, domain `zafe.cash` (registered 2026-10-01, expires 2027-10-01; move to
      Cloudflare Registrar after the 60-day lock) (2026-10-01).
- [x] Home rebuilt around one payment, `/download`, `/support`, iPhone waitlist
      (2026-10-22); illustrated loops (2026-10-23); `/showcase` as one smooth story
      (2026-10-23).

Upstream:
- [x] ZF questions U1, U2, U3, U5 answered (frost#1094, Discord; 2026-09-21 to
      2026-10-01; `upstream-asks.md`).
- [x] thus-spoke-zakura #124 (Ironwood fix) merged 2026-10-01; #145/#146 (`ths stop`)
      fixed in 0.4.0; regtest runs through `ths` since 2026-10-04.

CI:
- [x] `ci.yml`: fmt, clippy `-D warnings`, tests, ZIP 2005 vectors, no-telemetry, Flutter
      analyze and test (docs sync, typography and theme pairs come with `relay-client`).
      Regtest and Docker tests stay manual.
