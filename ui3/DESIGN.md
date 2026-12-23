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

Written for the first version. Where it differs from section 5 (In progress is now a card, the wait is stated as days after proposing), section 5 holds.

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

## 5. The design (second version, after review 1)

Section 0's cancel row is superseded by these facts, checked against the code by the coordinator:
a cancel needs k signatures before it can be sent; one member asks and other phones add theirs when
they next open; until the cancel is mined or the payment expires, the payment can still go out; a
proposer's take-back is only a log entry; after "approve by" Zafe refuses to approve but other
software could until expiry; a coin can be spent by something Zafe doesn't know. Signer changes
follow `~/zafe-bonsai-core/docs/member-changes.md`, which wins over `spec.md` §7.

### 5.1 The page of a payment or change

Top to bottom (`Hero2`, `NextLine`, `WaitRing`, `ToChip`, `Strip`, `Alert`, `Screen2` in
`app/tool/screens/ui3_parts2.dart`):

1. **Amount**, or the change in words. Struck through only when it can no longer go out.
2. **Next**: a ring and one bold line, one grey line. The ring is the timeline's open node with its
   arc filled to the share of the wait (or of the approval day) that has passed; a plain icon when
   nothing is being waited for. Title = the date only. "Around 10:00" opens the body. Before k
   approvals it says "would"; a stop is never stated before the network has it.
3. **Payee** as a one-line chip that opens the full address and never loses its end.
4. **History**: the shipped timeline with completed lines only, each with its time.
5. **Details** rows, then **at most one filled button** whose label says what it causes.

Something that went wrong uses a filled card with the warning mark (`Alert`), not the outline.
A chevron appears only when it can be tapped.

### 5.2 States and their words

Superseded where it differs by 5.10: there is no Stopped state for a waiting payment, no "Send again", no time of day before the last 24 hours, and `pay-stopped` is gone (`pay-taken-back` replaces it).

| State (core fact needed) | Title | Next line | Button | Screen |
|---|---|---|---|---|
| Open, mine, I approved | Proposed | Needs 1 more approval / By Wed, Dec 23, around 10:00. Then it would go out Thu, Dec 24. | Cancel payment (ghost) | `pay-collecting` |
| Open, mine, my approval failed | Proposed | Not approved by you yet | Approve | `pay-unapproved` |
| Open, I declined | Proposed | Ravi can still approve it | Cancel payment | `pay-declined-by-me` |
| Declined by n − k + 1 | Declined | Maya's approval works until Tue, Dec 29 / Signed outside Zafe it could still go out. | none | `pay-declined` |
| Open, approvals closed (new: "not approved in time" + height) | Not approved | Your approval works until Sat, Dec 26 | Propose again (replaces it) | `pay-not-approved` |
| Taken back, or a cancel that can't reach k | Stopped | Your approval works until Sat, Dec 26 | none | `pay-stopped` |
| Waiting | Waiting | Goes out Thu, Dec 24 / Around 10:00, unless a signer cancels it. | Cancel payment (quiet, pinned) | `pay-waiting` |
| Cancel asked, not sendable (new; needs k ≥ 3 or approvers on other software) | Cancelling | Needs 1 more signer's phone to open Zafe / Until then it can still go out Thu, Dec 24. | none | `pay-cancelling-needs-phone` |
| Cancel broadcast | Cancelling | Confirming on the network / Until it confirms, it can still go out. | none | `pay-cancelling` |
| Cancel mined (spender = own cancel) | Cancelled | It can't go out / The cancel confirmed Dec 23, 14:31. | Propose again | `pay-cancelled-by-me`, `-by-other` |
| Own cancel mined, nobody asked | Cancelled | same, plus alert "Cancelled outside Zafe" | none | `pay-cancelled-no-name` |
| Spender unknown (new) | Not sent | alert "A payment Zafe doesn't know spent its money" opening the unapproved-spend alert | none | `pay-money-gone` |
| Spender = another logged payment (`lost_to`) | Not sent | It can't go out / Ravi's 15 ZEC went out instead. | Propose again | `pay-pair-lost` |
| Lock passed, unsent for some minutes | Ready to send | Send before Sat, Dec 26, 10:00 | Send now | `pay-ready` |
| Broadcast, not mined (new: sending vs mined) | Sending | On its way / Not confirmed yet. | Send again | `pay-sending` |
| Mined | Sent | as shipped | | shipped |
| Mined after a cancel or decline | Sent anyway | alert "80 ZEC went out after you cancelled / It was signed outside Zafe, or the cancel was too late." | none | `pay-sent-anyway` |
| Expired | Expired | It can't go out | Propose again | `pay-expired` |

Not stated on screen, to save words, and true: a cancel pays a fee and spends one coin; coins stay
held about 12 minutes after a cancel is mined; "held until" ends at expiry + 30 blocks when nothing
is mined (the Home line switches to the expiry date once the lock has passed, `home-ready`).

Core's stage names map onto these titles: Open = Proposed, NotApproved = Not approved, Lost = Not sent, the rest by name. `expiry`, `approve_by`, `sends_at`, the cancel's signers and what spent the coins are the fields the next lines read.

### 5.3 Requests

Order: who asks, amount, payee, "First payment to this address" when true, memo, then the wait pill
with one line, then "Checked on this phone", Details (`requestScreen` in `ui3_payments.dart`).

- Button: **Approve** when more approvals are needed, **Approve and send** when yours completes a
  payment within the limit, **Approve and start the wait** when yours completes one past it.
- **Decline** returns to the payment's page, not Home.
- **Refused**: pill "This phone won't approve it", one line, no tick, Approve disabled. Reasons, by
  core's refusal: has to be proposed again (a rival got ahead, the count or policy changed); can't
  check now (stale tip, clock); doesn't match what is shown.
- At large text the buttons follow the content.

Policy and signer requests use the same frame (`_policyAsk`, `_change`). Their second button is
"Not now" (no decline entry exists) or "Take back" for the proposer.

### 5.4 Home and Activity

- Balance card: exact balance; a second line whenever free < total, leading with free, wrapping to
  two lines; the card grows downward so the number never moves.
- Needs you card: "Maya asks to send", amount, payee and quoted memo, the wait; one button,
  **Review**. "Send now" stays on the card for Ready to send.
- **In progress** is a card. Each row: ring, what is next with its date, then memo and payee (or
  the change in words), amount. Payments collecting approvals, waiting payments, policy changes
  pending or scheduled, signer changes.
- Notices (filled, warning mark, chevron) only for what happened: "Ravi cancelled your payment",
  "The vault has a new address", late money that can't be moved.
- Server behind: "Server behind" in place of "Synced", dates prefixed "about".
- Activity: In progress card, then "Last 7 days" and older.

### 5.5 Policy

- Rule card: "Up to 50 ZEC in 7 days / Goes out when 2 of 3 approve." and "Above that / Goes out
  2 days after it is proposed, unless a signer cancels it. Approve in the first day."
- Editor: Limit; "In any" 1, 7, 30 days; "Above it, goes out after" 2, 4, 8 days (the stored delay
  plus the approval day); the rule card live; a strip from `quote_policy_change`. It says "It can't
  be taken back".
- On: rule, "Counts toward the limit 18.5 of 50 ZEC", "How it's enforced", Change, Turn off. When
  k > (n + 1) / 2: "With 3 of 4, signers on other software can block a cancel."
- Pending: "Needs 1 more approval by Wed, Dec 23 … If nobody approves, it lapses." A stricter one
  never lapses; then the line ends after the date.
- Scheduled: ring, "Changes Thu, Dec 24"; the one action is "Keep 50 ZEC (needs 2 of 3)".
- Request: "New spending policy" with the whole new rule card and "Now up to 50 ZEC in 7 days, out
  after 2 days"; or "No spending policy" with what that means.
- A lapsed change leaves one Recent activity row, "Policy change not approved".

### 5.6 Signers

Per member-changes.md: propose, join, words (each old member with each joiner), form, ready
(backup saved), approve (k), send (waits with a policy), switch.

| Who | Screens, in order |
|---|---|
| Proposer | `signers` (rows have a "more" mark) ▸ `signer-menu` ▸ `replace` / `add` / `remove` (what will happen; "Change" opens the approvals stepper) ▸ **Propose and invite** ▸ `invite` (3 days) ▸ `change-proposed` (Show invite, Take back) ▸ `home-change-joined` ▸ `change-step-words` ▸ `change-words` ▸ `change-step-backup` ▸ the shipped Back up flow ▸ `change-step-approve` ▸ `change-scheduled` ("Call it off (needs 2 of 3)") |
| Another signer | `home-change-ask` ▸ `change-ask` (the same three steps, "Not now") ▸ … ▸ `change-ask-last` ("Approve and start the wait") |
| Words differ | `change-words-confirm` ▸ `change-words-differ` ("Take back and invite again" for the proposer; others see the same card without it) |
| Joiner | `nina-join` ▸ `nina-words` (four words per signer, "tap Leave" if they differ) ▸ `nina-backup` ▸ the Back up flow ▸ `nina-ready` ▸ `nina-home` |
| Leaver | `leaver-home` ▸ `leaver-page` ("One signer can't stop it", "Call it off (needs 2 of 3)") ▸ `leaver-after` |
| Everyone, during | `home-change-waiting` (row, no payments), `receive-during` |
| Everyone, after | `home-after-change` ▸ `receive-new`; `signers-after`; `home-late-money` or `home-late-stuck` |

Stated in the plan and on the request, not drawn: when fewer than k of the old signers would
remain, "Money sent to the old address later can't be moved" with the amount that would be left
(member-changes.md, "The old address"). While a change is approved, apps refuse new payments,
approvals and policy changes; a waiting payment keeps its coins and what it leaves behind becomes
late money.

### 5.7 Words

Signer; decline; "Cancel payment" for one signer's cancel and the proposer's own, "Take back" for a
proposer's change, "Call it off (needs 2 of 3)" and "Keep 50 ZEC (needs 2 of 3)" where it takes k;
"Propose and approve"; "Propose and invite". Dates "Thu, Dec 24"; time as "around 10:00" in the
second line, joined with a no-break space; "before Sat, Dec 26, 10:00" for a deadline. No duration
beside a date. Names through `memberLabel`, so a self-given name carries its short key.

### 5.8 Notifications

On a locked screen: no amount, payee, name or vault (Android public version, iOS hidden preview);
"Hide amounts" hides amounts after unlock too. The table is on the page (`index.html#notify`) and
is the spec. New against the first version: ready to send; a policy change or a vault move that is
approved and waiting, to everyone including the leaver; all of them open the item's page.

### 5.9 Motion and feedback

`motion/approve.gif`, `motion/cancel.gif` (`ui3_motion_test.dart`). The table on the page
(`index.html#motion`) is the spec. Feedback uses what the app has: `PaymentFeedback.play(
PaymentMoment.approve)` when the label becomes Approved, `ready` when a payment becomes Ready to
send, `sent` as today; one `HapticFeedback.lightImpact()` when a cancel is broadcast;
`AppHaptics.error()` if it loses. Nothing on the confirm tap, nothing on Home. For the build: give the card and the row one key in the keyed column so one child changes
(buttons fade 120 ms, then size 250 ms). The recording shows a simpler stand-in, a cross-fade in
place. When other cards remain in Needs you, the card leaves and the row enters 120 ms later.

### 5.10 Round 3: the settled rules, and what changed

The coordinator settled twelve rules after review 2. Where sections 5.1 to 5.9 differ, these hold.

- **Cancel and take back.** On a payment that waits, "Cancel payment" always asks the network cancel,
  at any number of approvals and for the proposer too: Cancelling (names whose phones are needed,
  "Tell them" shares a line), then Cancelled. Never Stopped. On a payment that doesn't wait the
  proposer has "Take back" while nobody else approved; its page ("Taken back") isn't struck through
  until it expires. There is no other cancel for it.
- **Declined** by enough signers is closed in Zafe. Before that a decliner sees "Approve instead".
- **Propose again** spends the old payment's money when it can; "Proposing again replaces this one."
  shows only when the quote says so, otherwise "The old one can still go out until <date>." One exception: the proposer of a
  waiting payment nobody else approved can cancel and propose again at once (a typo), so that
  Cancelling page offers "Propose again" and only one of the two can go out. Otherwise, while a
  payment is Cancelling it isn't offered, and a new payment to the same address or needing its money
  is refused: "Finish cancelling the last payment first" (`review-cancelling-first`).
- **Dates.** Day only. The time of day appears in the last 24 hours ("today, around 14:00"). Payment
  dates run from the proposal, a move date from the first approval.
- **Cancelled's second line** follows what ended it: its cancel ("Cancelled Dec 23, 14:31"), expiry,
  another payment, a signer change.
- **Refusals**, by core's reason: *don't approve anywhere* (output, fee or burn mismatch) = warning
  card "Don't approve this / It isn't the payment shown. Tell Maya and Ravi." with Cancel payment when
  it waits; *this phone can't check it now* (clock, stale server, unknown money, update needed,
  restored phone on an older policy) = pill, with the reason as one line ("Its clock and the server
  disagree." / "It hasn't seen this money yet." / "Update Zafe." / "It follows the older policy until
  <date>."); *over* (closed, a rival got ahead, the policy changed) = pill "Can't be approved" and who
  must propose again.
- **First payment** to an address shows the whole address in groups, on the request. Hidden on a
  phone with no sent history of its own (a new signer).
- **Signer change.** "No new payments" (and no new approvals) from approval; approved and waiting
  payments go out as planned and their money stays behind; half-approved ones are dropped
  (`pay-dropped`). The strip gives what moves and what stays as two numbers. A coin held by a waiting payment stays whole (42.3748 moves, the 100 ZEC coin stays); the payment's change lands at the old address and moves later as late money. A policy change and a
  signer change can't run together; whichever is started second shows the alert on `replace-blocked`
  and a disabled button (the policy editor shows "Signers are changing. The policy can change after
  <date>."). The joiner appears as "Someone joined with Nina's invite" until this phone's words
  matched, and on other signers' phones as her self-given name with her key. Stopping an approved
  change is "Cancel the change (2 of 3)" and arrives as a request (`change-cancel-ask`). A change
  nobody finished ends as `change-ended` ("Not finished in time / Nothing moved") and, on the joiner's
  phone, `nina-ended`. Other ends use the same page with one line: "Taken back by Alex", "The policy
  changed. Propose it again.", "Another change was approved."
- **Joiner.** Invite: vault, k of n, policy, "Alex invites you". Her words with the proposer need her
  own "They match"; other signers show by key. Then backup, then "Waiting for the signers to
  approve". When the vault has moved: `nina-welcome`, the doorway art, "You're a signer of Grants",
  one button.
- **Leaver.** Sees the change from the proposal as an In progress row. After: "Your key still opens
  the old address. Keep your backup." Removing the vault asks first with that same sentence.
- **Restore before replace.** The Replace plan opens with "Has Ravi got his backup?".
- **Not drawn, same layouts:** two joiners on one invite (two word cards, "Only one of them is Nina");
  Receive between the move and the switch ("The new address shows in a few minutes."); the first
  approver's Home line "No new payments from this phone until the change is decided".
- **Offline.** "Offline" in place of Synced and one alert: "No connection / Shown as of <time>.
  Nothing can be approved or cancelled." A cancel that couldn't be sent stays on the Waiting page
  with "The cancel wasn't sent" and Try again.

Shots removed: `review-same-money`, `request-more-needed`, `policy-on-3of4`, `pay-stopped`,
`home-changes`, `nina-home`. Added: the ten listed in `review/response-2.md`.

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
| 7 | three cold reviews (`review/safety-1.md`, `usability-1.md`, `craft-1.md`) | 7 blockers and 44 majors between them; the three themes were words ahead of the network, a request that hid the payee at large text, and pages that all looked alike | the second version above; every finding answered in `review/response-1.md` |
| 9 | two more cold reviews (`review/fresh-2.md`, `truth-2.md`) and twelve settled rules | 4 blockers, 24 majors; themes: one word for two kinds of cancel, the policy request led with the old number, the signer screens showed what phones can't know, dates against their own rule | section 5.10; `review/response-2.md` |
| 8 | every screen of the second version, dark, at about half size on sheets of six; 2.0 text for all on sheets of ten | "Dec 23" and "10:00" orphaned; address broke mid-way in rows; pair review used the wrong memo | no-break joins; fixture fixed |

## 7. Open questions

1. Resolved by core: a signer who declined can still approve. `pay-declined-by-me` offers "Approve instead" under Cancel.
2. Money sent to the new address during the wait: `receive-during` tells payers to wait. If core can
   show the new address safely before the switch, that is better.
3. A waiting payment when a signer change is approved over it: it keeps its coins and goes out;
   what it leaves is late money. No screen says this to the proposer of the payment.
4. "Around 10:00" over an 8-day wait.
5. The reminder the day before needs a second local alarm per waiting payment.
6. The menu on your own row in Signers (leave, or replace your own key) isn't drawn.
7. A reason on cancel or decline stays cut.
8. Other old signers' cards for `change-words-differ`: is the mismatch logged so their phones can
   show it? Drawn only for the phone that saw it.

## 8. What `lib/` needs, in build order

1. Words and dates: `whenText(height)` from the tip's block time; "Propose and approve"; Declined;
   Proposed; Signers in Create and Join; Receive's public line; "How it's protected".
2. `WaitRing`, `NextLine`, `Strip`, `Alert`, `ToChip` in `core/widgets/mobile/`.
3. The payment page (`ProposalBody`): hero with next line and chip, history-only timeline, the
   state table in 5.2, "Propose again" as a replacement.
4. The request (`PaymentRequestView`): order, first-payment line, button labels, refused layout,
   Decline landing on the page.
5. Home: card with Review only; balance line; In progress card; notices; server behind. Activity.
6. `/spending-policy` and its request, the Settings row, Create's switch, Join's rule.
7. Signers: row menu, plan, invite room, the change page with its steps, words, joiner, leaver,
   Receive strips, late money.
8. Notifications with public and private text.

### 8a. Changes proposed to shared widgets

Each changes shipped screens outside this feature and needs the owner's yes.

| Widget | Change | Shipped screens it touches |
|---|---|---|
| `ZafeScreen` | pin the bottom only when `maxHeight >= pinBottomHeight × text scale`; opt-out flag for screens whose button is the point. Checked at 360x640 only: at 390x844 and 2.0 this rule still pins, so the threshold needs tuning on real sizes | every pushed screen at large text: Payment request, Review, New vault, Join, Back up, Receive, Vault server, Settings sub-pages |
| `ZafeScreen` | 24 px fade above the pinned block while the list can scroll | the same screens |
| `ZafeScreen` / `MobileTopNav.back` | title wraps to two lines above 1.3× text | every pushed screen ("Payment re…" today) |
| `AppButton` secondary | 1 px `border.medium` edge | every secondary button, both themes; in light it stops white-on-white (Receive on Home, Link a computer, Scan QR code, steppers) |
| `AppConfirm` | scroll the body only, keep both actions in view | every confirm dialog at large text |
| `BalanceCard` | exact balance; second line wraps to two lines; card grows down, number stays | Home, for every vault: the idle card shows four decimals and is a little shorter than today |
| `NoticeCard` | title up to two lines | Home notices (Back up this vault, Update Zafe, …) |
| `PaymentCard` | payee as the one-line chip; next line inside the card | payment page, Review, Sent |
| `PaymentRequestView` | payee above the note slot; `ProposalRow`: amount under the text at large sizes | request screen, Home and Activity rows |
| `RequestCard` on Home | single Review button for payments, no Decline | Home, every vault |
| `SignerTag`, `SignerRow` | tag height follows text; key stays on one line or drops under | Signers, payment pages |
| `ReceivedRow` | "Received" wraps by word, never mid-word | Home and Activity rows at large text |
| Settings row | the value wraps under the label instead of an ellipsis | every Settings row with a value at large text |
| Home top bar | vault name keeps one line beside the sync label | Home, every vault, at large text |

Not proposed: safety words on two rows of two, the invite card's button spacing.

The ring is a 20-line painter in the prototype. `AppLoadingIcon` already paints an arc in the app's
stroke; the build should reuse it with a fixed sweep.

## 9. Facts needed from core and the bridge

Also needed, from truth-2's build list and not repeated here: items 5 to 8, 10, 12 to 16, 18 and 21 to 24 of `review/truth-2.md` part 2 (times on every line, per-payment held amount, the quote's `replaces` and why it competes, the cancel call's outcome, the invite again, the joiner's name, the move date before approval, reasons a change can't go on, a cached overview for offline).

The coordinator is adding: a cancel asked but not sendable, with its signatures; what spent a
payment's coins; "not approved in time" apart from "expired", each with a height; "propose again"
as a replacement; the earliest send height of an open payment; the reason a phone refuses; sending
apart from mined; the tip's block time; the running count.

Still needed, found while drawing:

| Fact | For |
|---|---|
| Whether this is the first payment to an address | "First payment to this address" |
| For a cancel that isn't sendable: which members' signatures would complete it | "Needs Maya's or Ravi's phone to open Zafe" |
| Whether my approval would be the k-th, and whether the payment waits | the Approve label |
| Minutes since the lock passed | when Ready to send first shows |
| For a member change: my step (words with each joiner, ready, approved), who is ready, the date the move would lock, how much late money would be left unmovable | the change page |
| For a joiner: words per old member and whether that member confirmed | `nina-words` |
| That a member's words with a joiner differed | `change-words-differ` on other phones |
| A lapsed policy change | the Recent activity row |
| For each old address: its signer set and how many are current | late money, movable or not |
