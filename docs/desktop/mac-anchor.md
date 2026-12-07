# A rollback anchor for Macs

Status 2026-12-08: research and design; **decided by the user: the iCloud counter is opt-in
("Keep one-tap after sleep, uses iCloud"), off by default when Tor is on, the memory anchor
otherwise.** No code, nothing run on a Mac. Every Apple claim below
was read on 2026-12-08 from the page cited. What I could not read is in "Not verified".
Context: [rollback-parity.md §4.3](rollback-parity.md#43-counter-anchor-the-launch-path) is the
counter anchor this must slot into, and
[nonce-rollback.md §1](nonce-rollback.md#1-the-problem) is the threat.

## 1. Summary for the owner

**Recommendation.** Give a Mac a counter that lives in the person's iCloud account: one small
CloudKit record per Mac, in their private database. The nonce store on disk is usable only
while it matches that record, and every signing step first moves the record with a conditional
save that Apple's server refuses when the record changed since this copy last saw it. A restored
disk image carries the old store, the server holds the new record, and the app destroys the
store. That is the same rule as the TPM counter on Windows and Linux, so a Mac keeps its pool
across sleep, quit and restart, and one-tap works as on a phone.

Nothing else on a Mac does the job. The Secure Enclave has counters, but only for the passcode
and biometrics. Every local place an app can write (files, keychain, Secure Enclave keys) is
on the disk and comes back with it.

**The one real trade-off.** Today's memory anchor is safe against a restored disk with no
conditions and tells nobody anything. The iCloud counter makes that safety depend on Apple's
server refusing a stale write, and it tells Apple something: this Apple ID uses Zafe, from this
IP address, and signed or refilled at these times. Apple never sees a vault, an amount or a
key. The traffic goes through macOS's own iCloud daemon, so Zafe's Tor setting cannot cover it.
For a privacy wallet that is a real cost, so I recommend it as a choice the person makes
("Keep one-tap after sleep, uses iCloud"), off when Tor is on unless they turn it on, with the
memory anchor as the fallback. That choice is yours to confirm (question 1).

**What it needs.** A signed Mac build. CloudKit works for Developer ID apps outside the App
Store, but only with a paid Apple Developer Program team, a provisioning profile and the iCloud
entitlements. Today's unsigned testnet build can't use it and stays on the memory anchor.
The person must be signed in to iCloud on that Mac.

**Does Apple become someone we trust with funds?** No. Apple, or anyone holding the person's
Apple ID, can make the counter lie, but a lying counter only matters if the Mac is also restored
from one image three times and the relay and a co-signer collude. The co-signer and the relay
operator have no way into the person's iCloud. What Apple or an Apple ID thief can do alone is
bump or delete the record, which costs the Mac its pool (a `PoolReset`), never a key.

**Confidence.** High that the conditional save is a real compare-and-swap: Apple's API pages
and Apple's own paper on CloudKit both say so. High that no Secure Enclave counter is open to
apps. Medium on everything that needs a Mac to measure: latency, how often iCloud is
unreachable while the relay is reachable, and the exact signing setup for Developer ID.

## 2. Candidates, ranked

The tests are §3's in the parity doc. **Safe:** a 2-of-2, the co-signer runs the relay, three
restores of one image. **Sleep:** does the pool survive sleep, quit and restart? Then the five
restores from the brief: Time Machine (TM), a block-level disk image, Migration Assistant (MA),
an APFS snapshot revert, a clone to another Mac.

| # | Candidate | Safe | Sleep | TM | Image | MA | Snapshot | Clone | Needs | Verdict |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | **CloudKit record, conditional save** (§3) | yes, if Apple's server honours the condition | yes | holds | holds | holds | holds | holds: one copy wins the save | iCloud sign-in, signed build, network to Apple | **recommended, opt-in** |
| 2 | Memory anchor (today) | yes, no conditions | no | holds | holds | holds | holds | holds | nothing | **the fallback, and the default with Tor** |
| 3 | The person's own phone countersigns each step (§4.4) | yes, while the phone itself isn't restored | yes | holds | holds | holds | holds | holds | a phone in reach at every signing step, pairing, new messages | second choice. Works with Tor and on any OS. Nothing for a person with no phone |
| 4 | NVRAM variable through a root helper (§4.6) | unclear | yes | likely | likely | likely | likely | holds: the value isn't on the other Mac | a root helper, a forced flush on every step | not recommended. Writes are buffered for up to 15 minutes and Apple warns about flash wear |
| 5 | The vault's other members countersign (§4.4) | **no** in a 2-of-2 | yes | - | - | - | - | - | new log events, a gate | rejected, as candidate 9 in the parity doc |
| 6 | iCloud Keychain item or iCloud key-value store (§4.2) | no: no conditional write, and the local copy is on disk | - | - | fails | - | fails | fails | - | rejected |
| 7 | Keychain item marked `ThisDeviceOnly` (§4.5) | no: the keychain is a database file | - | not verified | fails | holds | fails | holds | - | rejected as a counter. Fine for binding the store key to the Mac |
| 8 | Secure Enclave counter, App Attest, DeviceCheck, `LAContext` (§4.3) | none usable | - | - | - | - | - | - | - | does not exist for Mac apps |
| 9 | Backup exclusion (§4.5) | no | - | holds for the backup disk only | fails | not verified | fails | fails | nothing | hygiene, keep it |
| 10 | Detecting a restore from volume or boot identifiers (§4.7) | no | - | fails | fails | holds | fails | holds | nothing | not worth building |

## 3. Recommended design: the iCloud counter

It replaces only the counter and the wrapped secret of §4.3. The store file, its key
derivation, take, put, discard, the crash table, `destroyed_at` and every rule about kept votes
stay as written there. In code it is one more implementation of `anchor::Counter` and
`anchor::WrappedSecret` (`crates/zafe-core/src/anchor.rs`), called from Swift through the
bridge.

### 3.1 What plays the counter

- **The record.** One `CKRecord` per Mac install and OS user, in the person's private database,
  in a custom zone named for Zafe. Its name is 32 random bytes in hex, made once and never
  used again. Fields: `g` (the counter, an integer) and `token` (32 random bytes, new on every
  advance).
- **`anchor.bin`.** Holds the record name and the install id, as on Windows. Here the install id
  is the hash of the record name. Nothing in it is secret.
- **The condition.** Every save uses `CKModifyRecordsOperation` with the policy
  `ifServerRecordUnchanged`, which is the default. Apple: "If the change tag in your local
  record matches the change tag of the record on the server, the save operation proceeds
  normally. If the server record contains a newer change tag, CloudKit doesn't save the record
  and reports a `serverRecordChanged` error"
  ([RecordSavePolicy.ifServerRecordUnchanged](https://developer.apple.com/documentation/cloudkit/ckmodifyrecordsoperation/recordsavepolicy/ifserverrecordunchanged)).
  Creation is conditional too: "if the record wasn't previously fetched, the save succeeds only
  if the record does not exist" (CloudKit paper, §3).
- **The store key.** As in §4.3, a random secret wrapped by a key that can't leave the machine,
  mixed with the identity seeds. On a Mac that key is a Secure Enclave P-256 key: Apple
  describes such a key as usable "only on the device that created it"
  ([Protecting keys with the Secure Enclave](https://developer.apple.com/documentation/security/protecting-keys-with-the-secure-enclave)).
  Unlike on Windows this binding is a second layer, not the thing that stops a clone. The
  counter is per iCloud account, not per machine, so a clone on another Mac signed in to the
  same account meets the same record and loses the save. An Intel Mac without a T2 chip has no
  Secure Enclave and uses a plain random secret.

**Why the token.** The server's change tag is a per-record version "incremented by the server
with every update" (paper, §3). A deleted and recreated record could reach an old tag again. So
the design never trusts a tag alone. The record name is never reused, a missing record always
destroys, and a store is valid only when the server's `token` equals the one that store wrote.

### 3.2 Read, advance, read back

All calls block a worker thread, with a 10-second timeout each, inside the store's process
lock. §4.3 says the lock is never held across an `.await`. That still holds, because the
`Counter` trait is synchronous and the bridge runs the step on a blocking thread. A step can
now take a second or more, so the UI must not wait on the lock from the main isolate.

**Read** (`Counter::read`). Fetch the record by name with `CKFetchRecordsOperation`. Return
`g`, and keep the fetched record, with its change tag and token, in memory for the next
advance. The store is valid only if its `g` and token equal the fetched ones.

**Advance** (`Counter::increment`). Take the record from the last read, set `g + 1` and a fresh
random token, and save it with `ifServerRecordUnchanged`.

- Save succeeds: the server held the version this process read. Remember the new record.
- `serverRecordChanged`: someone else moved the record. If the server record's token is one this
  process sent for this step (a retry after a lost reply), the save had applied. Otherwise
  report `Gone`. The store is destroyed.
- No answer (timeout, network error): fetch the record. Token is the one just sent means
  applied. Token unchanged means not applied, report `Transient`, and nothing was signed. The
  pending token stays in memory only. Writing it to disk would recreate the bug of §6d, a store
  image ahead of the counter.

**Read back.** The store's `advance` already calls `read` again and continues only on exactly
`g + 1`. Here that is one more fetch, which must also show this process's token.

**Once per launch.** The first open of a process does a full fetch and then one advance before
it trusts the store for anything, including `claimed`. This makes validity rest on the
conditional save, which Apple documents, and not on a fetch being fresh, which Apple documents
less firmly. A stale image that somehow read an old value still fails its first save. After
that the process may answer `read` from memory, so `info()` doesn't cost a round trip per
proposal. A file swapped under a running app is caught locally, because its `g` and token no
longer match what the process last wrote.

**Take, put, discard** are §4.3's, unchanged. The counter moves first, the store is written with
the new value and token, and only then does a share leave or a commitment get published.

### 3.3 Why a restore can't win

Every store image holds the token of the record version it was written for. Each take moves the
record first. So an image is valid only until the next take, exactly as with the TPM.

| Restore | What the copy meets | Result |
|---|---|---|
| Time Machine, snapshot revert, disk image on the same Mac | the record has a later `g` and token | destroyed at open |
| The same, and the fetch returned something stale | its save carries an old change tag | `serverRecordChanged`, destroyed before any share |
| A clone running beside the original, same iCloud account | both hold the current version, both try to save | the server serializes saves in a zone. One wins, the other is destroyed |
| A clone or migration to a Mac on another iCloud account, or signed out | no record, or no account | destroyed, or waits. Never signs |
| Reinstall | a new record name | the old store's record is deleted, so old images are destroyed |

On serialization, the paper says "each custom zone has an update counter" and each update
"attempts to update this counter using CAS, which succeeds only if it was not concurrently
updated by a different operation. This serializes all updates to the zone". It also says "all
reads and updates of single records are atomic (linearizable)". That paper describes the 2018
system on Cassandra. Apple's later paper on the FoundationDB Record Layer says CloudKit moved
to it and gained "stronger semantics", so I read the guarantee as kept, not as proven for
today's servers (question 3).

### 3.4 What a compare-and-swap does not give

The TPM refuses to count down for anyone. CloudKit refuses only a writer that hasn't seen the
latest version. A writer that fetches the record can then save a lower `g` or an old token, or
delete the record. Who can do that:

- **Apple.**
- **Anyone signed in as the person's Apple ID** who runs code with our container entitlement.
  Another developer's app can't claim our container, because the entitlement must be authorized
  by a provisioning profile from our team
  ([TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)).
  CloudKit's web API reaches a private database only with an API token that we would have to
  create in the dashboard, plus the person's sign-in. We never create one for this container.
- **Us**, only by shipping a build that does it.

None of these is the co-signer or the relay operator. And putting an old value back is useful
only together with three restores of the Mac's disk, a colluding relay and a co-signer. I count
this as a new assumption that the threat model already tolerates, and the doc for users should
say it in one line.

Bumping or deleting the record is open to the same parties and to the person, through iCloud
storage settings. That only destroys the store, like "any local process can bump the counter"
on Windows.

### 3.5 Failures and the offline case

A Mac that is offline can't reach the relay either, so it couldn't sign anyway. The new case is
the relay reachable while iCloud isn't.

| What happens | Counter result | Effect |
|---|---|---|
| `networkUnavailable`, `networkFailure`, `serviceUnavailable`, `zoneBusy`, `requestRateLimited` | `Transient`. Honour `retryAfterSeconds`, bounded retries | signing waits. Never skips the advance, never destroys |
| `accountTemporarilyUnavailable`, status `temporarilyUnavailable` | `Transient` | Apple: "Don't delete any cached data". Wait for `CKAccountChanged` |
| `notAuthenticated`, status `noAccount` or `restricted` | `Transient`, shown to the person | the store stays, unused. The screen says sign in to iCloud, or switch this Mac to the memory anchor. Switching destroys the store |
| `quotaExceeded` | `Transient`, shown | the person's iCloud storage is full. Same two ways out |
| `unknownItem`, `zoneNotFound`, `userDeletedZone` | `Gone` | destroyed. A new record under a new name, `PoolReset` |
| `serverRecordChanged` with a foreign token | `Gone` | destroyed |
| The person signs in with another Apple ID | the record isn't there: `Gone` | destroyed. Signing back in to the first account doesn't revive it, since the store file is gone |
| `managedAccountRestricted`, `serverRejectedRequest` | `Gone` for the anchor | Apple calls both nonrecoverable. Memory anchor |
| Crash or power cut between advance and store write | - | §4.3's crash table, row 2: destroyed at next open |

Destroying on a missing record is safe in every case, because a destroy only removes nonces.
Waiting on a missing account is safe because nothing signs while it waits.

**Latency and limits.** One step is a fetch, a save and a read-back fetch. Apple publishes no
latency figure and no numeric rate limit. The error pages only say to wait `retryAfterSeconds`.
A Mac does tens of steps a day, each a record of a few hundred bytes, against the person's own
iCloud quota. I expect well under a second per call on a home connection, and I have not
measured it (question 2).

**Sleep.** Nothing to do. The pool is on disk and the counter is at Apple, so the wipe on sleep
goes away on a Mac that uses this anchor.

**Virtual machines.** §4.4 stays as decided. One observation for later: a VM snapshot can't
roll this counter back, since it isn't in the VM. That might let a Mac in a VM hold a seat, but
a snapshot of memory taken mid-step needs its own review first (question 7).

### 3.6 What it needs from Apple

- **An Apple Developer Program team.** Apple's capability table for macOS marks "iCloud:
  CloudKit" as available to Developer ID and to App Store distribution, and not to a free
  account
  ([Supported capabilities (macOS)](https://developer.apple.com/help/account/reference/supported-capabilities-macos/)).
  So the Mac App Store is not required.
- **Entitlements**, all authorized by an embedded provisioning profile: the iCloud services
  entitlement with CloudKit, `com.apple.developer.icloud-container-identifiers` with one
  container such as `iCloud.cash.zafe.Zafe`, and the container environment set to production.
  The app is already sandboxed, and a sandboxed app keeps working with CloudKit.
- **A signed, notarized build.** `desktop-build.yml` builds macOS unsigned today. An unsigned
  build can't carry restricted entitlements, so it runs on the memory anchor.
- **Link `CloudKit.framework` in the app binary itself.** In 2026 Apple's sandbox grants access
  to the iCloud daemon only when the main binary links CloudKit, and release builds that reach
  it another way fail with "Error connecting to CloudKit daemon" (Apple engineer, forum thread
  835400). A Flutter app that calls CloudKit from a plugin should check this with `otool -L`.
- **The schema deployed to production** in the CloudKit console before the first release. Only
  the development environment creates record types on first save.
- **Plain `CKDatabase` operations only.** `CKSyncEngine` and `NSPersistentCloudKitContainer`
  keep a local replica on disk, which is exactly the state a restore brings back.
- **Each network's app ID** (`cash.zafe.Zafe`, `.Testnet`) needs its own App ID and profile.
  They can share a container, since record names are random.

### 3.7 What changes in the parity doc when this is built

Not done here, for the caller to decide: §4.1's table gets a Mac row for this anchor, §5.2's
"macOS, Secure Enclave" row and §6b's "macOS: no app-usable counter" point to this doc, and
`docs/tracker.md` gets the open questions below.

## 4. The other candidates

### 4.1 CloudKit, the points the brief asked for

- **Is it a true compare-and-swap?** Yes, see §3.1 and §3.3. A restored copy holding an old
  record can't win, because its save carries the old change tag.
- **Can a restored Mac replay old CloudKit state?** Not with plain operations. Apple says
  CloudKit "provides minimal offline caching support" and "relies on the presence of the
  network" ([CloudKit](https://developer.apple.com/documentation/cloudkit)). "Minimal" is not
  "none", which is why the design rests on the save and not on the fetch.
- **Signing out, account changes.** The private database belongs to the Apple ID: "Access to
  the private database always requires an active iCloud account on the device"
  ([CKContainer](https://developer.apple.com/documentation/cloudkit/ckcontainer)). The app
  learns of changes through `CKAccountChanged`. §3.5 covers each case.
- **Outside the App Store.** Supported for Developer ID, see §3.6.
- **Trust.** See §3.4. Privacy is the larger cost: Apple sees the account, the IP address and
  the time of every step. Under standard iCloud protection Apple also holds the keys to the
  record's content. The content is a counter and a random token, so that part doesn't matter.

### 4.2 iCloud Keychain and the iCloud key-value store

Neither has a conditional write. For the keychain, Apple says that when two devices change the
same item "one or the other is chosen, resulting in eventual consistency"
([Secure keychain syncing](https://support.apple.com/guide/security/secure-keychain-syncing-sec0a319b35f/web),
2024-05-07). A restored Mac could push its old value and win. Both also keep their local copy
on disk. For the key-value store Apple says "the system stores the information on disk in an
unencrypted format", and that the API needs App Store distribution
([NSUbiquitousKeyValueStore](https://developer.apple.com/documentation/foundation/nsubiquitouskeyvaluestore)).
The capability table disagrees on that last point. It doesn't matter, the store is unfit either
way.

### 4.3 The Secure Enclave and its relatives

The earlier finding stands.

- **Counters exist, for Apple only.** The Platform Security guide says the second-generation
  Secure Storage Component "adds counter lockboxes", that they "hold the entropy needed to
  unlock passcode-protected user data", and that anti-replay serves passcode changes, biometric
  enrolment, Apple Pay cards and Erase All Content and Settings
  ([Secure Enclave](https://support.apple.com/guide/security/secure-enclave-sec59b0b31ff/web),
  2024-12-19). No API offers any of it to an app.
- **What apps get is keys.** P-256 since macOS 10.15, and ML-KEM-768 from macOS 26
  ([SecureEnclave.MLKEM768](https://developer.apple.com/documentation/cryptokit/secureenclave/mlkem768)).
  A Secure Enclave key is a wrapped blob that the app or the keychain stores on disk. Deleting
  it deletes a file, and a restore brings the file back. Useful for binding, useless as a
  counter.
- **App Attest** has a counter: "the number of times your app has used the attested key to sign
  an assertion". But Apple says that on a Mac `isSupported` "is false"
  ([DCAppAttestService.isSupported](https://developer.apple.com/documentation/devicecheck/dcappattestservice/issupported)),
  and the App Attest entitlement lists no macOS. Another Apple page mentions a macOS form of
  the identifier, so support may be coming. Where the counter is kept is not documented.
- **DeviceCheck** stores two bits per device at Apple, read and written by our own server with
  our key. Two bits aren't a counter, and a server of ours is the witness the parity doc
  rejected (candidate 15).
- **`LAContext.domainState`** (macOS 15) changes when fingerprints change. It is not a counter.

### 4.4 The phone, or the other members, as the anchor

**The person's own phone.** The Mac sends the phone a fresh random challenge and its counter
value through the relay. The phone keeps the highest value it has signed for that Mac in its own
storage, refuses anything that isn't that value plus one, and signs the new value with the
challenge. A forking relay can't touch this, because the phone's counter isn't read from the
log. A colluding co-signer can't forge the phone's signature. Replaying an old answer fails on
the challenge. What the relay can do is drop the messages, and then the Mac can't sign at all.

It is safe exactly as far as the phone's own storage isn't restored, which is the guarantee
phones already rest on. A restored or replaced phone has lost the counter, so the Mac destroys
its store.

Costs: a phone must answer in the background at every signing step and pool refill, which
Android allows through a push and iOS allows unreliably. It needs pairing and new sealed
messages. A person with no phone gets nothing. I rank it second, because it needs no Apple, no
iCloud and no Tor exception, and it would work on a PC without a TPM too. It is the natural
partner of the linked computer, which already pairs the two.

**The vault's other members.** In a 2-of-2 the only other member is the attacker, who signs
whatever counter suits the forks. With more members, a forking relay shows each restored copy a
different honest witness. Rejected, as in the parity doc.

### 4.5 Backup exclusion and `ThisDeviceOnly`

| Measure | Stops | Doesn't stop |
|---|---|---|
| `isExcludedFromBackup` on the store | the file reaching a Time Machine backup disk, and so a Time Machine restore or a migration from that backup | local snapshots: "Excluded items still appear in Time Machine local snapshots" ([Mac User Guide](https://support.apple.com/guide/mac-help/mh15622/mac)). Disk images and cloning tools. Apple also warns the flag resets on common file operations and should be set "each time you save a file" |
| A keychain item or Secure Enclave key marked `ThisDeviceOnly` | use on any other Mac: such items "do not migrate to a new device" ([Apple](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly)) | any restore on the same Mac. The keychain "is implemented as a SQLite database, stored on the file system" ([Keychain data protection](https://support.apple.com/guide/security/keychain-data-protection-secb0694df1a/web), 2024-12-19), so an old database returns with the disk and the same Secure Enclave opens it |

Keep both as hygiene: set the exclusion on `signing/` at every write, and wrap the store key
with a Secure Enclave key. Neither is the guarantee.

### 4.6 NVRAM

Firmware variables sit outside the Data volume, so file-level restores shouldn't touch them.
Three things rule it out as the first choice. Setting a variable needs administrator rights, so
a root helper. The `nvram` manual says changes "are buffered in memory" and reach flash only on
a clean shutdown, a forced sync, or after 15 minutes "to reduce NAND wear", so a power cut can
leave the counter behind the store, the one state §4.3 forbids. And a step that forces a sync
tens of times a day works against that wear protection. It also only stores a value. Nothing
makes it count upward.

### 4.7 Detecting a restore

- **APFS volume UUID.** A Time Machine restore, a snapshot revert and a block copy all keep or
  reproduce the volume. Only a migration to a fresh volume or another Mac changes it, and the
  Secure Enclave key already catches another Mac.
- **Boot session UUID.** It changes at every boot, restore or not, so it says "rebooted", which
  the memory anchor already handles better. And a file copied back out of a local snapshot
  needs no reboot at all.
- **Any identifier stored on disk** comes back with the disk.

An attacker who restores a whole image defeats all of these. I would not build one.

## 5. Open questions

1. **Opt-in, and what Tor does to it.** An owner decision. My proposal: off by default while
   Tor is on, offered once on a Mac signed in to iCloud, with the sentence about what Apple
   learns. Settles it: your call, and one line in the user docs.
2. **Latency and availability.** How long does a step take, and how often is iCloud unreachable
   while the relay answers? Settles it: a 50-line Swift test app on two Macs, 1,000 conditional
   saves over a week on home, mobile and hotel networks, in the style of §6a.
3. **Does the conditional save hold on today's servers under a real race?** Apple's pages say
   yes. Settles it: two Macs on one account, each looping fetch then save on one record 10,000
   times. Every save must either succeed or return `serverRecordChanged`, and the final `g`
   must equal the number of successes.
4. **Developer ID details.** Whether the production environment entitlement and the profile
   behave as §3.6 says for a Flutter app with a Swift plugin, and whether the daemon exception
   needs the explicit link. Settles it: one signed, notarized test build run on a clean Mac.
5. **Does iCloud Drive have to be on?** Developers report `noAccount` with iCloud Drive off, and
   Apple's pages don't say. Settles it: toggle it on the test Mac and read the account status.
6. **Can Apple's own tools put a private database back in time?** I found no restore of
   third-party CloudKit data in iCloud's recovery features, and no statement that there is
   none. Settles it: a question to Apple developer support, or a Technical Support Incident.
7. **A Mac in a VM.** Whether this anchor survives a memory snapshot taken mid-step. Settles
   it: a review of §3.2 against snapshots at each point, before changing §4.4.
8. **The phone as anchor** for Tor users and for PCs without a TPM. Worth a design of its own
   if question 1 comes back "no iCloud". Settles it: your call.
9. **Does a Secure Enclave key made with CryptoKit need the keychain entitlement?** If its
   blob can live in our own file, the Mac needs no keychain access group. Settles it: the same
   test build as question 4.

## 6. Not verified

- Nothing here ran on a Mac. No latency, rate limit or failure rate is measured.
- That today's CloudKit servers keep the 2018 paper's guarantees. The 2019 paper says the
  semantics got stronger. I read its abstract, not its body.
- That a plain record fetch can never be answered from a local cache. The design doesn't rely
  on it.
- The exact entitlement values for a Developer ID build, and that the production environment
  must be set by hand. The capability table and TN3125 confirm only that CloudKit and profiles
  are supported for Developer ID.
- Whether a `ThisDeviceOnly` item deleted and then restored by Time Machine on the same Mac
  opens again. By the keychain's design it should.
- Which third-party backup tools and which Migration Assistant paths honour the exclusion flag.
- APFS volume UUID behaviour after each kind of restore. Reasoned from how the tools work, with
  one community report of duplicate UUIDs after a block copy.
- That Time Machine and Migration Assistant never write NVRAM. No source says they do.
- The forum reports cited for iCloud Drive and for the sandbox exception are developers'
  accounts with one Apple engineer's replies. They are not documentation.

## 7. Sources

Apple developer documentation, read 2026-12-08:

- [RecordSavePolicy.ifServerRecordUnchanged](https://developer.apple.com/documentation/cloudkit/ckmodifyrecordsoperation/recordsavepolicy/ifserverrecordunchanged),
  [savePolicy](https://developer.apple.com/documentation/cloudkit/ckmodifyrecordsoperation/savepolicy)
  ("The default value is ifServerRecordUnchanged"),
  [recordChangeTag](https://developer.apple.com/documentation/cloudkit/ckrecord/recordchangetag),
  [CKError.Code.serverRecordChanged](https://developer.apple.com/documentation/cloudkit/ckerror/code/serverrecordchanged),
  [isAtomic](https://developer.apple.com/documentation/cloudkit/ckmodifyrecordsoperation/isatomic)
- [CloudKit](https://developer.apple.com/documentation/cloudkit),
  [CKContainer](https://developer.apple.com/documentation/cloudkit/ckcontainer),
  [CKAccountStatus.temporarilyUnavailable](https://developer.apple.com/documentation/cloudkit/ckaccountstatus/temporarilyunavailable),
  [requestRateLimited](https://developer.apple.com/documentation/cloudkit/ckerror/code/requestratelimited),
  [quotaExceeded](https://developer.apple.com/documentation/cloudkit/ckerror/code/quotaexceeded),
  [userDeletedZone](https://developer.apple.com/documentation/cloudkit/ckerror/code/userdeletedzone),
  [Deciding whether CloudKit is right for your app](https://developer.apple.com/documentation/cloudkit/deciding-whether-cloudkit-is-right-for-your-app)
- [Supported capabilities (macOS)](https://developer.apple.com/help/account/reference/supported-capabilities-macos/),
  [TN3125: Provisioning profiles](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles),
  [TN3137: On Mac keychain APIs and implementations](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)
- [Protecting keys with the Secure Enclave](https://developer.apple.com/documentation/security/protecting-keys-with-the-secure-enclave),
  [SecureEnclave.MLKEM768](https://developer.apple.com/documentation/cryptokit/secureenclave/mlkem768),
  [kSecAttrAccessibleWhenUnlockedThisDeviceOnly](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly),
  [kSecAttrSynchronizable](https://developer.apple.com/documentation/security/ksecattrsynchronizable)
- [DCAppAttestService.isSupported](https://developer.apple.com/documentation/devicecheck/dcappattestservice/issupported),
  [Validating apps that connect to your server](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server),
  [DCDevice](https://developer.apple.com/documentation/devicecheck/dcdevice),
  [LAContext.domainState](https://developer.apple.com/documentation/localauthentication/lacontext/domainstate)
- [isExcludedFromBackupKey](https://developer.apple.com/documentation/foundation/urlresourcekey/isexcludedfrombackupkey),
  [NSUbiquitousKeyValueStore](https://developer.apple.com/documentation/foundation/nsubiquitouskeyvaluestore)
- [CloudKit Web Services: setting up](https://developer.apple.com/library/archive/documentation/DataManagement/Conceptual/CloudKitWebServicesReference/SettingUpWebServices.html)
  (archived): API tokens come from the dashboard, and server-to-server keys reach the public
  database

Apple Platform Security and support pages:

- [Secure Enclave](https://support.apple.com/guide/security/secure-enclave-sec59b0b31ff/web),
  published 2024-12-19
- [Keychain data protection](https://support.apple.com/guide/security/keychain-data-protection-secb0694df1a/web),
  published 2024-12-19
- [Secure keychain syncing](https://support.apple.com/guide/security/secure-keychain-syncing-sec0a319b35f/web),
  published 2024-05-07
- [iCloud data security overview](https://support.apple.com/en-us/102651), published
  2026-01-05: "Third-party app data stored in iCloud is always encrypted in transit and on
  server", end to end only for encrypted fields under Advanced Data Protection
- [Exclude files from a Time Machine backup](https://support.apple.com/guide/mac-help/mh15622/mac),
  [About Time Machine local snapshots](https://support.apple.com/en-us/102154),
  [Recover all your files from a Time Machine backup](https://support.apple.com/guide/mac-help/mh15638/mac)

Papers and other:

- CloudKit team, [CloudKit: Structured Storage for Mobile Applications](https://www.vldb.org/pvldb/vol11/p540-shraer.pdf),
  PVLDB 11(5), 2018, §3
- Chrysafis et al., [FoundationDB Record Layer](https://arxiv.org/abs/1901.04452), 2019-01-14,
  abstract only
- Apple Developer Forums, [thread 835400](https://developer.apple.com/forums/thread/835400),
  2026: the sandbox exception for the iCloud daemon depends on linking CloudKit
- [`nvram(8)`](https://keith.github.io/xcode-man-pages/nvram.8.html), manual dated 2021-01-25
- Howard Oakley, [Exclude or include items in backup](https://eclecticlight.co/2026/01/06/exclude-or-include-items-in-backup-search-icloud-drive-and-quicklook-preview/),
  2026-01-06: "no folders or files can be excluded from APFS snapshots". Also
  [NVRAM in Apple silicon Macs](https://eclecticlight.co/2024/07/30/nvram-in-apple-silicon-macs/),
  2024-07-30
