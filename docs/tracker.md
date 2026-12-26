# Zafe tracker

What's left, what's deferred, and ideas worth keeping. Read it at the start of a task and
update it in the same change when you finish, defer or find something. `§` refers to
`spec.md`.

- Open items say exactly what is left. Done items are one line: what, when, where the
  details live. Never delete a done item: shorten it.
- Each fact lives in one item; link to it instead of repeating it.
- Legend: `[ ]` open · `[x]` done · **(you)** needs the user · *(idea)* not decided ·
  *(check)* not verified, look before relying on it.

Last updated: 2026-12-26.


## Now: Bonsai vaults (since 2026-12-22, branch `bonsai`)

FROST is removed; items that were only about it are gone from this file (git history has them).
Spec: [spec.md](../spec.md). Tests so far: [bonsai-multisig.md](bonsai-multisig.md).

- [x] Delete FROST from the code: core, CLI, relay, bridge, app (2026-12-22).
- [x] Vault core (`crates/zafe-bonsai`): keys, payment checks, signing, policy; security review fixes in
      `tests/review.rs` (2026-12-22).
- [x] Setup, log entries, payments, policy and backup in `zafe-core` and the CLI (2026-12-22):
      `tests/setup.rs`, `tests/pay.rs`, `scripts/vault-e2e.sh`.
- [x] Review round 5 (2026-12-25): the height line, false cancels, cancelling without the relay, a lying
      chain server's leftovers, notes from the other members, a payment only as quoted. Rules in
      `spec.md` "The height" and "Cancelling"; tests in `tests/pay.rs`.
- [x] Review round 7 (2026-12-25): a stranger's coin that carries our script, cancels under a wrong clock or
      height, false ways out, the limit under old heights, paying again after "Expired". Rules in `spec.md`
      "What strangers can put on the chain" and "Cancelling"; `tests/pay.rs` has seeded runs aimed at each.
- [x] Review round 8, people (2026-12-25): six words per pair and at most 256 pairs, names after the words, the
      move's create token under ML-KEM, one strength check for typed passphrases and the computer's password, a
      warning on Receive when the money left for an unknown address. Sums in `docs/member-changes.md` "Odds".
- [ ] Linked computers: drafts and the names synced to the computer are sealed to X25519 only
      (`LinkMessage::{Draft, Sync}`), so someone who records them now could read them with a quantum computer
      later. Seal them under ML-KEM like the link's material.
- [x] The computer's Receive page and its word pages show the round 8 facts (`addressLeftProvider`,
      `hasStarted`, `crowd`).
- [ ] An empty vault that changed signers leaves no trace on the chain, so an old backup on a server that
      hides the change still offers the old address.
- [x] Screens for round 7 (2026-12-25): why a cancel hasn't gone out, how long an expired payment still counts
      to the limit (`may_go_out_until_height`), the server is busy, and transactions set aside (the last line
      of Activity). An expired payment holds no money: only the limit still counts it.
- [ ] An offline copy counts to the limit without the payments approved before a member change
      (`facts_from_copy`).
- [x] Built 2026-12-25 (phone and desktop). Screens for round 5: the height check and "confirm height" (`chain_clock`, `confirm_height`), silence and
      a member who knows more (`vault_contact`), and Send through `propose_payment_as_quoted`.
- [x] Lookalike addresses (2026-12-25): rule in `zafe_core::payees`, warning on compose, Review, the request and
      open payments, on the phone and the computer; spec "Lookalike addresses".
- [ ] A vault address with more than 256 MB of transactions can't be read by a new phone
      (`lightwalletd::MAX_HISTORY_BYTES`). An outsider can cause it, for the fees of 256 MB of
      transactions. Read in pages by height instead of one answer.
- [x] Hardening of the server and linked computers (2026-12-25): bounded inbox reads, silence kept from the first
      sync, no plain http to another machine, IPv6 clients counted by /64, short refusals.
- [x] Hardening, second round (2026-12-25): signed requests name their route and server (`ZAFE_RELAY_NAMES`),
      "no news" after 3 synced days even when a server refuses the notes, a damaged log copy is said and read
      again after a check, a linking computer reads at most 16 mailboxes, no vault names in the system log.
- [x] The new server's Compose file (`infra/relay/bonsai/`) sets `ZAFE_RELAY_NAMES` to its address before it
      is deployed: without it every app gets 421.
- [x] Review round 8, the log (2026-12-25): records in the log are never replaced and a transaction ID names none of
      them; the chain's history is read in ranges and the old copy serves meanwhile.
      [log-records.md](log-records.md); tests in `tests/log_records/`.
- [x] Review round 10, server (2026-12-26): a new vault's room and an address's daily share (one address needs about 43 days to
      fill an open server, 43 addresses need a day: a create token is the real answer), waits per address, a restore left for an hour can be taken over,
      a warning from 70% of the database.
- [x] The joined branch `bonsai-final` (2026-12-26): phone, computer and core together. A dead Zcash server is
      named on Home and the computer's strip, with another one to pick, since creating and joining no longer ask it.
- [x] Review 11a (2026-12-26): a spend of the vault's coins counts only with its signers' signatures; one the server
      invents is shown and does nothing ([spec](bonsai-spec.md#what-the-zcash-server-says-and-what-the-app-proves)).
      A payment with k approvals, or this phone's, counts although its deposit is left out. Tests in
      `tests/log_records/invented.rs` and `zafe-bonsai/src/tests/signed.rs`.
- [x] Review 11a, the smaller ones: hidden letters in names, a reserve for each new vault on a shared address, a
      restore that changes hands goes on, a damaged server-move record stops writes, the Windows setup's environment,
      https to the Zcash server, rooms of changes taken back make place for new ones.
- [ ] A payment that mixes the vault's coins with someone else's (made outside Zafe) shows as "can't tell" on every
      server: fetch the other coin's transaction (its ID binds the value) if anyone needs it.
- [x] Screens for a spend that isn't proven (2026-12-26, phone and computer): `unprovenWords` in `server_trust.dart`
      puts it with the other server warnings on Home and Status, with another Zcash server to pick. No notification.
      A history that doesn't add up (`badChainData`) leads to another server too.
- [x] Review 12a (2026-12-26): a cancel only one Zcash server shows as mined can't get a payee paid twice or pass the
      limit ([spec](bonsai-spec.md#a-payment-that-ended-because-another-was-mined)). A second server of another operator is
      sent the cancels and asked about them. Tests in `tests/sent_twice.rs` and `zafe-bonsai/src/tests/ended.rs`.
- [ ] **Before real money: compare the vault's unspent coins with a second operator** (`GetAddressUtxos`, one request
      per address per day). It would show deposits a server left out or invented, and payments it hides. Recommended.
      Two live mainnet operators accept the request for an address of ours with no money (`tests/tls.rs`,
      `two_operators_list_the_coins_of_an_address_like_ours`, 2026-12-26); try a funded one first. The second learns the address, which it already does from the transaction IDs.
- [ ] Before real money: find a second operator for the test network, and try `second_server` with a real cancel. Two
      live mainnet operators already agree on a mined transaction and on an unknown ID (`tests/tls.rs`, 2026-12-26).
- [x] A new member's payment that the others refuse with "may still go out" is proposed again from a phone that refuses
      it, with coins of both (2026-12-26, [spec](bonsai-spec.md#a-payment-that-ended-because-another-was-mined)).
- [x] Review 13a (2026-12-26): one stuck coin no longer blocks moving late money, payees are compared by receiver, and
      one signer's dead payments can't fill a payment (`tests/dead_payments.rs`, `tests/members.rs`).
- [x] Counting run (2026-12-26): every part passed on 00251f12. Clippy, 1,018 Rust tests, the long log test, bridge and
      script e2e on regtest, the old and new server together, the 5 network tests, 1,337 Flutter tests, 42 screen files,
      the Keystore test, the site and an Android debug build.
- [ ] A release (minified) build, on an emulator and on a real phone. So far only debug builds ran on the emulator, the last
      at 0afd4e55; the build of 00251f12 was never opened.
- [ ] **Rework paying twice under one rule** (decision 2026-12-26: an approval is final. A payment goes out at the k-th
      approval and never waits for an earlier approver's phone again). Each approver's phone looks for earlier payments
      to the payee itself; the new payment spends a coin of each; where it can't, the phone warns and people decide.
      Covers the next two items. Every place that reads one record:
      [single-record-reads.md](single-record-reads.md).
- [ ] **Before real money: a copy plus decoys gets a payee paid twice** (review 15, finding 1). One dishonest member of a
      2-of-3 copies a payment its author took back, so the copy's author counts, and logs 9 larger ones to the same payee
      that they take back. A new payment replaces at most 8, and the real one is cut off. The author's phone approves the
      repeat without a word. Ideas: a place in the queue for the author of every record (`likeliest_first`), approvals
      counted over all records, and a warning for what was cut off.
- [ ] **Before real money: a taken-back payment whose coin a waiting payment holds isn't replaced, and nobody is told**
      (review 15, finding 3; `with_a_free_coin` drops it). It can be finished later, and the payee is paid twice. Idea:
      say so before paying, with the height after which it is safe.
- [ ] Wrong record read, found by reading (2026-12-26); fixes are coming on branch `pay-twice-stop`, the adversary test on
      `pay-twice-test`: `agreed_to_stop` (`vault.rs`) counts approvals of the transaction, not of the record with the
      name; `says_it_stops` (`payments.rs`) accepts extra names; `address_left.rs` asks `payment(id).purpose`, so a
      false record of a move could hide the "money left" warning.
- [ ] `naming_all_it_ends` (`payments.rs`) gives up without a word when the second draft fails. The payment then
      doesn't name an ended one whose coin it spends, and that one's signer can't approve it.
- [ ] *(check)* The secure storage plugin may encrypt all values again after a brief Keystore error. A background write
      at that moment could be lost (by reading, not seen).
- [ ] A damaged copy of an earlier log is never read again (review 15, finding 5): `fetch_missing_earlier_logs` counts
      it as whole, `past_of` as unread, so the phone says "Earlier payments aren't read yet" for good. Read it again
      from the server, as "Get history again" does for the current log.
- [x] Review 15, findings 2 and 4 (2026-12-26): a waiting payment called a cancel blocks nobody, and the signer of a
      taken-back payment can approve the next one that spends its coin.
- [x] Review 14 (2026-12-26): safety rules read every record of a payment (`EveryRecord`), the optional returned coin is
      gone, a false "proposed again" isn't shown, a handled request is remembered by its message.
- [ ] A restored phone reads the log of an earlier vault only from the server that vault used. If that server is gone (a
      reason to move), it can't, and says so for good. Ideas: put the earlier logs in the backup, or copy them along when
      the vault moves. The others still refuse a payment that could go out twice.
- [ ] An earlier log that ends after the approved change but before its last entries is taken for whole. What can be missing
      are payments approved between that approval and the move; they share coins with the move.
- [ ] k newcomers who all lack the earlier log can approve a payment to a payee the earlier group cancelled one to; if
      the server lied about that cancel, both could go out. It needs k of them new at once, a lying server and the
      same payee within the cancelled payment's time. They could read the earlier log from the server, as a restored
      member does, but only with its key, and would then see all earlier payments and messages. Not done: privacy.
- [ ] Before launch: delete the secret `BONSAI_CREATE_TOKEN` in `bonsai-mainnet` and deploy again (it is for
      testing; [how](../infra/relay/README.md#the-new-server-bonsai)).
- [ ] Known and left (review 10): "Get history again" stops when one member's note disagrees, true or not. Leaving
      out one odd note would also hide a fork that only one honest member saw, so a person decides (Follow the
      server instead). A server clock a year ahead deletes idle-looking vaults: phones put them back, and the
      nightly backup has them. A Zcash server that names a height too far ahead can hide what comes in
      until the daily full check. A backup from before a server move, restored after the notices are gone
      (30 days), opens the old server's history: nobody else is there, so nothing gets approved; ask a member
      for the move link.
- [x] Screens for rounds 8 and 9 (2026-12-26, phone and computer): "Read up to block X of Y" on Home, a payment and a
      change (`stillReadingProvider` from `ChainClockInfo`); a refused change names both blocks and offers another
      Zcash server, as does a first read; a payment past its height is "Can't tell yet", never "Expired" and never
      "Propose again", until the core says so (`cantTellYet`).
- [x] A full check of the history that doesn't finish (`ChainClockInfo.unchecked`, 2026-12-26): the reading line gives
      the day of the last full one, and the sync page offers another Zcash server.
- [ ] *(known limit)* A Zcash server that answers but leaves a deposit out can strand it in a change that keeps
      fewer than k old members. A second server would have to learn the vault's addresses; reasons in
      [member-changes.md](member-changes.md#weaknesses-that-remain). Worth another look before mainnet: ask the
      person for a second server in exactly that kind of change.
- [x] Review round 9 (2026-12-26): what happened is judged by the block that was read, not by the server's height
      (coins, expiry, moves, combined and late coins); no change of members before everything is read; messages of
      payments are shown without hidden characters. Tests in `tests/members.rs` and `tests/pay.rs`.
- [ ] A cancel waits at most 40 s for the vault's server and then 40 s for the Zcash server: 80 s when both hang.
- [x] A history that can't be checked no longer silences the background check (2026-12-26): money that left the
      vault's addresses on chain is told at once, never as approved or not, and after 3 days of failed checks
      (days without a connection don't count) one notice says Zafe can't check the vault. Both open Status.
- [ ] While a history can't be read, a finished member change looks like money that left: the new address is
      only in the history. The notice stays true for the old address.
- [ ] Two or more dishonest members can fill the log. Cancels and due payments still go out; new payments
      can't be logged until the vault moves servers.
- [x] Changing members in core, CLI and bridge (2026-12-23): [member-changes.md](member-changes.md),
      `tests/members.rs`, `scripts/members-e2e.sh`. Keys ahead are topped up on every sync.
- [x] Notifications for the new vaults (2026-12-24): rules, table and reasons in `ui3/DESIGN.md` 5.8.
- [x] The phone review's 25 findings (2026-12-25): what was built and what was not, with reasons, in
      `ui3/DESIGN.md` 10.
- [x] Built 2026-12-25. Screens for `ui3/CORE-NEEDS.md` 2, 11, 15 and 16, whose facts the bridge has now: a newcomer's name
      (`say_my_name`, `joiner_names`), the start of a seat (`seat_since_height`), what an unapproved spend
      took (`unapproved_spend_details`), payments from before a member change
      (`payments_before_member_changes`; "this phone doesn't know" when `is_known` is false). And 17-19, 22:
      `is_at_the_old_address`, `blocking_payment`, the old payment's review.
- [ ] Notifications, left: a run on a real phone (lock screen, overnight sleep, a due payment sent by the
      background check, a push in a signer change's room, taps into a second vault); a fuller line after
      unlock needs a public version, which `flutter_local_notifications` 22 lacks; what core and the
      relay lack is `ui3/CORE-NEEDS.md` 12-14.
- [ ] *(idea)* An alarm for due payments: decided against (`spec.md`, "Sending when the delay ends").
      Reopen if a real phone misses the two-day window.
- [ ] Changing members, left open: one phone holds one pending new vault at a time; the room mailbox is
      never deleted.
- [x] A member can decline a change of signers or of the limit (2026-12-26, core, CLI, bridge): others see who and
      when, nothing is blocked ([member-changes.md](member-changes.md)). Tests: `tests/log_records/declined.rs`.
- [x] Screens for it (phone and computer): Decline on a change, who declined before Approve, a notice
      (`MemberChangeInfo.declined`, `PolicyChangeInfo.declined`, `decline_member_change`, `decline_policy_change`).
      **Not now** is gone from a change of signers: going back leaves it under Needs you.
- [ ] A linked computer that can't read the history doesn't check the chain for money that left; the phone
      does (`money_out_on_chain` answers `OnYourPhone` there, pinned in `link_bridge.rs`).
- [x] Decided 2026-12-24: members who left don't help move late coins. A change that keeps fewer than the
      old k members is refused while a payment with k approvals could still go out
      ([member-changes.md](member-changes.md) "Decided"); the core reports stuck money
      (`ChangeView.stuck_if_approved`, `Overview.stuck`, `LateCoinsInfo.is_stuck`). The plan
      and change pages show them.
- [x] Decided 2026-12-24: when fewer than the old k members stay, one member who is leaving can hold the
      change up; accepted, the others remove that member alone first
      ([member-changes.md](member-changes.md) "What members who are leaving can still do").
- [x] Decided 2026-12-24: money at an earlier address warns and never blocks a change ("warn, then
      allow"); the approval carries the amount seen. Shown on the plan and change pages, with
      **Move it first** where it can still be moved.
- [ ] Only the vault just before the current one stays open after a switch; a payment waiting two vaults
      back can't be cancelled from the app.
- [x] Combining coins (`Desk::combine_coins`, 2026-12-24) is the way out when a change that keeps too few
      old members is refused for too many coins.
- [ ] A new member's phone trusts the proposer alone for the new vault's address (a second word check
      would cost a confirmation and a change to the join call).
- [x] Bridge and app on `payments::Desk` (2026-12-23): create, join, make keys, receive, pay, approve,
      decline, cancel, a delayed payment, history. `tests/overview.rs`, `scripts/bridge-e2e.sh`.
- [x] Emulator run of the redesigned app on regtest (2026-12-24, two CLI members, a 2 TAZ limit): join, back up,
      receive, approve and send, a payment over the limit, cancel it with one tap, raise the limit, and a waiting
      payment the phone sent by itself once its two days passed. Not run: decline, propose again, turning the
      policy off, notifications, large text.
- [ ] A waiting payment is sent by the first phone that syncs after the delay (2 days to do so): an open app, or
      the periodic background check (`vault_watch.dart`). The background send was not tried on a device.
- [x] The app opens with what the phone last saw while it syncs, and keeps it offline with its time
      (2026-12-24, `payments::last_seen`, `last_seen_provider.dart`).
- [x] Emulator run 2 (2026-12-25), its 11 findings: Activity and Home keep what was sent, cancelled and moved
      before a change of signers (`sent_before_member_changes`, `sent_before_provider.dart`), safety words stay
      while they are confirmed, and a copied backup ends with **I saved it** (a copy alone never counts as backed up).
- [ ] After a change of signers, earlier payments that never reached the chain (declined, expired) have no row,
      and offline a cancelled one shows without its amount (`ui3/CORE-NEEDS.md` 27, 28).
- [x] Computer pages for the new vaults (2026-12-25): Home, a payment in every state, New payment, the spending limit,
      status with the height check and hidden activity ([desktop/design.md](desktop/design.md) items 4, 6, 9, 35).
- [x] Computer pages for changing signers (2026-12-25): Signers, rename, the plan, the change in every state,
      safety words on both sides, joining, what a linked computer sees, Receive, Activity and a payment from
      before a change ([desktop/design.md](desktop/design.md) items 5, 11, 12, 14, 36). Not run in a desktop build
      with real vaults yet.
- [ ] A request to cancel a signer change is a payment without payees, matched on the change page only by being the
      one open payment of that kind (`stoppingOf`, phone and computer). A field in `MemberChangeInfo` would say it exactly.
- [ ] Computer: a receipt is copied as text; sharing or saving its picture isn't built (Linux has no file share).
- [x] Phone and computer joined (2026-12-25, `bonsai-phone4`): one sentence per state in shared constants. The
      wrong-clock and hidden-activity warnings show on Home and on every page that offers Approve, which waits
      while the server is too far ahead; `trust_parity_test.dart` compares both. A linked computer reads them too
      (it never asked the bridge before). Not run in a desktop build.
- [x] Approve and Propose wait until the whole message was on screen, on phone and computer; the phone's review
      shows the message (it left it out). "Signers" everywhere, also on the site; "in Zafe" wherever we say
      nobody can move money (2026-12-25).
- [x] Receive on a computer warns when the address is being replaced or is the old one, like the phone
      (2026-12-25; a linked computer switches with `followLinkedMove`).
- [x] A computer notifies about its open vault when the window is behind others, minimised or locked
      (2026-12-25). Not run on a real Windows, macOS or Linux desktop.
- [x] A linked computer notifies and says where to act; several payments go to the phone as one request; drafts live
      in memory until proposed or discarded; search, selectable text, shortcuts in tooltips (2026-12-26,
      `bonsai-desk4`, critique round 2). Not run on Windows or macOS.
- [x] A setup whose signature went out is never deleted by leaving: the key stays and the vault shows by itself
      when it is finished; Receive names the signers whose app never opened the vault (2026-12-26, security
      review 11b, `tests/setup.rs`, `test/leaving_a_setup_test.dart`).
- [x] An unfinished setup or join is one of the vaults: other vaults stay in reach, it goes on behind them, and
      Manage vaults deletes it behind the unlock and a warning (review 12b).
- [ ] Lock when the computer sleeps: the Linux, Windows and macOS parts were never compiled or run against a real
      sleep. The check on the first move after waking needs none of them and is tested.
- [ ] Computer: setups, joins and drafts waiting on the phone don't light the tray dot (`actionableCount` skips them).
- [x] Emulator run on regtest (2026-12-23): join and create with two CLI members, back up, receive, pay from the
      phone, approve, a payment over the limit waits, cancel it (the old way, with two
      approvals). Not run: the send at the end of the delay on a
      phone (`bridge_e2e` covers it), notifications, and the hidden message field on a device.
- [x] One member cancels a waiting payment alone (2026-12-23, user decision; `VAULT_EVENT` 14). Not run on a
      phone yet. When member changes are built, they must not get this cancel.
- [x] Policy from the app: read, quote, propose, approve and call off a change (`vault_policy`,
      `quote_policy_change`, `propose_policy_change`, `approve_policy_change`); `quote_payment` says when a
      payment will go out and which open payments it competes with. Screens come with the redesign.
- [x] Spending limit: one dishonest member could finish two honest members' open payments at once (2026-12-23,
      proven by a test). Now only one of them can go out. The app must say "propose it again" for the other.
- [ ] A fully approved payment has its cancel's k signatures in the log, so anyone who reads the log can send the
      cancel without a `Cancel` entry (a linked computer's thief too). The core tells it apart
      (`nobody_asked_to_cancel`); the app still has to show it as an alert.
- [x] A waiting payment not approved within its 24 hours is refused by every Zafe app (`NotApprovedInTime`), but other
      software can still finish it until it expires. The same goes for one taken back or
      declined. A new payment to the same payee spends a coin of each (at most 8, `Desk::plan`).
- [x] The bridge passes on every stage, what spent the coins, who signed the cancel, the time of each step, what a
      payment holds, what a new one replaces, and why a phone refuses (`RefusalReason`). The old screens show the new
      stages with the old words until the new screens are built.
- [ ] `main` (0.1.31) loses the typed error on most bridge calls and shows "Something went wrong": port the
      `Result<T, ZafeError>` signatures and `check_bridge_errors.py`.
- [x] Linked computers on the new vaults (`bonsai-link`, 2026-12-25): core, `zafe link`, bridge, follow after a member
      change ([desktop/linking-bonsai.md](desktop/linking-bonsai.md)). Security review of 2026-12-25 fixed, and the
      rules of review round 5 hold for a computer too (its height line, notes, whole rereads). Run on Linux with a CLI phone
      2026-12-26. Left: a run with a real phone, screens for a member change, and the
      user docs page `/docs/phone-and-computer`
      (off the site until the desktop release, [site.md](site.md)), with what happens when signers change.
- [x] A computer the phone couldn't tell of a change stays in its list ("not told yet that the vault changed"), with
      Unlink. The phone's linking screens reviewed for the new vaults (2026-12-25): Unlink is a word on the row, an
      unlink says it failed, a list that couldn't load says so, removing a vault says which computers stay linked.
- [ ] Idea: a linked computer could send a payment that already has its approvals. Not now: it only watches
      ([why](desktop/linking-bonsai.md#what-it-does-and-doesnt-do)).
- [x] UI for the policy, a delayed payment and replacing a signer (2026-12-26, phone and computer).
- [x] What a person must weigh is on screen before the button that commits money or signers works (2026-12-25,
      phone): AGENTS.md "Seen before commit", `test/seen_before_commit_test.dart`.
- [x] Second fresh review of the phone screens, 37 findings (2026-12-25, branch `bonsai-ui`). Quiet signers: a
      card while something waits; otherwise a line that can be put away, only once the silence is as long as the
      vault's wait (`quietNews`), because a server that hides a payment shows nothing else.
- [x] Fourth review of the phone screens, 14 problems (2026-12-25, branch `bonsai-phone4`). Left for the core:
  - [x] A log event says no to a signer or limit change (`ChangeDecline`, `PolicyDecline`).
  - [ ] Nothing in a signer change says "new phone for the same person" (`ChangeTerms` is hashed): only the
        phone that proposes knows, the others are asked to check by the words.
  - [ ] Names don't cross during setup, so codes can only be named on this phone.
- [x] Fifth review of the phone screens and the shared half of the second computer review (2026-12-26, branch
      `bonsai-phone4`): why a cancel didn't get out is sorted in Rust (`NotSentBecause`), no copyable address
      where money isn't safe, Home says what is tied up, the last day of an approved payment nobody sent.
- [x] The Linux app run for real (2026-12-26, `bonsai-desk4`): a real window, local regtest and relay, CLI
      signers. Create, pay, limit, cancel, change of signers, closing the app midway, servers down, a linked
      computer. What it found is fixed: names lost after a change of signers, one line per vault move, the
      amount at the new address, wide gradients without a GPU driver ([app-notes.md](app-notes.md)), Create
      vault always in view, one time for a cancel. Left: the same run on Windows and macOS, and a release build.
- [ ] Drop `GradientFill` once Flutter stable has the fix for wide gradients without a GPU driver: reported
      and fixed upstream (flutter/flutter#196865, #196997), in beta 3.52.0-0.2.pre, still wrong in 3.50.4.
      A comment asking for it in 3.50 is drafted; the user decides whether to post it.
- [ ] The site's docs, home page words and privacy policy describe the new vaults on branch `bonsai-docs`
      (2026-12-24). They reach `main` when the new vault ships, not before: the live site follows `main`.
      Then: set the release and the policy's date, and run `infra/site/stills.sh` for the share image,
      which still shows the old headline.
- [ ] `/showcase`, the home page's "Your share is on this phone" art and the store text still tell the
      FROST story.
- [x] A separate new app (user decision 2026-12-26, branch `bonsai-phone4`): `cash.zafe.app`, "Zafe" (user, 2026-12-27; was "Zafe 2"), its own
      links, icon tile, release tags and certificates; the old app and its server stay until people have moved
      their money. The pages an update over the old app would have needed are gone; old invites and
      backups get one sentence, and Restore links the move-out guide.
- [ ] **(you)** Set up the new app's key, Firebase apps, GitHub environment and store listing
      ([`releasing.md`](releasing.md#only-the-owner-can-do)).
- [ ] **(you)** Move your own money out of the two old vaults in use on 2026-12-22 (five more were last opened in
      October or November). The guide is `/docs/old-vaults`; the wallets that can pay the new address are on `/docs/receive`.
- [ ] Check again which wallets pay a vault (`/docs/receive#wallets`, read in source 2026-12-26): Zodl for iPhone
      (no public code for 3.24.0), Edge (on NU8 zingolib since 4.53.2), Unstoppable and Brave are
      unchecked, and so is Vizor's Send with Private queries on (its own vault moves stop then). Gemini
      withdraws to unified addresses; only the press quotes it on these (December 2026). No wallet app has paid a vault for real yet;
      the library Zodl's SDK pins (`zcash_client_backend` 0.26.0) paid one in a test wallet.
- [ ] A small update of the old app (branch `old-vaults`), once the new one is out: a line and a button to the new app
      on **Move your money out** and on "No new vaults for now", and the same answer when it scans an
      `/invite` link, `cash.zafe.app://` or `zafe-invite-v5`. Its label could become "Zafe (old)".
- [ ] The new app's launch splash still has the dark tile, unlike its icon.
- [ ] **(you)** The new server: pick its name, then steps 3 to 7 of `two-servers.md`. Don't merge `bonsai`
      into `main` before them.
- [ ] No alert when a server is down or its disk fills up, for either server.
- [ ] NU8 in `ths` for regtest: `feat/nu8` in `~/zcash/thus-spoke-zakura`, not posted; conflicts with
      ths#479.
- [ ] Waits on others: the Bonsai audit. Useful: librustzcash#3783, and a `zcash_keys` release with #3777 (merged) and
      #3852 (open), which replaces our own ZIP 48 policy encoding and identifier (`zafe-bonsai/src/vault.rs`). Our issue: librustzcash#3825 (lock time silently ignored); offer to write the PR once a maintainer replies.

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
- [x] Backup **Copy as text** and **Copy words** show "Clears in 42 s if Zafe is open" (computer: "On the clipboard for 42 s"), then "No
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
- [ ] The mover's waiting room updates only on the next vault refresh (up to a minute in
      the emulator run): refresh it when an arrival lands.
- [x] Move links open the new app (2026-12-26): `/move-server` beside `/invite` (the old app claims `/move`),
      `cash.zafe.app://move-server#`, a site page, and Settings › Server › I have a move link (paste or scan) for
      when the server that would carry the notice is dead. Not tried on a phone yet.
- [ ] A linked computer hears of a move only through the old server: with that one dead it must be linked again.
- [ ] A second listed server per network (a standby relay at another provider, with a
      restore drill; `docs/relay-move.md` §5). With one preset per network in
      `relay_presets.dart`, the Status screen's 6-hour move suggestion
      (`suggestedServer`) never finds another server, so it never shows.
- Known limit: after a switch a phone stops reading the old relay's notices, so only
  stragglers and followers detect `TwoMoves` (`docs/relay-move.md` §9).

## Mainnet and releases

State on 2026-10-27: mainnet beta on Google Play (live since 2026-10-16) and as GitHub
APKs (newest `mainnet-v0.1.22`, 2026-10-22); `relay.zafe.cash` last promoted 2026-10-22;
no external audit yet.

- [ ] **(you)** External security audit (`docs/audit-scope.md`); record the audited
      commit here. It is the last mainnet gate; the beta label stays until then.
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

## App

- [ ] **Faster sync (0.1.32)** (2026-12-21): `sync::run` waits on every request in turn:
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
- [ ] Rename a vault: carry the local name in backups. A vault-wide name needs a signed
      event and a `VAULT_EVENT` bump *(idea)*.
- [ ] Batch payments: edit a recipient in place (today: remove and re-add).
- [ ] "Check my backup" later (type the passphrase again).
- [ ] Import a vault as view-only (auditor mode from a UFVK).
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
- [ ] **Needed before an iOS release (macOS too):** keep the vault files and the log out of iCloud, device and Time Machine
      backups (`isExcludedFromBackup` on `ZafePaths`' folders). Nothing sets it yet; Android's backup is off.

- [ ] Build and run at all.
- [ ] Associated Domains (`applinks:<host>`) and the team's app ID in the AASA
      (`ZAFE_IOS_APP_IDS`).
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

## Relay

- [x] Other members resend a dropped transaction from the signed bytes the log's
      broadcast carries (`SignedBroadcast`, `VAULT_EVENT` 12, 2026-11-14).
- *(idea)* Compact the log (old commitment batches); hide the author key in entry headers.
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

- [ ] *(upstream)* Drop the patch in `app/third_party/flutter_secure_storage` (a missing Keystore key
      replaces nothing; app-notes "A missing key replaces nothing") once flutter_secure_storage #1298 is
      fixed in a release: back to pub.dev, and `scripts/keystore-test.sh` must pass on that release.
- [ ] librustzcash: a PR for #3372 (make the sync steps public; #1566 did it in 2024, never
      reviewed), a comment on #3035 with the testnet NU8 deep-fork case, and a new issue for
      `sync::run` repeating "rewinding to h-10" forever when `truncate_to_height` is a
      no-op. Drafts for the user's review first.

- [ ] ZIP 48 text ([zips#1590](https://github.com/zcash/zips/pull/1590), merged 2026-12-22): three remarks, a
      draft for the user's review, not posted.
      1. **The version byte.** The policy file got a new field (`start`) but its version is still 1. A reader
         can't tell an old file from a new one by its version, only by failing to parse it: the old count is
         read as `start`. Proposal: make this layout version 2, or say that version 1 was never used before
         the change.
      2. **The agreed order.** Cosigners must be listed "in an agreed order", and the identifier depends on it,
         but the text doesn't say how to agree. Two wallets that list the same people differently show
         different identifiers for one policy. Proposal: name a default order that every wallet can work out.
         Zafe sorts by the members' first public keys. The cost: the identifier covers no keys, so an order
         by key makes it depend on them a little; sorting by seed fingerprint would avoid that.
      3. **The commitment as a MUST.** Two setups with the same identifier can hold different keys, because the
         identifier covers none. Only the address commitment shows a swapped key, and comparing it is a
         SHOULD. Proposal: at setup, before the first address is shown, every cosigner MUST compare the
         commitment (all 32 bytes).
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
- [ ] Stack plan: become the shared multisig layer other wallets build on. Tracked in
      `docs/stack-plan.md` (research: `docs/stack-design.md`), not here.

## Later (M3/M4, §16)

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
      test (click, UAC, refused UAC, relaunch, anchor kept); SignPath after the first unsigned release;
      winget; Sparkle once macOS is Developer ID signed (Settings links the release until
      then); zsync for the AppImage (full download today).
- [ ] Desktop first release: the owner's steps are in
      [desktop/release.md](desktop/release.md#the-owners-steps-in-order). Left before them: a
      build with the 2026-12-27 fixes (Linux file dialogs, `libgles2`, the Visual C++ runtime in
      the setup, password store on macOS), and a first run on Windows and a Mac.
- [ ] Touch ID on macOS once the app is Developer ID signed (the Keychain refuses an ad-hoc build).
- [ ] Linux: Zafe can't read the desktop portal's settings (it is undumpable from the start), so
      dark mode probably follows GNOME's setting only (seen: the read is refused; KDE not tried).
- [ ] Windows: testnet and mainnet share `%APPDATA%\Zafe\Zafe\shared_preferences.json` (the
      product name is one for SignPath): theme, sounds, Tor, app lock. No keys; server addresses and
      update records are kept per network.
- [ ] Windows updates without an admin prompt, the owner's choice for later. Today each update
      asks once, because Zafe sits in Program Files. A per-user install would drop the prompt,
      but then any program the person runs could replace Zafe's files. MSIX drops it too and
      keeps the files protected, but needs signing that Windows trusts.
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
- [ ] Payment disclosures (ZIP 311-style proofs for auditors).

## Tech debt and gotchas

- [ ] The e2e scripts' ports (relay 48797-48801, regtest 48xxx) are inside Linux's outgoing range
      (32768-60999), so another program's connection sometimes holds one and the script can't start
      (2026-12-25). Run it again, or move the ports below 32768. `ths faucet` also gives up after 29 s
      on a busy machine ("pending; run the same command").
- [ ] An open change of members watched from a payment's screen costs about 10 requests every 5 s
      (each bridge call opens its own desk and reads the log): 120 a minute of the 300. Sharing one
      desk between the calls of a refresh would halve it.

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
- [x] Zcash server list with latency and failover (2026-10-06).
- [x] Unapproved-spend alert (`spend_watch`, 2026-10-07).
- [x] Relay rollback and loss checks, restore onto a relay, "Follow the relay" (2026-10-07;
      AGENTS.md "Rollback and loss").
- [x] Versioned formats with `UnsupportedVersion`, "Update Zafe" notices (2026-09-30).
- [x] No telemetry: CI guard and a local scrubbed diagnostic report (2026-10-07).
- [x] Vizor core resynced to `4bff2e7` (`docs/vizor-reference.md` §11).

Security audit and races (2026-10-14, fixed by 2026-10-15; `docs/audit-scope.md`):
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
- [x] Stateless reveals could be reset by a hostile relay (found 2026-11-13): reveals are
      pinned now (setup `safety.pin`; recovery pin per (new identity, co-signer)), and the
      setup value is random per attempt (`safety.secret`), so rejoining never reuses it.
- [x] Version transitions: from v11 only current members raise the version floor or count
      as newer ("update Zafe" hint only; transition notes in the review doc).

Security review 2026-11, batch 2: seat moves (findings A, B, E; not committed yet,
2026-11-13):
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
- [x] Live emulator run (2026-11-16): a signed payment cancelled, a new proposal refused
      ("funds were just moved") until the sweep was deep, **Make it unsendable** (request
      shows 4.9999 TAZ), approved and sent; the cancelled one stops reading "can still be
      sent" once the sweep is 30 blocks deep.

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
- [x] thus-spoke-zakura #124 (Ironwood fix) merged 2026-10-01; #145/#146 (`ths stop`)
      fixed in 0.4.0; regtest runs through `ths` since 2026-10-04.

CI:
