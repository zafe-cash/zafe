# Response to review 2 (fresh-2, truth-2)

One line per blocker and major. Screens are `ui3/screens/<folder>/<name>`. The coordinator's twelve
settled rules (round 3 brief) decide where the two reviews and the earlier design differ.

## fresh-2

| Finding | Result |
|---|---|
| P1 light toggle only changes phones | Fixed. The page switches too; light renders at 2.0 exist for every screen but the signer menu and the words confirm dialog and four are on the page. The motion clips stay dark and the page says so. |
| P2 captions drop the owner and the tap | Fixed. Every caption under Other states starts with whose phone and how it is reached. |
| B1 policy request leads with the old limit | Fixed. Headline "Limit 50 → 200 ZEC", the unchanged parts under it, a tag "Looser" / "Stricter" / "Off" (warning colour for looser and off), button "Approve looser policy" / "Approve turning it off" (`policy-ask-*`). |
| B2 two meanings of "Cancel payment" | Fixed by rule 1 and 2. On a payment that waits, Cancel payment always asks the network cancel and leads to Cancelling then Cancelled, for the proposer too (`pay-collecting`, `pay-cancelling-needs-phone`). A payment that doesn't wait has "Take back" instead and its page isn't struck through (`pay-collecting-within`, `pay-taken-back`). |
| M1 three pages that warn and offer nothing | Fixed. The headline is the state ("Not approved in time", "Declined by Ravi and you", "Taken back by You"), the second line "Other software could still send it until …". Not approved offers Propose again and Cancel payment; taken back offers Propose again. Declined offers nothing: rule 3 closes it in Zafe and it has no network cancel. |
| M3 dates against rules | Fixed (rule 6). Payment dates run from the proposal, the move date from the first approval, and no time of day is shown until the last day, so "10:00" no longer contradicts a 14:05 approval. The button is "Approve". The first approver sees the date (`change-step-approve`). |
| M4 one story, different facts | Fixed. Ravi has no backup (Backups 2 of 3). Activity matches Home. The 12.5 "Audit" request on Home and in requests is always Maya's; journey 1 and the taken-back page show you proposing the same payment, labelled as the other side. 18.5 counted = the two Sent rows (15.5 + 3). "First payment" is on the story's payment only and shows the whole address; the known-payee request shows the short one. Checks were re-rendered with the screens. |
| M5 a cancel that needs other people names nobody | Fixed. "Needs Maya's or Ravi's phone to open Zafe" and a "Tell them" button (`pay-cancelling-needs-phone`). |
| M6 an attack signal looks like a clock problem | Fixed (rule 9). "Don't approve this" is the warning card with Cancel payment under it (`request-dont`); "This phone can't check it now" and "Can't be approved" are the quiet pill (`request-cant-check`, `request-over`). |
| M7 conflicting pair explains arithmetic | Fixed. Outcome first: "Only one can go out. If Ravi's 15 ZEC goes out first, this one is dropped." Shown only when the quote says they share money (`review-pair`). "Wait for Ravi's" is the existing Cancel under the button. |
| M8 late money stuck, no next step | Rejected by rule 8. Someone who left can't help in Zafe today, so the notice says what is true and names no remedy that doesn't exist (`home-late-stuck`). Open item for the owner. |
| M9 large text | Partly. Fixed in this design's parts: two-line titles no longer collide with content, rows and notices wrap, the payee isn't cut. Still broken in shipped widgets and listed in DESIGN §8a: the signer key, the Leaves chip, the Settings value, the vault name beside the sync label, "Received", the small "New payment". The page no longer says "no overflow" without them. |
| M10 replace is the only remedy offered | Fixed. First line on Replace: "Has Ravi got his backup? He can restore it on a new phone and nothing changes." |

Lowered by the reviewer to minor and taken anyway: M2 ("Holds 100 ZEC (80 + 20 change)" on the page);
M11's button edge (the proposed 1 px border).

## truth-2

| Finding | Result |
|---|---|
| B1 `pay-declined` "signed outside Zafe" | Fixed with rule 3. Enough declines close it in Zafe; the page says "Other software could still send it until Tue, Dec 29". Before that, `pay-declined-by-me` offers "Approve instead". |
| B2 "nobody can pay", "142.3748 goes" | Fixed (rule 5). "No new payments until then" everywhere; the amount is what moves, and `change-ask-with-payment` says "42.3748 ZEC moves. 100 ZEC stays for the payment going out Thu, Dec 24. Its 20 ZEC change moves later. Payments still collecting approvals are dropped." `pay-dropped` is what that proposer sees. |
| M1 needs-phone fixture can't occur | Fixed by rule 1. Now your own proposal, only you approved, you cancel: it needs another phone's signature, and the page names whose. |
| M2 Stopped with no way to end it | Fixed. A waiting payment is never Stopped. A taken-back payment offers Propose again, which spends the old one's money when it can. |
| M3 "only one can go out" unconditional | Fixed (rule 4). The note "Proposing again replaces this one." is shown only when the quote says so; the spec gives the other line. While a payment is Cancelling, Propose again isn't offered and a payment to the same address is refused (`review-cancelling-first`), except for the proposer of a waiting payment nobody else approved, who can fix a typo at once (`pay-cancelling-needs-phone`). |
| M4 "the cancel confirmed" under every Cancelled | Fixed. The body follows what ended it: "Cancelled Dec 23, 14:31", "Expired Sat, Dec 26", "Ravi's 15 ZEC went out instead", "Dropped when the signers changed". |
| M5 leaver's "may ask you to help" | Fixed (rule 8). "Your key still opens the old address. Keep your backup." |
| M6 "Nina joined" before words | Fixed. "Someone joined with Nina's invite" until this phone's words matched. |
| M7 the joiner's name on other phones | Fixed (rule 7). On other signers' phones she is "Nina (0b92e4...9d8c)", a name she gave herself with her key; on the proposer's phone the label the proposer typed. |
| M8 Nina's screens | Fixed (rule 7). The invite shows the vault, k of n, the policy and who invites; no leaver. She confirms her words with the proposer herself (They match); other signers appear by key and confirm on their phones. `nina-ready` says only "Waiting for the signers to approve". |
| M9 `home-changes` pair that can't finish | Fixed. A policy change and a signer change never show together; starting the second says why not (`replace-blocked`; the same alert on the policy editor, not drawn). |
| M11 one refusal screen | Fixed (rule 9), three kinds, with the mapping in DESIGN §5.10. |
| M12 notifications with nothing to fire them | Answered by rule 12: phones check the chain in the background, so these stay and the page says they can arrive late. |
| M14 stranded late money before approval | Fixed. "After this, money sent to the old address can't be moved." on the request (`change-ask-strands`) and, by spec, on the plan. |

Lowered by the reviewer to minor and taken: M10 (Take back replaces Cancel on payments that don't
wait), M13 ("Approve").

Minors taken: m1 (day only until the last 24 hours), m2, m3 (sentence dropped), m5 and m9 in the spec,
m6, m7, m8 in the spec.

## Missing states drawn (truth-2 part 3), reusing existing layouts

`pay-cancel-failed`, `home-offline`, `review-cancelling-first`, `pay-dropped`, `change-cancel-ask`,
`change-ended`, `nina-ended`, `replace-blocked`, `change-ask-with-payment`, `change-ask-strands`.

Not drawn, specified in DESIGN §5: a restored or outdated phone (same "can't check it now" layout,
other words), two people joining on one invite, Receive showing no address for the minutes between
the move and the switch, the first approver's own payments pausing from their approval.

## Removed in this round

`review-same-money`, `request-more-needed`, `policy-on-3of4` (its line moved into How it's enforced),
`pay-stopped`, `home-changes`, `nina-home` (replaced by the welcome moment), "Propose again" on a
payment I cancelled, "Send again", and every "around 10:00".
