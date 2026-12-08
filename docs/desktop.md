# Desktop app (Windows, Linux, macOS): plan

Status 2026-12-07 (branch `desktop`, not released): Linux, Windows and macOS build in CI
(`desktop-build.yml`, testnet artifacts). Built: runners and app IDs, the sealed password store,
unlock and idle lock, one instance, Local AppData, desktop navigation and list/detail panes
(code only: they never render, because `app.dart` wraps the shell and every page in the 560 px
`AppColumn`; replaced by the approved design in [desktop/design.md](desktop/design.md), being built),
tray and keep-running, OS notifications, Firebase stubs. Run on Linux (Xvfb); Windows and macOS
compile but were never run here. Anchored nonces are wired in the bridge (2026-12-08:
TPM counter store when `anchor.bin` exists, memory store otherwise, sleep hooks in the runners,
the installer step, VM detection; rollback-parity.md §6b and §6g). UI built 2026-12-08 (design
frames 25-29): the Status security chip card and **Secure this computer** dialog
(`desk_security_chip.dart`), the VM dialog and gate (`desk_machine_gate.dart`), Decline off after
a fail-closed refusal, and the seat card on desktop and phone (`seat_elsewhere.dart`). Linked computer:
backend built 2026-12-08 (step 2a: relay readers, `link`, `view`, `zafe link`; see "Linked
computer: backend (2a)" below); bridge and screens not built yet. Installers: Windows setup, .deb, AppImage, .dmg
(CI). Secret screens are excluded from screen capture on Windows and macOS.

Research behind this plan:

- [What the field does](desktop/research-landscape.md): Safe, Nunchuk, Keeper, Casa, Sparrow,
  Ledger, Trezor, Zkool, Zingo, Frostsnap, Signal, WhatsApp, 1Password and more, with per-cluster
  [notes](desktop/notes/).
- [Phone and computer for one person](desktop/research-multidevice.md): what a seat on two
  devices does today, options, a phased design. Traced in code, not run.
- [Desktop experience](desktop/research-desktop-ux.md): screen-by-screen audit, layout and
  wireframes, capabilities ranked, platform matrix, security, distribution, 18 open questions.
- [How Vizor ships desktop](desktop/research-vizor.md).

## Decisions taken here

These came out of the research. The user still has to decide the items under "Open decisions".

- **One seat lives on one device.** No sync of keys, ever. Two live copies of a seat split the
  inbox (`node::respond` acks requests it holds no nonces for, so it deletes the other copy's
  requests), retire each other's one-tap pools (`PoolReset`) and race pushes. A *raw copy* of
  the state directory also duplicates nonce files: with re-randomized FROST, a share is
  `z = d + e·ρ + λ·c·(s + α)`. The binding factor ρ hashes the verifying key, the message and
  every commitment (frost-core 3.0.0 `lib.rs:413-445`), so two packages can never share ρ.
  Two signings with one nonce pair therefore leave three unknowns in two equations, but three
  signings reveal the share. Android excludes the directory from backups; desktops don't.
- **The desktop is a full member app first.** People with a phone get a *linked computer*
  later: it views and drafts, never holds the seeds, the share or `sk`, and the phone signs.
  This is the Signal/WhatsApp model and Safe's split. Vizor's Wallet Link (a one-time copy of
  the seed) is the clone case here.
- **Layout: resizable, one code base.** Default 1200×780, min 940×560 (a 1366×768 laptop at
  125 %). The look is [desktop/design.md](desktop/design.md): a floating sidebar and one
  centred focus per screen, never the phone layout and never panes side by side. The payment
  review shows full addresses and signers at once. No shortcut approves, rejects or sends.
  Vizor's fixed window sizes don't fit a 1366×768 laptop at 125 %.
- **No push on desktop.** Firebase stays off desktop: `_registerPush` runs on Android and iOS
  only. While Zafe runs it long-polls `/v1/wait` and posts OS notifications. On Windows and
  macOS, closing the window keeps it running in the tray or menu bar (asked once, at the first
  close). Linux trays are unreliable: there it checks only while open, and Settings says so.
- **No camera in v1.** QR codes come in by pasting, dropping or choosing an image
  (`mobile_scanner` 7.4.2 has no Windows or Linux camera; webcams are the largest bug class
  in desktop wallets).
- **Desktop builds never ship Firebase.** `firebase_core` declares Windows, and its CMake
  downloads the Firebase C++ SDK at build time. Desktop builds must not pull it in, which needs
  a build-level exclusion; the spike decides how. `scripts/check-no-telemetry.sh` covers
  desktop too.

## Launch blockers (any build that holds a seat)

1. **Signing state on local, non-roaming storage.** `ZafePaths` uses the app support directory
   (`zafe_paths.dart:37`). On Windows that is Roaming AppData (`path_provider_windows` 2.3.0
   `path_provider_windows_real.dart:119-120`). Move it to `%LOCALAPPDATA%` on Windows,
   `$XDG_STATE_HOME` on Linux, and on macOS Application Support with backup exclusion on
   `signing/`.
2. **A gate always exists.** `UnlockOutcome.noScreenLock` counts as allowed
   (`device_auth.dart:20`): on Windows without Hello, and on Linux where `local_auth` has no
   implementation, every gated action would run unasked. Secrets per OS:
   - macOS: Keychain items that stay on the device and don't sync, unlocked with Touch ID or
     the login password.
   - Windows: DPAPI lets any process of the user decrypt, so an app passphrase (Argon2id, the
     backup parameters) wraps the seeds and material. Windows Hello unlock comes later, through
     a key Hello holds.
   - Linux: an app passphrase only, with no keyring dependency. A locked or missing Secret
     Service locked Signal users out of their database.
3. **One process.** A lock per state directory. A second launch focuses the first and forwards
   `zafe://` links. Leader files and pool top-up aren't written for two processes.
4. **"Your seat is on another device" guard**, derived from the log. A journal of this device's
   own appended entry hashes is written before each append. An entry by our key that isn't in
   the journal parks the seat: delete the nonce files, stop `respond`, pool top-up and push,
   and show a Needs you card with **Use this device** / **Remove from this device**. Before
   building it, trace false positives against the background isolate, relay moves (the same
   bytes on two relays), reseed and the CLI. A false positive deletes a real signer's nonces.

   **False-positive trace (2026-12-07, no code yet).** Own entries are created in three places:
   `append_on` (`node.rs`, every event), the setup's `Created` entry (`node.rs`, keygen step)
   and `VaultMoved` (`relay_move.rs`). Each attempt builds a new `LogEntry` (fresh encryption
   randomness), so the journal records the **hash of the whole entry**, durably, before each
   `append_entry`, as one file per hash (no lock between the app and its background engine,
   which share the directory). Then:
   - *Background engine, retries, conflicts:* every attempt goes through those three sites, so
     each is journaled first; a journaled entry that never landed is harmless.
   - *Relay move:* the copy on the new relay is the old relay's entries byte for byte (reseed
     and `catch_relay_up` upload raw entries), so their hashes are known; writes after the
     switch go through `append_on` again.
   - *Reseed:* uploads entries already in this device's copy; nothing new.
   - *First run after the update, and a restore:* the journal starts as **every own entry in the
     first verified load** (relay log, not just the copy), because a restore is already the
     person saying "use this device" (blocker 5). Only own entries that appear after that park
     the seat. A restore racing a still-running old device parks one of them: a true positive.
   - *Seat moves:* the new seat has a new key; entries by the old key are the seat-move flow's,
     not this guard's.
   - *CLI:* its own home and identity; never shares one with the app.
   - *Unreadable journal:* an error that stops signing on this device, never a fresh journal
     (a fresh one would trust a rolled-back image).
   What a false positive costs: nonce files deleted means the member approves again (liveness,
   not funds; a pinned round dies and the others approve again, as for a lost phone).

   **Core built (2026-12-08), no UI yet.** `zafe_core::seat_guard` and `node/seat.rs`, as
   traced above: the journal is `<log dir>/<vault id>.journal/` (one empty file per entry
   hash, written through `journal_own` before every append attempt), seeded once by a
   verified load (`.seeded`), parked by `.parked` (`SEAT_PARKED` 1: entry index, time of
   detection). `load_vault` returns the seat as data; parked or unreadable refuses every
   write, `respond`, approvals, own shares and top-up, and discards the vault's nonces in
   whichever store is in use (`discard_every`/`forget_every`; a failed discard never changes
   the refusal and is retried on the next writable open). Each journal file is fsynced on every OS;
   its directory is fsynced on Unix. Restore resets the guard only after the copy is written
   (`install_log_copy`) and again when Dart adds the restored vault (`restart_seat_guard`,
   next to the pool-reset mark); a backup of a vault already here installs nothing.
   `use_this_device` (from parked or unreadable) discards this device's nonces, asks for a
   `PoolReset`, removes `.seeded` (unreadable: the whole journal), so the next load trusts
   what is logged. A seeding failure (disk full) still loads, as Here and unseeded; the
   write after it fails with `SeatJournalFull` ("not enough space to record this device's
   entries"). Repair help (`help_repairs`) and `request_signatures` check the seat too.
   Bridge: `seat_status`, `use_this_device`, `restart_seat_guard`, `forget_seat_guard`
   (Dart's remove path), `register_push` refuses, `list_proposals` returns the list without
   writing, `answer_signing_requests` answers nothing. CLI: `zafe seat status`,
   `zafe seat use-this-device`. Tests: `crates/zafe-core/tests/seat_guard.rs`, plus
   `following_the_relay_keeps_the_seat` in `relay_rollback.rs`. It runs on phones too.
   **Accepted false negatives** (the guard stays quiet): seeding trusts the log as it is at
   the first load, so an entry another device wrote before then is never flagged; a wiped log
   directory (copy, journal and `.seeded` together) is a first run; a device that only
   responds and never appends is never seen (the canonical-round rules bound what its shares
   can sign); a relay that forks the log can hide the other device's entries from this one.
   UI (2026-12-08): a Needs you card on desktop and phone (`seat_elsewhere.dart`,
   `seat_provider.dart`, status read after each proposals refresh) with **Use this computer** /
   **Use this phone** (unlock, `use_this_device`, refresh, push registered again) and **Remove
   from this computer** (the existing remove path); the unreadable journal gets its own wording.
   Open: a parked device's push token stays on the relay until it leaves; `at` is when
   this device noticed (entries carry no time); the seat-move test covers a full repair but
   not an old key writing between the log's switch and the relay's finish; the journal is
   never pruned and every check lists it.
5. **Restore says it moves the seat.** One line on the restore screen. No desktop restore is
   offered as a way to "use both".
6. **Platform fallbacks.** Save instead of Share (Linux `share_plus` throws on files), and a
   desktop half for each Android method channel (`copySecret`, `SecureScreen`, haptics and
   the others). The privacy cover must not blank the window on every focus loss
   (`app_lock.dart:59`). Payment sounds (`xyz.zafe/payment_feedback`) have a desktop half
   in each runner, behind the same Settings switch; a desktop never falls back to haptics.
   Linux plays the Android `.ogg` files from `data/sounds` through a GStreamer `playbin`
   (`payment_sounds.cc`; no sink or plugin means silence). Windows (`PlaySoundW`) and macOS
   (`NSSound`) play WAV, with no Vorbis decoder we can count on, so their build runs `scripts/sounds/sounds.py`, the
   generator the `.ogg` files come from, and bundles its WAVs (CMake at configure time; an
   Xcode script phase). Python 3 is a Windows and macOS build dependency for that.

Residual risk, still open (see decisions): a whole-machine snapshot or VM image includes the
keystore. Restoring one twice while a payment waits for this seat, with a dishonest co-signer
leading the round, can still produce three signatures from one nonce pair. Binding nonce files
to a device secret closes copies to another machine or profile, not snapshots. The guard does
nothing here: the journal rolls back with everything else, and an interactive share leaves by
envelope, so a rolled-back copy that only signs writes nothing under its key and never trips it.

## Updates (release scope, decided 2026-12-08)

The first desktop release ships with updates; none exist today (phones use Play in-app updates).
- **Feed:** a small JSON feed of the latest version per platform and network, signed with a
  dedicated update key (not the code-signing key), published with each release.
- **Windows:** the app checks the feed and shows the existing update card; one click downloads
  the new installer, checks its signature and hash, and runs it (one UAC prompt, per-machine).
  An in-place upgrade never runs the uninstaller, so the TPM counter and anchor stay. Also list
  Zafe on winget.
- **Linux:** the signed apt repository (updates through the system updater); the AppImage gets
  the update card and zsync deltas.
- **macOS:** Sparkle with an EdDSA-signed appcast.
- **Rules:** never during a send or signing step; a relay or network upgrade's
  `UpdateRequired` leads straight to the installer.
- Order: after the linked computer.
- **Built 2026-12-08, not run** ([desktop/release.md](desktop/release.md)): the release
  workflow (draft release, `SHA256SUMS`, attestations, SignPath passes off until configured),
  the signed feed at `zafe.cash/desktop/<net>/latest.json`, the Windows installer and AppImage
  paths, the flat apt repository. Not yet: winget, zsync, Sparkle (macOS links the release).

## Phases

1. **Desktop member app** (Windows, Linux; macOS written and compiled in CI, never run here).
   Includes the launch blockers, then navigation and payment review, list and detail split,
   Send as one form, background watch, and signed installers with update checks behind the
   existing update cards. Packaging: a signed installer on Windows, AppImage + `.deb` on Linux,
   and a notarized DMG on macOS.
2. **Linked computer.** A reader key granted and revoked by the member (modelled on the
   pending seat key; `RELAY_DB` 9, new routes, no `VAULT_EVENT` bump). Linking is a QR code
   plus four words. Drafts go by QR first, over the relay later. Needs its own review: it
   changes the `alpha` rule ("never leaves the members") and "drop envelopes from non-members".
3. **Hand-over with a new key** (`VAULT_EVENT` 13, every member gated) and auditor mode from a
   UFVK.

Later or never: [research-desktop-ux §8](desktop/research-desktop-ux.md#8-scope).

## Decided by the user (2026-12-06)

- **Launch scope: wait for both.** Desktop ships once the member app *and* the linked computer
  work, so phone owners are never pushed to put a second seat on a computer.
- **Snapshot residual: find a mitigation**, not accept it. The design is in progress, and its
  exact remaining residual goes back to the user before it is settled.
- **Publisher: unsigned testnet builds** with sha256 checksums for now; signed releases under a
  company before mainnet. Apple's Developer ID shows the account's legal name (an organization
  needs a D-U-N-S number); Microsoft's Artifact Signing serves individuals only in the USA and
  Canada, elsewhere an OV certificate from a CA.
- **Signing parity** (2026-12-07): a computer gets a phone's guarantees, one-tap included, by
  keeping signing nonces where no restore brings them back ([rollback-parity.md](desktop/rollback-parity.md):
  TPM counter anchor at launch, created by the installer; memory anchor as the fallback). In a
  VM: no seat, linked computer only. G1 v1 and v3
  ([g1-design.md](desktop/g1-design.md)) were rejected for parity.
- **Nonce rollback** ([nonce-rollback.md](desktop/nonce-rollback.md), 2026-12-07): the local rules
  R1-R4 ship, and **anchored nonces before desktop launches** (see Signing parity above). The
  silent-signer swap goes: a
  2-of-3 with a silent round-1 member may cost one more tap.
- **`alpha` rule amended for the linked computer**: `alpha` never leaves the vault's members
  *and their linked computers* (a UFVK holder learns nothing from it). The linked computer still
  never holds seeds, a key share or `sk`.
- **Linked computer, 2a choices** (2026-12-08): co-signers don't see links yet (needs a log event, phase 3);
  drafts by QR in 2a, over the relay in 2b; the link check is the QR secret, four words and a
  2-minute expiry (not the commit-reveal of seat recovery); 2 readers per member, pruned
  after 90 days unseen.
- **App ID `cash.zafe.Zafe`**, testnet `cash.zafe.Zafe.Testnet`. It names the data directories
  and keychain entries, so it can't change later.

## Found on the way

- A restored phone may approve a proposal again and then reject it, after the old phone
  released a share (`node::approve` lets anyone holding no nonces re-approve;
  `node::reject` then sees its own nonces). It's bounded, because "possibly signed" stays
  set, but "reject never follows a released signature" fails for it. Traced in code, not run: it is
  unconfirmed that replay accepts the second approval or that the app offers it. Needs a test
  (tracker).
- `app/tool/screens/welcome_render_test.dart:68` taps a "Server settings" label that `app/lib` no longer has.

## Linked computer: backend (2a)

Built 2026-12-08 to [research-multidevice.md](desktop/research-multidevice.md) §2d and §3.2
step 2a: relay readers (`RELAY_DB` 9, `/v1/reader/*`), `zafe_core::link` (code, hello, words,
sealed view material, `link::read`), `zafe_core::view::ViewMaterial`, a view-only wallet,
`zafe link` and `scripts/link-e2e.sh`. Tests: `crates/zafe-relay/tests/readers.rs`,
`crates/zafe-core/tests/link.rs`. Not built: the bridge, the screens, the site page "Phone and
computer", drafts and names over the relay (2b), the relay-move notice to the computer.

Open:
- **The computer confirms the words too.** The spec has only the phone tap **Words match**.
  Someone who photographed the code can race the phone: the computer would pin their hello
  and take their vault while the phone says the words differ, and the person hands out the
  wrong receive address. Built fail-closed: the computer takes material only after its own
  Words match (`Pinned::words_match`), and a second valid hello before that is `Contested`.
  The computer screens need that tap (frame copy: "Same words on your phone?").
- **A seat move ends a link with a plain 403**, not `READER_REVOKED` (the relay deletes the
  rows at seat finish). The computer can tell from its log copy that its owner left
  (`LinkError::OwnerLeft` in `load_view`) once the log shows the switch; the bridge must
  show "Unlinked" for that case too.
- **The tombstone is relay-asserted and unsigned**, so a dishonest relay can make a computer
  delete its data. Data loss only (the phone can link again); a signed revoke would need the
  member's signature to travel to the computer.
- **Grant takeover by another member**: a reader key granted by one member can't be granted
  by another, so a co-member who saw the code and grants first blocks the honest phone (403):
  show a new code. Fail-closed, but the phone needs copy for it.
- **Compile-time split**: core keeps the computer side (`view.rs`, `link/computer.rs`) free of
  `VaultMaterial` (checked in `tests/link.rs`, with a no-conversion assertion). The proof the
  spec asks for, no `VaultMaterial` function reachable from the view-mode bridge surface,
  comes with the bridge.
- **Pending link state at rest**: `PendingLink::from_parts` rebuilds a pending link from its
  seeds and code; the bridge must keep both sealed (the secret `s` is in the code) and drop
  them after 2 minutes or once linked.
- **Relay moves reach the computer** (2026-12-08). When the phone applies a switch it calls
  `phone::notify_readers_moved`: for each of its live readers not yet granted on the new
  relay it sends `LinkMessage::Moved { to, label }` through the old relay, then grants
  there (idempotent; the CLI does it in `followed`). The computer's `load_view` answers
  `LinkError::Moved { to: host }` while that notice from its pinned phone sits in its
  inbox; on the person's tap `computer::follow_moved` loads the new relay's log against its
  copy, needs the log's own `VaultMoved` to name that relay and label, and returns the new
  `ViewMaterial` for the caller to save. A dead old relay means no notice: link again.
  Not built: re-granting after a reseed of the same relay (the phone keeps no record of
  linked readers once the material leaves).
- **Word grinding** (review 2026-12-08): fixed. The words take a nonce the computer derives
  after pinning the hello and sends in its signed `Key`, so the phone shows words only once
  the computer answered it (`phone::await_words`), and a hello can't be ground to match.
  Bridge order: `grant` (records the grant, posts it and the hello) → poll `await_words` →
  "They match" → poll `send_material`; mismatch or back-out → `refuse`; launch →
  `revoke_pending`. Computer: `await_hello` → its own tap → `await_material`; mismatch,
  `Contested`, expiry or back-out → `abandon`.
- **`/v1/push/forget` and the seat-check routes take any signer**: forget deletes only the
  signer's own token row (a reader has none) and seat checks aren't tied to a mailbox, so a
  reader gains nothing there (`tests/readers.rs`).


## Linked computer: app (2a and 2b)

Built 2026-12-08 to [linking-ux.md](desktop/linking-ux.md) §10: the bridge (`api/link.rs`
phone, `api/linked.rs` computer), the phone screens, drafts over the relay and the desktop
frames 30 to 34. Tests: `app/rust/tests/link_bridge.rs`, `app/test/linked_computer_test.dart`,
`tool/screens/link_mock_render_test.dart` (the real screens).

Open (built fail-closed):
- **The computer's kind is in the link code** (`LinkCode.device`, appended before release),
  so the phone's own rows read "Linux computer". A computer this phone didn't link has no
  verified kind and reads "Computer" (the mock says "Linux computer").
- **Unlinked keeps the data until Remove vault** (frame 34). §2d said the computer deletes
  its data on `READER_REVOKED`; the tombstone is unsigned, so deleting on it lets a relay wipe
  a computer.
- **A backup doesn't carry the phone's record of its computers**, so a restored phone shows
  its own computer as "a computer you didn't link" once (the copy allows for it).
- **Two pending records**: core's `LINK_PENDING` (what a launch revokes) and the app's
  `LinkRecords` pending row (so a computer mid-link is never "unknown"). The app drops its row
  after the launch sweep.
- **A draft's age is the computer's claim**, bounded by the phone's clock (future-dated
  beyond the request skew is refused, past ten minutes is dropped).
- **The delayed "you linked a computer" notification is Android only** (Workmanager); with
  notifications off it shows once as an in-app notice on Home.
