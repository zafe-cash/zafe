# Research (2026-12-23)

Done after the cold audit (`AUDIT.md`), from the questions the audit raised. Every source was read
on 2026-12-23. "Read" = I fetched the page and the claim is on it. "Snippet" = the page refused
automated reading (403/404) and I only have the search engine's summary of it; treat as a lead.
"Infer" = my conclusion, not the source's.

## The questions

1. A payment that is approved but **waits**: how do other products show it to everyone, and what does
   the stop control look like? Who may stop, and what do the others see afterwards?
2. **A limit**: how is it worded elsewhere, and what will a member assume when they read "limit"?
3. **Changing who holds keys when that moves the money**: what do Bitcoin multisig products make the
   user do, and in which order?
4. **Approvals in banking**: where does a payment that needs me appear, what happens to it if nobody
   acts, what does the requester see on rejection?
5. **A wait outside finance**: device security delays, domain transfers, deployment gates.
6. **Confirmation and time wording**: what do the guidelines say about confirm dialogs and about
   "in 2 days" against a date?
7. **Is there published usability research on threshold or multisig wallets?**

## 1. A payment that waits, and stopping it

| Source | What it shows | Take / reject |
|---|---|---|
| **Coinbase Vault** FAQ, `help.coinbase.com/en/coinbase/getting-started/other/vaults-faq` and "why is my vault withdrawal pending". *Snippet (403).* | Two named phases: "Pending Approval", then a 48-hour waiting period that starts only when approvals are in. Unapproved withdrawals are cancelled after 24 hours. Cancel: open the pending withdrawal > View Details > "Cancel withdrawal"; "cancellation will be immediate". In a group vault only the main account holder cancels. One withdrawal at a time. | **Take:** the same two phases as ours (24 h to approve, then the delay) are shown as two named states, not one sentence. Cancel lives in the withdrawal's details, immediate, plainly named. **Reject:** one withdrawal at a time; cancel reserved to one role. |
| **Bitkey** Delay + Notify, support articles 18802027341460 and 19735655414932. *Snippet (403);* blog `bitkey.world/blog/sharing-our-recovery-design` *read* (says little). | 7-day security delay. Notifications go out **during** the delay on every channel the user enabled. "If you did not start the recovery, you can cancel it immediately from your Bitkey app"; if you did, just wait. | **Take:** the delay is only worth something if everyone hears about it, repeatedly, and the message itself says what to do in each case ("yours: wait; not yours: cancel"). This is the model for our notification and for the waiting screen's two-case line. |
| **Argent** guardian removal, support article 360022520932. *Snippet (403).* | Change takes 36 h. The notification is titled as the case "I didn't request this"; the remedy is one action (lock the wallet) by the owner alone. | **Take:** frame the stop from the member's question ("Not expecting this?"), not from the mechanism. |
| **Safe** RecoveryHub, `help.safe.global/en/articles/110656-account-recovery-with-safe-recoveryhub`. *Read.* | Delay "is the time frame during which you can reject the recovery". A signer sees a Cancel button. **"There is no form of notification sent on any of these occasions"**: the only way to learn of it is to open the app. | **Reject, strongly:** a review window nobody is told about. Confirms audit S5: a waiting payment that lives only in Activity defeats the delay. |
| **Safe** reject and delete, `help.safe.global/articles/3608612277-reject-and-delete-transactions`. *Read.* | Reject offers three things: replace, on-chain cancellation (needs the threshold and a fee, shows up as a second, conflicting transaction others must Confirm), off-chain deletion (proposer only, "does not invalidate the transaction data", a co-signer who copied it can still send it). | **Take:** Safe is honest that a deleted, already-signed transaction can still be sent. We have the same truth ("declined or cancelled, but signed: can still go out") and must say it as plainly. **Reject:** the cancel as a second object with its own approvals. It is exactly the shipped "Open the cancellation" (audit S7). The one-member cancel lets waiting payments avoid it; the k-cancel for ordinary payments should at least be drawn as a state of the same payment. |
| **Squads** time locks, `docs.squads.so/main/development/reference/time-locks` and settings pages. *Snippet (pages moved, 404).* | "Time lock" = a period after a transaction reaches threshold before it can execute; options 1 hour, 1 day, 1 week, custom, none. | **Take:** only the vocabulary: a multisig user who has met this elsewhere calls it a time lock or delay. **Infer:** "delay" is the word people will search Settings for. |
| **Liana**, README on docs.rs / GitHub. *Snippet.* | Recovery path opens after N blocks; app offers a "refresh" shortcut when it is "close to become available". | **Reject for us:** block counts and coin-level actions on the main surface. |

**What I conclude (infer).** Every product that has a wait names the two phases separately, puts the
stop inside the waiting item, and the good ones push a notification to everybody that carries both
cases. None of them gives the stop to every party alone. That is our new thing, and no product I
found had to explain "one of you stopped it" to the others; I designed that from first principles
(who, when, what now, and the cost that one member can keep doing it).

## 2. What "limit" means to people

| Source | What it shows | Take / reject |
|---|---|---|
| **Safe** spending limits, `help.safe.global/en/articles/40842-set-up-and-use-spending-limits`. *Read.* | Under **Policies > Add policy > Spending limit**. A *Spender* "can withdraw a capped amount … without collecting multisig signatures". Fields: Spender, Token, Limit amount, Frequency (one-time or a period after which it resets). Status **Pending** until the transaction executes, then **Active**; an active limit shows the **remaining amount** and the **reset time**, with an "Enforced by" link. Editing goes through the same sign-and-execute flow and the old limit holds until then. | **Take:** (a) "Policy" is the established word for the family; (b) show *what is left now* and *when it frees up*, not only the rule; (c) a change is Pending until approved, and the old one holds; (d) name who enforces it. **Reject:** the model itself. On Safe a limit is an allowance one person spends alone. Ours never removes an approval. A user arriving from Safe will read "Spending limit 50 ZEC a week" as "someone can spend 50 without me". The label can't be "Spending limit" alone. |
| **Mercury** approval rules, support article 31277592110356. *Snippet (403).* | Amount thresholds decide who must approve; separately "limit how much a user can send in a day". If no approver can act "the payment … may be blocked". | **Take:** banks attach the amount to *what extra happens above it*. Ours: above it, payments wait. So the rule reads as "above X in Y days: wait Z", never as a cap. |

**Conclude (infer).** The screen is called **Spending policy** in Settings (the spec's word, Safe's
family word), and the rule itself is always a full sentence that contains "wait". Nowhere does the
word "limit" stand alone as a label. The policy screen shows the running figure ("31.5 ZEC left
before payments wait") because that, not the rule, is what a proposer needs.

## 3. Changing key holders when the money moves

| Source | What it shows | Take / reject |
|---|---|---|
| **Bitcoin Design Guide**, `bitcoin.design/guide/inheritance-wallet/making-changes/`. *Read.* | "the process involves creating a new wallet and transferring funds". Order: make the change > share config with cosigners > **back up the new wallet before moving funds** > move all funds (recipient and full amount prefilled; threshold signs) > archive the old wallet. Entry: wallet settings > signing keys > **Replace** on a key > explanation dialog > select key > optionally change configuration too. The app keeps watching the old wallet; money sent there "appear[s] and can be moved"; "important to keep the backup kit … of every wallet". | **Take:** entry is *on the key* ("Replace"), with configuration change as an optional extra, not one editor for everything (audit D10). Backup before the move (the spec agrees). The old address is watched and late money is moved across as a prompted task. |
| **Casa** key rotation, `support.casa.io/knowledge/key-rotation-replacing-a-key-in-the-casa-app` and "what to do after replacing a key". *Read.* | "Stop — do this before you begin": health-check the remaining keys. Open vault > key icon > select the key > **Replace Key** > explanation > "Yes, Confirm" > "Begin Replacement Process". A new vault is made; funds stay in the old one until a guided sweep of the full balance. Afterwards: update saved addresses at exchanges, recurring purchases, mining payouts. | **Take:** (a) replace starts from the key; (b) a pre-flight: can the *others* still sign? In our case: are k current members reachable, since k must approve and the vault can't pay while a policy delay runs; (c) the after-care list is concrete: "tell whoever pays you". **Reject:** a separate sweep step the user must start; ours is signed with the approval. |
| **Nunchuk** key replacement, `nunchuk.io/blog/key-replacement`. *Read.* | Started "from within your existing wallet"; the app builds the new wallet and "automatically prepares a transaction that moves funds"; the user reviews and signs. Written for "stressful situations". | **Take:** one guided flow, the move prepared for you. Design for the stressed user: lost phone is the commonest reason. |
| **Unchained**, `help.unchained.com/how-do-i-replace-the-keys-to-my-vault`. *Read.* | Recommends building a new vault and withdrawing everything to it; "Double check that it looks the same as the address you copied". | **Reject:** manual address copying. Confirms how much the guided products removed. |
| **Bitkey** after recovery. *Snippet.* | Old addresses still reach the wallet but "users should still give senders a new address". | **Take:** say what happens to late money, don't only forbid ("Don't use the old address" with no consequence was audit D12). |

**Conclude (infer).** Three intents, three entries, all on the Signers tab: *Replace* (on a signer's
row, the lost-phone case), *Add a signer*, and *Remove* (on a row). Changing the number needed is a
step inside each, prefilled with today's. The approver sees one object: who leaves, who joins, k of
n after, how much moves, when, and that the vault can't pay until then.

## 4. Approvals in banking

| Source | What it shows | Take / reject |
|---|---|---|
| **Wise Business**, `wise.com/help/articles/PhxIBARqUVe4P7yZNVxZw/...` *read*; "how do payment approvals work" *snippet*. | Payments awaiting approval "appear under **Tasks** on the home screen". **Review** > Transaction details > **Approve** > a confirmation screen > "Approve payment". Reject takes an optional "Rejection reason" that "is sent to the team member who set up the payment". Unreviewed payments are cancelled automatically after 7 to 10 days. | **Take:** Home is a task list first (we have Needs you). Rejecting tells the requester why. A reason on decline/cancel is cheap and answers the proposer's first question. **Reject:** a second confirmation screen for approving; we check on the phone instead and one tap approves. |
| **Mercury**. *Snippet.* | "If the person submitting the payment is also an approver, they'll be skipped … but still count". | **Take:** say that proposing counts as the proposer's approval ("Propose and approve"). The shipped Review has this as a semantics label only; make it the button's meaning (audit D9). |

## 5. A wait, outside finance

| Source | What it shows | Take / reject |
|---|---|---|
| **Apple Stolen Device Protection**, `support.apple.com/en-us/120340`. *Read.* | "wait for the security delay to end, then authenticate … again". One hour. Applied only to the sensitive actions and (by default) only away from familiar places: the delay is scoped to risk. | **Take:** a delay is acceptable when it is scoped (ours: only above the limit) and when the product does the waiting and calls you back. **Not on the page:** what the waiting UI looks like. I did not verify the countdown screen. |
| **ICANN transfer policy**, `icann.org/resources/pages/transfer-policy-2016-06-01-en`. *Read.* | Five-day pending period; both sides notified; one party's objection inside the window stops it; **silence = it goes through** ("default 'approval'"). | **Take:** the closest real analogue to our rule: a dated window, default is "it happens", one party can stop it alone. The notice states the date and the default outcome. Our waiting line: "Goes out Thu, Dec 24 unless a signer cancels it." |
| **GitHub environments**, `docs.github.com/.../managing-environments-for-deployment`. *Read.* | "Wait timer" and "Required reviewers" are separate protection rules that stack; "Prevent self-review". | **Take:** approvals and the wait are two rules shown as two lines, in order. Supports splitting D2's single sentence. |

## 6. Confirmation and time

| Source | What it shows | Take / reject |
|---|---|---|
| **NN/g**, `nngroup.com/articles/confirmation-dialog/`. *Read.* | Confirm only "actions with serious consequences" that "cannot be undone"; be specific, name the thing; buttons describe the outcome ("Delete file" / "Keep file"), not Yes/No; no default Yes; "if you warn people too much, they stop paying attention"; "go to great lengths to provide undo". | **Take:** cancel-a-waiting-payment gets one confirm that names the payment and the consequence, with outcome buttons ("Cancel payment" / "Keep it", which the app already uses). Approve gets none (it never had one). There is no undo for a cancel, so the confirm says the way back: "It can be proposed again." |
| **GitLab Pajamas**, `design.gitlab.com/content/date-and-time`. *Read.* | Absolute by default; always absolute "when users need exact times for … security … reasons" and "when users would need to convert relative time to absolute time to complete a task"; relative only for fast-changing feeds. | **Take:** dates for when a payment goes out and for when approvals close. A member plans around a date. |
| **Material (M1/M2 data formats)**, `m1.material.io/patterns/data-formats.html`. *Snippet.* | "When approximate time isn't appropriate, display the specific date and/or time." | Same. |
| **Android haptics principles**, `developer.android.com/develop/ui/views/haptics/haptics-principles`. *Read.* | "less is more"; use action-oriented `HapticFeedbackConstants`; "Correlate event importance and frequency with strength"; be consistent; co-design with visuals and sound; no buzzy one-shots. | **Take:** haptics only at the three commitments (approve, cancel, a change approved) and on the stepper ticks, with the app's existing `AppHaptics` vocabulary; the sent sound already exists. |
| **Apple HIG, Alerts**. *Not readable* (page is script-rendered; the fetch returned only the title). | — | I rely on NN/g for the same points and did not quote HIG. |

**Honest precision of the date (infer, from the code).** `sends_at_height` is a block height. At
25 s a block, 2 days is 6,912 blocks; block times vary, and the spec itself tolerates a tip that is
off by 3% plus 3 hours. A minute-exact "10:00" would be invented. So: the date always, the hour
rounded and marked ("Thu, Dec 24, around 10:00") while it is more than a day away, and inside the
last day the hour only. No minutes anywhere, no "about 2 days".

## 7. Published research on threshold or multisig wallet usability

| Source | What it shows | Take |
|---|---|---|
| Mangipudi, Desai, Minaei, Mondal, Kate, **"Uncovering Impact of Mental Models towards Adoption of Multi-device Crypto-Wallets"**, ACM CCS 2023 (`cse.iitkgp.ac.in/~mainack/publications/multi-waller-ccs-2023.pdf`). *PDF downloaded but I had no tool to read it; abstract-level via search snippets only.* | Survey of 357 (255 in another version) wallet users: a mismatch between users' mental models and the real guarantees of multi-device wallets; after short explanations about 70% preferred them, about a third stayed uncomfortable. | **Take, weakly:** people's model of "who can do what alone" is wrong by default and a short explanation at the right moment moves it. Supports stating enforcement and the cancel's limits once, at the rule, in plain words. I can't cite specifics from the paper. |
| A 2022 systematic review of HCI work on cryptocurrency (arXiv 2204.10857). *Snippet.* | Most papers list problems; "hardly any implement and evaluate the proposed improvements". | There is little evidence to borrow. Our own tests have to stand in: the cold review of `ui3/index.html`. |
| **Payment delays against scams**: UK government note on a 72-hour investigation window (`gov.uk/government/news/new-powers-for-banks-to-combat-fraudsters`), Thomson Reuters Institute "scam friction", a CeDEx 2023 behavioural experiment. *Snippets.* | A pause on risky payments "can prevent irreversible losses"; warnings lose effect with repetition. No controlled evaluation of cooling-off periods surfaced. | **Take:** the delay is the protection, the wording isn't. Don't add warning text; make the waiting payment impossible to miss and the stop one tap away. |

## What I could not access

- Coinbase, Bitkey, Argent and Mercury help centres (403 to automated readers) and Squads' moved docs
  (404): search snippets only. No screenshots of any product's waiting screen could be viewed, so
  every statement about *layout* in other products is from text, not from seeing the screen.
- The CCS 2023 paper's body. Apple's HIG pages (script-rendered).
- Coinbase, Bitkey and Argent were tried again in a real browser (agent-browser). All three stop at a
  Cloudflare bot check, which I did not try to get past. These three shaped the two-phase wording and
  the notification most, so treat those two decisions as resting on search summaries plus first
  principles.
- No product was installed or signed in to.

## What changed in the design because of this

1. **Two phases, named and dated** (Coinbase, GitHub, ICANN): "Approve by" and "Goes out" replace the
   single "N days after it's proposed".
2. **Everyone is told, with both cases in the message** (Bitkey, Argent; Safe as the counter-example):
   a push to all members when a payment starts waiting, and a "Waiting" section on Home for all.
3. **"Unless a signer cancels it"** as the standing line (ICANN's default-outcome framing), and the
   stop framed from the member's doubt.
4. **"Spending policy", never "limit" alone; show what's left** (Safe).
5. **Signer changes start on the signer** (Casa, Bitcoin Design Guide), with after-care that says what
   happens to late money and who to tell (Casa, Bitkey).
6. **"Propose and approve"** (Mercury), an optional reason on decline and cancel (Wise).
7. **Dates, hour rounded, no minutes** (GitLab, Material, the code).
8. **One specific confirm for cancel, none added elsewhere** (NN/g).
