# History of the ui3 design

How the design got here. Nothing in this file is a rule: screens, words and shot names here may no longer exist. Build from `DESIGN.md`.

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

