# Zafe

**A shared vault for Zcash.** A group of members controls one address. Any member can see the
balance and propose a payment, and it goes out only when **k of the n** members approve.

Vaults are Zcash scripts with post-quantum keys (ZIP 48 with Bonsai signatures, since the NU8
upgrade). The balance and the payments are public; payments out can go to shielded addresses.

> **Status: being rebuilt.** Zafe's first vaults were shielded and used FROST, which Zcash has
> deprecated ([pqzcash#49](https://github.com/zcash/pqzcash/issues/49)). This branch replaces them
> and can't open them. If you have money in an older vault, move it out with
> [0.1.31](https://github.com/zafe-cash/zafe/releases/tag/mainnet-v0.1.31). The new vaults aren't
> finished, and nothing here has been externally audited.

Website: <https://zafe.cash> (the 3D walkthrough is at
[`/showcase`](https://zafe.cash/showcase)).

## How it works

- **Vault keys**: each member's phone makes its own key. Members compare four words on a call, so
  nobody can slip in. There is no shared secret and no key ceremony.
- **No blind signing**: before approving, every member's app checks the payment itself: recipients,
  amounts, memos, change and fee.
- **One approval each**: a phone signs once, whenever it likes. The last approval sends the payment.
- **Spending policy** (optional): payments over a weekly limit wait before they go out. The network
  enforces the wait; members' apps enforce the limit.
- **Blind relay**: a small server forwards signed, HPKE-encrypted envelopes between
  members and sends content-free push notifications. It never sees keys, viewing keys,
  amounts or addresses, and can't spend. Each vault picks its relay at creation and can
  move to another one later ([`docs/relay-move.md`](docs/relay-move.md)); anyone can run
  one ([`infra/relay`](infra/relay/README.md)). The app calls it the "server".
- **Backups**: each member can export an encrypted backup of their key and the vault's setup
  (Argon2id + XChaCha20-Poly1305).
- **On the phone**: optional Tor for every connection (embedded arti, fail-closed), an
  encrypted wallet database (SQLCipher), an unlock to approve or send, several vaults
  per phone (a fresh identity each), invite links, and viewing keys for auditors.
- **Versioned formats**: every envelope, log entry, event, API body and on-device file
  carries a format version, and older apps are told to update instead of misreading.

The full design is in [`spec.md`](spec.md).

## No telemetry

Zafe has no analytics, no crash reporting and no third-party SDKs that phone home, in the app,
the relay or the site. When something breaks, the app keeps a short error log on the phone
(addresses, keys, links, amounts and vault ids removed before it is written). Settings >
App > Diagnostic report shows it in full; it leaves the phone only if you share it. CI
fails if a telemetry package is added (`scripts/check-no-telemetry.sh`).

## Repository

```
crates/zafe-core    vault log, setup, messages, server moves, linked computers, backups
crates/zafe-proto   identities, signed/encrypted envelopes, relay API types
crates/zafe-relay   the blind relay (axum + SQLite), push notifications (FCM)
crates/zafe-cli     `zafe`, a headless member used for tests and scripting
app/                Flutter app (Android today; iOS not yet built) with a Rust bridge
                    (flutter_rust_bridge) in app/rust
infra/regtest       regtest through `ths` (Zakura + lightwalletd, NU7 at height 1; Docker)
infra/relay         relay Dockerfile and deploy recipes (Fly.io or a VPS); the hosted relays
                    (testnet.relay.zafe.cash, relay.zafe.cash) are deployed by CI
infra/site          the website (Astro, static, strict CSP): home, /download, /docs,
                    /showcase, /join
scripts/            end-to-end scripts, benchmarks, brand and illustration generators
docs/               tracker (what's next), relay moves, releasing, brand, website and SEO
                    decisions, design references, illustration guide
.claude/skills/     project skills for agents: brand palette, logo design, landing page
```

## Build and test

Rust (CI runs the latest stable with `-D warnings`; the minimum is `rust-version` in
`Cargo.toml`):

```bash
cargo fmt --all && cargo clippy --workspace --all-targets
cargo test --workspace

# ZIP 2005 key-derivation vectors, checked independently in Python
python3 scripts/check_zip2005_vectors.py

# Live regtest (Docker): an in-process end-to-end spend
cargo test -p zafe-core --test regtest_e2e -- --ignored --nocapture
# Three separate `zafe` CLI members through the relay on regtest
scripts/m0-e2e.sh
# The same three move their vault between two relays
scripts/move-e2e.sh
```

App (Flutter 3.50.2, as in CI and `app/.fvmrc`):

```bash
cd app
flutter analyze lib test tool
flutter test test
flutter build apk --debug --target-platform android-arm64
```

`scripts/app-harness.sh` runs a local relay, regtest and two CLI members, so a single phone
or emulator can go through vault creation, payments and approvals. Network endpoints are
build-time `--dart-define`s (`ZAFE_NETWORK`, relay and lightwalletd URLs; defaults point
at a local regtest).

Website (Node 24, as in CI):

```bash
cd infra/site && npm ci && ./build.sh     # → dist/; fails on any inline script or style
```

Pushes to `main` deploy it to Cloudflare Workers (`.github/workflows/site.yml`); see
[`infra/site/README.md`](infra/site/README.md). Android releases:
[`docs/releasing.md`](docs/releasing.md). Relay deployment:
[`infra/relay/README.md`](infra/relay/README.md).

Contributor notes, invariants and gotchas are in [`AGENTS.md`](AGENTS.md); open work is in
[`docs/tracker.md`](docs/tracker.md).

## License

Licensed under either of [Apache License, Version 2.0](LICENSE-APACHE) or
[MIT license](LICENSE-MIT), at your option. Exceptions, listed in [`app/NOTICE`](app/NOTICE):
code derived from Vizor (mainly `app/lib/src/core`) is Apache-2.0 only, as upstream; the
icons in `app/assets/icons/patina` are derived from Phosphor Icons (MIT); bundled fonts
are under the SIL Open Font License 1.1 (`app/assets/fonts/licenses`).

Unless you explicitly state otherwise, any contribution intentionally submitted for
inclusion in the work by you, as defined in the Apache-2.0 license, shall be dual licensed
as above, without any additional terms or conditions.

## Acknowledgements

The app's architecture and parts of its UI component library are derived from
[Vizor](https://github.com/chainapsis/vizor-wallet) (Apache-2.0); see
[`app/NOTICE`](app/NOTICE). Built on the librustzcash crates.
