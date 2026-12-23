# Zafe vault UX, third pass (ui3)

Started 2026-12-23. Audit: `AUDIT.md`. Research: `RESEARCH.md`. Screens: `screens/`. Page: `index.html`.
Prototype code: `app/tool/screens/ui3_*.dart` (real widgets; nothing in `app/lib` is changed).

## 0. The rules this design stands on

Pinned from code where built, from the spec where not. `spec.md` and `docs/bonsai-spec.md` disagree
(the first has the old k-member cancel, the second a fixed 7-day period); the code settles both.

| Fact | Value | Source |
|---|---|---|
| Vault | k of n, 2 to 10 members, k from 2 to n. **Transparent address: balance and payments are public.** | `spec.md` §1-2 |
| Approving | One tap, can't be withdrawn. The k-th approval sends. | §5 |
| Decline | A vote. The payment is declined once n − k + 1 decline. A declined payment someone approved can still be sent until it expires. | `overview.rs:67`, §5 |
| Policy | Off by default. **Limit** (any amount), **period** 1, 7 or 30 days, **delay** 1, 3 or 7 days. | `zafe-bonsai/src/rules.rs:20-68` |
| What counts | What left without a delay in the period, plus live no-delay payments that I approved or someone other than the proposer did, plus this one. Payments that waited don't count. | `spec.md` §6 Counting |
| Over the limit | 24 h to approve from the proposal, then the delay. Goes out at proposal + 1 day + delay, whenever it was approved. Not approved in 24 h: it can't be any more. | §6 Times |
| Who enforces | The network: the delay. Members' apps: the limit. k members on other software can skip the limit. | §6, `AGENTS.md` |
| Sent at the end | By any member's phone, by itself. If none does: "Ready to send" for 2 days, then it expires. | §6 |
| **Cancel, waiting payment** | **Any one member, alone, at once**, before or after k approvals (`payments.rs:806-830`, `stop`). Shown as Cancelling until the cancel is mined, then Cancelled, with the canceller's name. Not guaranteed: an approver on other software can keep back their cancel signature; with one such approver a non-approver can still cancel; with more, or in k = n, it can fail, and the payment shows **Sent anyway**. | `docs/bonsai-spec.md` §6, `AGENTS.md` |
| Cancel, payment that doesn't wait | Proposer takes it back while nobody else approved. After that a cancel takes k approvals. | `payments.rs:814-861` |
| **Pairs (decided 2026-12-23, being built)** | If a new payment and an earlier open one that only its proposer approved would pass the limit together, the new one is built so only one of the two can ever be sent. Nobody waits. When one goes out, the other can't and must be proposed again. | coordinator message |
| Policy change | Takes k. As strict or stricter in every part: applies when approved. Anything else, or turning it off: applies at a fixed block at least 1 day + the old delay ahead. k can cancel it before then. One member can't. | `rules.rs:81`, §6 |
| Change of members | Takes k, new address, the money moves in the same approval. With a policy the move waits the delay and **the vault can't pay anyone meanwhile**. Someone new joins by invite and compares four words with each approver. Approving saves a new backup first. One change open at a time. One member can't cancel it. | §4, §7 |
| Old address | Still works for whoever holds k old keys. The app prompts to share the new one and offers to move late money across. | §7 |
| Built in the app today | create, join, receive, pay, approve, decline, cancel (all three kinds), a delayed payment, history. **Not built:** policy screens and bridge calls, the "will wait" note before proposing, member changes. | `docs/tracker.md` |

**Dates.** "Goes out" is a block height. I show the day always and the hour rounded, marked
"around", never minutes (`RESEARCH.md` §6). "Approve by" is 24 h from the proposal by block count
too, shown the same way.

## 1. What this is for

A group holds money together. The new vault adds one idea: **some payments wait, and while one waits
any signer can stop it.** A wait that nobody notices protects nothing, and a stop nobody trusts
won't be used. So the design job is not three feature screens; it is making *every member always
know what is about to happen to the money, when, and what they can do about it*, without adding
anything to a vault that never turns the policy on.

## 2. Criteria

Each is a test a screen passes or fails.

1. **Next and when.** Every screen about something unfinished says in one line what happens next and
   on which date. Nothing says "soon" or "about N days".
2. **Nobody misses a wait.** Every member, not only the approvers, is told when a payment starts
   waiting, sees it on Home until it is over, and reaches the stop in two taps from Home.
3. **The stop is honest.** One tap away, never the primary button, one confirm that names the
   payment, says who will see it and how to undo it. It never claims to be guaranteed.
4. **Rules read as what happens to me.** A running total, two phases, "wait". Never "limit" alone,
   never a promise that a payment "goes out".
5. **Reachable.** Every screen has a drawn way in from Home or from a notification, and a way out.
   No full-screen "done" moments that need a tap.
6. **One object.** A payment, a policy change and a signer change look and behave alike: who asks,
   what, who approved, what next, what I can do.
7. **Nothing for those who don't use it.** A vault without a policy shows no dates, no held amounts,
   no new rows except one in Settings and one switch in Create.
8. **Real.** Real widgets, the shipped app's words where they exist (signer, approve, decline,
   cancel), 360x640 at 1.0 and 2.0, both themes. Gold only for received money and the ticker.
9. **Plain multisig.** No feature a multisig user wouldn't expect.

## 3. Approaches

Low fidelity on purpose: structure in words, judged before anything was rendered.

### A. Three features (what `renders2` did)
Policy screens under Settings, an over-limit variant of the payment screens, a signer editor under
Signers. Home unchanged except cards for requests.
- Criteria 2, 5, 6 fail: a waiting payment is an Activity row; each feature invents its own
  request screen; no map between them. **Rejected.**

### B. A queue tab (the Safe model)
Activity splits into **Queue** and **History**. Everything unfinished lives in Queue: asked, waiting,
changes. Home stays a balance with a count that links to the queue.
```
[Home]  balance · "2 in the queue >"
[Queue] Needs you: Maya 80 ZEC [Approve]
        Waiting:   80 ZEC  goes out Thu Dec 24
        Changes:   Nina replaces Ravi  1 of 2
[History] ...
```
- Familiar to anyone from Safe; one place for everything; criterion 6 passes.
- Criterion 2 is weaker: the wait is one tap further from where people land, behind a count. The
  shipped app already put tasks on Home (Needs you) and the owner's rule is fewer places, not more.
  A vault with zero or one open item, the normal case, gets an empty tab. **Rejected**, but its
  grouping (needs you / waiting / done) is kept.

### C. Home is the queue  ← chosen
Home answers three questions top to bottom: what do we have, **what needs me**, **what is in
motion**. Then what happened.
```
[Home]  142.3748 ZEC      42.37 free now · 100 held until Thu Dec 24
        [New payment] [Receive]
        Needs you     (cards with the action on them: as shipped)
        In progress   (rows: 80 ZEC · Goes out Thu Dec 24   >)
        Recent activity (finished things only)
```
Every row opens **one page per object** with the same anatomy: who asks and what; a dated track
(asked, approve by, goes out); details; at most one primary action.
- Passes 1, 2, 5, 6. Passes 7: with no policy "In progress" only ever holds payments still
  collecting approvals, which today sit unlabelled in Recent activity.
- Cost: Home gets a third section. Mitigated: it is absent when empty, and rows not cards.

### D. A calendar of what's coming
A dated strip: "Wed approvals close · Thu 80 ZEC goes out · Sat policy changes".
- Passes 1 beautifully and fails 9 and 7: a calendar for a vault with one event a month, a new
  primitive, a new habit. **Rejected**, but the dated track inside each object's page comes from here.

### E. The vault as a thread
Requests as messages in one conversation, replies as approvals, a reason on a decline.
- Natural for a group and criterion 6 passes. Fails 8 and 9: it changes what the app is, and a
  thread invites chat the server can't carry. **Rejected.** Kept: the proposer is told *who* stopped
  their payment, by name, as the first thing.

### F. No policy screen at all
The rule exists only where it bites: in compose, on the request, in Create. Changing it is a
request like any other, started from the place it shows.
- Passes 7. Fails 5 and "useful features stay on the first level of Settings" (owner rule): a member
  who wants to know the rule before proposing has nowhere to look. **Rejected**, but its instinct is
  right and kept: the rule is restated in one line at every place it bites, with a way to the screen.

### Decision
**C**, with B's grouping, D's dated track and F's "say it where it bites".

## 4. Decisions taken before drawing

**Fixture.** One vault, "Grants", 2 of 3: You, Maya, Ravi. Policy: 50 ZEC in 7 days, 1 day's wait.
Balance 142.3748 ZEC. Maya proposes 80 ZEC on Tue, Dec 22 at 10:00; approve by Wed, Dec 23, 10:00;
goes out Thu, Dec 24, around 10:00. It holds one 100 ZEC coin: 42.3748 free. Times are shown in the
phone's zone; the fixture fixes them as text so every render agrees.

**Who can do what to an over-limit payment, by role** (the open question the code leaves to the UI):

| I am | While it collects approvals | While it waits |
|---|---|---|
| Not voted yet | **Approve**, Decline. Nothing else on the request: same two buttons as every request. | Cancel payment |
| Approved | Cancel payment | Cancel payment |
| Declined | Cancel payment (Decline is a vote: if k others approve it still goes to waiting) | Cancel payment |
| Proposer, nobody else approved | Cancel payment (takes it back) | n/a |

`lib` change: `_cancellable` becomes "mine, or `oneMemberCancels`" for every vote. Today a member who
declined, or who hasn't voted and opens the page from Activity, gets no Cancel until it waits.

**Every state that gets a screen** (the list the build is checked against):

- Payment within the limit: request, in progress (I approved), sent. As shipped, three copy changes.
- Payment over it: compose says it will wait; review with both dates; request with both dates;
  waiting (all roles see the same page); Home while it waits; not enough free to pay because of
  the hold.
- Stopping: confirm; cancelling; cancelled by me; cancelled by someone else (proposer's Home and
  the page); cancelled with no name (alert); sent anyway (the cancel failed); a member who cancels
  again and again (where the others go).
- Expiry: approve-by passed without k; no phone sent it at the end (Ready to send, 2 days).
- Pairs: review says only one of two can go out; the page of each; the loser after the other went
  out. Needs a bridge field naming the other payment.
- Policy: Settings row; off; set; on with the running count; change stricter (applies when
  approved); change looser or off (applies on a date, old one holds); pending as proposer; request
  as approver; cancelling a pending change (takes k); k = n note; how it's enforced.
- Create and join: switch in Create, the rule on the invite screen.
- Signers: tab; a signer's menu; replace; add; remove (and k = n warning); invite; the change as
  proposer; the joiner's two screens; request as approver; words check; backup; scheduled (vault
  can't pay); Home during; after: new address notice, Receive, who has saved the new backup, late
  money at the old address; a vault with no policy (moves at once).
- Public balance: Receive and "How it's protected" say it.
- Notifications: the texts, as a table (they are system UI, not app screens).

**Motion** is captured from the real widgets as frame strips (the harness can pump with animations
on, as `sent_moment_render_test.dart` does): approve on a request, a card leaving Needs you and its
row arriving in In progress, the cancel confirm.

## 5. The design

### 5.1 The model a member carries

Anything the group has to agree on is **one object with one page**: a payment, a policy change, a
signer change. Every such page is built the same way, top to bottom:

1. **What**: the amount and payee, or the change in words ("Limit 200 ZEC", "Nina replaces Ravi").
2. **Next**: one outlined strip with a clock: what happens next and the date. This is the only new
   component in the design (`NextStrip`; its centred form on a request is `WaitNote`). Its wording
   follows one rule: before k approvals it says "Waits until" or "Would", after them "Goes out" or
   "Moves". It never promises what approvals haven't decided.
3. **Who**: the shipped timeline card, now ending in the present step instead of "Sends soon".
4. **Details**: the shipped rows.
5. **Actions**: at most one filled button. Cancel is never filled.

Home is the queue: balance, **Needs you** (cards with the action on them, as shipped), **In
progress** (rows with the next date, new), **Recent activity** (finished things only).

### 5.2 Map: how each screen is reached

```
Notification ──────────────────────────────┐
                                           ▼
Home ─ Needs you card ──────────► Request (payment | policy change | signer change)
  │                                 │ Approve ──► back to Home; the card leaves, a row appears in In progress
  │                                 │ Decline ──► back to Home
  ├─ In progress row ───────────► Page of that object (Proposed, Waiting, Cancelling...)
  │                                 └ Cancel payment ► confirm ► unlock ► Cancelling ► Cancelled
  ├─ notice card ───────────────► the thing it names (cancelled payment, new address, paused vault)
  ├─ New payment ► recipient ► amount ► review ► Propose and approve ► page (Proposed)
  ├─ Receive
  └─ tabs: Activity │ Signers │ Settings
                       │          └ Spending policy ► off | on ► Change ► editor ► Propose and approve
                       │                               └ How it's enforced (sheet)
                       └ a signer's row ► menu: Rename, Replace, Remove ► plan ► invite ► page
                         Add a signer ► plan ► invite ► page
Create ► New vault (switch: Spending policy) ► invite ► words ► backup ► Home
Invite link ► Join a vault (shows k of n and the rule) ► words ► backup ► Home
```

### 5.3 Screens

Images: `screens/<folder>/<name>_{dark,light}.jpg`. Code: `app/tool/screens/ui3_{payments,policy,signers}.dart`
(the exact copy is in those files; the strings below are the ones that carry the design).
"Real" = the shipped widget, pumped or composed unchanged. "New" = built here from real atoms.

**Home** (`1-home`; shipped file `features/home/home_screen.dart`, `needs_you.dart`)

| Screen | Reached | What it says | Needs in `lib` |
|---|---|---|---|
| `home-idle` | launch | as shipped | none |
| `home-asked` | push, launch | card detail gains the wait: "Q1 grants · waits until Thu, Dec 24" | `NeedsYou._detail`: append "waits until <day>" when `sendsAtHeight > 0` |
| `home-waiting`, `home-both` | after anyone's k-th approval | balance line "100 held until Thu, Dec 24 · 42.3748 free"; **In progress** row "Goes out Thu, Dec 24 / Approved by Maya and you / 80 ZEC" | new section between Needs you and Recent; rows = proposals where stage is open (voted) or waiting; `_heldText` gains the date; `BalanceCard.heldText` to 2 lines (it cuts at 2.0 text today) |
| `home-ready` | the delay ended and no phone sent | card "Ready since Thu, Dec 24 · send by Sat, Dec 26" + Send now | detail text only |
| `home-cancelled-mine` | someone cancelled a payment I proposed | notice "Ravi cancelled your payment / 80 ZEC to u1k3…. Nothing left the vault." Tap opens it. Dismissed by opening. | a notice from `canceller != me && isMine`, kept until seen |
| `home-policy-ask`, `home-change-ask` | another signer proposed a change | same card as a payment, no amount; action "Review" | cards from `vault_policy().changes` and member changes |
| `home-change-waiting` | signer change approved, policy on | New payment disabled; notice "No payments until Thu, Dec 24"; balance line "All of it moves Thu, Dec 24" | disable + notice while a member change holds every coin |
| `home-after-change` | the move was mined | notice "The vault has a new address / Give it to whoever pays you." opens Receive | notice until Receive was opened once |
| `home-late-money` | coins seen at the old address while k of its signers are still in the vault | Needs you card "0.5 ZEC / Arrived at the old address / Needs 2 signers who were in the vault before Dec 24" + "Move it here" | spec §7 "offers to move late payments across" |
| `home-late-stuck` | the same, when fewer than k remain | warning card "0.5 ZEC at an old address / It needs 2 of that address's signers and only you are still in this vault. Ask Ravi or Dana to help move it." | the app must know each old address's signer set |
| `home-collecting`, `activity` | after proposing; Activity tab | a payment still collecting approvals is an In progress row "1 of 2 approved / Approve by Wed, Dec 23". Activity has the same split: In progress, then history by week | `ActivityScreen` groups; `ProposalRow` subtitle; amount under the text at large sizes |

**A payment** (`2-payment`; shipped `features/send/send_screen.dart`, `features/proposals/*`)

| Screen | Reached | What it says | Needs in `lib` |
|---|---|---|---|
| `compose-within` | New payment | as shipped | none |
| `compose-waits` | typing an amount that passes the limit | under the amount: pill "Waits until Thu, Dec 24" and "With this, more than 50 ZEC leaves in 7 days." Appears and leaves as the amount crosses (fade + size, 180 ms) | `quote_payment` on amount change (debounced 300 ms); `sends_at_height` |
| `compose-held` | amount above what is free | as shipped, plus the date: "100 more is held for a payment until Thu, Dec 24." | date in the held line |
| `review-within` | Finish & review | button is **Propose and approve** (it does both; today the label hides it) | label |
| `review-waits` | same, over the limit | strip "Waits until Thu, Dec 24 / More than 50 ZEC would leave in 7 days. Any signer can cancel it while it waits." Row "Approve by Wed, Dec 23, around 10:00" | from the quote |
| `review-pair`, `review-same-coin` | quote says it competes | strip "Only this or Ravi's 15 ZEC can go out" + why (limit, or the same coin) | `quote.competes_with` |
| `request-within` | card, push | as shipped | none |
| `request-waits` | card, push | pill "Waits until Thu, Dec 24"; "More than 50 ZEC in 7 days. Approve by Wed, Dec 23, around 10:00." | `PaymentRequestView.note` (slot exists) |
| `request-blocked` | a competing payment got its second approval first | Approve disabled; pill "Can't be approved now"; why | `competes_with` + the other's approvals |
| `pay-collecting` | In progress row, after proposing | title **Proposed**; strip "Approve by … / Then it waits until Thu, Dec 24."; Cancel payment (ghost) | titles: "Proposed" replaces "Awaiting votes" |
| `pay-declined-by-me` | In progress row | same page, timeline shows "Declined by You"; Cancel payment still there | `_cancellable` for every vote (section 4) |
| `pay-waiting` | In progress row, push | title **Waiting**; strip "Goes out Thu, Dec 24, around 10:00 / Unless a signer cancels it. Zafe sends it by itself."; timeline ends "Waiting 1 day / Over 50 ZEC in 7 days"; **Cancel payment** (secondary, never filled) | strip; timeline's last step |
| `pay-cancel-confirm` | Cancel payment | the shipped confirm: "Cancel this payment? / 80 ZEC to u1k3… won't go out. Maya and Ravi see that you cancelled it. It can be proposed again." Buttons "Cancel payment" / "Keep it". Then the unlock, as shipped. | body text |
| `pay-cancelling` | after the unlock | strip "Cancelling / Confirming on the network, a few minutes. The 100 ZEC it held is free again after that." | strip |
| `pay-cancelled-by-me`, `-by-other` | Activity, the notice | "Cancelled by Ravi / Dec 23, 14:20. Nothing left the vault."; for the others one line: "Any signer can cancel a payment while it waits. If one keeps doing it, the others can remove them in Signers."; Propose again | `propose again` for cancelled, not only expired |
| `pay-cancelled-no-name` | Activity, alert | the app's warning card, not the calm strip: "No signer asked for this in Zafe / Someone who can read this vault sent the cancel another way. Check with the other signers." | tracker item: cancelled with no `Cancel` entry |
| `pay-sent-anyway` | Activity, alert | the warning card "80 ZEC went out / The cancel didn't confirm before the payment went out. Check with the other signers." | `sent_anyway` |
| `pay-not-approved` | Activity | title Expired; "Not approved in time / It needed 2 approvals by Wed, Dec 23. Nothing left the vault."; Propose again | distinguish from the ordinary expiry |
| `pay-ready` | card | strip "Send by Sat, Dec 26 / No phone sent it on Thu, Dec 24. After Sat, Dec 26 it expires."; Send now | strip |
| `pay-pair`, `pay-pair-lost` | In progress, Activity | strip "Only this or Ravi's 15 ZEC can go out"; after: title **Not sent**, "Ravi's 15 ZEC went out instead", "Proposed again now, it waits until Fri, Dec 25.", Propose again | `competes_with`, `lost_to` |

**Spending policy** (`3-policy`, `4-setup`; new file `features/settings/spending_policy_screen.dart`, route `/spending-policy`)

| Screen | Reached | What it says | Needs |
|---|---|---|---|
| `settings-off`, `settings-on` | Settings tab | one row in the vault's group, under Back up: "Spending policy — Off" or "50 ZEC in 7 days" | row; `vault_policy` |
| `policy-off` | the row | "Every payment goes out when 2 of 3 approve." and three points; **Set a policy** | |
| `policy-set`, `policy-change-*` | Set a policy, Change | Limit (field), Counted over (1, 7, 30 days), Wait above the limit (1, 3, 7 days); the rule as it will read; strip from `quote_policy_change`: "Applies when 2 of 3 approve" or "Applies Thu, Dec 24, around 10:00 / Looser than now, so it waits like a payment over the limit. The current policy holds until then."; **Propose and approve** | `change_policy`, `quote_policy_change` |
| `policy-on`, `-2of2` | the row | the rule as two cases; "Counted in the last 7 days — 18.5 of 50 ZEC" (what left without waiting plus approved payments not yet sent, so not "sent"); "How it's enforced"; Change; Turn off. With k = n one extra line: "With 2 of 2, a signer on other software can block a cancel." | the running count isn't in `PolicyInfo` (only `quote_payment.counted_zat`): **bridge need** |
| `policy-enforced` | "How it's enforced" | sheet, three points: the network holds the wait; signers' apps count the limit, and signers who all use other software can skip it; a cancel can fail | |
| `policy-pending`, `policy-scheduled` | the row, a card | strip on top of the current rule: "A change needs 1 more approval …" or "Changes Thu, Dec 24, around 10:00 …"; for a scheduled loosening the only action is **Ask to keep the current policy** (it proposes the current policy again and takes k) | `changes`, `next`, `next_height` |
| `policy-ask-looser`, `-stricter`, `-off` | Needs you card | "Maya asks to change the spending policy", the new value as the hero ("Limit 200 ZEC", "No spending policy"), "Now 50 ZEC in 7 days", strip with when it would apply, timeline; Approve, Decline | request view for a change |
| `create-off`, `create-on` | Create | a switch "Spending policy" under the steppers; on: the same three controls and the rule. "Members" becomes "Signers" here. "Approval window" and Server move under More options (default 7 days) | `create_vault` takes the policy (tracker: "Create sends no policy yet") |
| `join` | invite link | vault name, "2 of 3 signers · relay.zafe.cash", the rule as two cases, name, Join vault. The words that follow already cover the rule. | invite carries the policy (spec §3) |

**Signers** (`5-signers`; shipped `features/signers/signers_screen.dart`; new `signer_change_screen.dart`)

| Screen | Reached | What it says | Needs |
|---|---|---|---|
| `signers` | tab | as shipped, plus **Add a signer**; a signer's row opens a menu instead of the rename sheet | menu |
| `signer-menu` | tap a row | Rename, Replace Ravi, Remove Ravi | |
| `replace`, `add`, `remove` | menu, button | who leaves (tag), the new signer's name, "2 of 3 to send" with a stepper prefilled with today's number, then what happens, in three points: new address, "stop using the old one"; "142.3748 ZEC moves after a 1-day wait … From the second approval until it moves, nobody can pay from the vault."; every signer saves a new backup before they approve. k = n shows the shipped warning. Button **Propose and invite Nina** or **Propose and approve** | spec §7 steps 1-4 |
| `invite` | after proposing | the shipped invite card, addressed: "Send it only to Nina …, until Wed, Dec 23." | |
| `change-proposed` | after proposing | **Proposing a replacement or an addition does not approve it.** The new address needs Nina's key, so nobody can approve until she joins. Strip "Waiting for Nina to join"; Show invite, Take back | spec §7 steps 1-2 |
| `change-ask-proposer` | Needs you card once Nina joined | the same request the others get, with "You asked to change signers" | |
| `change-scheduled` | In progress row | head card, strip "Vault moves …", timeline that records "Words checked, backup saved" per approver; Ask to cancel the change (takes k) | |
| `change-words-differ` | They don't match | the warning card "Words differed / You declined the change. Someone else may hold Nina's invite. Tell the other signers not to approve it." | a decline with a reason the others see |
| `nina-join`, `nina-waiting` | the invite | Join shows "You replace Ravi · 2 of 3 signers" and the rule; then her words card: "Each signer who approves checks these with you … If theirs differ, stop.", strip "Needs 2 approvals by Wed, Dec 23", timeline | |
| `change-ask` (+ `-remove`, `-no-policy`) | Needs you card | tiles Leaves ▸ Joins, "Nina replaces Ravi", "Still 2 of 3 to send", strip "Vault would move Thu, Dec 24, around 10:00 / 142.3748 ZEC goes to a new address. Nobody can pay from the vault until then."; above the button "Next: compare safety words with Nina, then save a new backup." Approve, Decline | |
| `change-words` | Approve | the shipped safety-words card; **They match** / They don't match. Then the shipped Back up flow, then the approval is signed. Three steps, three commitments, no checkbox. | reuse `SetupSafetyWordsCard`, `/export` |
| `receive`, `receive-new` | Receive | adds "Anyone with this address can see the vault's balance and payments." After a change: "New since Dec 24. Don't use the old address. Money sent there needs 2 of its old signers to move." | spec §1 "Receive says so" |
| `signers-after` | tab | the shipped backup card now counts backups of the new keys: "Backups: 2 of 3", Nina "No backup" | spec §4 "Signers shows who has" |

"How it's protected" (`vault_protection_screen.dart`) needs its second point rewritten for a public
vault: "Anyone with the address sees the balance and payments. Payments you send to shielded
addresses hide the payee's side." Not rendered here; copy only.

### 5.4 Words

- One name for the role: **signer** (Create and Join said "member").
- One name for the act: **decline** (the shipped status "Rejected" becomes "Declined").
- **Cancel payment** for every kind of cancel. What differs is said in the confirm: a waiting payment
  "won't go out"; a payment that doesn't wait and that someone else approved keeps today's text
  ("cancelling needs 2 approvals too. Until then it can still be sent").
- **Propose and approve** wherever proposing also approves.
- Dates: "Thu, Dec 24" in rows and pills, "Thu, Dec 24, around 10:00" where a member plans by it.
  No minutes, no "about 2 days", no "soon".
- Never "limit" as a label by itself outside the editor's field; never "allowance".

### 5.5 Notifications

System UI, so listed here and not rendered. They are built on the phone from the synced log
(`notifications/vault_updates.dart`), so a phone hears when it next syncs; the server's push only
wakes it. A phone that is off hears nothing until it is on: criterion 2 holds for phones that are
reachable, and Home covers the rest.

| When | Title | Body | To |
|---|---|---|---|
| A payment is proposed | Grants: payment needs your approval | Maya proposed 80 ZEC to u1k3…. It would wait until Thu, Dec 24. | not the proposer |
| It gets its k-th approval and waits | Grants: payment approved, goes out Thu, Dec 24 | 80 ZEC to u1k3…. Not expecting it? Any signer can cancel it. | everyone (today: "It sends itself after the delay.") |
| One day before it goes out, if the wait is 3 or 7 days | Grants: 80 ZEC goes out tomorrow | To u1k3…. Any signer can still cancel it. | everyone; a local alarm, like the one that sends |
| Cancelled | Grants: payment cancelled | 80 ZEC to u1k3…. Cancelled by Ravi. | everyone (as shipped) |
| Sent anyway | Grants: a cancelled payment went out | 80 ZEC to u1k3…. Check with the other signers. | everyone |
| Policy or signer change proposed | Grants: Maya asks to change the spending policy / signers | Limit 200 ZEC, now 50. / Nina replaces Ravi. | not the proposer |
| Vault moved | Grants has a new address | Give it to whoever pays you. | everyone |

### 5.6 Motion, touch and haptics

Frames from the real widgets: `motion/approve.gif`, `motion/cancel.gif`
(`app/tool/screens/ui3_motion_test.dart`).

| Moment | What moves | Timing | Haptic | Where it exists |
|---|---|---|---|---|
| Approve | the button shows a spinner, becomes "✓ Approved", holds, the screen pops | `ActionButton`: 160-360 ms, hold 650 ms | medium impact when it turns to Approved | shipped; haptic new |
| Back on Home | the Needs you card collapses, the In progress section opens, the balance line changes | `AnimatedSize` 250 ms easeOutCubic, the shipped `AnimatedKeyedColumn` for cards | none | card exit shipped; section new |
| Amount crosses the limit | the wait pill fades and grows in under the amount; leaves the same way | 180 ms | selection click once, on appearing | new |
| Cancel payment | confirm rises; "Cancel payment" is the destructive colour, "Keep it" below | shipped `showAppConfirm` | on confirm: heavy impact, once | shipped; haptic new |
| Cancelling ▸ Cancelled | strip cross-fades; the amount strikes through | 220 ms | none | new |
| Stepper, choices in the editors | value ticks, the rule text under it updates in place | immediate | selection click (the shipped `AppSegmented` does this) | pattern shipped |
| Words match | as in setup | shipped | shipped | shipped |

Nothing auto-plays or loops. With "reduce motion" the sizes change without animation (the harness
renders stills that way).

## 6. Rounds

| Round | What I looked at | Found | Changed |
|---|---|---|---|
| 0 | approaches C and B as real Home renders at 360x640, 1.0 and 2.0 (`lowfi/home-C-vs-B-360x640.jpg`) | with a Needs you card, C's In progress row is below the fold at 360x640; B shows "2 in the queue" and no date at all | the date also sits in the balance card's line, which is always in the first screenful; B stays rejected on the image |
| 1 | all payment states, dark, contact sheet and four at full size | the waiting page's date lived in a 14 px timeline line; notes pinned to the bottom floated away from what they explained; review said the wait in a paragraph; my compose copy had half-width buttons | the Next strip; notes moved next to their card or into the timeline step; review uses the strip |
| 2 | 360x640 at 2.0, every screen, dark (`checks/`) | compose overflowed (fixed heights copied from the shipped screen); long titles cut ("Awaiting a…", "Can't be se…"); the stepper label "Approvals needed, of 4" wrapped badly; review's button fell below the fold at 390x844 | min-heights; titles "Proposed" and "Not sent"; "2 of 4 to send" as a headline above the stepper; one row less on review |
| 3 | light theme, every screen, contact sheets; eight screens at full size in both themes | blocked request used a clock for something that isn't a wait; nothing else theme-specific | warning-circle icon |
| 5 | a second reviewer's read of the whole set against the spec | the signer screens promised that money sent to the old address "still arrives and signers move it across", which the spec offers only while k old signers remain; the proposer "approved" a replacement before the new signer had joined, which can't happen; the page handed phones to Maya and Ravi while every screen said "You"; review said "Goes out" before anyone else approved; "Sent in the last 7 days" mislabelled the count; 18.5 counted plus Ravi's 35 already passed the limit; "Sent anyway" used the calm strip | old-address copy is a warning, plus the stuck case; propose, join, then approve; journeys retold so the phone is always yours unless labelled; "Waits until" on review; "Counted"; Ravi's 15; the app's warning card for Sent anyway, the no-name cancel and differing words; Activity, a collecting row and "They don't match" drawn |
| 6 | 2.0 text again for the new screens; light theme for policy, setup and signers (the sheet built in round 3 hadn't been opened then) | In progress rows broke mid-word at 2.0 ("Approve d by"); warning-card titles cut | the amount drops under the text at large sizes; shorter titles |
| 4 | the coordinator's new facts (payments compete over a coin; `lost_to`; a scheduled loosening is undone by proposing the current policy) | my pair screens assumed only the limit; "Take back change" for a policy isn't something core offers | `review-same-coin`, `request-blocked`; "Ask to keep the current policy"; no take-back on a policy change |

Remaining, minor, not fixed (shipped widgets, listed for `lib`): screen titles cut at 2.0 text
("Spending p…", "Payment re…", as the shipped app does: `ZafeScreen` should let `MobileTopNav` wrap
to two lines); `SignerTag` clips at 2.0 (fixed 24 px height); a signer's key wraps under the name at
2.0; `BalanceCard`'s second line and `NoticeCard`'s title cut at 2.0.

## 7. Open questions

1. **Take back a signer change.** I drew "Take back" for the proposer before anyone else approved.
   The spec doesn't say it exists. Needs: a take-back entry for member changes, as payments have.
2. **A policy change nobody finishes.** Core has no take-back and I drew none. Does an unapproved
   change lapse after its approve-by? The UI says "If approved by Wed, Dec 23 it applies Thu, Dec 24"
   on that assumption.
3. **A reason on cancel or decline** (Wise sends one). Cut: it needs a text field in the log entry
   and a typing step at the worst moment. Worth revisiting after people use it.
4. **The reminder a day before** needs a second local alarm per waiting payment.
5. **Late money at the old address**: who may move it once fewer than k old-key holders remain? The
   card says "Needs 2 signers who were in the vault before Dec 24"; when that can't be met the app
   should say the money is stuck, and nothing here draws that.
6. **"Around 10:00"**: I assumed the app can turn a height into a time within an hour over two days.
   If drift proves larger, drop the hour until the last day.
9. **When does the approve-by clock start for a signer change?** The move can't be built before the
   new signer joins. I show no date on the plan screen ("moves after a 1-day wait") and dates only
   once she has joined. If the clock starts at the proposal, a slow joiner eats the approval day.
7. **A member replacing themselves** (new phone, no backup, old phone still works) is the same
   Replace flow started on their own row; a member who has lost everything can't start anything and
   needs another signer to replace them. The menu on "You" isn't drawn.
8. **One member cancelling everything.** The only remedy is removal, which takes k, moves the money
   and, with a policy, freezes payments for the delay. The design says so in one line on the
   cancelled payment. It doesn't make it lighter, because the protocol doesn't.

## 8. What `lib/` needs, in build order

1. Copy only: "Propose and approve"; "Declined" for "Rejected"; "Proposed" for "Awaiting votes";
   "Signers" in Create and Join; Receive's public line; "How it's protected" point 2;
   `proposal_render_test.dart` paints the waiting screen wrongly (audit S1).
2. Dates: a `whenText(height)` helper ("Thu, Dec 24" / "Thu, Dec 24, around 10:00") replacing
   `blocksIn`'s "about N hours" for `sendsAtHeight`, approve-by and expiry.
3. `NextStrip` and `WaitNote` in `core/widgets/mobile/`, used by `ProposalBody`, `PaymentRequestView`
   (through its `note` slot), Review and the amount step (with `quote_payment`).
4. Home: the In progress section; the held line with its date; `BalanceCard.heldText` two lines;
   notices for cancelled-mine, sent-anyway, cancelled-with-no-name.
5. `_cancellable`: mine, or `oneMemberCancels`, for every vote; confirm text per kind; "Propose
   again" for cancelled and lost payments.
6. Competing payments: strip on Review and on both pages, blocked request, "Not sent".
7. `/spending-policy` (off, editor, on, pending, scheduled, sheet), the Settings row, the request
   view for a change, the Create switch, the rule on Join.
8. Signers: row menu, Add a signer, plan screens, invite, the change page, the three-step approve
   (words, backup, sign), the joiner's waiting screen, the paused Home, the new-address notice,
   Receive's line, late money.
9. Notifications: new bodies, the "goes out tomorrow" alarm.
10. `ZafeScreen` title wrap at large text; `SignerTag` height.

## 9. What it needs from the bridge and the protocol

| Need | Why | Today |
|---|---|---|
| The running count without a quote ("18.5 of 50 ZEC sent in the last 7 days") | policy screen | only `quote_payment.counted_zat` |
| `approve_by_height` on an over-limit payment | every "Approve by" | derivable as proposal tip + 24 h, not exposed |
| Policy on `create_vault` and in the invite summary | Create, Join | not sent yet (tracker) |
| Member changes: propose, list, approve (with words and backup done), cancel by k, take back | all of Signers | core in progress |
| Whether a change of members or policy lapses when not approved in time | pending states | unspecified |
| "This phone last saw the old address receive X" and a move proposal for it | late money | spec §7, not built |
| A cancel that was sent without a `Cancel` entry, flagged | the no-name alert | tracker item |
