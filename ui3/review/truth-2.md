# Truth review 2

Cold read of `ui3/index.html`, `ui3/screens/` and `app/tool/screens/ui3_*.dart` (bonsai-ui `3c4a434`)
against the code. Parts 1-4 were written before opening `DESIGN.md` or `ui3/review/`.

Code read: **bonsai `1d42c9b`** (payments, policy; cited as `b:`), **bonsai-core `e471298`** (member
changes; cited as `c:`). Paths under `crates/zafe-core/src/` unless a crate is named.

**Verdict:** the payment and policy screens are mostly honest about the network; two sentences about
money are false, the signer-change screens for the joiner and the non-proposers show things the code
doesn't have, and the bridge as committed can't tell half the states the design keeps apart.

Counts as first written: 2 blockers, 14 majors, 9 minors, 5 code bugs, 24 build items.
After part 5: 2 blockers and 11 majors stand; M10 and M13 drop to minor; M14 is answered in the spec and not drawn.

---

## 1. False or overstated on screen

### Blockers

**B1. `pay-declined`: "Signed outside Zafe it could still go out."**
It goes out inside Zafe with one tap. Declined is only a display stage; the status stays Open
(`b:overview.rs:117`, `b:payments.rs:193-221`). `may_approve` lets Open through
(`b:payments.rs:1385-1393`) and an approval removes that member's decline (`b:vault.rs:821`). So Ravi's
or your phone (a page left open with "Approve instead", a second device, any later build) approves,
and a payment within the limit is sent at once. Meanwhile its money shows as free
(`b:payments.rs:613-621`, `706-725`).
Fix: next line "Can still go out until Tue, Dec 29", body "If Ravi or you approve it." The page then
also answers the "Open" item on changing a declined vote: the code allows it.

**B2. "Nobody can pay from the vault until then" / "No payments until Thu" / "142.3748 ZEC goes to the
new address"** (`change-scheduled`, `home-change-waiting`, `leaver-home`, `change-ask-last`, `replace`,
`remove`, `change-ask-no-policy`).
A payment that is already approved or waiting keeps its coins and still goes out during the move's
wait: the move leaves those coins out (`c:zafe-bonsai/src/check.rs` `plan_move`, `kept_from_a_move`;
`c:zafe-bonsai/src/spending.rs` `outruns_a_move`; `c:docs/member-changes.md` "Races, A payment"), and
`send_kept` has no change check (`b:payments.rs:449-496`, unchanged in core). Apps refuse only new
payments and new approvals (`c:changes.rs:153-160`). The amount that moves is `moving`, not the
balance (`c:overview.rs` `change_view`: `moving`, `left_behind`).
Fix: "No new payments until then." Amount from `moving_zat`; when `left_behind_zat > 0` one line:
"80 ZEC stays for the payment going out Wed."

### Majors

**M1. `pay-cancelling-needs-phone` shows a state the code doesn't produce.** Timeline: only Maya (the
proposer) approved, you asked to cancel. The code gives **Stopped**, not Cancelling
(`b:overview.rs:119-124` needs `approved_by_another` or k cancel signatures), and no phone ever adds
a signature: `back_cancels` also needs `approved_by_another` (`b:payments.rs:1101-1104`). "Needs 1
more signer's phone to open Zafe" would wait for ever. The real case is: 3 of 5, Maya and Ben
approved, one of *them* asks to cancel (2 cancel signatures, a third phone adds its own). Fix the
fixture; the count needs `cancel_signers` (build list).

**M2. Stopped is a state where the money can still go and nobody is given a way to end it.**
`pay-stopped` says so honestly, but offers nothing. After a take-back the on-chain cancel exists and
is refused (code bug C1). On a 2 of 3, one other signer's cancel signature plus the proposer's logged
one would kill it for good. Either fix C1 and give the other signers "Cancel for good", or say what
does end it: "Propose again" (same payee replaces it, `b:payments.rs:632-656`).

**M3. `pay-not-approved`: "The new one replaces this. Only one can go out." is unconditional.**
True for the same payee in the usual case (`b:payments.rs:861-887`). Not when the old payment has no
free coin left (`b:payments.rs:668-688`), when the draft is too large and drops replaced payments
(`695-703`), past 8 (`MOST_REPLACED`, `:36`), or when the payee is edited. The quote doesn't return
`replaces`, so the screen can't know. Show the note only when the quote's `replaces` holds this
payment; otherwise "The old one can still go out until Sat, Dec 26."

**M4. "The cancel confirmed Dec 23, 14:31" under every Cancelled.** `Stage::Cancelled` has four ways
in (`b:overview.rs:125-136`): its cancel mined; another payment spent its coins after a cancel or
take-back; and a cancelled or taken-back payment that simply expired. Only the first has a cancel
that confirmed. A taken-back payment that expires arrives here too, so `pay-expired` isn't what a
proposer sees after `pay-stopped`. "It can't go out" holds on all four; the body must follow
`spender` ("Expired Sat, Dec 26" / "Ravi's 15 ZEC used its money").

**M5. `leaver-after`: "its signers may ask you to help move money sent there", next to "Remove from
this phone".** Zafe has no way for someone who left to help: late coins are proposed in the new
vault's log, counted and signed by current members only (`c:changes.rs:1028-1038`, `1060-1125`;
`TooFewOldKeys` `:1107`). And the button deletes the one thing that could. Fix: "Your key still opens
the old address. Keep your backup." Drop the promise.

**M6. "Nina joined" before anyone compared words** (`home-change-joined`, timeline "Nina joined
Dec 22, 11:30", `change-step-words`). The code knows a key entered the room with the invite, nothing
more; the room has 64 places, every old member holds the invite, and up to 16 strangers are listed
(`c:join.rs:29-30`, `c:changes.rs:291-339`). Fix: "Someone joined with Nina's invite" until this
phone's words matched.

**M7. "Nina replaces Ravi" on phones that never named her** (`home-change-ask`, `change-ask`,
`change-ask-last`, `leaver-home`, `leaver-page`, `home-changes`). The name is typed on the proposer's
phone "How they show on this phone". Nothing carries it: `ChangeTerms` (`c:vault.rs:359-367`) and
`Joiner` (`:381-385`) hold keys only, `JoinerInfo.member` is a key (`c:app/rust/src/api/members.rs:52-57`).
On Maya's and Ravi's phones the joiner is a short key, or later a name she gave herself. Either show
the key ("A new signer 0b92…9d8c replaces Ravi") or add the proposer's label to the proposal and show
it as Maya's claim.

**M8. Nina's screens show what her phone doesn't have, and skip the step it needs.**
- `nina-join`: "You replace Ravi" and the policy card. The invite holds name, k, n, proposer key,
  server, network (`c:join.rs:37-48`, `c:members.rs:97-105`). No leaver, no policy, no names. "On it
  you are Alex": the invite has the proposer's key, not a name.
- `nina-words`: "With Alex", "With Maya", "Alex says they match", and only a Leave button. Her phone
  has per peer a key, `is_proposer` and the words (`c:members.rs:107-117`). No names before the vault
  is formed, no signal that anyone confirmed. And `join_step` goes on only after **she** confirms the
  proposer's words (`c:join.rs:325-331`); the screen has no "They match".
- `nina-ready`: "Approved by Alex Dec 22, 14:05", "Needs 2 approvals". She can't read the old vault's
  log; her phone learns nothing until coins arrive at the new address.
Fix: on her phone "With the signer who invited you" + a They match button; other peers by short key;
`nina-ready` says "Waiting for the signers to approve" and nothing else.

**M9. `home-changes` shows a pair that can't finish.** "Policy changes Thu" is scheduled and "Nina
replaces Ravi, 1 of 2 approved, by Wed". Apps refuse to approve a signer change while a policy change
is scheduled or the policy differs from the one proposed (`c:changes.rs:195-199`, `PolicyChanged`),
and refuse to propose one (`:392-396`). That row will never get its second approval; nothing says so.
See 3.6.

**M10. "Cancel payment" on payments with no one-signer cancel.** `pay-collecting`, `pay-pair`,
`pay-declined-by-me` and `pay-ready` show the same button. For a payment that doesn't wait, once
someone else approved, cancel is a new payment-to-ourselves that needs k approvals
(`b:payments.rs:1061-1090`, `Cancelled::Replaced`); "Cancel this payment? … Maya and Ravi see that you
cancelled it" then Cancelling "Confirming on the network" is false for it. See 3.2.

**M11. `request-refused-mismatch` is the only screen for a refusal that isn't time or a rival.**
"Don't approve it anywhere" is right for a wrong output or fee. Most refusals are about this phone:
a coin it hasn't seen yet (`UnknownCoin`), an old app (`WrongBranch`), a restored phone still
enforcing the older policy (`MustWait`, `b:rules.rs:370-391`), a policy that changed since
(`MustWait`/`MustNotWait`/`WaitTooLong`/`TooLateToSign`), an upgrade (`CrossesUpgrade`)
(`b:zafe-bonsai/src/check.rs:45-144`). Shown as a mismatch they accuse an honest proposer. See 3.4.

**M12. Notifications with nothing to fire them.** Pushes come from server writes and carry no
content (`b:spec.md` §11). "The day before", "Ready to send", "The cancel confirms", "A cancelled
payment went out" and "The vault moved" follow the clock or the chain; no log entry is written then.
The only timed job in the code sends at the lock height (`b:payments.rs:414-421`, `b:spec.md` §6
"Sending when the delay ends"). The first two can be scheduled locally when the approval is seen; the
last three need a background chain check that doesn't exist. Until it does, cut them from the table:
"a cancelled payment went out" is the one people would rely on.

**M13. `request-waits`, `change-ask-last`: "Approve and start the wait".** The wait started when the
payment was proposed (`lock = T + 1 day + delay`, `b:rules.rs:123-137`), or at the first approval of a
signer change (`c:changes.rs:844-848`, `929-937`). Approving late doesn't move the date; the ring on
the same payment already shows 20% before the last approval. Fix: "Approve" (the date is already on
the screen).

**M14. A signer change that strands late money isn't flagged before approval.** When fewer than the
old k signers stay, money sent to the old address later can't be moved by the app
(`late_coins_can_follow`, `c:overview.rs` `change_view`; `c:docs/member-changes.md` "The old
address": "the app says so before the change is approved"). `replace`/`remove`/`change-ask` have no
such line; `home-late-stuck` tells you afterwards. One line on the plan and the request: "After this,
money sent to the old address can't be moved."

### Minors

- m1. **"Around 10:00" on a wait of days.** The date is a block height. The code itself tolerates 3%
  plus 3 hours (`b:zafe-bonsai/src/chain.rs:7-8`, `31-35`): about 9 hours over 8 days. Show the day
  only; add the time in the last 24 hours. Answers the page's open question.
- m2. **Signer-change fixtures date the move from the proposal.** Approvals at 14:05 and 15:10, "Vault
  moves Thu, around 10:00". It is 2 days after the first approval: around 14:05 (`change-scheduled`,
  `leaver-page`) or 15:10 (`change-ask-last`).
- m3. **`pay-ready`: "No phone has sent it yet."** The background send logs nothing
  (`b:payments.rs:414-421`), and a failed `Sent` entry is only a warning (`:1250`). Every waiting
  payment passes through this state for a block or so on every phone. Drop the sentence; show the
  card only after a few blocks.
- m4. **"It can't go out" at one confirmation.** `Cancelled` and "went out instead" appear at the first
  block (`b:payments.rs:198`), while the code keeps treating the payment as live for 30 blocks
  (`:153-164`). Only matters in the last minutes of a wait. Keep Cancelling until 30 deep there.
- m5. **`pay-not-approved`: "It needed 2 by Wed."** Also reached at once when the policy became
  stricter or was switched off, because approve-by is computed from today's delay
  (`b:payments.rs:186-191`). Then the reason is "The policy changed."
- m6. **`pay-stopped` / `pay-not-approved`: "Zafe won't approve or send it."** Won't approve, yes. If a
  k-th approval is logged anyway (other software), replay takes it (`b:vault.rs:781-822`) and every
  honest phone finishes and sends it (`b:payments.rs:204`, `1273-1278`). Cut "or send".
- m7. **`pay-sent-anyway`: "signed outside Zafe, or the cancel was too late."** A third cause is
  inside Zafe: a phone that hadn't seen the cancel sent its kept copy. And the same flag covers
  taken-back and declined payments (`b:overview.rs:266-267`), where "after you cancelled" is wrong.
- m8. **"First payment to this address"** is false on a new signer's phone for every payee: a joiner has
  no labelled history of the old addresses (`c:docs/member-changes.md` "History"). Hide the chip
  there until the phone has its own.
- m9. **`policy-pending`: "If nobody approves, it lapses."** Only a looser change lapses
  (`b:overview.rs:166-170`). A stricter one stays approvable for ever and can't be taken back.

### Checked and true

Dates of the main journey (proposed Dec 22 10:00, approve by Dec 23, out Dec 24, send before Dec 26:
`b:rules.rs:13-14`, `123-137`); "2, 4 or 8 days after it is proposed"; "Approve in the first day";
held and free and "set aside for your payment" (`b:zafe-bonsai/src/spending.rs:106-132`); "Any signer
can cancel it until then" for a payment shown as Waiting (k logged approvals always carry k cancel
signatures, `b:vault.rs:793-800`); the 3 of 4 note; every line of "How it's enforced"; stricter
applies at once, looser and off wait, "It can't be taken back", "Keep 50 ZEC (needs 2 of 3)"
(`b:rules.rs:278-291`, `353-364`); "Not now" on policy and signer requests (no decline exists);
"2 days after the first approval"; "From the second approval" on a 2 of 3; backups before approval
(`c:changes.rs:202-222`); the invite's 3 days; "Call it off (needs 2 of 3)"; "One signer can't stop
it"; both late-money cards; "Ask … who did" on a cancel nobody asked for (`b:overview.rs:285-287`).

---

## 2. Build list

Every button has a call except where noted. What is missing:

**Bridge, payments (`b:app/rust/src/api/vault_ops.rs`)**
1. `ProposalStage` folds the states the design keeps apart (`:218-227`): Stopped, Cancelled and Lost
   become Cancelled; NotApproved and Expired become Expired; Sending and Sent become Sent. "It can't
   go out" can't be told from "could still go out" or "its money is gone". Expose `Stage` as it is.
   **Nothing in section 3 of the page can be built before this.**
2. `spender` kind and txid (`Unknown`, `ItsCancel`, `CancelOf`, `MemberChange`); today only `lost_to`
   for a payment (`:267-270`). Needed for M4, `pay-money-gone`, `pay-cancelled-no-name`.
3. `cancel_signers` (in `PaymentView`, dropped by `info_of`): "Needs 1 more signer's phone".
4. `sends_at` for Open payments (0 today, `:219`); `PaymentView.sends_at` has it.
5. Times of approvals, declines, the cancel request and the send. Replay drops `at` for Approval,
   Decline and Cancel (`b:vault.rs:601-638`); `sent` is kept but not shown. "A time on every line"
   has only the proposal's time. Cancel-confirmed time: chain facts of the cancel's txid (needs 2).
6. Per-payment held amount ("Holds 100 ZEC", "An 80 ZEC payment holds 100"): `Live.values` isn't in
   the view.
7. Net amount of an unknown spend ("100 ZEC left the vault"): `unapproved_spends` gives txid and
   height only.
8. `PaymentQuote`: `replaces` (M3), and why it competes (limit pair or same coins:
   `review-pair` vs `review-same-money`).
9. `ReviewInfo.problem` is one English string (`:527-533`). Return the refusal kinds, and
   `OffTheClock`/`StaleTip` as their own answer (today a thrown error).
10. `cancel_proposal` returns nothing about the outcome (`:570-582`); `stop` drops the send results
    (`b:payments.rs:1165`). Return taken back / cancel sent / needs n more phones / needs k approvals,
    and whether the node took the cancel.
11. Tip time and the off-the-clock flag ("Server behind", "about"); `Balance` has the height only.
12. Height to date: nothing converts. Dart must use now + (height − tip) × 25 s and drop the time of
    day when far (m1).
13. Whether the proposal is one-signer cancellable is there (`one_member_cancels`); use it to pick
    the button (M10).
14. A cancel proposal (payment to ourselves that replaces one) has no payees; `info_of` gives no
    "cancels X" (`PaymentView.cancels` exists, not passed on).

**Bridge, signers (`c:app/rust/src/api/members.rs`)**
15. Invite again for "Show invite": only `propose_member_change` returns it (`:206-228`);
    `Desk::invite` exists.
16. Joiner's name for other signers (M7); leaver, policy and proposer name for the joiner (M8).
17. The move's date before approval is "first approval + 1 day + delay": no field. After the first
    approval use `approve_by_height` + delay; `moves_at_height` is set only once approved (`:170`).
18. `MemberChangeStage` folds Lapsed into CalledOff (`:134-135`); no reason for a refusal to approve
    (`PolicyChanged`, `MembersChanging`, server moved, `WrongLogKey`, `NotReady`).
19. Names for "You and Maya can move it here": `late_coins` returns counts (`:90-95`).
20. Joiner: no view of the old vault's approvals or the move date (M8).
21. Removing a stranger from the room: described in the doc, no call.

**App**
22. Home needs both the server and lightwalletd on every load (`b:app/rust/src/desk.rs:104-127`), and
    loading Home also signs cancels others asked for, sends, and enters join rooms (`:130-138`). A
    cached overview with its age is needed for any offline screen.
23. Local scheduling for "the day before" and "ready to send"; a background chain check for the rest
    (M12).
24. "First payment to this address" from this phone's sent history; off for joiners (m8).

---

## 3. States the code produces and no screen shows

Only those that matter to money or leave someone stuck.

1. **Cancel didn't go through.** Server down, clock off, or the node refused the cancel. The payment
   still goes out Thu and the page looks like Waiting or Cancelling. `pay-unapproved` exists for a
   failed approval; nothing for a failed cancel.
2. **A cancel that needs k approvals** (no wait and someone else approved): the request on the others'
   phones ("Maya asks to cancel 12.5 ZEC"), its progress, both ends. Same shape for **calling off a
   signer change**: after "Call it off (needs 2 of 3)" there is no request, no progress, no "Called
   off" page.
3. **A payment replaced by a signer change.** Open payments holding coins are named by the move and
   die with it (`c:changes.rs:861-877`, `Spender::MemberChange`). The proposer isn't told to propose
   again from the new vault. This is the page's open item "what a waiting payment does"; the code's
   answer is: approved and waiting ones go out as planned, half-approved ones are replaced.
4. **This phone can't check it, and it isn't the proposer's fault** (M11): behind on coins, old app,
   restored phone on the older policy until its own date, policy changed since.
5. **Offline.** No server or no lightwalletd: Home has no balance, no dates, no cancel (build 22). A
   signer who opens the app on a plane to stop Thursday's payment needs to read that it can't.
6. **A signer change that can't go on:** policy changed or scheduled since it was proposed, another
   change approved, vault moved server ("propose the change again" in all three), approve-by passed
   after a single approval (a new set of payments, new date, the first approval no longer counts:
   `c:changes.rs:907-937`), too many coins. And its ends: **lapsed** (nobody's phone sent the move in
   2 days: nothing moved, vault usable again) and **taken back**. Nina's phone has no screen for any
   of these and sits on "Joining Grants".
7. **Policy or signer change refused while the other is under way:** Settings > Change during an
   approved signer change (`MembersChanging`), Replace/Add/Remove during a scheduled policy change.
   Buttons are live in the screens.
8. **Moved, not switched.** From the move's first confirmation until 30 blocks (`c:changes.rs:1014-1026`)
   the phone is on neither vault. Receive must show no address for those minutes.
9. **Two people in the room for one seat.** A second "joined" with other words. `change-words` shows
   one set.
10. **Stopped or not approved, on the other signers' phones**: can still go out, no action (M2).
11. **First approver of a signer change** can't pay or approve payments from that tap (the move holds
    every coin for them, `b:zafe-bonsai/src/spending.rs:73-75`), a day before "the second approval".

---

## 4. Attacks on people

**Rushed or deceived approver.** `request-waits` shows the asker, amount, 7 + 7 characters of the
address, "First payment to this address", the memo and the wait. The memo is written by the asker and
is the largest piece of plain language on the screen. For a first payment the address is the only
thing that says who gets the money, and 14 of about 140 characters show. Not enough for a first
payment: show the whole address in groups when the chip is there; keep the short line for known
payees. The wait and one-signer cancel are the real protection on a policy vault; on `request-within`
("Approve and send") there is none, so the same applies with more force.

**Look-alike address.** Matching 12 free characters is out of reach, and a look-alike of a known payee
gets the "First payment" chip. Sufficient, given the full address on first payments. The chip must be
right (m8).

**Self-given name.** Every fixture uses names this phone gave. The state the app's own rule requires,
a claimed name with its short key, is never rendered, and it is the state after any signer change
(M7): Nina's name on Maya's phone is Nina's claim. Render request, timeline, cancel confirm and
"Ravi cancelled your payment" with a claimed name before calling this done; the notice "cancelled by
Ravi" assigns blame by name.

**Fake invite.** For the joiner the protection is her own check of the inviter's words, which the
design removed (M8). `check_formed` doesn't compare the vault name either (`c:join.rs:378-427`), so
the name on `nina-join` is whatever the link says. For the members: a stranger holding the invite
appears as "Nina joined" (M6). Both fixes are words.

**k − 1 dishonest signers.** They can propose a replacement with their own person; words will match.
The honest approver's screen says who leaves but not "ask Ravi": on a policy vault the 2-day wait and
"Call it off" on Ravi's and your phones cover it, and the screens show that. With no policy the vault
moves at the k-th approval and `change-ask-no-policy` says "at once"; that is the decision screen
that should carry one more line: "Check with Ravi first." They can't change the address
(derived on each phone) or the policy with it.

**The signer being removed.** Can't cancel or take back the change, can't hold coins against it; can
cancel waiting payments, which the page admits. `leaver-page` is enough. After the move he still
holds an old key: `receive-new` says so.

**Fake "new address".** Inside the app the address is derived, shown only after the move is mined,
and the notice comes from the chain. Enough. Outside the app nothing helps a payer; "Give it to
whoever pays you" is the only channel and the screen can't do more.

---

## Code bugs

**C1. A take-back blocks the real cancel.** `Desk::cancel` returns `Over(TakenBack)` for everyone once
the proposer took a payment back (`b:payments.rs:1040-1057`), though replay would accept a `Cancel`
(`b:vault.rs:610-629`). Scenario, 2 of 3 with a policy: Maya proposes 80 ZEC and takes it back. Ravi,
on other software, adds his signature to Maya's logged one; it is valid at the lock height. Your
cancel signature plus Maya's logged cancel signature would be k and would end it, and your app
refuses to make it. Also: the proposer's own "Cancel" always takes back first, so the proposer can
never start the on-chain cancel.

**C2. A declined payment is still approvable in Zafe while its coins are free.** `may_approve` has no
decline check (`b:payments.rs:1385-1393`); `is_given_up` frees its coins and drops its holds
(`:613-621`). Scenario, 2 of 3: Maya proposes 12.5, Ravi and you decline, Home shows the money free,
you propose another payment with the same coin, Ravi taps Approve on the old one: it is sent, yours
fails. Decide: either a decline by n − k + 1 closes it in the app (`Over`), or it isn't given up.

**C3. The background send logs nothing.** `send_ready` (`b:payments.rs:414-421`) sends without a `Sent`
entry, so every phone shows Approved ("Ready to send") for a payment that is in the mempool, and a
person can tap "Cancel payment" on it.

**C4. An approval logged after take-back or approve-by is acted on by honest phones.** Replay's
`add_approval` checks neither (`b:vault.rs:781-822`); `status` tests `is_approved` before both
(`b:payments.rs:204-217`), so `keep_approved` finishes and sends (`:1273-1278`). Only a modified app
writes such an entry, and it could send alone; the cost is that "stopped" payments are sent by the
honest members' own phones.

**C5. `cancel` hides whether the cancel was sent.** `stop` awaits `sync` and drops its result
(`b:payments.rs:1165`); a node that refuses the cancel leaves `Cancelled::Stopped` and a page saying
"Confirming".

---

## Not checked

- Text was read from the Dart sources; 8 dark images were opened (`request-waits`, `review-waits`,
  `pay-cancel-confirm`, `nina-join`, `nina-words`, `change-words`, `change-ask-last`, `remove`). Not
  the light theme, the 360 × 640 and 2.0 renders, or the motion files.
- `ui3_kit.dart`, `ui3_parts*.dart` widgets beyond their strings; `ui3_shipped_render_test.dart`.
- Code not read: `zafe-bonsai` `payment.rs` beyond balance and coin choice, `approve.rs`,
  `members.rs`, `history.rs`; core `chain_access.rs`, `node.rs` beyond `load_state`'s head; core
  `vault.rs` replay of changes beyond take-back; the relay; Dart app code.
- No code was run. Line numbers for bonsai-core `overview.rs`, `payments.rs` and `check.rs` are given
  by function name (read as a diff against bonsai).
- Create and first join (`create-*`, `join`), Settings, linked computers, backup flow.

---

## 5. What DESIGN.md and response-1.md already answer

Read after everything above was written. "Knows" means the document states the fact and a screen
still says otherwise.

| Finding | In DESIGN.md / response-1.md | Accept? |
|---|---|---|
| B1 declined | Knows. §0 "A declined payment someone approved can still be sent", §7.1 "a signer who declined can still approve". §5.2 keeps "Signed outside Zafe it could still go out". | No. The page contradicts its own §7.1. Stands. |
| B2 nobody can pay | Knows. §5.6 "a waiting payment keeps its coins", §7.3 "No screen says this". §0 still says "the vault can't pay anyone meanwhile". | No. Stands; the fix is one word ("new") and one amount. |
| M1 needs-phone | Response Safety B2 moved it to a 3 of 5. §5.2 "needs k ≥ 3". | Half. Right vault, wrong timeline: with only the proposer's approval the code gives Stopped and no phone ever helps. Stands. |
| M2 Stopped, no action | §5.2 row "Stopped … none". | No. Not seen as a gap; C1 is new. |
| M3 "Only one can go out" | Response Safety B3, §9 "propose again as a replacement". | Half. True when the quote says so; the screen says it always. Stands. |
| M4 "The cancel confirmed" | §5.2 limits that row to "spender = own cancel". | Yes for that row. The other three ways into Cancelled have no row; a build note now. |
| M5 leaver's "help" | Not there. | Stands. |
| M6 "Nina joined" | Not there. | Stands. |
| M7 the joiner's name on other phones | §5.7 "Names through `memberLabel`". | No. There is no name to label. Stands. |
| M8 Nina's screens | §9 asks for "words per old member and whether that member confirmed". | Half. It doesn't list her own confirm step, or the leaver and policy on the invite. Stands. |
| M9 `home-changes` | Not there. | Stands. |
| M10 Cancel on payments without a one-signer cancel | §4: the button shows for "mine, or `oneMemberCancels`"; §0 says the k kind is built in the app today. | Mostly. Drops to minor: the proposer's Cancel after someone else approved is the k kind and must not use this confirm. I didn't read the shipped screens for it. |
| M11 one refusal screen | §5.3 groups: propose again (rival, count or policy changed); can't check now; doesn't match. §9 "the reason a phone refuses". | Half. Still nothing for "this phone is behind / old / restored". Stands as a mapping to write down. |
| M12 notifications | §7.5 knows the day-before one needs a local alarm. | Half. The three that follow the chain aren't recognised as having no trigger. Stands. |
| M13 "start the wait" | Chosen on purpose (response Craft M9); §0 says the date doesn't depend on when it is approved. | The label is wrong by §0, but nobody loses by it. Minor. |
| M14 stranded late money before approval | §5.6 and response Usability B4: specified, "not drawn". | Yes, once drawn. It is a decision screen; draw it. |
| m1 "around 10:00" | §7.4 open. | The code's own tolerance (3% + 3 h) answers it: day only until the last day. |
| m2 move dated from the proposal | Response says the date before the first approval was corrected. | The times in three fixtures still are 10:00. Stands. |
| m3 "No phone has sent it yet" | §5.2 "unsent for some minutes", §9 "Minutes since the lock passed". | Yes for when the card shows. The sentence still can't be known. |
| m4 one confirmation | §5.2 notes coins stay held about 12 minutes, left unsaid to save words. | Accept for the balance. Stands for "It can't go out" in the last minutes of a wait. |
| m9 stricter never lapses | §5.5 says so. | Yes. Answered. |
| m5-m8 | Not there. | Stand. |
| Build 1-4, 9, 11 | §9: "the coordinator is adding" these. Core has them at `1d42c9b` (`Stage`, `spender`, `cancel_signers`, `approve_by`, `sends_at`). | The bridge at the same commit drops them. Open until `vault_ops.rs` passes them on. |
| Build 17, 19, 20 | §9 lists the change page's facts, the joiner's words, old addresses' signer sets. | Yes as needs. 20 can't be met as drawn: the joiner has no access to the old log. |
| Build 5-8, 10, 12-16, 18, 21-24 | Not in §9 (24 is: "first payment"). | Add them. 5 (times of approvals) contradicts response Usability M2 "Every history line has its time". |
| Missing 3 | §7.3 open. | Core's answer is in 3.3; it needs a screen. |
| Missing 6 | §5.5 has a lapsed policy change. Nothing for a lapsed, taken-back or blocked signer change. | Stands. |
| Missing 9 | §7.8 asks whether a mismatch is logged. | It isn't; nothing records "differ" at all (`c:changes.rs:342-361`). `change-words-differ` is this phone's memory only. |
| Missing 1, 2, 4, 5, 7, 8, 10, 11 | Not there. | Stand. |
| Part 4, payee | Response Safety M12: the chip. | Half: the chip is good, 14 characters aren't, on a first payment. |
| C1-C5 | Not there. §7.1 treats C2's first half as a feature. | Then the second half is the bug: a payment that can still be approved in the app shouldn't free its coins. |
