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
