# Bonsai screens, second pass

Renders: `renders2/<flow>/<nn-name>_{dark,light}.png`, 390x844 logical at 3x.
Small-phone checks: `renders2/checks/` (360x640 at 1.0 and 2.0 text, both themes).
Code: `app/tool/screens/bonsai_ui_render_test.dart` (runner) and `bonsai_ui_{parts,policy,payment,signers}.dart`.

```
cd app && SCREEN_PREVIEW_OUT=../renders2 flutter test --dart-define=ZAFE_NETWORK=main tool/screens/bonsai_ui_render_test.dart
MATRIX=1 SCREEN_PREVIEW_OUT=../renders2/checks flutter test --dart-define=ZAFE_NETWORK=main tool/screens/bonsai_ui_render_test.dart
```

One fixture feeds every number: balance 142.3748, payment 80, fee 0.0001, one 100 coin spent, so
100.00 held, 19.9999 change, 42.3748 to spend now, 62.3747 after it goes out. Proposed Dec 22 10:00,
approvals close Dec 23 10:00, goes out Dec 24 10:00.

## Answers to the review

| Question | Answer in the screens |
|---|---|
| How do we get to the policy screen? | Settings, vault group, **Large payments** (first level, shows Off or "50 ZEC a week"). At creation: a switch on New vault. |
| Can "1 week" be edited? | Yes. The sentence has three tappable values: amount (one field), period (a day, a week, a month), wait (2, 4, 8 days). |
| Show it while setting up the vault? | Yes. **Make large payments wait** sits on New vault under the signatures, off by default. On, the same sentence opens in place. The invited person sees the rule on Join before the words. |
| Time was bold, amount should be | The amount leads every payment screen. After approve: 80.00 ZEC, then "Goes out Dec 24, 10:00". |
| Does a waiting payment hold the balance? | Yes, and Home says so: 142.3748 balance, "42.3748 ZEC to spend now", "100.00 held until Dec 24, 10:00". New payment offers 42.3748 and says when more frees up. |
| How do we get to changing signers? | Signers tab, **Change signers** (replaces "Replace a lost device"). |
| Does the address change, can we keep it? | It changes only for a signer or number change, and can't be kept. The screen says "A change gives the vault a new address. New phone? Restore your backup on it. The address stays." before anything is chosen. |

## Flow maps

**1. Policy, existing vault** (`1-policy`)
Settings (01) > Large payments, off (02) > Make large payments wait > draft with defaults (03) >
tap a value: amount sheet (04), period menu (05), wait menu (06) > Ask signers > asked (12) >
approver's Home card (14) > Rule change (15, or 16 for a stricter one) > Approve > on (07).
Later edits from 07: stricter applies when approved (08), looser waits (09), a period change waits (10),
Turn off waits (11). While it waits the old rule stays in force (13), and any 2 of 3 can cancel.
2 of 2 vaults say "Cancelling takes both signers" (17). Settings then shows the value (18).

**2. New vault** (`2-new-vault`)
Today's screen, the shipped `CreateVaultScreen` (00) > the same list with the switch under the
signatures, without the banner (01) > scrolled: switch off (02), nothing more to do > or switch on,
sentence in place (03) >
Create vault > invite as today. Invited person: Join a vault shows name, 2 of 3 and the rule (04) >
safety words as today (they cover the rule).

**3. Payment over the limit** (`3-over-limit`)
Home (01) > New payment > recipient as today > amount, the wait shows as soon as it applies (02) >
review (03) > Propose. Approver: Payment request (04) > Approve > after approve (05) > Done >
Home with the hold (06) > tap the row > waiting detail (07).
While it waits: New payment offers only what is free (08).
Cancel: Cancel payment > confirm (09) > asked, 1 of 2 (10) > the other signer's Home (11) > cancelled (12).
Edges: approvals closed, Propose again (13); no phone sent it, Ready to send for two days (14).

**4. Signer change** (`4-signer-change`, variants in `5-signer-variants`)
Signers tab (01) > Change signers (02) > a signer's menu: Replace or Remove (03), or Add a signer:
name them (04) > result with what will happen (05) > Invite Nina and ask signers > invite (06).
Nina: Join a vault, "You replace Ravi" (07) > safety words as today.
Approver: Home card (08) > Signer change (09) > Approve and save backup > waiting (10), Home (11) >
done (12) > Share new address (13) > Home after (14), Signers after (15).
Variants: add only (01, 02), remove only (03, 04), number needed only (05, 06), vault with no policy
(07, 08: moves when approved, no date and no pause).

## Hierarchy audit

Levels: 1 = biggest or brightest, the answer. Gold is left to received money and the ticker.

| Screen | Its one question | 1 | 2 | 3 | Removed |
|---|---|---|---|---|---|
| Settings | Where is it? | Row label | Value (Off, 50 ZEC a week) | | "Over" in the value: it cut off at 390 |
| Large payments, off | What is the rule? | "Every payment goes out as soon as 2 of 3 approve." | Button | | Art slot, helper line |
| Large payments, draft or on | What is the rule? | Sentence, values as chips | When it applies, or who can cancel | "The network holds the wait. Each signer's Zafe checks the amount." | Separate form fields, day buttons, "Until then" on stricter |
| Amount sheet, menus | What value? | The field or the list | | | Body copy |
| Asked, waiting | What holds now, what comes? | Current rule | Card: "Changes Dec 24, 10:00" and the new rule | Who approved | Strike-through inside the card (the rule above already shows the old value) |
| Rule change (approver) | What changes? | New sentence, old value struck | "Applies Dec 24, 10:00" | Approve by | "Maya asks" kept small, above |
| New vault | What vault? | Fields | Switch row | Notes | Art slot, a second screen for the rule |
| Join a vault | What am I joining? | Vault name | 2 of 3, the rule | Warning line | |
| Home | What do we have, what can I spend? | 142.3748 ZEC | "42.3748 ZEC to spend now" | "100.00 held until Dec 24, 10:00" | Gold clock tile, rounded balance |
| Enter amount | How much? | Amount | Wait pill, or "62.3747 ZEC available from Dec 24, 10:00" | "Over 50 ZEC this week", held line | |
| Review payment | Is this right? | 80.00 ZEC | Wait pill | Why, when approvals close | |
| Payment request | Approve this? | 80.00 ZEC | "Goes out Dec 24, 10:00" | Why; signers and who approved | Gold pill; date in bold above the amount |
| After approve | What did I just do? | 80.00 ZEC | "Goes out Dec 24, 10:00" | Who approved, who can cancel | Date as hero, gold clock disc, Cancel payment (it lives on the detail) |
| Approved, waiting | When, and can I stop it? | 80.00 ZEC | Date pill | Hold, who approved; Cancel payment | "Any 2 of 3 can cancel" (the confirm says it) |
| Cancel confirm | Sure? | Title | "Needs 2 of 3 before Dec 24, 10:00." | | "stays in the vault" |
| Home, cancel asked | Do I agree? | 80 ZEC | "Ravi asks to cancel" | Date | |
| Signers tab | Who signs? | "2 of 3 to send" | Signer rows | Buttons | "Replace a lost device" |
| Change signers | Who signs after this? | "2 of 2 to send" (result, live) | Rows with Leaves and Joins | New address, no payments | Pill (kept for status screens), dialog |
| Signer change (approver) | Who gets control? | Avatars and "Nina replaces Ravi" | "Still 2 of 3 to send" | "142.3748 ZEC moves Dec 24, 10:00", words, who approved | Amount as hero |
| Signer change, waiting | When does it happen? | The change | Date pill, "No payments until then" | Timeline | Date repeated in the timeline |
| Home during the change | Why can't I pay? | Balance | "0.00 ZEC to spend now" | Card: "No payments until Dec 24, 10:00" | Date said twice |
| Signers changed | What now? | "New vault address" | "Don't use the old one" | Button | Art slot |
| Receive, new address | Which address? | QR | Name, address | "New since Dec 24, 10:00. Don't use the old address." | |

**Waiting treatment** (no gold): an outlined pill, `border.medium`, `AppIcons.time` in `icon.regular`,
label in `text.accent` semibold. The address pill below it stays filled (`background.neutralSubtleOpacity`),
so the two don't read as one. Waiting rows on Home use the neutral tile every non-received row uses.
Orange (`text.warning`) only for a real risk: every signer must sign, approvals closed, old address.

## Live states each screen exposes (for motion inside the interface)

| Screen | Live states |
|---|---|
| Payment request (04) | Approvals k of n and by whom (avatar check per signer, mine ringed and dim until I approve); approve-by time; goes-out time; checked on this phone |
| After approve (05) | Approved by me (my avatar gains its check), k of n reached, goes-out time |
| Home (06, 11, 12, 14) | Balance; to spend now; held and until when; waiting row with goes-out time; cancel request; ready to send with expiry; cancelled |
| Approved, waiting (07, 10) | Goes-out time (blocks left can drive the pill); held and change coming back; approvals by whom; cancel approvals k of n and by whom (a line under the approvals, not the approval checks) |
| Enter amount (02, 08) | Available; held; over the limit (wait appears as the amount crosses 50); over what is free (amount turns, next free time) |
| Large payments (03 to 13) | Value being edited; change asked, approvals 1 of 2; change waiting with its date; cancelled |
| Rule change (15) | Old value to new value; applies date; approve-by |
| New vault (02, 03) | Switch off to on, sentence unfolding |
| Change signers (02 to 05) | Signer leaving (row dims, Leaves), signer joining (row arrives, Joins), number needed, result k of n |
| Invite (06) | Asked; waiting for Nina to join |
| Signer change (09, 10) | Signer joining and leaving; words confirmed; approvals by whom; backup saved; move time |
| Home during the change (11) | Nothing to spend; New payment off; time left |
| Signers changed (12 to 15) | Old address retired; new address; backups 3 of 3 |

## Rounds

1. First render of all 60 screens. Seen: testnet ticker in shipped rows, buttons not full width on
   two composed screens, "Over 50 ZEC a we..." cut in Settings, the address warning in grey small
   type, the move date said twice on the waiting screens, the choose screen never showed the
   resulting "k of n". All fixed.
2. Rendered with those fixes but not reviewed: the art slots were dropped at that point and round 3
   replaced it.
3. Art slots out, signer avatars in (request, after approve, waiting, signer change). Seen at full
   size, both themes: the pill's white outline fought the amount, softened to `border.medium`.
4. 360x640 at 1.0 and 2.0. Seen: the sentence's chips drew at double size at 2.0 (inline widgets
   are scaled again); fixed. Then: "A looser rule" was false for a period change; Settings groups
   put back in the shipped order; cancel votes no longer reuse the approval check; the rule-change
   request gained the signer strip.

## Discarded, with the reason

- **Date as the after-approve hero** (`discarded/after-approve-date-hero`): "time is shown in bold but shouldn't amount be shown?"
- **Spendable as the Home hero** (`home-spendable-hero`): the big number drops by 100 while nothing has left the vault; it reads as money gone.
- **Policy as a row on New vault that opens a screen** (`new-vault-row`, `new-vault-row-screen`): "better to show while setting up the vault". A row shows "No wait" and hides the rule two taps away.
- **Amount as the signer-change hero** (`signer-approver-amount-hero`): it is always the whole balance, so it tells an approver nothing; who joins is the decision.
- **Dialog before proposing a signer change** (`signer-warning-dialog`): the confirm is kept for what can't be undone, and it repeated two lines already on the screen.
- **Gold waiting pill, gold clock tile, hard-coded gold disc**: gold means received money.
- **Empty art slots**: dropped; motion goes inside the interface.
- **Track and line drawings** from the first pass: custom-painted, not app widgets.

## Composed, not the shipped widget

Real: `PaymentRequestView`, `PaymentCard`, `RequestCard`, `ReceivedRow`, `ProposalRow`, `SignerRow`,
`SignerTile`, `BackupHealthCard`, `ProposalTimeline`, `ConfirmOption`, `AppMenu`, `AppSwitch`,
`showAppConfirm`, `showAppMobileSheet`, `MobileModalScaffold`, tab bar, top nav. Menus, sheets and the
confirm are opened by a real tap in the test.

Composed from the same parts and values, because the shipped screen needs providers or the new
row needs a change in `lib/`: Settings (groups in the shipped order; App group left off), New vault
(the shipped screen is frame 00), Join, Home, Enter amount, Review, Signers, Receive, Invite.

Needed in `lib/`:
- `BalanceCard`: `balance` format in place of `compactBalance` (it shows 142.374), plus the two lines under it.
- `PaymentRequestView`: says "Maya asks to send" after approval too; the gold "Checked on this phone" tick breaks the gold rule; the signer strip sits in its `note` slot for now.
- `ZecCoin` on Enter amount is a gold disc (shipped); it also breaks the gold rule.
- `OnboardingBanner` on New vault: left out here with the other art.

## Small phone, 2.0 text

No overflow on any final screen at 360x640, 1.0 and 2.0 text, both themes (`renders2/checks/`).
Seen by eye at 2.0: the rule sentence fills the screen and scrolls under the pinned button; the
request's signer strip and the words card are below the fold; "2 of 3 signers to ..." cuts off on
the balance card, as it does in the shipped `BalanceCard`; a signer's key wraps when a tag sits
beside it (shipped `SignerRow`). The check image for the wait menu at 2.0 (`1-policy_06`) shows the
screen without the menu: the chip is below the fold there, so the test's tap missed it.

Settings keeps the shipped group order (Privacy, Security, vault). Large payments is in the first
screenful at 390x844; at 360x640 it is one row below the fold, under Back up. New vault without the
banner fits one screen at 390x844, switch included.

## Open questions

1. The spec fixes the period at 7 days and the wait at 1, 3 or 7 days after approvals close. A day and a month need a counting rule. A period change is neither a lower amount nor a longer wait, so it is drawn as waiting ("A new period waits like a large payment.").
2. "2 days after it's proposed" is 24 h to approve plus a 1-day delay. The menu offers 2, 4, 8 days on that basis.
3. A member removing or replacing themselves: the menu is on other signers only.
4. Can the proposer withdraw a rule or signer change before anyone approves? "Cancel change" is drawn for both states.
5. Coins are held once someone other than the proposer approves. "No payments until then" is said without the start; say "from the first approval" if that needs stating.
