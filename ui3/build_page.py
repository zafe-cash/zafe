import html
import pathlib

ROOT = pathlib.Path(__file__).parent

JOURNEYS = [
    (
        "propose",
        "1. You propose a payment that has to wait",
        "Grants is a 2 of 3 vault. You, Maya and Ravi sign. Its policy: up to 50 ZEC in 7 days goes out when 2 approve, anything above goes out 2 days after it is proposed. Every screen is your phone unless a step says otherwise.",
        [
            ("1-home/home-idle", "You", "Home. Tap New payment, then pick the payee."),
            ("2-payment/compose-waits", "You", "Type 80. The wait shows as the amount passes the limit."),
            ("2-payment/review-waits", "You", "Tap Finish & review. The date, before you commit."),
            ("2-payment/pay-collecting", "You", "Tap Propose and approve, unlock. The payment's page."),
            ("1-home/home-collecting", "You", "Back. It sits under In progress, and the balance says what is set aside."),
        ],
    ),
    (
        "approve",
        "2. Maya proposes one and you approve it",
        "The same payment from the other side.",
        [
            ("1-home/home-asked", "You", "A notification opens Home. The card names who asks, the payee and the wait. It only reviews."),
            ("2-payment/request-waits", "You", "Tap Review. Payee first, then the wait. The button says what your approval causes."),
            ("1-home/home-waiting", "You", "Approve, unlock. Back on Home it is In progress, with a ring that fills as the wait passes."),
            ("2-payment/pay-waiting", "You", "Tap the row. Amount, when it goes out, to whom, what happened."),
            ("1-home/activity", "You", "The Activity tab has the same split."),
        ],
    ),
    (
        "cancel",
        "3. One signer stops it",
        "Any one signer can ask to cancel a waiting payment. The cancel is real once the network confirms it, and the screens say so.",
        [
            ("2-payment/pay-waiting", "You", "Home, In progress, the row. Cancel is never the filled button."),
            ("2-payment/pay-cancel-confirm", "You", "Tap Cancel payment. The confirm names the payment and who will see it. It promises nothing."),
            ("2-payment/pay-cancelling-needs-phone", "You", "Unlock. If the cancel still needs another signer's phone, the page says whose."),
            ("2-payment/pay-cancelling", "You", "Then it has to confirm. Until it does, the payment can still go out."),
            ("2-payment/pay-cancelled-by-me", "You", "Confirmed. Only now does it say it can't go out."),
            ("1-home/home-cancelled-mine", "Other side", "When Ravi cancels a payment you proposed, Home says so by name. Tap it."),
            ("2-payment/pay-cancelled-by-other", "Other side", "Its page."),
        ],
    ),
    (
        "policy",
        "4. Seeing and changing the policy",
        "Off by default. A vault that never turns it on gets one row in Settings and one switch in Create.",
        [
            ("3-policy/settings-on", "You", "Settings tab, the vault's group."),
            ("3-policy/policy-on", "You", "Tap Spending policy. The rule as two cases, and what counts so far."),
            ("3-policy/policy-enforced", "You", "Tap How it's enforced."),
            ("3-policy/policy-change-looser", "You", "Tap Change, type 200. A looser policy waits, and the screen says until when."),
            ("3-policy/policy-pending", "You", "Tap Propose and approve. The current rule stays in force."),
            ("3-policy/home-policy-ask", "Other side", "When Maya proposes one, it arrives like a payment."),
            ("3-policy/policy-ask-looser", "Other side", "Tap Review. The whole new rule, and the old one."),
            ("3-policy/policy-scheduled", "You", "Two approved. To undo it now takes 2 of 3."),
            ("1-home/home-changes", "You", "Every signer's Home shows what is coming."),
        ],
    ),
    (
        "create",
        "5. A new vault",
        "Creating and joining keep today's flow.",
        [
            ("4-setup/create-off", "You", "Welcome, Create a vault. One switch more than today."),
            ("4-setup/create-on", "You", "Turn it on. The same controls and the rule in words."),
            ("4-setup/join", "Invited signer", "They open the invite. It shows what they are joining, before the safety words."),
            ("5-signers/receive", "You", "Home, Receive. The balance is public and the screen says so."),
        ],
    ),
    (
        "signers",
        "6. Replacing a signer",
        "Ravi lost his phone and has no backup. The vault gets a new address and all the money moves. Nobody can approve until the new signer has joined, compared words and saved a backup.",
        [
            ("5-signers/signers", "You", "Signers tab. Each row has a menu."),
            ("5-signers/signer-menu", "You", "Tap Ravi."),
            ("5-signers/replace", "You", "Tap Replace Ravi. What will happen, before anything is proposed."),
            ("5-signers/invite", "You", "Tap Propose and invite. Send it to Nina."),
            ("5-signers/change-proposed", "You", "Done. Nothing changes until she joins."),
            ("5-signers/nina-join", "Nina", "Her phone. She opens the invite. On it you are Alex."),
            ("5-signers/nina-words", "Nina", "Join vault. Four words with each signer."),
            ("5-signers/home-change-joined", "You", "Your Home once she has joined."),
            ("5-signers/change-step-words", "You", "Tap Review. Three steps, one button at a time."),
            ("5-signers/change-words", "You", "Compare on a call."),
            ("5-signers/change-step-backup", "You", "They match. Next, your new backup, through the app's Back up flow."),
            ("5-signers/nina-backup", "Nina", "She has to save hers too. Nobody can approve before."),
            ("5-signers/change-step-approve", "You", "Now Approve is live, with the date."),
            ("5-signers/change-scheduled", "You", "Maya approved too. The move waits."),
            ("5-signers/home-change-waiting", "You", "Home until it moves. No payments, and the row says why."),
            ("5-signers/receive-during", "You", "Receive, meanwhile."),
            ("5-signers/home-after-change", "You", "Moved."),
            ("5-signers/receive-new", "You", "Tap the notice. The new address and the warning about the old one."),
            ("5-signers/nina-home", "Nina", "Her Home. She is in."),
        ],
    ),
]

STATES = [
    (
        "A payment that doesn't get its approvals",
        [
            ("2-payment/pay-unapproved", "Your own approval didn't go through."),
            ("2-payment/pay-declined-by-me", "After you tap Decline you land here. A decline is a vote, so Cancel is offered."),
            ("2-payment/pay-declined", "Enough signers declined. The approval already given still works, and it says until when."),
            ("2-payment/pay-not-approved", "Approve-by passed. Proposing again replaces it, so only one can go out."),
            ("2-payment/pay-stopped", "You took your own proposal back."),
            ("2-payment/pay-expired", "Truly over."),
        ],
    ),
    (
        "When a wait ends badly",
        [
            ("1-home/home-ready", "The wait ended and no phone was on to send it."),
            ("2-payment/pay-ready", "Tap the card. Any signer sends it, before a stated time."),
            ("2-payment/pay-sending", "Sent to the network. It says Sent only when confirmed."),
            ("2-payment/pay-sent-anyway", "A cancel that lost."),
            ("2-payment/pay-cancelled-no-name", "Its cancel confirmed, and no signer's Zafe asked."),
            ("2-payment/pay-money-gone", "Its money was spent by something Zafe doesn't know. Never called cancelled."),
        ],
    ),
    (
        "This phone won't approve it",
        [
            ("2-payment/request-refused-again", "Another payment took its place."),
            ("2-payment/request-refused-time", "The server's time can't be trusted now."),
            ("2-payment/request-refused-mismatch", "What would be signed isn't what is shown."),
            ("2-payment/request-more-needed", "A 3 of 5 vault. Yours isn't the last approval, so the button is plain Approve."),
            ("2-payment/request-within", "Within the limit and yours is the last. Approve and send."),
        ],
    ),
    (
        "Two payments, one can go out",
        [
            ("2-payment/review-pair", "Together they would pass the limit. The sum is shown."),
            ("2-payment/review-same-money", "Or both would spend the same money."),
            ("2-payment/pay-pair", "The page of one of them."),
            ("2-payment/pay-pair-lost", "Afterwards, on the one that lost."),
            ("2-payment/compose-held", "Not enough free, and which payment holds it."),
            ("1-home/home-both", "Something to do and something in motion."),
            ("1-home/home-server-behind", "The server is behind, so dates say about."),
        ],
    ),
    (
        "Policy, the other cases",
        [
            ("3-policy/settings-off", "Off."),
            ("3-policy/policy-off", "Tap the row. What it would do."),
            ("3-policy/policy-set", "Set a policy."),
            ("3-policy/policy-change-stricter", "A stricter change applies when approved."),
            ("3-policy/policy-ask-stricter", "The approver's view of it."),
            ("3-policy/policy-ask-off", "Turning it off waits too."),
            ("3-policy/policy-on-3of4", "With 3 of 4 a cancel is weaker, and the screen says so."),
        ],
    ),
    (
        "Signers, the other sides and cases",
        [
            ("5-signers/home-change-ask", "Another signer proposed the change."),
            ("5-signers/change-ask", "Tap Review. The same three steps."),
            ("5-signers/change-ask-last", "Yours is the last approval."),
            ("5-signers/change-words-confirm", "They don't match asks first."),
            ("5-signers/change-words-differ", "Then says what to do."),
            ("5-signers/nina-ready", "Nina, ready and waiting."),
            ("5-signers/leaver-home", "The signer being replaced. On his phone you are Alex."),
            ("5-signers/leaver-page", "He can't stop it alone, and the page says what it takes."),
            ("5-signers/leaver-after", "After the move."),
            ("5-signers/add", "Add a signer."),
            ("5-signers/remove", "Remove one."),
            ("5-signers/change-ask-remove", "Its request. No words to compare."),
            ("5-signers/change-ask-no-policy", "A vault with no policy moves at once."),
            ("5-signers/signers-after", "Afterwards, everyone has a backup, because the move needed it."),
            ("5-signers/home-late-money", "Money arrived at the old address and can be moved."),
            ("5-signers/home-late-stuck", "It arrived and this vault's signers can't move it."),
        ],
    ),
]

CHECKS = [
    "1-home_home-waiting",
    "1-home_home-asked",
    "2-payment_request-waits",
    "2-payment_pay-waiting",
    "2-payment_pay-cancel-confirm",
    "3-policy_policy-ask-looser",
    "5-signers_change-ask",
    "5-signers_change-step-approve",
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
        assert (ROOT / f"checks/{name}_360_2x_dark.jpg").exists(), name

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
        f'<figure class="small"><img loading="lazy" src="checks/{name}_360_2x_dark.jpg" alt="{name} at 360 by 640, text 2.0"></figure>'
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
:root { color-scheme: dark; --bg:#0b0e0e; --card:#141919; --line:#263030; --text:#e9efee; --dim:#9aa8a6; --teal:#4fdcd0; }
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
nav { position: sticky; top: 0; z-index: 2; background: rgba(11,14,14,.92); backdrop-filter: blur(8px); border-bottom: 1px solid var(--line); margin-top: 32px; }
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
<p class="lede">Zafe is a phone wallet a group holds together. A vault needs k of its n signers to approve a payment. This page is the proposed design for three things the new vault type adds. Every phone below is rendered from the app's own Flutter widgets. Nothing is drawn by hand.</p>
<div class="grid">
<div class="box"><h4>What is new in the product</h4><p>A vault can set a spending policy. Past a limit, a payment goes out 2, 4 or 8 days after it is proposed. While it waits, any one signer can ask to cancel it. Changing signers moves the money to a new address.</p></div>
<div class="box"><h4>What the design has to do</h4><p>A wait nobody notices protects nothing. So every signer always sees what is about to happen to the money, on which date, and what they can do about it. Vaults that leave the policy off see almost none of this.</p></div>
<div class="box"><h4>How to read this page</h4><p>Six journeys, in order. Each step says whose phone it is and what was tapped. Then the other states, motion, small phones, notifications and what is open. The switch on the right changes the theme. Click a phone for full size.</p></div>
</div>
</header>
<nav><div><div class="links">{{nav}}<a href="#states">Other states</a><a href="#motion">Motion</a><a href="#small">Small phones</a><a href="#notify">Notifications</a><a href="#why">Decisions</a><a href="#open">Open</a></div><button id="theme" type="button">Light theme</button></div></nav>

<section>
<h2>The one pattern</h2>
<p>A payment, a policy change and a signer change are the same kind of thing. Someone asks, signers approve, sometimes it waits, then it happens. Each has one page, built the same way.</p>
<table>
<tr><th>Part</th><th>What it holds</th></tr>
<tr><td>What</td><td>The amount, or the change in words.</td></tr>
<tr><td>Next</td><td>One line with a ring that fills as the wait passes. What happens next and the date. It says "would" until approvals decide it, and it never says a payment is stopped before the network has confirmed that.</td></tr>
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

{{journeys}}", journeys)
    page = page.replace("{{states}}", states).replace("{{checks}}", checks)
    (ROOT / "index.html").write_text(page)


TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Zafe vaults: payments that wait, a spending policy, changing signers</title>
<style>
:root { color-scheme: dark; --bg:#0b0e0e; --card:#141919; --line:#263030; --text:#e9efee; --dim:#9aa8a6; --teal:#4fdcd0; }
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
nav { position: sticky; top: 0; z-index: 2; background: rgba(11,14,14,.92); backdrop-filter: blur(8px); border-bottom: 1px solid var(--line); margin-top: 32px; }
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
<p class="lede">Zafe is a phone wallet a group holds together. A vault needs k of its n signers to approve a payment. This page is the proposed design for three things the new vault type adds. Every phone below is rendered from the app's own Flutter widgets. Nothing is drawn by hand.</p>
<div class="grid">
<div class="box"><h4>What is new in the product</h4><p>A vault can set a spending policy. Past a limit, a payment goes out 2, 4 or 8 days after it is proposed. While it waits, any one signer can ask to cancel it. Changing signers moves the money to a new address.</p></div>
<div class="box"><h4>What the design has to do</h4><p>A wait nobody notices protects nothing. So every signer always sees what is about to happen to the money, on which date, and what they can do about it. Vaults that leave the policy off see almost none of this.</p></div>
<div class="box"><h4>How to read this page</h4><p>Six journeys, in order. Each step says whose phone it is and what was tapped. Then the other states, motion, small phones, notifications and what is open. The switch on the right changes the theme. Click a phone for full size.</p></div>
</div>
</header>
<nav><div><div class="links">{{nav}}<a href="#states">Other states</a><a href="#motion">Motion</a><a href="#small">Small phones</a><a href="#notify">Notifications</a><a href="#why">Decisions</a><a href="#open">Open</a></div><button id="theme" type="button">Light theme</button></div></nav>

<section>
<h2>The one pattern</h2>
<p>A payment, a policy change and a signer change are the same kind of thing. Someone asks, signers approve, sometimes it waits, then it happens. Each has one page, built the same way.</p>
<table>
<tr><th>Part</th><th>What it holds</th></tr>
<tr><td>What</td><td>The amount and payee, or the change in words ("Limit 200 ZEC", "Nina replaces Ravi").</td></tr>
<tr><td>Next</td><td>One outlined strip with a clock. What happens next and the date. It says "would" until approvals decide it.</td></tr>
<tr><td>Who</td><td>The app's existing timeline of who proposed and who approved.</td></tr>
<tr><td>Actions</td><td>At most one filled button. Cancel is never the filled one.</td></tr>
</table>
<p>Home is the list of these. It answers three questions from the top down. What do we have, what needs me, what is in motion.</p>
<pre>Notification ─────────────────────────────┐
                                          ▼
Home ─ Needs you card ─────────► Request (payment, policy change, signer change)
  │                                │ Approve ► back to Home, the card leaves, a row appears in In progress
  │                                │ Decline ► back to Home
  ├─ In progress row ──────────► the page of that payment or change
  │                                └ Cancel payment ► confirm ► unlock ► Cancelling ► Cancelled
  ├─ notice ───────────────────► what it names (a cancelled payment, the new address)
  ├─ New payment ► recipient ► amount ► review ► the payment's page
  └─ tabs  Activity │ Signers │ Settings
                       │         └ Spending policy ► Change ► the change's page
                       └ a signer ► Rename, Replace, Remove ► plan ► invite ► the change's page</pre>
</section>

{{journeys}}

<section id="states">
<h2>Other states</h2>
<p>The same pages in the states people meet less often. Each caption says how you get there.</p>
{{states}}
</section>

<section id="motion">
<h2>How it moves</h2>
<p>Recorded frame by frame from the real widgets. After approving, the card on Home becomes the In progress row in place while the balance card grows by one line. The number doesn't move. After the cancel confirm closes, the page changes to Cancelling. The switch between screens is the platform's own and is shortened here, and the unlock isn't shown.</p>
<div class="motion">
<figure><img src="motion/approve.gif" alt="Approving a payment that waits, then Home"><figcaption>Approve, then Home.</figcaption></figure>
<figure><img src="motion/cancel.gif" alt="Cancelling a waiting payment"><figcaption>Cancel.</figcaption></figure>
</div>
<table>
<tr><th>Moment</th><th>What moves</th><th>Feedback</th></tr>
<tr><td>Approve</td><td>Spinner, then "Approved", held 650 ms, then back. The app's own button.</td><td>The app's existing approve tap and sound, when the label turns</td></tr>
<tr><td>Home after an approval that starts a wait</td><td>The card's buttons fade (120 ms), the card becomes the row (250 ms), the balance card grows by one line</td><td>None. No finger caused it</td></tr>
<tr><td>The ring</td><td>Redrawn when the screen opens and once a minute. It never animates</td><td>None</td></tr>
<tr><td>The amount passes the limit</td><td>The wait pill and the space under it open together, 180 ms</td><td>None beyond the key's own tick</td></tr>
<tr><td>Cancel payment</td><td>Confirm closes first (120 ms), then title and next line cross-fade (180 ms). When the cancel confirms with the page open, the strike draws across the amount once</td><td>Nothing on the confirm tap. One light tap when the cancel is sent. The app's error signal if it loses</td></tr>
<tr><td>Reduced motion</td><td>Cross-fades stay, sizes change at once</td><td>Unchanged</td></tr>
</table>
</section>

<section id="small">
<h2>Small phones, large text</h2>
<p>Every screen was rendered at 360 by 640 with text at 1.0 and 2.0 with no overflow. At 2.0 the buttons of a request come after the content, so the payee and the terms are on screen before Approve is. Titles, the balance line and notices wrap. The date and the payee are never cut. These need four small changes to widgets the whole app uses, listed in DESIGN.md.</p>
<div class="strip">{{checks}}</div>
</section>

<section id="notify">
<h2>Notifications</h2>
<p>System UI, so not drawn. On a locked phone they show no amount, payee, name or vault. The full line shows after unlock. A phone that is off hears nothing until it is on, which is why Home repeats all of it.</p>
<table>
<tr><th>When</th><th>Locked</th><th>Unlocked</th></tr>
<tr><td>A payment is proposed</td><td>Zafe: a payment needs you</td><td>Grants: Maya asks to send 80 ZEC to u1k3v8m .... f6d8s0a. It would wait until Thu, Dec 24.</td></tr>
<tr><td>It is approved and waits</td><td>Zafe: a payment goes out Thu, Dec 24. Any signer can cancel it.</td><td>Grants: 80 ZEC to u1k3v8m .... f6d8s0a goes out Thu, Dec 24.</td></tr>
<tr><td>The day before, for longer waits</td><td>Zafe: a payment goes out tomorrow</td><td>Grants: 80 ZEC to u1k3v8m .... f6d8s0a goes out tomorrow.</td></tr>
<tr><td>Ready to send</td><td>Zafe: a payment is ready to send</td><td>Grants: send 80 ZEC before Sat, Dec 26, 10:00.</td></tr>
<tr><td>A cancel was asked, or confirmed</td><td>Zafe: a payment was cancelled</td><td>Grants: Ravi cancelled 80 ZEC to u1k3v8m .... f6d8s0a.</td></tr>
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
<div class="box"><h4>Decline is a vote, Cancel is a stop</h4><p>After Decline you land on the payment's page, which says who can still approve and offers Cancel. A cancel on the request itself was rejected. Before the approvals are in, it would promise more than it does.</p></div>
<div class="box"><h4>No word is ahead of the network</h4><p>Stopped, Cancelling, Cancelled, Not approved, Expired, Sending and Sent are different states. "It can't go out" appears only when that is true.</p></div>
</div>
<p>Three reviewers read the first version cold. Their findings and what was done with each are in <code>review/</code>. Sources for the earlier research are in <code>RESEARCH.md</code>. Several help centres refused automated reading, and that file says which claims rest on a search summary.</p>
</section>

<section id="open">
<h2>What this page does not show, and what is open</h2>
<ul>
<li><b>Not built.</b> These are prototypes on real widgets, not the app. Screens with new rows are copies of the shipped layout. Home, the hero card and the page frame show changes proposed to shared widgets.</li>
<li><b>Shown as text only.</b> Notifications, the backup step itself (the app's existing flow), and the reworded "How it's protected".</li>
<li><b>The cancel is not a guarantee.</b> It needs enough signers' apps to add their part and the network to confirm it in time. The screens say what it is waiting for, and "Sent anyway" when it loses.</li>
<li><b>One signer can cancel every waiting payment.</b> The remedy is removing them, which takes k approvals and moves the money. Said once, in "How it's enforced".</li>
<li><b>Open.</b> Whether a declined vote can be changed. Whether money can be received at the new address during the wait. What a waiting payment does when a signer change is approved over it. Whether "around 10:00" is honest over an 8-day wait.</li>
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
