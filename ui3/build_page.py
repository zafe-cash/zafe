import html
import pathlib

ROOT = pathlib.Path(__file__).parent

JOURNEYS = [
    (
        "small",
        "1. A payment within the limit",
        "Grants is a 2 of 3 vault. You, Maya and Ravi sign. Its policy: up to 50 ZEC in 7 days goes out when 2 approve. Anything over goes out 2 days after it is proposed. Every screen is your phone unless a step says otherwise. One story runs through the page: on Tue, Dec 22 Maya proposes 80 ZEC.",
        [
            ("1-home/home-idle", "You", "Home. Tap New payment, pick the payee."),
            ("2-payment/compose-within", "You", "Type 12.5."),
            ("2-payment/review-within", "You", "Tap Finish & review."),
            ("2-payment/pay-collecting-within", "You", "Tap Propose and approve, unlock. You can take it back until someone else approves."),
            ("2-payment/request-within", "Other side", "When Maya proposes one, tap Review on your Home card. Yours is the last approval, so it sends."),
        ],
    ),
    (
        "propose",
        "2. You propose a payment that has to wait",
        "Over the limit, so it goes out 2 days after proposing and any signer can cancel it meanwhile.",
        [
            ("2-payment/compose-waits", "You", "New payment, type 80. The wait shows as the amount passes the limit."),
            ("2-payment/review-waits", "You", "Tap Finish & review. The date, before you commit."),
            ("2-payment/pay-collecting", "You", "Tap Propose and approve, unlock."),
            ("1-home/home-collecting", "You", "Back on Home it is In progress."),
        ],
    ),
    (
        "approve",
        "3. Maya proposes it and you approve",
        "The story's payment, from your side.",
        [
            ("1-home/home-asked", "You", "A notification opens Home. The card names who asks, the payee and the wait."),
            ("2-payment/request-waits", "You", "Tap Review. A first payment shows the whole address."),
            ("1-home/home-waiting", "You", "Tap Approve, unlock. Home shows when it goes out and a ring that fills as the wait passes."),
            ("2-payment/pay-waiting", "You", "Tap the row."),
            ("1-home/activity", "You", "The Activity tab has the same split."),
        ],
    ),
    (
        "cancel",
        "4. A signer stops it",
        "Cancel payment always means the same thing on a payment that waits. It asks the network to cancel. Until that confirms, the screens say the payment can still go out.",
        [
            ("2-payment/pay-waiting", "You", "Home, In progress, the row. Cancel is never the filled button."),
            ("2-payment/pay-cancel-confirm", "You", "Tap Cancel payment."),
            ("2-payment/pay-cancelling", "You", "Tap Cancel payment, unlock."),
            ("1-home/home-cancelling", "You", "Home meanwhile."),
            ("2-payment/pay-cancelled-by-me", "You", "Confirmed. Only now does it say it can't go out."),
            ("1-home/home-cancelled-mine", "Other side", "When Ravi cancels a payment you proposed, Home says so. Tap the notice."),
            ("2-payment/pay-cancelled-by-other", "Other side", "Its page."),
        ],
    ),
    (
        "policy",
        "5. Seeing and changing the policy",
        "Off by default. A vault that never turns it on gets one row in Settings and one switch in Create.",
        [
            ("3-policy/settings-on", "You", "Settings tab, the vault's group."),
            ("3-policy/policy-on", "You", "Tap Spending policy."),
            ("3-policy/policy-enforced", "You", "Tap How it's enforced."),
            ("3-policy/policy-change-looser", "You", "Close, tap Change, type 200."),
            ("3-policy/policy-pending", "You", "Tap Propose and approve, unlock."),
            ("3-policy/home-policy-ask", "Other side", "When Maya proposes one, it arrives on Home."),
            ("3-policy/policy-ask-looser", "Other side", "Tap Review. Old to new, and whether it is looser."),
            ("3-policy/policy-scheduled", "You", "Two approved. Undoing it now takes 2 of 3."),
            ("1-home/home-policy-scheduled", "You", "Every signer's Home shows it coming."),
        ],
    ),
    (
        "create",
        "6. A new vault",
        "Creating and joining keep today's flow.",
        [
            ("4-setup/create-off", "You", "Welcome, Create a vault."),
            ("4-setup/create-on", "You", "Turn Spending policy on."),
            ("4-setup/join", "Invited signer", "Their phone. They open the invite."),
            ("5-signers/receive", "You", "Home, Receive."),
        ],
    ),
    (
        "signers",
        "7. Replacing a signer",
        "Ravi lost his phone and has no backup. The vault gets a new address and the money moves 2 days after the first approval. On other people's phones you are Alex.",
        [
            ("5-signers/signers", "You", "Signers tab."),
            ("5-signers/signer-menu", "You", "Tap Ravi."),
            ("5-signers/replace", "You", "Tap Replace Ravi."),
            ("5-signers/invite", "You", "Tap Propose and invite, unlock. Send it to Nina."),
            ("5-signers/change-proposed", "You", "Tap Done."),
            ("5-signers/nina-join", "Nina", "Her phone. She opens the invite."),
            ("5-signers/nina-words", "Nina", "Tap Join vault. She confirms her words with you."),
            ("5-signers/home-change-joined", "You", "Your Home. Someone holds her invite. The words will say if it is her."),
            ("5-signers/change-step-words", "You", "Tap Review. Three steps, one button at a time."),
            ("5-signers/change-words", "You", "Tap Compare safety words."),
            ("5-signers/change-step-backup", "You", "Tap They match. Next, your new backup, through the app's Back up flow."),
            ("5-signers/nina-backup", "Nina", "She saves hers."),
            ("5-signers/change-step-approve", "You", "Now Approve is live, with the date."),
            ("5-signers/nina-ready", "Nina", "All she can know."),
            ("5-signers/change-scheduled", "You", "Maya approved too."),
            ("5-signers/home-change-waiting", "You", "Home until it moves."),
            ("5-signers/receive-during", "You", "Tap Receive."),
            ("5-signers/home-after-change", "You", "Moved."),
            ("5-signers/receive-new", "You", "Tap the notice."),
            ("5-signers/nina-welcome", "Nina", "Her phone, the moment the vault moved."),
        ],
    ),
]

STATES = [
    (
        "A payment that doesn't get its approvals",
        [
            ("2-payment/pay-unapproved", "Proposer. Your own approval didn't go through. Tap Approve."),
            ("2-payment/pay-declined-by-me", "You tapped Decline on the request and land here. You can change your mind, or cancel."),
            ("2-payment/pay-declined", "Any signer, from Activity. Enough declined, so Zafe has closed it."),
            ("2-payment/pay-not-approved", "Proposer, from Activity. The first day passed. Propose again or cancel."),
            ("2-payment/pay-taken-back", "Proposer. You tapped Take back on a payment that doesn't wait."),
            ("2-payment/pay-expired", "Any signer, from Activity. Over."),
        ],
    ),
    (
        "A cancel or a send that goes wrong",
        [
            ("2-payment/pay-cancelling-needs-phone", "You proposed it, nobody else approved, you tapped Cancel payment. Tell them, or propose it again at once to fix a mistake."),
            ("2-payment/pay-cancel-failed", "You tapped Cancel payment with no connection. Tap Try again."),
            ("2-payment/review-cancelling-first", "Any signer, paying the same address while a payment someone else approved is still cancelling."),
            ("1-home/home-offline", "Any signer who opens the app offline."),
            ("2-payment/pay-sent-anyway", "Any signer, from a notification. The cancel lost."),
            ("2-payment/pay-cancelled-no-name", "Any signer, from Activity. Cancelled, and not from Zafe."),
            ("2-payment/pay-money-gone", "Any signer, from the Home alert. Its money left another way."),
            ("1-home/home-ready", "Any signer. The wait ended and no phone sent it. Tap Send now."),
            ("2-payment/pay-ready", "Or tap the card."),
            ("2-payment/pay-sending", "After Send now. It says Sent only when confirmed."),
        ],
    ),
    (
        "A request this phone won't approve",
        [
            ("2-payment/request-dont", "Approver, from the Home card. What would be signed isn't what is shown."),
            ("2-payment/request-cant-check", "Approver. This phone can't judge right now."),
            ("2-payment/request-over", "Approver. Another payment took its place."),
        ],
    ),
    (
        "Two payments, one can go out",
        [
            ("2-payment/review-pair", "Proposer, on Review, when the quote says they share money."),
            ("2-payment/pay-pair", "Proposer, after proposing."),
            ("2-payment/pay-pair-lost", "Proposer, from Activity, after the other went out."),
            ("2-payment/compose-held", "Proposer, typing more than is free."),
            ("1-home/home-both", "Any signer. Something to do and something in motion."),
            ("1-home/home-server-behind", "Any signer. The server is behind, so dates say about."),
        ],
    ),
    (
        "Policy, the other cases",
        [
            ("3-policy/settings-off", "Settings, policy off."),
            ("3-policy/policy-off", "Tap Spending policy."),
            ("3-policy/policy-set", "Tap Set a policy."),
            ("3-policy/policy-change-stricter", "Tap Change on a set policy, type 20."),
            ("3-policy/policy-ask-stricter", "Approver, from the Home card."),
            ("3-policy/policy-ask-off", "Approver. Maya tapped Turn off."),
        ],
    ),
    (
        "Signers, the other sides and cases",
        [
            ("5-signers/home-change-ask", "Your Home when Maya proposes the change."),
            ("5-signers/change-ask", "Tap Review. The newcomer shows with the name she gave and her key."),
            ("5-signers/change-ask-last", "After your words and backup, when Maya already approved."),
            ("5-signers/change-ask-with-payment", "The same request while the 80 ZEC payment waits."),
            ("5-signers/change-ask-strands", "A change after which late money at the old address is stuck."),
            ("5-signers/change-words-confirm", "Tap They don't match."),
            ("5-signers/change-words-differ", "Tap They differ."),
            ("5-signers/change-cancel-ask", "Maya tapped Cancel the change. Your card, Review."),
            ("5-signers/change-ended", "Proposer, from Activity. Nobody gave the second approval."),
            ("5-signers/nina-ended", "Nina's phone when that happens."),
            ("5-signers/replace-blocked", "Tap Replace while a policy change is scheduled."),
            ("5-signers/leaver-home", "Ravi's phone, if he still had one. He sees it from the proposal on."),
            ("5-signers/leaver-page", "He taps the row."),
            ("5-signers/leaver-after", "His phone after the move."),
            ("5-signers/add", "Signers, Add a signer."),
            ("5-signers/remove", "A signer's menu, Remove."),
            ("5-signers/change-ask-remove", "Its request on another signer's phone."),
            ("5-signers/change-ask-no-policy", "The request in a vault with no policy."),
            ("5-signers/signers-after", "Signers tab after the move."),
            ("5-signers/home-late-money", "Money arrived at the old address. Tap Move it here."),
            ("5-signers/home-late-stuck", "It arrived and this vault's signers can't move it."),
            ("2-payment/pay-dropped", "A payment still collecting approvals when the signers changed."),
        ],
    ),
]

CHECKS = [
    "1-home_home-waiting_360_2x_dark",
    "2-payment_request-waits_360_2x_dark",
    "2-payment_request-waits_360_2x_end",
    "2-payment_pay-waiting_360_2x_dark",
    "2-payment_pay-waiting_360_2x_light",
    "2-payment_pay-cancel-confirm_360_2x_light",
    "3-policy_policy-ask-looser_360_2x_light",
    "5-signers_change-step-approve_360_2x_light",
]


def esc(text):
    return html.escape(text)


def phone(path, who, text, number=None):
    label = f'<span class="n">{number}</span>' if number else ""
    actor = f'<span class="who">{esc(who)}</span>' if who else ""
    return (
        f'<figure><a href="screens/{path}_dark.jpg" data-s="screens/{path}" target="_blank">'
        f'<img loading="lazy" src="screens/{path}_dark.jpg" data-s="screens/{path}" alt="{esc(text)}"></a>'
        f"<figcaption>{label}{actor}{esc(text)}</figcaption></figure>"
    )


def main():
    for _, _, _, steps in JOURNEYS:
        for path, _, _ in steps:
            assert (ROOT / f"screens/{path}_dark.jpg").exists(), path
    for _, items in STATES:
        for path, _ in items:
            assert (ROOT / f"screens/{path}_dark.jpg").exists(), path
    for name in CHECKS:
        assert (ROOT / f"checks/{name}.jpg").exists(), name

    nav = "".join(
        f'<a href="#{key}">{esc(title.split(". ", 1)[1])}</a>' for key, title, _, _ in JOURNEYS
    )
    journeys = "".join(
        f'<section id="{key}"><h2>{esc(title)}</h2><p class="lede">{esc(intro)}</p><div class="strip">'
        + "".join(phone(path, who, text, i + 1) for i, (path, who, text) in enumerate(steps))
        + "</div></section>"
        for key, title, intro, steps in JOURNEYS
    )
    states = "".join(
        f"<h3>{esc(title)}</h3><div class=\"strip\">"
        + "".join(phone(path, "", text) for path, text in items)
        + "</div>"
        for title, items in STATES
    )
    checks = "".join(
        f'<figure class="small"><img loading="lazy" src="checks/{name}.jpg" alt="{name}"></figure>'
        for name in CHECKS
    )
    page = TEMPLATE.replace("{{nav}}", nav).replace("{{journeys}}", journeys)
    page = page.replace("{{states}}", states).replace("{{checks}}", checks)
    (ROOT / "index.html").write_text(page)


TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Zafe vaults: payments that wait, a spending policy, changing signers</title>
<style>
:root { color-scheme: dark; --bg:#0b0e0e; --card:#141919; --line:#263030; --text:#e9efee; --dim:#9aa8a6; --teal:#4fdcd0; --nav:rgba(11,14,14,.92); }
body.light { color-scheme: light; --bg:#f2f5f5; --card:#ffffff; --line:#d5dddc; --text:#0f1414; --dim:#52605e; --teal:#00766c; --nav:rgba(242,245,245,.92); }
* { box-sizing: border-box; }
body { margin:0; background:var(--bg); color:var(--text); font:16px/1.5 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
header, section, footer { max-width: 1180px; margin: 0 auto; padding: 0 24px; }
header { padding-top: 56px; }
h1 { font-size: 34px; line-height: 1.15; margin: 0 0 12px; max-width: 760px; }
h2 { font-size: 24px; margin: 72px 0 8px; }
h3 { font-size: 17px; margin: 36px 0 12px; color: var(--text); }
p { max-width: 720px; color: var(--dim); margin: 0 0 12px; }
p.lede { font-size: 17px; }
b, strong { color: var(--text); font-weight: 600; }
nav { position: sticky; top: 0; z-index: 2; background: var(--nav); backdrop-filter: blur(8px); border-bottom: 1px solid var(--line); margin-top: 32px; }
nav > div { max-width: 1180px; margin: 0 auto; padding: 10px 24px; display: flex; gap: 18px; align-items: center; }
nav .links { display: flex; gap: 18px; overflow-x: auto; white-space: nowrap; flex: 1; }
nav a { color: var(--dim); text-decoration: none; font-size: 14px; }
nav a:hover { color: var(--text); }
nav button { flex: none; background: var(--card); color: var(--text); border: 1px solid var(--line); border-radius: 999px; padding: 6px 14px; font: inherit; font-size: 14px; cursor: pointer; }
.strip { display: flex; flex-wrap: wrap; gap: 28px 20px; padding: 16px 0 20px; }
section { scroll-margin-top: 64px; }
figure { margin: 0; flex: 0 0 264px; }
figure img { width: 264px; border-radius: 22px; border: 1px solid var(--line); display: block; background: #000; }
figure.small { flex-basis: 200px; }
figure.small img { width: 200px; border-radius: 12px; }
figcaption { font-size: 14px; color: var(--dim); margin-top: 10px; line-height: 1.4; }
.n { display: inline-block; min-width: 22px; height: 22px; line-height: 22px; text-align: center; border-radius: 11px; background: var(--card); border: 1px solid var(--line); color: var(--text); font-size: 12px; margin-right: 8px; }
.who { color: var(--teal); margin-right: 6px; }
.who::after { content: "."; }
.grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 16px; margin: 20px 0; }
.box { background: var(--card); border: 1px solid var(--line); border-radius: 16px; padding: 18px 20px; }
.box h4 { margin: 0 0 6px; font-size: 16px; }
.box p { font-size: 15px; margin: 0; }
table { border-collapse: collapse; margin: 16px 0; font-size: 15px; max-width: 900px; }
td, th { text-align: left; vertical-align: top; padding: 8px 16px 8px 0; border-bottom: 1px solid var(--line); color: var(--dim); }
th { color: var(--text); font-weight: 600; }
td:first-child { color: var(--text); }
pre { background: var(--card); border: 1px solid var(--line); border-radius: 16px; padding: 18px 20px; overflow-x: auto; font: 13px/1.55 ui-monospace, Menlo, Consolas, monospace; color: var(--text); }
.motion { display: flex; gap: 32px; flex-wrap: wrap; margin: 16px 0; }
.motion figure { flex: 0 0 264px; }
ul { color: var(--dim); max-width: 760px; padding-left: 20px; }
li { margin-bottom: 6px; }
footer { padding-bottom: 96px; }
code { font: 13px ui-monospace, Menlo, Consolas, monospace; color: var(--text); }
</style>
</head>
<body>
<header>
<h1>Zafe vaults: payments that wait, a spending policy, changing signers</h1>
<p class="lede">Zafe is a phone wallet a group holds together. A vault needs k of its n signers to approve a payment. This page is the proposed design for three things the new vault type adds. Every phone below is rendered by Flutter from the app's own widgets, plus a few proposed parts built from the app's type, colours and icons. No screen is a drawing.</p>
<div class="grid">
<div class="box"><h4>What is new in the product</h4><p>A vault can set a spending policy. Past a limit, a payment goes out 2, 4 or 8 days after it is proposed. While it waits, any one signer can ask to cancel it. Changing signers moves the money to a new address.</p></div>
<div class="box"><h4>What the design has to do</h4><p>A wait nobody notices protects nothing. So every signer always sees what is about to happen to the money, on which date, and what they can do about it. Vaults that leave the policy off see almost none of this.</p></div>
<div class="box"><h4>How to read this page</h4><p>Seven journeys, in order. Each step says whose phone it is and what was tapped. Then the other states, motion, small phones, notifications and what is open. The switch on the right changes the theme. Click a phone for full size.</p></div>
</div>
</header>
<nav><div><div class="links">{{nav}}<a href="#states">Other states</a><a href="#motion">Motion</a><a href="#small">Small phones</a><a href="#notify">Notifications</a><a href="#why">Decisions</a><a href="#open">Open</a></div><button id="theme" type="button">Light theme</button></div></nav>

<section>
<h2>The one pattern</h2>
<p>A payment, a policy change and a signer change are the same kind of thing. Someone asks, signers approve, sometimes it waits, then it happens. Each has one page, built the same way.</p>
<table>
<tr><th>Part</th><th>What it holds</th></tr>
<tr><td>What</td><td>The amount, or the change in words.</td></tr>
<tr><td>Next</td><td>One line with a ring that fills as the wait passes. What happens next and the day. The time of day shows only in the last 24 hours. It says "would" until approvals decide it, and it never says a payment is stopped before the network has confirmed that.</td></tr>
<tr><td>To whom</td><td>The payee, as one tappable line that never loses its end.</td></tr>
<tr><td>What happened</td><td>The app's existing timeline, with a time on every line.</td></tr>
<tr><td>Actions</td><td>At most one filled button, and its label says what it causes. Cancel is never the filled one.</td></tr>
</table>
<p>Home is the list of these. From the top down it answers what we have, what needs me, what is in motion.</p>
<pre>Notification ─────────────────────────────┐
                                          ▼
Home ─ Needs you card ─ Review ─► Request (payment, policy change, signer change)
  │                                │ Approve ► back to Home, the card becomes an In progress row
  │                                │ Decline ► the payment's page, where Cancel is
  ├─ In progress row ──────────► the page of that payment or change
  │                                └ Cancel payment ► confirm ► unlock ► Cancelling ► Cancelled
  ├─ notice ───────────────────► what it names (a cancelled payment, the new address)
  ├─ New payment ► payee ► amount ► review ► the payment's page
  └─ tabs  Activity │ Signers │ Settings
                       │         └ Spending policy ► Change ► Propose and approve
                       └ a signer's row ► Rename, Replace, Remove ► plan ► invite ► the change's page</pre>
</section>

{{journeys}}

<section id="states">
<h2>Other states</h2>
<p>The same pages in the states people meet less often. Each caption says how you get there.</p>
{{states}}
</section>

<section id="motion">
<h2>How it moves</h2>
<p>Recorded frame by frame from the real widgets. After approving, the card on Home fades out and the In progress row fades in at the same place, while the balance card grows by one line. The number doesn't move. After the cancel confirm closes, the page changes to Cancelling. The switch between screens is the platform's own and is shortened here, and the unlock isn't shown.</p>
<div class="motion">
<figure><img src="motion/approve.gif" alt="Approving a payment that waits, then Home"><figcaption>Approve, then Home.</figcaption></figure>
<figure><img src="motion/cancel.gif" alt="Cancelling a waiting payment"><figcaption>Cancel.</figcaption></figure>
</div>
<table>
<tr><th>Moment</th><th>What moves</th><th>Feedback</th></tr>
<tr><td>Approve</td><td>Spinner, then "Approved", held 650 ms, then back. The app's own button.</td><td>The app's existing approve tap and sound, when the label turns</td></tr>
<tr><td>Home after an approval that starts a wait</td><td>The card fades out (150 ms), the row fades in at the same place (150 ms), the space and the balance card resize (250 ms)</td><td>None. No finger caused it</td></tr>
<tr><td>The ring</td><td>Redrawn when the screen opens and once a minute. It never animates</td><td>None</td></tr>
<tr><td>The amount passes the limit</td><td>The wait pill and the space under it open together, 180 ms</td><td>None beyond the key's own tick</td></tr>
<tr><td>Cancel payment</td><td>Confirm closes first (120 ms), then title and next line cross-fade (180 ms). When the cancel confirms with the page open, the strike draws across the amount once</td><td>Nothing on the confirm tap. One light tap when the cancel is sent. The app's error signal if it loses</td></tr>
<tr><td>Reduced motion</td><td>Cross-fades stay, sizes change at once</td><td>Unchanged</td></tr>
</table>
</section>

<section id="small">
<h2>Small phones, large text</h2>
<p>Every screen was rendered at 360 by 640 with text at 1.0 and 2.0 in both themes, top and scrolled to the end, except the signer menu and the words confirm dialog, which were rendered at 1.0 only. Nothing overflows its box. At 2.0 on this size the buttons of a request come after the content. Still cut or broken at 2.0, all in widgets the app ships today and listed in DESIGN.md: a signer's short key (in the row, and in a change headline), the Leaves chip, the value on a Settings row, the vault name beside the sync label, and Received in a row. Larger phones at 2.0 and sizes between were not rendered. The motion clips are dark only.</p>
<div class="strip">{{checks}}</div>
</section>

<section id="notify">
<h2>Notifications</h2>
<p>System UI, so not drawn. On a locked phone they show no amount, payee, name or vault. The full line shows after unlock. Some follow the chain, so a phone checks in the background and they can arrive late. Home repeats all of it.</p>
<table>
<tr><th>When</th><th>Locked</th><th>Unlocked</th></tr>
<tr><td>A payment is proposed</td><td>Zafe: a payment needs you</td><td>Grants: Maya asks to send 80 ZEC to u1k3v8m .... f6d8s0a. It would wait until Thu, Dec 24.</td></tr>
<tr><td>It is approved and waits</td><td>Zafe: a payment goes out Thu, Dec 24. Any signer can cancel it.</td><td>Grants: 80 ZEC to u1k3v8m .... f6d8s0a goes out Thu, Dec 24.</td></tr>
<tr><td>The day before, for longer waits</td><td>Zafe: a payment goes out tomorrow</td><td>Grants: 80 ZEC to u1k3v8m .... f6d8s0a goes out tomorrow.</td></tr>
<tr><td>Ready to send</td><td>Zafe: a payment is ready to send</td><td>Grants: send 80 ZEC before Sat, Dec 26, 10:00.</td></tr>
<tr><td>A signer asks to cancel</td><td>Zafe: a signer asked to cancel a payment</td><td>Grants: Ravi asked to cancel 80 ZEC to u1k3v8m .... f6d8s0a. Not confirmed yet.</td></tr>
<tr><td>The cancel confirms</td><td>Zafe: a payment was cancelled</td><td>Grants: 80 ZEC to u1k3v8m .... f6d8s0a was cancelled by Ravi.</td></tr>
<tr><td>A cancelled payment went out</td><td>Zafe: open the app</td><td>Grants: 80 ZEC went out after it was cancelled.</td></tr>
<tr><td>A policy or signer change is proposed</td><td>Zafe: a change needs you</td><td>Grants: Maya asks to change the spending policy.</td></tr>
<tr><td>It is approved and waits</td><td>Zafe: a change takes effect Thu, Dec 24</td><td>Grants: the policy changes Thu, Dec 24. / Grants moves to a new address Thu, Dec 24.</td></tr>
<tr><td>The vault moved</td><td>Zafe: a vault has a new address</td><td>Grants has a new address. Give it to whoever pays you.</td></tr>
</table>
</section>

<section id="why">
<h2>Decisions</h2>
<div class="grid">
<div class="box"><h4>Home is the queue</h4><p>What needs me, then what is in motion, then what happened. A separate queue tab was tried as a real render and showed no date on a small phone (<code>lowfi/</code>).</p></div>
<div class="box"><h4>The card only reviews</h4><p>Nothing is approved or declined from Home. The request shows the payee first.</p></div>
<div class="box"><h4>Two verbs for stopping</h4><p>Cancel stops it for everyone. It exists on payments that wait, and on changes where it takes 2 of 3. Take back withdraws your own proposal before anyone else approved. After Decline you land on the payment's page, where your vote and Cancel both are.</p></div>
<div class="box"><h4>No word is ahead of the network</h4><p>Stopped, Cancelling, Cancelled, Not approved, Expired, Sending and Sent are different states. "It can't go out" appears only when that is true.</p></div>
</div>
<p>Three reviewers read the first version cold. Two more reviewed the second. Their findings and what was done with each are in <code>review/</code>. Sources for the earlier research are in <code>RESEARCH.md</code>. Several help centres refused automated reading, and that file says which claims rest on a search summary.</p>
</section>

<section id="open">
<h2>What this page does not show, and what is open</h2>
<ul>
<li><b>Not built.</b> These are prototypes on real widgets, not the app. Screens with new rows are copies of the shipped layout. Home, the hero card and the page frame show changes proposed to shared widgets.</li>
<li><b>Shown as text only.</b> Notifications, the backup step itself (the app's existing flow), and the reworded "How it's protected".</li>
<li><b>The cancel is not a guarantee.</b> It needs enough signers' apps to add their part and the network to confirm it in time. The screens say what it is waiting for, and "Sent anyway" when it loses.</li>
<li><b>One signer can cancel every waiting payment.</b> The remedy is removing them, which takes k approvals and moves the money. Said once, in "How it's enforced".</li>
<li><b>Open.</b> Whether someone who left can help move late money (today they can't in Zafe). Whether money can be received at the new address during the wait.</li>
<li><b>Not checked.</b> A real device, haptics and sound, screen readers, right-to-left languages, the desktop app.</li>
</ul>
<p>The full specification is in <code>DESIGN.md</code>. The audit of the shipped app and the earlier drafts is in <code>AUDIT.md</code>.</p>
</section>
<footer></footer>
<script>
const button = document.getElementById('theme');
let theme = 'dark';
button.addEventListener('click', () => {
  theme = theme === 'dark' ? 'light' : 'dark';
  button.textContent = theme === 'dark' ? 'Light theme' : 'Dark theme';
  document.body.classList.toggle('light', theme === 'light');
  for (const el of document.querySelectorAll('[data-s]')) {
    const path = el.dataset.s + '_' + theme + '.jpg';
    if (el.tagName === 'IMG') el.src = path; else el.href = path;
  }
});
</script>
</body>
</html>
"""

main()
