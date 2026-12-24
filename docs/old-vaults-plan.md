# Retiring the old vaults: release plan

Draft for the owner, 2026-12-25. Nothing here is live. "Old" means a vault made by Zafe 0.1.31 or
earlier (FROST, shielded). "New" means a vault made by the app on branch `bonsai`, whose balance and
payments are public.

I recommend leaving the old app and old server running as they are. New vaults get their own app and
their own server name. The old side closes when it is empty or long unused.

## What breaks if we just ship

- 0.1.31 and the new app speak different versions, and a server accepts only one. If
  `relay.zafe.cash` moves to the new version, people on 0.1.31 can't load a vault, approve or send.
  The app tells them to update, which is wrong for them. The new app on today's server says "The
  server runs an older version of Zafe than this app".
- Merging `bonsai` to `main` is already a release. It replaces the testnet server, publishes the new
  docs and changes the image self-hosters are told to run. Mainnet changes only when someone starts
  its workflow and a reviewer approves.
- The new server rewrites the database on first start, and the old server then refuses it. Going back
  means restoring a backup and losing whatever came after.
- The new app can't open an old vault. It can back one up, but restoring that takes a second Android
  phone with the old app. Google Play can update a phone without asking.

## Server

| Option | What changes | Verdict |
|---|---|---|
| A second name for new vaults | A new service, database, backup, address and deploy user. The new app's built-in address. The old name stays as it is. | **Do this.** Both run on one machine, so check memory and disk first. |
| One server for both versions | It carries both sets of rules and both databases. | No. New security code to save one container. |
| Move old vaults to a self-hosted server | Most members of each vault tap **Move**. | Only as the way out when the old server closes. Nobody can move a vault its members never open. |

## App

**Make it a separate app.** The old one stays installed and can still get fixes, both fit on one
phone, and no automatic update locks anyone out. It costs a Play listing and review, a signing key,
push setup, its own invite links, two clear names, and a fresh install for everyone. If we later take
the old app off Play,
[people who have it keep it and still get updates](https://support.google.com/googleplay/android-developer/answer/9859350).

Updating in place is cheaper and keeps the listing. Choose it only if you know every old vault is
empty. APKs from GitHub never update themselves, and swapping one for the Play version needs an
uninstall, which deletes the key.

## Getting money out

An old vault pays only shielded `u1` addresses. A new vault has a public address, so the old vault
can't pay it, and the money goes through a wallet in between. One payment can go to several people, so
each member can carry a share and nobody holds it all. That wallet must be able to pay the new kind of
address. Test one before telling anyone.

To pay directly, the old app would have to build and check a newer transaction format with a public
output, and every member would have to update. The Zcash libraries have parts of it. It is new code
where money gets signed, and I wouldn't write it for a handful of vaults.

## Order

1. **Decide** the questions below.
2. **Release the notice** as 0.1.32, testnet first. Merging `old-vault-notice` publishes its docs page
   at once, so merge on release day. *Check:* a phone on 0.1.31 updates, still pays, shows the card.
3. **Tell people outside the app**: release notes, site, any group we know. *Check:* the site links a
   fixed old APK and a fixed old server image.
4. **Split the old code off.** Cut a branch `old-vaults` from `main`. Let the relay workflows deploy the
   old names only from it and the new names only from `main`. Give the new app its own release tags.
   *Check:* promoting a new image to an old name must fail.
5. **Start the new names**, testnet first. *Check:* old and new apps both work against their own server,
   and an old database backup restores on a test machine.
6. **Merge `bonsai`** with the new names built in. *Check:* the old testnet server still answers 0.1.32.
7. **Release the new app.** *Check:* with both apps on one phone, move a small amount across.
8. **Set the date** and release it in the old app from `old-vaults`. The card comes back in every
   vault. *Check:* real groups have finished step 7's move.
9. **Close the old server.** *Check:* its last backup restores.

People with an old vault see a card, later a date, and then a second app to install. Anyone who hasn't
opened Zafe, or never updates, sees nothing and their vault keeps working. New people see a line on the
create screen until the new app is out. Self-hosters see no change if they pin the old image.

## When the old server can go

Keep it at least 12 months after the date is announced, and until no finished vault was seen for 90
days. The server already stores the day it last saw each vault, so this needs no new tracking. A
phone's background check counts as seen, and a quiet vault may still hold money, because the server
can't see balances. Keep the last backup and the old image afterwards: any member's phone can put a
vault back on an old-version server. The server deletes a vault by itself after 365 days unseen.

Zcash sets the harder limit. The old app stops sending at the next network upgrade after NU8 unless we
update it, and a later upgrade could lose the money for good. Set the date before that upgrade, or
plan one more old release.

## What can't be undone

- The new server version starting on the old database, except from a backup.
- An update in place on a phone with no backup or no second Android phone.
- Uninstalling the app or removing a vault without a backup.
- A Play release. Nobody can go back to a lower version.
- Merging to `main`: testnet, docs and the public image change at once.
- Deleting the old database and its backups.

## Decisions for the owner

| Question | Recommendation |
|---|---|
| Separate app, or update in place? | Separate app. |
| A second server name? | Yes, on testnet too. Old releases need an old testnet server to be tested on. |
| Stop people making old vaults? | Discourage now (built). Stop when the new app is out. |
| What date? | None before step 8. Then 12 months or more, and before the next network upgrade. |
| Who looks after the old app until then? | Name someone. It needs security fixes and maybe one upgrade. |
| Let old vaults pay new ones directly? | No, unless a group can't accept a wallet in between. |

## Appendix

**The owner's date** goes in `kOldVaultsEnd`, `app/lib/src/features/old_vault/old_vault_words.dart:1`.
It is `null`. Text such as `'1 March 2099'` fills in the card, the page and Settings, and brings back
dismissed cards. Also change "There is no date yet" in `infra/site/src/pages/docs/old-vaults.astro`.

**What must change on `bonsai`** (branch `bonsai-oldvault`, read before it was committed):
- It names 0.1.31 as the last old version (`kLastOldVersion`, its docs page). Make that 0.1.32.
- Both branches add `/docs/old-vaults`, its menu entry, `kDocsOldVaultsUrl` and the route `/old-vault`.
  Both apps open the same page, so it must serve both. At the merge keep the `bonsai` text, which has
  the full steps, drop "Don't update Zafe yet", and keep "how to move the money" first.
- With a separate app, its "Made with an earlier Zafe" screen never appears, and its messages for old
  invites and backups should say "the old app". With an update in place, that screen is essential.

**Where the facts are**, on `main` unless marked *(bonsai)*:
- Versions: main `ENVELOPE` 1, `RELAY_API` 2, `RELAY_DB` 9; bonsai 2, 3, 10.
  `crates/zafe-proto/src/version.rs:3`. Refusal: `crates/zafe-relay/src/lib.rs:188`,
  `crates/zafe-core/src/relay_client.rs:437`, `app/lib/src/core/errors/sync_failure.dart:116`.
- Database: `migrate_from_v9`, `crates/zafe-relay/src/lib.rs:742` *(bonsai)*; the refusal, `:381`.
- Deploys: `relay-deploy.yml:5` (push to `main`), `relay-mainnet.yml:29` (`main` only),
  `infra/relay/vps/zafe-deploy:31`, `bootstrap.sh:59`, `network_config.dart:36`. `deploy.sh:63` removes
  any service missing from `compose.yml`.
- App: `app/android/app/build.gradle.kts:46`, `release-mainnet.yml:136` and `:189`,
  `app/lib/src/services/app_update.dart:12`, `AndroidManifest.xml:11` (no Android backup).
- Payments: `crates/zafe-core/src/node.rs:2130`, `verify.rs:163`, `tx.rs:151`;
  `crates/zafe-bonsai/src/vault.rs:137` *(bonsai)*.
- Last seen: `crates/zafe-relay/src/lib.rs:729` and `:660`, `expiry.rs:20`.
- FROST ending: [zcash/pqzcash#49](https://github.com/zcash/pqzcash/issues/49).
