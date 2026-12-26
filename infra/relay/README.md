# Deploying the relay

The relay is one small binary with one SQLite file. It is blind (public keys,
ciphertext and metadata only), so the host never holds anything that spends or
decrypts funds, but it does see who talks to which mailbox and when: pick a host you
trust with that metadata, and keep access logs off.

The hosted relays run on one VPS through Path B, deployed by CI. There are two lines of
them, because a relay speaks one version only: the **old server** (`vps/`, relay API 2, the
vaults made up to 0.1.32) deploys from the branch `old-vaults`, and the **new server**
([`bonsai/`](#the-new-server-bonsai), relay API 3) from `main`. The order of the change and
each rollback: [`docs/two-servers.md`](../../docs/two-servers.md). The app calls a relay a
"server". Two paths:

| | Fly.io | VPS (Docker Compose + Caddy) |
|---|---|---|
| TLS | Fly's edge (`*.fly.dev` or your domain) | Caddy + Let's Encrypt, automatic |
| Files | `fly.toml`, `Dockerfile` | `vps/` |
| Cost (roughly) | shared-cpu-1x 256 MB + 1 GB volume | any 1 vCPU / 1 GB box |
| You do | `fly auth login`, create app/volume, secrets | a server, a DNS record, `bootstrap.sh` |

Runtime contract (both paths):

- `GET /health` returns `200 ok` when the database answers (`503` otherwise). `GET
  /v1/info` (JSON, unauthenticated, nothing about any mailbox) gives the versions, limits,
  whether the relay sends pushes, whether it needs a create token and its expiry rules:
  what the app's server list checks. The app creates new vaults only on a relay that
  answers it (a 404 shows as "Needs an update").
- `ZAFE_RELAY_LISTEN` (address) or `PORT` (then `0.0.0.0:$PORT`), default `127.0.0.1:8787`.
- `ZAFE_RELAY_NAMES`: every address apps reach this server at, without `https://`, separated by
  commas (`relay.example.com,old.example.com`; a port other than 443 and a path belong to it). An
  app signs each request for the address its vault has, and the server refuses (`421`) one signed for
  a name that isn't its own, so another server can't use what it was sent here. Unset, only
  apps on the same machine (`localhost`, `127.0.0.1`, the emulator's `10.0.2.2`) can use it.
  `vps/compose.yml` sets it from the domain in `.env`. When the server gets a new address, keep the
  old one in the list for as long as vaults still use it.
- `ZAFE_RELAY_DB`: SQLite path. It runs in WAL mode, so the `-wal`/`-shm` files sit next
  to it: the whole directory must be on persistent storage.
- FCM pushes (optional): `ZAFE_FCM_SERVICE_ACCOUNT=/path/key.json` or
  `ZAFE_FCM_SERVICE_ACCOUNT_JSON='<the JSON>'`. Never commit the key or bake it into an
  image (`.dockerignore` excludes the usual names). Without it pushes are only logged
  and phones rely on background checks.
- Rate limits (on by default): 300 requests/min per signing key (charged only after the
  signature verifies, burst 150) and 1200/min per client IP (burst 600); over them the
  relay answers `429` with `Retry-After`, and the app says the relay is busy. Tune with
  `ZAFE_RELAY_KEY_RATE` / `ZAFE_RELAY_IP_RATE` (per minute, `0` = off), or
  `ZAFE_RELAY_LIMITS=off`. Behind a proxy set `ZAFE_RELAY_CLIENT_IP_HEADER` (Fly:
  `fly-client-ip`, already in `fly.toml`; Caddy: `x-forwarded-for`, in `vps/compose.yml`),
  or every client shares the proxy's address. An IPv6 client counts by its /64 network. Never point it at a header clients can set
  directly.
- Creating a vault (mailbox) is free, so creations are capped too: 20 a day per client
  IP (burst 10; `429`), and 8 per signing key (`507`; the app uses a fresh key per
  vault, so one is normal). Tune with `ZAFE_RELAY_CREATES_PER_DAY` and
  `ZAFE_RELAY_MAX_VAULTS_PER_KEY` (`0` = off).
- There is no limit on the total number of vaults a relay holds (the mainnet beta is a
  label in the app, not a cap); the creation limits above are the anti-abuse bound.
- Request bodies are capped at 1 MiB (`413` above it).
- Long polls (`POST /v1/wait`): an open app holds one request for up to **25 s** so other
  members' activity reaches it at once. Any proxy in front must let a response take
  longer than that: Caddy's `reverse_proxy` has no response timeout by default (keep it
  that way, or set it above 40 s), and Fly's proxy idles out after 60 s. Each open app
  counts as one concurrent request on Fly, so `fly.toml` sets the concurrency limits to
  1000/1500. The relay caps waits at 2 per signing key, 64 per address (256 per IPv6 /48) and 4096 in total (over them:
  `429`); an older relay without the endpoint just makes apps fall back to polling.
- Storage quotas per vault (on by default): each sender may leave each member 256
  undelivered envelopes and 2 MiB, a vault keeps at most 64 MiB of undelivered envelopes
  (one sender a member's share of it: 64 MiB / members) and 512 MiB of vault log (one
  member at most half). So one member can't fill another's inbox, the vault's bytes or
  its log for everyone. A write over a quota is refused whole with `507 Insufficient
  Storage`; the app names which (an inbox, the vault's messages, its history, the
  server). Undelivered envelopes expire after 30 days (hourly pruning); the log is kept
  for good, so 512 MiB is a lifetime limit on one relay (about seven years at 10
  payments a day, one member's half about three and a half), and a move copies it. Tune
  with `ZAFE_RELAY_MAX_INBOX` (envelopes per sender and member),
  `ZAFE_RELAY_MAX_DELIVERY_MB` / `ZAFE_RELAY_MAX_LOG_MB` (MiB), `0` = that quota off, or
  `ZAFE_RELAY_QUOTAS=off`. An app refuses an inbox of more than 40 pages (20,000 messages), and a member
  with such an inbox can't write to the vault: keep members x `ZAFE_RELAY_MAX_INBOX` below that.
- Database cap (off unless set): `ZAFE_RELAY_MAX_DB_MB` caps the whole SQLite file
  (`PRAGMA max_page_count`). Past it writes answer `507` ("this relay is full"). At 90%
  new vaults stop, and so do writes from vaults created (or moved in) in the last 30 days,
  so established vaults keep the rest. Mailboxes are cheap (20 a day per IP), so a public
  relay needs it: size it to the disk, counting backups. The hosted relays use 1536 each,
  the default of `vps/compose.yml`; there it is changed in `.env`, not in `secrets.env`. Without a create token anyone can still fill a
  public relay with enough mailboxes made a month ahead; watch the database size.
- New vaults have less room, since anyone can make them (off when the server needs a create token: then
  whoever made a vault was let in). For each month of its age a vault may write a 96th of the database, at most
  16 MiB, to its history, and keep as much in undelivered messages; a history that was moved in doesn't count.
  A test measures it: setup of a 2-of-3 vault 41 KB, a payment 25 to 50 KB, a signer change 320 KB. One address may write a 48th of
  the database (at most 32 MiB) a day to vaults younger than 30 days, and one IPv6 /48 four times that; past it
  `429` with the time to wait. Then each new vault still has 128 KB of its own, and 8 KB more a day, so someone who
  shares the address can't stop its approvals. So one address needs about 43 days to fill a new server. Someone with 43 addresses can
  still do it in a day: **set a create token on a server that only friends use**. Tune with
  `ZAFE_RELAY_NEW_VAULT_MB` and `ZAFE_RELAY_NEW_VAULT_MB_PER_DAY` (`0` = off). Restoring a long history through one
  address takes days at that pace.
- From 70% of the database on, the server logs a warning each time it grows by a percent
  (`the database is 71% full`): point an alert at it.
- Reads stop at 16 MiB of entries or envelopes per page (at least one item), so no member
  can make a page too big for an app to read (64 MiB); pushes go out at most once per
  30 s per device token, with one trailing push when any were held back. Compose caps each
  relay at 768 MiB and Caddy at 256 MiB of memory.
- Expiry (on by default): every phone keeps the vault's history, so the relay deletes
  what nobody uses: a vault with no member request for a year, and a mailbox where no
  member but its creator made a request within 30 days of its creation (an abandoned
  setup, restore or move). Members' background checks keep a vault in use alive. Only the
  day of the last request is kept. Tune with `ZAFE_RELAY_IDLE_DAYS` /
  `ZAFE_RELAY_UNUSED_DAYS` (`0` = that rule off) or `ZAFE_RELAY_EXPIRY=off`.
- Private relay (optional): `ZAFE_RELAY_CREATE_TOKEN=<secret>` makes creating or restoring
  a vault need that token (header `zafe-create-token`; otherwise `401` with
  `www-authenticate: zafe-create-token`). Wrong tokens count against the per-IP creation
  limit. Everything else (joining, signing, reading) needs no token. Rotate it if a member
  leaks it; it is never logged. Put it in `secrets.env` (`server.env` for the separate new server): Compose hands that
  whole file to the server. Don't also list it under `environment` in the Compose file: that wins, and an
  empty default there turns the token off.
- An unfinished restore belongs to the member who started it until an hour passes without progress. Then
  another member may take it over: entries that match theirs stay, and theirs replace the rest.
- Upgrades migrate the database at startup, one way (`RELAY_DB` 12 here; the old line is at
  9). From 7 to 9 the tables of seat moves and recovery are dropped; older ones are refused.
  An image never opens a newer database. Don't start this version on an old server's
  database: the vaults in it can't be read by either app afterwards. Keep a backup before
  upgrading.
- Notes (`/v1/notes/leave`, `/v1/notes/read`; table `notes`) have no setting of their own.
  Each member keeps one signed note of fixed size per vault and a new one replaces it, so a
  vault holds at most 64. They count toward the request rates and the database cap, and go
  with the vault when it expires.
- SIGTERM shuts down gracefully.
- Exactly **one** instance per database. Don't scale out.

## The image

```bash
# from the repository root
docker build -f infra/relay/Dockerfile -t zafe-relay .
docker run --rm -p 8080:8080 -v zafe-relay-data:/data zafe-relay
curl http://127.0.0.1:8080/health     # ok
```

Debian slim, the relay binary and `sqlite3` (for backups). The entrypoint starts as root
only to `chown` the data volume (Fly volumes and bind mounts arrive root-owned), then
runs the relay as `zafe` (uid 10001) through `setpriv`. `docker run --user 10001 ...`
skips that step if the volume is already writable by uid 10001.

## Path A: Fly.io

One-time setup (you, logged in to your Fly account):

```bash
fly auth login
# 1. pick a unique app name and region, and write them into infra/relay/fly.toml
fly apps create zafe-relay-testnet
# 2. the volume (same region as primary_region)
fly volumes create zafe_relay_data --app zafe-relay-testnet --region fra --size 1
# 3. optional: FCM pushes
fly secrets set --app zafe-relay-testnet \
  ZAFE_FCM_SERVICE_ACCOUNT_JSON="$(cat ~/.config/zafe/fcm-service-account.json)"
```

Deploy (from the repository root; the build context is the Cargo workspace):

```bash
fly deploy --config infra/relay/fly.toml --dockerfile infra/relay/Dockerfile --ha=false .
curl https://zafe-relay-testnet.fly.dev/health
```

`--ha=false` keeps it to one machine (the default would create two, and a second machine
would have its own empty volume). The template turns auto-stop off: the relay must stay
up to receive envelopes and send pushes.

Own domain (optional): `fly certs add relay.example.com --app zafe-relay-testnet`, then
create the DNS records `fly certs show` lists (CNAME to `<app>.fly.dev`, or A/AAAA).

Backups on Fly: volumes get daily snapshots (kept 5 days by default; `fly volumes
snapshots list <vol id>`). For an extra copy:

```bash
fly ssh console --app zafe-relay-testnet -C \
  "sqlite3 /data/relay.sqlite '.backup /data/backup.sqlite'"
fly ssh sftp get /data/backup.sqlite ./relay-backup.sqlite --app zafe-relay-testnet
```

## Path B: a VPS with Docker Compose (the hosted relays)

`vps/compose.yml` runs Caddy (TLS) in front of the relay image, plus a backup sidecar.
The relay runs as uid 10001 with a read-only root filesystem, no capabilities and no
published port; only Caddy reaches it. Access logs stay off.

**Hosted old testnet** (`testnet.relay.zafe.cash` on an OVH VPS, Ubuntu 26.04): every push to
`old-vaults` that touches the relay builds the image, pushes it to
`ghcr.io/zafe-cash/zafe-relay` (tags `sha-<commit>` and `main`, with build provenance:
`gh attestation verify oci://ghcr.io/zafe-cash/zafe-relay:main -R zafe-cash/zafe`), and
deploys that digest. `vps/deploy.sh` on the server pulls it, backs up the database,
switches, waits for `/health` and **rolls back** to the previous image if it fails. Before any of that it starts the image once
without network or data and refuses it unless it answers relay API 2.
Actions > Relay deploy > Run workflow redeploys by hand.

One-time setup of a new server (Ubuntu/Debian, you have sudo over SSH):

```bash
# 1. DNS: an A record for the domain pointing at the server, DNS only (no CDN proxy:
#    Caddy needs the real connection, and a proxy would see every client IP)

# 2. two keys for CI (one per network), then the server setup: Docker, ufw (22/80/443),
#    unattended-upgrades, key-only SSH, the deploy wrapper and the two restricted users
#    (see "Deploy access" below), a root-owned /opt/zafe-relay
ssh-keygen -t ed25519 -N '' -C zafe-relay-testnet -f relay-testnet
ssh-keygen -t ed25519 -N '' -C zafe-relay-mainnet -f relay-mainnet
scp infra/relay/vps/bootstrap.sh infra/relay/vps/zafe-deploy ubuntu@<host>:
ssh -t ubuntu@<host> sudo bash bootstrap.sh "'$(cat relay-testnet.pub)'" "'$(cat relay-mainnet.pub)'"

# 3. the GitHub environment `relay-testnet` (deploys from old-vaults only) and its settings
gh secret set RELAY_TESTNET_SSH_KEY --env relay-testnet < relay-testnet
ssh-keyscan -t ed25519 <host> | gh secret set RELAY_KNOWN_HOSTS --env relay-testnet
#    (compare that host key with the one you see over your own SSH session)
gh variable set RELAY_HOST --env relay-testnet --body <host>
gh variable set RELAY_DOMAIN --env relay-testnet --body testnet.relay.zafe.cash
#    the mainnet key goes ONLY into the `relay-mainnet` environment (see Mainnet below)

# 4. deploy: Actions > Relay deploy > Run workflow (or push to old-vaults)
curl https://testnet.relay.zafe.cash/health     # ok
```

**Deploy access.** CI never gets a shell or the `docker` group (root-equivalent). Each
network has its own unix user (`zafe-testnet`, `zafe-mainnet`) and its own key, whose
`authorized_keys` line is `restrict,command="sudo -n /usr/local/sbin/zafe-deploy <network>"`;
sudoers lets that user run exactly that command. `zafe-deploy` (root-owned, installed only
by `bootstrap.sh`, header documents the grammar) accepts four commands: `sync <commit>`
(the server downloads `infra/relay/vps/` of that commit from GitHub and refuses a commit
that is not on `old-vaults`, the `BRANCH` in `/etc/zafe-deploy.conf`: CI sends no files), `secrets <fcm|litestream>` (validated env
lines; testnet may write only its FCM file), `check` and `deploy <digest> <domain>` (image
must be `ghcr.io/zafe-cash/zafe-relay@sha256:...`, domain pinned per network in
`/etc/zafe-deploy.conf`; mainnet re-checks that testnet runs the digest and its soak time
on the server). `deploy.sh` converges only its network's services, so a testnet deploy never
recreates mainnet containers, and the two relays sit on separate Docker networks. A leaked
testnet key can therefore choose an `old-vaults` commit and an image digest for testnet, and
nothing else; it cannot read or write mainnet's files or secrets, and cannot deploy mainnet.
What remains: both relays run under one Docker daemon on one host, and `zafe-deploy` runs
code from `old-vaults` (`deploy.sh`) as root, so anyone who can push there controls the
host, and a root exploit from the testnet container would reach mainnet. Protect `old-vaults`
(required reviews) and, for stronger separation, give mainnet its own host. To change the
wrapper, re-run `bootstrap.sh` (it is idempotent).

**Changing the wrapper or keys on a running server:** re-run `bootstrap.sh` as in step 2
above (idempotent; it also retires any old shared `deploy` user and makes `/opt/zafe-relay`
root-owned), then set the new key secrets. A testnet deploy fails between the two.

**Self-hosting without CI:** copy `vps/` to the server, write `.env` with
`RELAY_TESTNET_IMAGE=ghcr.io/zafe-cash/zafe-relay-bonsai:main` (new vaults; `zafe-relay:main` stays the old line) and
`RELAY_TESTNET_DOMAIN=<your domain>`, create `/var/backups/zafe-relay/testnet` owned by
uid 10001, and run `docker compose up -d`.

**FCM pushes** (optional): the relay reads `secrets.env` next to `compose.yml` if it
exists (mode 600, never in the repo or the image), with the Firebase service-account key
on one line, single-quoted so Compose takes it literally:
`ZAFE_FCM_SERVICE_ACCOUNT_JSON='{"type":"service_account",...}'`. The hosted relay gets it
from the `relay-testnet` environment secret `RELAY_FCM_SERVICE_ACCOUNT_JSON`, which the
deploy writes on every run (removing the secret removes the file). The app must be built
with the matching Firebase project's `google-services.json` (`docs/releasing.md`).

**Old mainnet** (`relay.zafe.cash`) runs on the same VPS as a
second relay (`relay-mainnet`, compose profile `mainnet`) with its own:
- volume and nightly backup (`backup-mainnet`, `/var/backups/zafe-relay/mainnet`);
- **Litestream** replica in object storage (`litestream-mainnet`; `restore-mainnet` brings
  the database back from it when the volume is empty);
- Caddy site block (`vps/mainnet/relay.caddy`, copied in by the mainnet deploy).

It never deploys from a push: **Actions > Relay mainnet > Run workflow** with the digest
testnet runs. The workflow waits for a **required reviewer** (the `relay-mainnet`
environment) and verifies the image's build provenance. Then, through the mainnet key's
forced command (`zafe-deploy`, see "Deploy access"), the server checks that testnet has run
exactly that digest for `min_soak_hours` (default 24), installs the compose files of the
workflow's commit, writes the Litestream and FCM secrets and runs `deploy.sh mainnet`,
which backs up, switches, health-checks and rolls back like testnet.

One-time setup (not done by CI):

```bash
# 1. DNS: an A record relay.zafe.cash -> the VPS, DNS only (no CDN proxy), like testnet (done)
# 2. the replica bucket: Cloudflare R2 bucket `zafe-mainnet` (done). Create an R2 API token
#    (R2 > Manage API tokens) with permission "Object Read & Write", scoped to that bucket
#    only; note its Access Key ID and Secret Access Key and your Cloudflare account id.
#    R2 encrypts at rest; there is no bucket versioning to turn off. Any other S3-compatible
#    bucket works the same (values below).
# 3. the GitHub environment `relay-mainnet`: required reviewers (not the person who
#    triggers the run, when there are two), deployment branches = old-vaults only
gh api -X PUT repos/zafe-cash/zafe/environments/relay-mainnet   # then set reviewers in the UI
#    The mainnet key exists ONLY as this environment secret: the testnet job's environment
#    has no access to it, and the VPS only lets it run the mainnet deploy.
gh secret set RELAY_MAINNET_SSH_KEY --env relay-mainnet < relay-mainnet
ssh-keyscan -t ed25519 <host> | gh secret set RELAY_KNOWN_HOSTS --env relay-mainnet
gh variable set RELAY_HOST --env relay-mainnet --body <host>
gh variable set RELAY_DOMAIN --env relay-mainnet --body relay.zafe.cash
gh secret set LITESTREAM_ACCESS_KEY_ID --env relay-mainnet
gh secret set LITESTREAM_SECRET_ACCESS_KEY --env relay-mainnet
gh variable set LITESTREAM_BUCKET --env relay-mainnet --body zafe-mainnet
gh variable set LITESTREAM_ENDPOINT --env relay-mainnet --body https://<ACCOUNT_ID>.r2.cloudflarestorage.com
gh variable set LITESTREAM_REGION --env relay-mainnet --body auto
# 4. the first promotion: the digest testnet runs (/opt/zafe-relay/deployed/testnet.json)
gh workflow run relay-mainnet.yml --ref old-vaults -f digest=sha256:<digest>
curl https://relay.zafe.cash/health     # ok
shred -u relay-testnet relay-testnet.pub relay-mainnet relay-mainnet.pub   # local copies
```

Litestream with R2 uses the S3 API with `force-path-style: true` and region `auto`
(`vps/litestream.yml`); that is R2's documented setup, but it has **not been run** against
the bucket from here: after the first mainnet deploy check `docker compose logs
litestream-mainnet` for upload errors and list the bucket's `relay-mainnet/` prefix.
After the first deploy, check a restore on a scratch machine before real funds arrive
(see "Backups").

Operations (as `ubuntu` with sudo, in `/opt/zafe-relay`, which is root-owned):

```bash
sudo docker compose ps
sudo docker compose logs -f relay-testnet
sudo docker compose exec backup-testnet sh /backup.sh once          # backup now
sudo bash deploy.sh testnet ghcr.io/zafe-cash/zafe-relay@sha256:<old> testnet.relay.zafe.cash </dev/null   # manual rollback
# mainnet: the same with `mainnet`, relay-mainnet / backup-mainnet and relay.zafe.cash
```

## The new server (`bonsai/`)

It shares the machine and Caddy with the old one, and nothing else.

| | Old (`vps/`) | New (`bonsai/`) |
|---|---|---|
| Names | `testnet.relay.zafe.cash`, `relay.zafe.cash` | `testnet.<name>`, `<name>`; the name is the one line in [`bonsai/name.txt`](bonsai/name.txt) |
| Branch, workflows | `old-vaults`; `relay-deploy.yml`, `relay-mainnet.yml` | `main`; `bonsai-deploy.yml`, `bonsai-mainnet.yml` |
| Image | `ghcr.io/zafe-cash/zafe-relay`, relay API 2 only | `ghcr.io/zafe-cash/zafe-relay-bonsai`, relay API 3 or later only |
| Compose project, files | `zafe-relay`, `/opt/zafe-relay` | `zafe-bonsai-testnet` and `zafe-bonsai-mainnet`, `/opt/zafe-bonsai` |
| Deploy users, wrapper | `zafe-testnet`, `zafe-mainnet`; `zafe-deploy` | `zafe-bonsai-testnet`, `zafe-bonsai-mainnet`; `zafe-bonsai` |
| GitHub environments | `relay-testnet`, `relay-mainnet` | `bonsai-testnet`, `bonsai-mainnet` |
| Data and backups | Docker volumes, `/var/backups/zafe-relay` | `/var/lib/zafe-bonsai/<network>`, a disk of fixed size |
| Replica (mainnet) | bucket `zafe-mainnet` | its own bucket and token; the old ones are refused |

**What a deploy can change.** CI sends an image digest and secrets, no files. The Compose file,
limits, wrapper and Caddy site come from `bonsai/bootstrap.sh`, which the owner runs on the
server, so a push to `main` can't change them. A deploy checks the image's version without data or
network, copies the database, switches, and checks `/v1/info` through Caddy. If that fails it goes
back to the previous image, and to the copy when the database format changed. It touches Caddy only
when the name changes: first `caddy validate`, then a reload. It compares every container of the
old server before and after and fails loudly if one changed.

**Operator commands**, on the server:

```bash
sudo zafe-bonsai mainnet status
sudo zafe-bonsai mainnet backup                # copy now, prints its file name
sudo zafe-bonsai mainnet rollback              # previous image; its database copy if the format changed
sudo zafe-bonsai mainnet restore <file name>   # from /var/lib/zafe-bonsai/mainnet/backups
sudo zafe-bonsai mainnet unpublish             # take the name out of Caddy; the server keeps running
sudo zafe-bonsai mainnet stop                  # that, and stop its containers
sudo zafe-bonsai mainnet start                 # the same image again: after `stop`, new limits or a new disk
```

`start` on an empty mainnet disk brings the database back from the replica first.

`rollback` and `restore` lose what was written since the copy when they put one back. Members'
phones hold the vault's history and can restore it, as below.

**Create token: on for testing, off for launch.** While the server has one, only people who know it can
create or restore a vault; joining and paying need none, and the limits for new vaults are off. It lives in
one place, the secret `BONSAI_CREATE_TOKEN` of the GitHub environment (`bonsai-testnet` or
`bonsai-mainnet`). Each deploy writes it to `server.env` on the server, and Compose hands that file to the
relay. Don't add it to `compose.yml`: `environment` there beats `server.env`.

- On: `token=$(openssl rand -hex 24); echo $token; gh secret set BONSAI_CREATE_TOKEN --env bonsai-testnet -b $token`,
  then deploy: **Run workflow** on `bonsai-deploy.yml`, or `bonsai-mainnet.yml` with the digest it runs.
  Testers enter `testnet.<name>#<token>` once, under New vault > More options > Server > Other address.
- Off: `gh secret delete BONSAI_CREATE_TOKEN --env bonsai-mainnet`, then deploy the same way. Vaults made
  meanwhile keep working.
- Check: `curl -s https://<name>/v1/info` says `"create_token":true` or `false`.

Launching with it off means anyone can create vaults, within the limits for new vaults above. With these
database sizes that is 2.7 MiB (testnet) or 5.3 MiB (mainnet) for each month of a vault's age, and twice that
a day from one address. Watch the log for `the database is 70% full`.

**Limits** (`bonsai/testnet.env`, `bonsai/mainnet.env`; change them there, run `bootstrap.sh` again,
then `start`):

| | Testnet | Mainnet |
|---|---|---|
| Database, `ZAFE_RELAY_MAX_DB_MB` | 256 | 512 |
| One vault's history, `ZAFE_RELAY_MAX_LOG_MB` | 64 | 128 |
| Memory (relay / backup / Litestream) | 512 / 128 MiB | 768 / 128 / 256 MiB |
| Fixed disk (data and backups) | 4 GiB | 8 GiB |
| Backups kept | 7 nightly (04:17 UTC), 2 from deploys | the same, plus the replica |

A vault's history is roughly 6 MiB a year at 10 payments a month, so 128 MiB is a long time for
most groups. Raising a limit is easy. Lowering one below what a vault already uses stops its
writes. Request rates, inbox sizes, creation limits and expiry are the defaults above.

**Budget**, assuming the VPS is OVH's VPS-1 with 8 GB of memory and a 75 GB disk (never confirmed;
check with `free -g` and `df -h /`):

| Disk, GiB | |
|---|---|
| The disk | 69.8 |
| System and images | 9.3 |
| New server: two fixed disks | 12 |
| Old mainnet if it ever fills up: 1.5 x 20 copies | 30 |
| Old testnet if it ever fills up: 1.5 x 20 copies | 30 |
| **Short by, with everything full** | **11.5** |
| With `RELAY_TESTNET_MAX_DB_MB=512` in `/opt/zafe-relay/.env` (10 instead of 30) | **8.5 to spare** |

| Memory limit, MiB | |
|---|---|
| Two old relays, 768 each | 1536 |
| Caddy, shared | 512 |
| New relays, 512 and 768 | 1280 |
| New sidecars, 2 x 128 and 256 | 512 |
| **Total** | **3840 of about 7600** |

The old server's backup and Litestream containers have no limit, and still don't: setting one would
restart them. If memory runs out anyway, the kernel picks the new server's processes first
(`oom_score_adj`), and under load the old one gets four times its share of the CPU. What they do share
is Caddy, the disk's speed, the network and the machine itself.

**Test it:** `scripts/two-servers-e2e.sh` runs both lines under Compose on this computer with
throwaway names (the header variables say what it needs; `ZAFE_SERVER` must be a regtest with NU8, as in
`scripts/link-e2e.sh`).

## Backups

What's lost with the database: mailboxes, member lists, undelivered envelopes and the
encrypted vault logs. Members keep their keys (funds are safe), but the relay holds the
only copy of each vault's log that the members share, so a lost database means vaults
stop coordinating until a member restores it. The database is the thing to protect:
back it up here, and use a managed database with point-in-time recovery once the relay
scales out (Postgres). **A restored (older) database is detected:** every phone keeps its
own copy of each vault's log and refuses a relay that no longer holds its last entry
(`RelayRolledBack` / `RelayForked` / `RelayLostVault` in the app). A member whose phone
has the longest copy then taps "Restore vault on the server" (Home > status line > Status): the
relay is recreated or caught up from that phone (`POST /v1/mailbox/reseed`; CLI:
`zafe restore-relay`; spec §6.3). So an old backup loses at most the messages in flight
(signing requests, which are asked for again) and push tokens, not the vault. Still
restore the newest backup you have.

- **Nightly `sqlite3 .backup`** (old server: the `backup-testnet` sidecar, `vps/backup.sh`):
  an online, consistent copy through SQLite's backup API, checked with
  `integrity_check`, gzipped into `/var/backups/zafe-relay/testnet`. One runs at 03:17
  UTC (kept 14 days), one when the sidecar starts without a nightly copy from the last
  day, and one before every deploy (`relay-<time>-once.sqlite.gz`, newest 2 kept). The
  count is bounded because the database cap is sized from it (`vps/compose.yml`). Ship
  that directory off the machine too (restic, rclone, the provider's backups).
- **Litestream** (old mainnet: `litestream-mainnet`, config `vps/litestream.yml`):
  streams the WAL to S3-compatible storage about every second, snapshots every 6 hours,
  keeps two weeks, and `restore-mainnet` restores the database on a fresh volume before
  the relay starts. Point-in-time restore by hand: stop the relay, then
  `docker compose run --rm --no-deps restore-mainnet restore -config /etc/litestream.yml -timestamp <RFC3339> -o /data/relay.sqlite /data/relay.sqlite`
  (move the old file away first; delete stale `-wal`/`-shm`). The relay's nightly
  `sqlite3 .backup` stays as a second, independent copy. Not wired on Fly; use its
  volume snapshots there.

Restore (old server, in `/opt/zafe-relay`; the new one has `zafe-bonsai <network> restore`): stop the relay, replace `relay.sqlite` in the volume
(deleting stale `-wal`/`-shm`), start it. Backups are readable by root only:

```bash
sudo gunzip -c /var/backups/zafe-relay/testnet/relay-<time>.sqlite.gz > /tmp/relay.sqlite
docker compose stop relay-testnet backup-testnet
docker compose run --rm --no-deps --entrypoint /bin/rm backup-testnet -f /data/relay.sqlite-wal /data/relay.sqlite-shm
docker compose run --rm --no-deps -v /tmp/relay.sqlite:/restore.sqlite:ro --entrypoint /bin/cp \
  backup-testnet /restore.sqlite /data/relay.sqlite
docker compose start relay-testnet backup-testnet && rm /tmp/relay.sqlite
```

## Pointing the app at it

Nothing to build: the server is chosen per vault in the app. In the server list (Create >
More options > Server, or Settings > <vault> > Server > Move to another server) tap
**Other address** and type, paste or scan the server's address, e.g.
`relay.example.org`. For a private relay hand out the address and the create token in one
piece, `relay.example.org#<token>`: the app splits it and fills in the token. Members who
join get the server from the invite. The step-by-step guide for operators is
<https://zafe.cash/docs/run-a-server> (`infra/site/src/pages/docs/run-a-server.astro`;
`/relay` redirects there).

`ZAFE_RELAY_URL` (`--dart-define`) only changes which server a build offers first for new
vaults; release builds already list Zafe's (`app/lib/src/core/config/relay_presets.dart`;
add community servers there by pull request). The testnet preset uses
`https://testnet.zec.rocks:443` (Ironwood-aware lightwalletd, over TLS); override with
`ZAFE_LIGHTWALLETD_URL`. The CLI takes `--relay https://...` (or `ZAFE_RELAY`).
