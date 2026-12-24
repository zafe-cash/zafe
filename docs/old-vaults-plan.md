# Retiring the old vaults: release plan

Draft for the owner, 2026-12-25. Nothing here is live. "Old" is a vault made by 0.1.31 or earlier
(FROST, shielded). "New" is a vault made by the app on branch `bonsai` (public balance and payments).

**The plan in one line:** keep the old app and old server running unchanged, give new vaults their
own server name and their own app, and close the old side only once it is empty or long unused.

## What happens if we do nothing special

- **One server can't serve both.** 0.1.31 and the new app speak different versions, and each server
  accepts exactly one. If `relay.zafe.cash` moves to the new version, 0.1.31 can't load a vault,
  approve or send. It says "Update the app", which is the wrong advice for someone with an old vault.
- **Merging `bonsai` to `main` is already a release.** It replaces the testnet server by itself,
  publishes the new docs, and moves the server image that our docs tell self-hosters to run. The
  mainnet server changes only when someone runs its workflow and a reviewer approves.
- **The mainnet server can't go back.** On first start the new version rewrites the database, and the
  old version refuses it. Going back means restoring a backup and losing what came after it.
- **An update in place locks old vaults.** The new app can't open one. It can still back it up, but
  using that backup takes a second Android phone with the old app. Google Play may update a phone by
  itself, without asking.

## Server: three options

| Option | What changes | Risk |
|---|---|---|
| **Second name for new vaults (recommended)** | A new service, database, backup, web address and deploy user beside the old one. The new app's built-in server address changes. `relay.zafe.cash` stays as it is. | Low. Old vaults see no change. The two share one machine, so check memory and disk first. |
| One server that speaks both | The server and its database must carry both sets of rules, including the recovery routes the new one dropped. | High. New security-sensitive code, only to save one container. |
| Move old vaults to a self-hosted server | Most members of each vault must tap **Move**. | Can't reach a vault nobody opens. Keep it as the way out when the old server closes. |

Self-hosters need a fixed old image named in the docs, not the moving `main` tag.

## App: beside the old one, or over it

**Recommended: a separate app.** The old app stays installed and working, both fit on one phone,
and no automatic update can lock anyone out. The old app can also still get fixes. It costs a new
Play listing and review, a new signing key and push setup, separate invite links (both apps would
otherwise claim `zafe.cash/join`), a clear name for each, and a fresh install for everyone.
Taking the old app off Play later doesn't hurt people who have it:
[they keep it and still get updates](https://support.google.com/googleplay/android-developer/answer/9859350).

**Update in place** is cheaper and keeps the listing. Choose it only if every old vault is known to
be empty, because we can't stop Play from updating a phone whose owner missed the notice.

APKs from GitHub never update themselves, and one can't replace the Play version without an
uninstall, which deletes the key. The download page must keep a fixed link to the last old APK.

## Getting money out

An old vault pays shielded `u1` addresses only. A new vault's address is a different, public kind, so
**the old vault can't pay it directly**: money goes through a wallet in between. The old app can pay
several people in one payment, so each member can carry a share and nobody holds it all. The
wallet in between must be able to pay the new kind of address; test one before telling people.

Paying directly would need the old app to build and check a newer transaction format with a public
output, plus a vault rule that every member must update for. The Zcash libraries have parts of this.
It is new code on the path that signs money, so not worth it for a handful of vaults.

## Order, with a check before each step

1. **Decide** the questions below.
2. **Release the notice** (branch `old-vault-notice`) as 0.1.32, testnet first. *Check:* a phone with
   a 0.1.31 vault updates in place, still pays, and shows the notice. This must come before step 4,
   because the test needs an old testnet server.
3. **Tell people outside the app too:** release notes, site, and any group we know. Vaults nobody
   opens won't see the notice. *Check:* the old APK link and old server image are pinned.
4. **Set up the new server name**, and change the workflows so that nothing built from `bonsai` can
   reach `relay.zafe.cash`. *Check:* try to promote a new image to the old name; it must refuse.
   Restore an old database backup on a test machine.
5. **Merge `bonsai`.** *Check first:* the new app and both presets point at the new names; testnet
   users know that old testnet vaults stop, unless testnet gets a second name too.
6. **Release the new app**, testnet then mainnet. *Check:* on one phone, with both apps, move a small
   amount from an old vault to a new one.
7. **Set the date** and ship it in the old app, only after step 6 has worked for real groups. The
   notice then shows once more in every vault.
8. **Close the old side** when the signs below say so. *Check:* a last backup exists and restores.

## What each group sees

- **Uses an old vault:** a card on Home, then the same app as before. Later a date, then a new app to
  install next to it.
- **Hasn't opened it in months, or never updates:** nothing until they do. Then the vault still works, if the server
  is up.
- **New to Zafe:** a line on the create screen until the new app is out, then the new app.
- **Runs their own server:** no change until they pull a new image. They must pin the old one first.

## How long the old server stays

At least 12 months after a date is announced, and until no vault has been seen for 90 days. The
server already records the day each vault was last seen, and nothing about who or how much. Count
finished vaults by that day; no new tracking.

That count has limits. A phone checking in the background counts as seen, and a quiet vault may
still hold money, because the server can't see balances. So keep the
last database backup and the old image after closing: any member's phone can put a lost vault back
on a server running the old version. The server also deletes a vault by itself after 365 days unseen.

**The harder limit is Zcash, not our server.** The old app stops sending at the next network upgrade
after NU8 unless we update it, and money left behind may be lost for good later. The date must fall before that
upgrade, or the old app needs one more release.

## What can't be undone

- Starting the new server version on the old database (only a backup brings it back).
- Updating in place on a phone with no backup and no second Android phone.
- Uninstalling the app or removing a vault without a backup.
- A Play release: people can't go back to a lower version.
- Merging to `main`: testnet, docs and the public image change at once.
- Deleting the old server's database and its backups.

## Decisions for the owner

| Question | Recommendation |
|---|---|
| Separate app or update in place? | Separate app. |
| One server name or two? | Two. The old name never changes version. |
| Does testnet also get a second name? | No. Announce that old testnet vaults end at the merge. |
| Stop making old vaults, or discourage? | Discourage now (built). Stop when the new app is out. |
| What date? | None until step 6 has worked. Then at least 12 months, and before the next network upgrade. |
| Who keeps the old app alive until then? | Name someone. It needs security fixes and maybe one network upgrade. |
| Build direct payment to new vaults? | No, unless a group can't accept the wallet in between. |

## What must change on `bonsai`

- Its texts name **0.1.31** as the last old version (`kLastOldVersion`, `/docs/old-vaults`). If the
  notice ships as 0.1.32, they must say 0.1.32.
- Its `/docs/old-vaults` says "Don't update Zafe yet". With a separate app that advice goes away.
  With an update in place it must allow 0.1.32, or people will skip the notice.

The new app's "Made with an earlier Zafe" screen, with its backup, is what makes an update in place
survivable, so keep it if you choose that. With a separate app it never appears, and only the
messages for old invites and old backups matter: they should say "the old app", not "another phone".

## Where the owner's date goes

`kOldVaultsEnd` in `app/lib/src/features/old_vault/old_vault_words.dart:1`. It is `null` today. Set it
to text such as `'1 March 2099'` and the card, page and Settings use it, and dismissed cards return.
The page `/docs/old-vaults` says "There is no date yet" in its first paragraph; change it too.

## Appendix: where the facts are

Paths are on `main` unless marked *(bonsai)*.

- **Versions:** main `ENVELOPE` 1, `RELAY_API` 2, `RELAY_DB` 9; bonsai 2, 3, 10.
  `crates/zafe-proto/src/version.rs:3`. Refusal (426): `crates/zafe-relay/src/lib.rs:188`; client
  `crates/zafe-core/src/relay_client.rs:437`; text `app/lib/src/core/errors/sync_failure.dart:116`.
- **Database:** `migrate_from_v9`, `crates/zafe-relay/src/lib.rs:742` *(bonsai)*; the old server's
  refusal, same file `:381`.
- **Deploys:** `.github/workflows/relay-deploy.yml` (push to `main`), `relay-mainnet.yml:29`
  (by hand, `main` only), `infra/relay/vps/zafe-deploy:31` (soak check). `relay.zafe.cash` is pinned in
  `infra/relay/vps/bootstrap.sh:59`; the app's in `app/lib/src/core/config/network_config.dart:36`.
  Dropping a service from `compose.yml` deletes its container (`--remove-orphans`, `deploy.sh`).
- **App:** id `app/android/app/build.gradle.kts:46`; APK build number `release-mainnet.yml:136`; Play
  upload `:189`; update prompt `app/lib/src/services/app_update.dart:12`; no Android backup
  `AndroidManifest.xml:11`.
- **Payments:** `orchard_receiver`, `crates/zafe-core/src/node.rs:2130`; no public outputs
  `crates/zafe-core/src/verify.rs:163` and `tx.rs:151`; new address `crates/zafe-bonsai/src/vault.rs:137`
  *(bonsai)*.
- **Last seen:** `touch`, `crates/zafe-relay/src/lib.rs:729`; `expire`, `:660`; days in
  `crates/zafe-relay/src/expiry.rs:20`.
- **FROST ending:** [zcash/pqzcash#49](https://github.com/zcash/pqzcash/issues/49).
