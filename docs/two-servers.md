# Two servers on one machine

How the new vaults get their own server while the old one keeps running. Nothing here is live. Files,
limits and the budget: [`infra/relay/README.md`](../infra/relay/README.md#the-new-server-bonsai).

A server speaks one version. The new one refuses the released apps, and starting it on the old
database changes that database for good. So the old server stays as it is, under its own names, until the
old vaults are empty. The new one runs beside it under a second name.

**Owner** is whoever can sign in to the machine, DNS, GitHub settings and Cloudflare. **Agent** is anyone
who can prepare a branch. Do the steps in order; each one can wait for days before the next.

**The apps are two as well.** The new one is a separate Android app, `cash.zafe.app`, with its own store
listing and signing key ([releasing.md](releasing.md)). The old one, `xyz.zafe.zafe`, stays in the store and
gets its fixes from `old-vaults`. Nobody is updated from one to the other.

**The old testnet is closed** (user, 2026-12-27): `relay-testnet` and `backup-testnet` are stopped on the
machine, with a last backup in `/var/backups/zafe-relay/testnet`. The volume stays. A deploy of the old
testnet starts it again, so step 4 needs another way to give Caddy its networks. The old mainnet keeps running.

**Done on 2026-12-27:** step 1 (`server.zafe.cash`), 5, 6 and 7, except the push service account
(`BONSAI_FCM_SERVICE_ACCOUNT_JSON`), the create token and the mainnet Litestream bucket. The branch for step 2
is ready locally. Steps 3 and 4 are open, and nothing of the new server runs yet.

## Before anything

1. **Owner: pick the name.** It is the one line in `infra/relay/bonsai/name.txt`; testnet gets
   `testnet.` in front. Until it is set nothing deploys. *Live users: nothing.*
   Rollback: edit the line. After people make vaults on it, a new name means moving each vault.
2. **Agent: cut the branch `old-vaults`** from `main` once 0.1.33 is merged, and put the commits of the
   local branch `old-vaults-servers` on it. Don't merge `bonsai` yet. *Live users: nothing until step 4.*
   Rollback: delete the branch.
3. **Owner: hand the old server to that branch.** In this order:
   - GitHub: protect `old-vaults` like `main`. In the environments `relay-testnet` and `relay-mainnet`
     replace the allowed branch `main` with `old-vaults`.
   - On the machine: copy `infra/relay/vps/zafe-deploy` from `old-vaults` there and run
     `sudo install -m755 zafe-deploy /usr/local/sbin/zafe-deploy`. It then takes files only from
     `old-vaults`.
   - Check the machine: `free -g`, `df -h /`. The plan assumes 8 GB and 75 GB. To leave room if every
     database fills up, add `RELAY_TESTNET_MAX_DB_MB=512` to `/opt/zafe-relay/.env`.

   *Live users: nothing.* Rollback: put `main` back in the environments and set `BRANCH=main` in
   `/etc/zafe-deploy.conf`.

## Make room beside the old server

4. **Owner: deploy the old testnet from `old-vaults`** (Actions > Relay deploy > Run workflow, branch
   `old-vaults`). It gives the shared Caddy two more networks. *Live users: Caddy restarts once, so testnet
   **and mainnet** apps lose their connection for a few seconds and reconnect. The mainnet server itself
   keeps running.* Pick a quiet hour, then check that an old app still opens its vault.
   Rollback: revert the commit on `old-vaults` and deploy again (the same few seconds again).
5. **Owner: DNS.** Two A records to the machine, `<name>` and `testnet.<name>`, DNS only.
   *Live users: nothing.* Rollback: delete them.
6. **Owner: set up the new server on the machine.** Make two new keys, copy `infra/relay/bonsai/` there and
   run it. It adds two users, two disks of fixed size (12 GiB in all) and the files. No server starts.
   ```bash
   ssh-keygen -t ed25519 -N '' -C zafe-bonsai-testnet -f bonsai-testnet
   ssh-keygen -t ed25519 -N '' -C zafe-bonsai-mainnet -f bonsai-mainnet
   scp -r infra/relay/bonsai ubuntu@<host>:
   ssh -t ubuntu@<host> sudo bash bonsai/bootstrap.sh "'$(cat bonsai-testnet.pub)'" "'$(cat bonsai-mainnet.pub)'"
   ```
   *Live users: nothing.* Rollback: `userdel` the two users, unmount and delete `/var/lib/zafe-bonsai`,
   remove its two lines from `/etc/fstab`, `/opt/zafe-bonsai`, `/usr/local/sbin/zafe-bonsai`,
   `/etc/zafe-bonsai.conf` and `/etc/sudoers.d/zafe-bonsai-*`.
7. **Owner: GitHub.** Make the environments `bonsai-testnet` and `bonsai-mainnet`, deploying from `main`
   only, with a required reviewer on `bonsai-mainnet`. *Live users: nothing.* Settings:

   | Where | Name | Value |
   |---|---|---|
   | testnet, secret | `BONSAI_TESTNET_SSH_KEY` | the new testnet key |
   | mainnet, secret | `BONSAI_MAINNET_SSH_KEY` | the new mainnet key, nowhere else |
   | both, secret | `RELAY_KNOWN_HOSTS` | as in the old environments |
   | both, variable | `RELAY_HOST` | the machine |
   | both, secret | `BONSAI_FCM_SERVICE_ACCOUNT_JSON` | a key of a new service account that may only send pushes, in the Firebase project the new app uses |
   | both, secret, optional | `BONSAI_CREATE_TOKEN` | 16 to 128 letters and digits; while set, only people who have it can create or restore a vault. Set it for testing, delete it before step 12 ([how](../infra/relay/README.md#the-new-server-bonsai)) |
   | mainnet | `BONSAI_LITESTREAM_ACCESS_KEY_ID`, `_SECRET_ACCESS_KEY` (secrets), `_BUCKET`, `_ENDPOINT`, `_REGION` (variables) | a new bucket and a token that opens only it |

   Then delete the local keys. Rollback: delete the environments.

## Start the new server

8. **Agent and owner: merge `bonsai` into `main`,** only now. The push builds
   `ghcr.io/zafe-cash/zafe-relay-bonsai` and deploys the new testnet. *Live users: the website and its docs
   change to the new app at once. Until step 12 the download page says it isn't out
   yet and still offers the old app. Neither old server is touched.* Owner: make the new image public in
   GitHub's package settings, or people who run their own server can't get it.
   Rollback: `sudo zafe-bonsai testnet stop` on the machine; revert the merge for the website.
9. **Agent: point the new app at the name.** `kMainnetRelayUrl` in
   `app/lib/src/core/config/network_config.dart`, the testnet entry in `relay_presets.dart`, and the name on the site pages `servers`, `join-a-vault`, `run-a-server`
   and `privacy`. Leave the repository variable `ZAFE_RELAY_URL` alone: the old app's
   releases read it. The new workflows take the testnet server from `name.txt`. They stop while the app and `name.txt` differ, or the server at that name
   doesn't answer with the app's version. *Live users: nothing until a release.* Rollback: revert.
10. **Agent: try a testnet build** against the new testnet: create, join, receive, pay, restore. Leave it a
    day.
11. **Owner: promote to mainnet** (Actions > Bonsai server mainnet, with the digest testnet runs), and approve
    it. *Live users: nothing; no released app knows the name.* Before real money depends on
    it, copy the replica once to another machine with `litestream restore` and check that the file opens in
    `sqlite3` (`PRAGMA integrity_check`).
    Rollback: `sudo zafe-bonsai mainnet rollback`, or `stop` for the first one.
12. **Owner: release the new app.** First delete `BONSAI_CREATE_TOKEN` in `bonsai-mainnet` and deploy again, or nobody can create a vault. Then
    tag `app-mainnet-v2.0.0` and promote it ([releasing.md](releasing.md)). Once Play shows it, set the
    repository variable `ZAFE_PLAY_LIVE` to `1` and run the Site workflow. *Live users of the old app: nothing
    changes, it is another app.* Rollback: halt the rollout in Play. Whoever has the new app keeps it.

## While both run

| Change | Branch | What happens |
|---|---|---|
| New server | `main` | testnet on push; mainnet by hand after a day on testnet |
| New server's limits, Compose file or wrapper | `main` | owner runs `bonsai/bootstrap.sh` again (no keys needed), then `sudo zafe-bonsai <network> start` |
| **Security fix for the old server** | `old-vaults` | pull request into `old-vaults`; testnet on push; then `gh workflow run relay-mainnet.yml --ref old-vaults -f digest=sha256:... -f min_soak_hours=1` |
| Old app | `old-vaults` | tags `v0.1.x` and `mainnet-v0.1.x`, built and promoted by the workflows of that branch (`gh workflow run play-promote.yml --ref old-vaults`); the download page lists it apart |
| New app | `main` | tags `app-v2.x` and `app-mainnet-v2.x` |
| Site and docs | `main` | as today |

A fix that both need is made twice, once per branch. The two workflow files for the old server must stay on
`main` too, because GitHub only offers **Run workflow** for files on the default branch.

**Health.** `https://<any of the four names>/v1/info` says which server answers: `relay_api` is 2 on the old
one and 3 on the new one. `/health` says only `ok`. On the machine, `sudo zafe-bonsai mainnet status` shows
the containers, the image and how full its disk is. Nothing sends an alert yet, for either server.

## Switch the old one off

13. **Owner: decide it is over.** The server can't see balances, so ask the groups you know, and see when
    each vault was last opened, from the newest backup and not the running database:
    ```bash
    f=$(sudo ls -t /var/backups/zafe-relay/mainnet | head -1)
    sudo gunzip -c "/var/backups/zafe-relay/mainnet/$f" > /tmp/old.sqlite
    sqlite3 /tmp/old.sqlite "SELECT date(last_seen_day * 86400, 'unixepoch'), count(*) FROM mailboxes WHERE shared GROUP BY 1"
    rm /tmp/old.sqlite
    ```
    Closing it with money still inside means that group can't pay from the vault, unless its members move to
    another server of the old version.
14. **Owner: announce a date,** then stop mainnet without deleting anything:
    ```bash
    cd /opt/zafe-relay
    sudo docker compose exec backup-mainnet sh /backup.sh once
    sudo docker compose stop relay-mainnet backup-mainnet litestream-mainnet
    ```
    *Live users: old apps say the server can't be reached. New vaults notice nothing.* It stays stopped after
    a reboot. Rollback, for as long as you keep it: `sudo docker compose start` with the same three names.
    Don't deploy the old line meanwhile: a mainnet deploy starts it again.
15. **Owner: after three months, archive.** Copy the last backup and the image (`docker save`) off the
    machine. Only then remove the three containers, the volume `zafe-relay_relay-mainnet-data` and the old
    bucket. Do the same for the old testnet. *This can't be undone except from that copy.*
16. **Keep Caddy where it is.** `/opt/zafe-relay` goes on holding it, with the old relays taken out of its
    `compose.yml`. Remove the old deploy users, their keys and GitHub environments, and the DNS records of the
    old names last.

## What stays shared

One machine, one Docker, one Caddy, one network connection. An attack that fills the connection, or a
broken disk, takes both down. A deploy of the new server can't touch the old one, but someone who breaks out
of a container to the machine reaches everything on it. A second machine is the only full answer.
Moving the new server there isn't built yet: its wrapper expects the Caddy from `/opt/zafe-relay` beside it,
and mainnet accepts only an image that testnet on the same machine runs.
