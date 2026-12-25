# Getting money out of the old vaults

Draft for the owner, 2026-12-25. Nothing here is live. An old vault is any vault made by Zafe so far
(FROST, shielded).

## The risk

If the network freezes this kind of money, or moves to its interim post-quantum protocol, before a
vault is emptied, that money is lost for good. Zcash developers
[ask everyone to take it out now](https://github.com/zcash/pqzcash/issues/49). A freeze can come without
a date, so we have none to give and shouldn't wait for one.

Money goes to a plain shielded wallet. That works with today's app. No group has to wait for the new
vaults, a new app or a new server, and neither does the notice.

## Step 1: release the notice now

Release 0.1.32 from `old-vault-notice`. It doesn't depend on any decision below. In the app:

- Home says "Move your money out now", with a button that opens a payment. While the vault holds more
  than 0.0001 ZEC it can be hidden for a week at most. An emptied vault says when it is
  safe to remove, and Receive asks people not to give its address out.
- **Send all** pays out the balance less the fee.
- Creating and joining vaults is off. Restoring a backup and moving a seat still work. A setup already
  started on a phone can finish, because the others may already have their keys.
- A vault with money gets a notification, then one a month while the money stays. None comes while the
  card is hidden, or within a month of someone opening the page.
- A creator with an unfinished setup is told the invite no longer works, with **Cancel setup**.

Order: merge (this publishes zafe.cash and the docs at once; no server deploys, because nothing under
`relay-deploy.yml`'s paths changed), tag `v0.1.32`, try
it on a phone, then tag `mainnet-v0.1.32` on the same commit and promote it as essential to 100%. The
server didn't change, so mainnet's needs no promotion.

## Step 2: reach people who don't open the app

We can't list users, and shouldn't be able to. What works without tracking:

1. **The update itself.** Google Play installs it on phones with automatic updates. Zafe's background
   check, which runs every 15 minutes or so on Android, then shows the notification without the app
   being opened. The phone decides from its own balance. Nothing is reported to us.
2. **A push to every vault.** The server already holds push tokens and wakes phones without knowing
   what is inside. A wake-up makes an updated phone run that check sooner. It does nothing for a phone
   still on 0.1.31. I'd skip it unless updated phones prove slow.
3. **Public places.** Play's "What's new", the GitHub release, a banner on zafe.cash, the Zcash forum
   and chats, and any group we know directly. This is the only way to reach people who installed the
   APK, turned updates off, or are on a phone that is switched off.

Someone who gets none of these won't know. Ask each member who hears to call the others.

## Step 3: watch it empty

The server can't see balances. It knows when each vault was last seen, which says who is reachable, not
who has finished. Ask the groups we know.

## The other questions, in this light

| Question | Now |
|---|---|
| Separate app for new vaults? | Decide later. If the old vaults are empty, updating in place is fine and simpler. If some still hold money, a separate app is safer: the new app can't open an old vault. |
| Old server | Keep `relay.zafe.cash` on today's version until the old vaults are empty. Without it a group can't approve a payment. New vaults need a second server name, because a server accepts only one version. |
| When can it close? | After the money is out, or once the network no longer accepts it. Until then its cost is small and closing it could cost someone everything. Keep its last backup and image. |
| Merging `bonsai` to `main` | Not before a branch `old-vaults` is cut and the server workflows for the old names deploy only from it. Today a merge replaces the testnet server at once, and the new server rewrites the database one way. |
| The date | Set by the network, not us. If upstream names one, put it in the app and release again: every hidden card comes back and each vault is told once more. |
| Fixes to the old app | It needs an owner until the vaults are empty. The next network upgrade would stop it from sending until it is updated. |

## What stays behind

- A single received payment of 0.00001 ZEC or less costs more to send than it is worth. The balance
  leaves it out.
- Money in a waiting payment, or still confirming, needs a second Send all.
- One payment uses at most 50 received payments (`MAX_NOTES_PER_PAYMENT`). Proving takes about 15 MB for
  each: 250 ran out of memory at 3.3 GB on a PC. Send all fills in the oldest
  50 and says to use it again. On the test chain 60 payments went out as 50, then an exact offer for the
  last 10; 50 took 102 s on a busy PC. Not measured on a real phone.
- Money held by a cancelled payment that could still be sent comes back as change and needs a second
  Send all.
- A vault without enough reachable members can't pay. Restoring backups and moving seats still work,
  so start there.

## What can't be undone

- Money left in a vault when the freeze comes.
- Uninstalling the app or removing a vault without a backup.
- The new server version starting on the old database, except from a backup.
- Merging to `main`: testnet, docs and the public server image change at once.

## Appendix

**A date from upstream** goes in `kOldVaultsEnd`, `app/lib/src/features/old_vault/old_vault_words.dart:1`.
It is `null`. Text such as `'1 March 2099'` fills in the card, page, Settings and notification. Change
"No date is set" in `infra/site/src/pages/docs/old-vaults.astro` too.

**Building an app that can still create vaults**, for test flows: `--dart-define=ZAFE_NEW_VAULTS=true`.

**What must change on `bonsai`** (branch `bonsai-oldvault`, read at `46dbab54`): its last old version is
0.1.31 (`kLastOldVersion` and its docs page), make it 0.1.32. Both branches add `/docs/old-vaults`,
`kDocsOldVaultsUrl` and the route `/old-vault`. Drop "Don't update Zafe yet" at the merge, and keep
"move your money out" first.

**Facts**, on `main` unless marked *(bonsai)*: versions `crates/zafe-proto/src/version.rs:3`, refusal
`crates/zafe-relay/src/lib.rs:188`; one-way database `migrate_from_v9`, `crates/zafe-relay/src/lib.rs:742`
*(bonsai)*; deploys `relay-deploy.yml:5`, `relay-mainnet.yml:29`; `deploy.sh:63` removes any service
missing from `compose.yml`; last seen `crates/zafe-relay/src/lib.rs:729`; Send all
`VaultWallet::largest_payment`, `crates/zafe-core/src/wallet.rs`.
