import html
import pathlib

ROOT = pathlib.Path(__file__).parent

JOURNEYS = [
    (
        "propose",
        "1. You propose a payment that has to wait",
        "Grants is a 2 of 3 vault. You, Maya and Ravi sign. Its policy lets up to 50 ZEC in 7 days go out when 2 approve. Anything past that waits a day. Every screen on this page is your phone unless a step says otherwise.",
        [
            ("1-home/home-idle", "You", "Home. New payment."),
            ("2-payment/compose-waits", "You", "You type 80. The wait shows as the amount passes the limit."),
            ("2-payment/review-waits", "You", "Review gives the date before you commit. The button says what it does."),
            ("2-payment/pay-collecting", "You", "You land on the payment's page. One strip says what is next and by when."),
            ("1-home/home-collecting", "You", "Back on Home it sits under In progress until someone approves."),
        ],
    ),
    (
        "approve",
        "2. Maya proposes one and you approve it",
        "The same payment from the other side. Maya asked for 80 ZEC.",
        [
            ("1-home/home-asked", "You", "A notification brings you to Home. The card carries the wait."),
            ("2-payment/request-waits", "You", "Tap the card. The same two buttons as every request."),
            ("1-home/home-waiting", "You", "Approved. Every signer's Home now shows it under In progress, with what is held."),
            ("2-payment/pay-waiting", "You", "Tap the row. It goes out Thursday unless a signer cancels it."),
            ("1-home/activity", "You", "Activity has the same split. What is in motion, then what happened."),
        ],
    ),
    (
        "cancel",
        "3. One signer stops it",
        "Any one signer can cancel a waiting payment, alone and at once. On Wednesday you learn the payee's address was wrong.",
        [
            ("2-payment/pay-waiting", "You", "Home, In progress, the row. Cancel is here and is never the filled button."),
            ("2-payment/pay-cancel-confirm", "You", "One confirm. It names the payment, who will see it, and the way back."),
            ("2-payment/pay-cancelling", "You", "After your unlock. The cancel has to confirm on the network."),
            ("2-payment/pay-cancelled-by-me", "You", "Done. Nothing left the vault."),
            ("1-home/home-cancelled-mine", "Other side", "When Ravi cancels a payment you proposed, your Home says so by name."),
            ("2-payment/pay-cancelled-by-other", "Other side", "Its page. One line says why Ravi could, and what the others can do if it keeps happening."),
        ],
    ),
    (
        "policy",
        "4. Seeing and changing the policy",
        "The policy is off by default. A vault that never turns it on gets one row in Settings and one switch in Create, nothing else.",
        [
            ("3-policy/settings-on", "You", "Settings, in the vault's group."),
            ("3-policy/policy-on", "You", "The rule as two cases, how much counts so far, and how it is enforced."),
            ("3-policy/policy-enforced", "You", "What the network holds and what only the apps hold."),
            ("3-policy/policy-change-looser", "You", "Change. A looser policy can't apply at once, and the screen says when it would."),
            ("3-policy/policy-pending", "You", "Proposed. The current rule stays on screen."),
            ("3-policy/home-policy-ask", "Other side", "When Maya proposes a change, it arrives like a payment."),
            ("3-policy/policy-ask-looser", "Other side", "The new value is the hero. Approve or decline."),
            ("3-policy/policy-scheduled", "You", "Approved by two. The current rule holds until the date."),
        ],
    ),
    (
        "create",
        "5. A new vault",
        "Creating and joining keep today's flow. The policy can be set here, and whoever joins sees it before they agree.",
        [
            ("4-setup/create-off", "You", "New vault. One switch more than today."),
            ("4-setup/create-on", "You", "On, it opens the same three controls and the rule in words."),
            ("4-setup/join", "Invited signer", "The invite shows what they are joining. The safety words that follow cover it."),
            ("5-signers/receive", "You", "Receive says the balance is public. The vault's address is a transparent one."),
        ],
    ),
    (
        "signers",
        "6. Replacing a signer",
        "Ravi lost his phone and has no backup. Changing signers gives the vault a new address and moves all the money, so it is the heaviest thing a vault does.",
        [
            ("5-signers/signers", "You", "Signers tab."),
            ("5-signers/signer-menu", "You", "Tap Ravi."),
            ("5-signers/replace", "You", "Who joins, how many approve, and what will happen, before anything is proposed."),
            ("5-signers/invite", "You", "An invite for Nina alone."),
            ("5-signers/change-proposed", "You", "Nothing can be approved until she has joined."),
            ("5-signers/nina-join", "Nina", "Her phone. She sees whom she replaces and the rule."),
            ("5-signers/nina-waiting", "Nina", "Her words, and what she is waiting for."),
            ("5-signers/change-ask-proposer", "You", "She joined. Now you can approve. Who leaves, who joins, how much moves and when."),
            ("5-signers/change-words", "You", "Approve starts here. Words with Nina, then your new backup, then it signs."),
            ("5-signers/change-scheduled", "You", "Maya approved too. The move waits like a payment past the limit."),
            ("5-signers/home-change-waiting", "You", "Until it moves the vault can't pay, and Home says why."),
            ("5-signers/home-after-change", "You", "Moved."),
            ("5-signers/receive-new", "You", "The new address, and a plain warning about the old one."),
            ("5-signers/signers-after", "You", "Signers shows who has saved the new backup."),
        ],
    ),
]

STATES = [
    (
        "When a wait ends badly",
        [
            ("2-payment/pay-not-approved", "Nobody gave the second approval within a day."),
            ("1-home/home-ready", "The wait ended and no phone was on to send it."),
            ("2-payment/pay-ready", "Any signer sends it, for two more days."),
            ("2-payment/pay-sent-anyway", "A cancel that lost. The app says the money left, as a warning."),
            ("2-payment/pay-cancelled-no-name", "Cancelled, and no signer asked for it in Zafe."),
        ],
    ),
    (
        "Two payments, one can go out",
        [
            ("2-payment/review-pair", "Together they would pass the limit."),
            ("2-payment/review-same-coin", "Or they need the same coin. A vault funded once has one coin."),
            ("2-payment/pay-pair", "The page of one of them."),
            ("2-payment/request-blocked", "The other was approved first."),
            ("2-payment/pay-pair-lost", "Afterwards, on the one that lost."),
            ("2-payment/compose-held", "Not enough free because a waiting payment holds it."),
        ],
    ),
    (
        "Other roles on the same payment",
        [
            ("2-payment/pay-declined-by-me", "You declined. A decline is a vote, so Cancel stays."),
            ("2-payment/request-within", "A payment within the limit. Nothing new."),
            ("2-payment/review-within", "Its review. Only the button's words changed."),
            ("2-payment/compose-within", "Its amount step, as shipped."),
            ("1-home/home-both", "Something to do and something in motion."),
        ],
    ),
    (
        "Policy, the other cases",
        [
            ("3-policy/settings-off", "Off."),
            ("3-policy/policy-off", "What it would do."),
            ("3-policy/policy-set", "Setting it."),
            ("3-policy/policy-change-stricter", "A stricter change applies when approved."),
            ("3-policy/policy-ask-stricter", "The approver's view of it."),
            ("3-policy/policy-ask-off", "Turning it off waits too."),
            ("3-policy/policy-on-2of2", "With 2 of 2 the cancel is weaker, and the screen says so."),
        ],
    ),
    (
        "Signers, the other cases",
        [
            ("5-signers/home-change-ask", "Another signer proposed the change."),
            ("5-signers/change-ask", "Its request, on your phone."),
            ("5-signers/change-words-differ", "The words didn't match."),
            ("5-signers/add", "Add a signer."),
            ("5-signers/remove", "Remove one. 2 of 2 gets the warning the app already has."),
            ("5-signers/change-ask-remove", "Its request."),
            ("5-signers/change-ask-no-policy", "A vault with no policy moves at once."),
            ("5-signers/home-late-money", "Money arrived at the old address and can be moved."),
            ("5-signers/home-late-stuck", "It arrived and can't be moved by this vault's signers."),
        ],
    ),
]

CHECKS = [
    "1-home_home-both",
    "2-payment_request-waits",
    "2-payment_pay-waiting",
    "2-payment_review-waits",
    "3-policy_policy-on",
    "3-policy_policy-change-looser",
    "5-signers_change-ask",
    "5-signers_replace",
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
<div class="box"><h4>What is new in the product</h4><p>A vault can set a spending policy. Past a limit, a payment waits 1, 3 or 7 days after it is approved. While it waits, any one signer can cancel it alone. Changing signers moves the money to a new address.</p></div>
<div class="box"><h4>What the design has to do</h4><p>A wait nobody notices protects nothing. So every signer always sees what is about to happen to the money, on which date, and what they can do about it. Vaults that leave the policy off see almost none of this.</p></div>
<div class="box"><h4>How to read this page</h4><p>Six journeys, in order. Each step says whose phone it is. Then the edge cases, how it moves, small phones with large text, and what is still open. The switch on the right changes the theme. Click a phone for full size.</p></div>
</div>
</header>
<nav><div><div class="links">{{nav}}<a href="#states">Edge cases</a><a href="#motion">Motion</a><a href="#small">Small phones</a><a href="#why">Why this shape</a><a href="#open">Open</a></div><button id="theme" type="button">Light theme</button></div></nav>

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
<h2>Edge cases</h2>
<p>The same page, in the states people meet less often. These are where a design like this usually has holes.</p>
{{states}}
</section>

<section id="motion">
<h2>How it moves</h2>
<p>Recorded frame by frame from the real widgets. The approve button and the confirm are the app's own. New here is Home's reaction, where the card leaves Needs you and a row opens under In progress with the balance line. The page change between screens is the platform's own and is shortened here.</p>
<div class="motion">
<figure><img src="motion/approve.gif" alt="Approving a payment that waits, then Home"><figcaption>Approve, then Home. A medium haptic when the button turns to Approved.</figcaption></figure>
<figure><img src="motion/cancel.gif" alt="Cancelling a waiting payment"><figcaption>Cancel. One confirm, a heavy haptic on confirming, then Cancelling.</figcaption></figure>
</div>
<table>
<tr><th>Moment</th><th>What moves</th><th>Haptic</th></tr>
<tr><td>The amount passes the limit</td><td>The wait pill fades and grows in under the amount, 180 ms. It leaves the same way.</td><td>One selection click as it appears</td></tr>
<tr><td>Approve</td><td>Spinner, then "Approved", held 650 ms, then back</td><td>Medium, once</td></tr>
<tr><td>Home after approving</td><td>Card collapses, In progress opens, 250 ms</td><td>None</td></tr>
<tr><td>Cancel payment</td><td>Confirm rises. Afterwards the strip cross-fades to Cancelling.</td><td>Heavy, once, on confirm</td></tr>
<tr><td>Editors</td><td>The rule in words updates under the controls as they change</td><td>Selection click per change</td></tr>
</table>
</section>

<section id="small">
<h2>Small phones, large text</h2>
<p>Every screen was rendered at 360 by 640 with text at 1.0 and at 2.0, in both themes, with no overflow. At 2.0 content scrolls under the pinned button, as it does in the app today. Three things cut off at 2.0 and all three are in widgets the app already ships: long screen titles, the balance card's second line, and a signer's short key.</p>
<div class="strip">{{checks}}</div>
</section>

<section id="why">
<h2>Why this shape</h2>
<div class="grid">
<div class="box"><h4>Chosen. Home is the queue</h4><p>What needs me, then what is in motion, then what happened. The waiting payment sits where everyone lands, with its date, and the date is also in the balance card so it stays in the first screenful on a small phone.</p></div>
<div class="box"><h4>Rejected. A queue tab</h4><p>Safe's model. One tap further from where people land, and on a small phone it showed "2 in the queue" with no date. Compared as real renders in <code>lowfi/home-C-vs-B-360x640.jpg</code>.</p></div>
<div class="box"><h4>Rejected. Three separate features</h4><p>The earlier drafts. Each feature had its own request screen, the waiting payment was a row in Activity, and no screen said how you got to the next.</p></div>
<div class="box"><h4>Rejected. A calendar, a chat thread, no policy screen</h4><p>A calendar is too much for one event a month. A thread changes what the app is. Hiding the policy screen leaves nowhere to read the rule. Each left something behind: the dated strip, the name of who cancelled, and saying the rule wherever it bites.</p></div>
</div>
<h3>What research changed</h3>
<ul>
<li>Coinbase's vault (read as a search summary, its help page refuses automated readers) names two phases, approval and then the wait. The earlier draft folded them into "2 days after it's proposed". Here they are "Approve by" and "Goes out".</li>
<li>Safe's recovery has a review window and sends no notification at all. Bitkey's help, also via a search summary, describes notices on every channel during its delay and what to do in both cases. So everyone is told when a wait starts, and the message says how to stop it.</li>
<li>On Safe, "spending limit" means an allowance one person spends alone. Ours never removes an approval. So the screen is "Spending policy" and the rule always contains the word "wait".</li>
<li>Casa and the Bitcoin Design Guide start a key replacement from the key, back up before moving, and tell you what to update afterwards. So Replace starts on the signer's row.</li>
<li>ICANN's domain transfer has a dated window, goes through by default and one party can stop it. That is our rule, and its wording became "Goes out Thursday unless a signer cancels it".</li>
</ul>
<p>Sources and what each one showed are in <code>RESEARCH.md</code>. Several help centres refused automated reading, and that file says which claims rest on a search summary.</p>
</section>

<section id="open">
<h2>What this page does not show, and what is open</h2>
<ul>
<li><b>Not built.</b> These are prototypes on real widgets, not the app. Home is composed from its real parts because the real screen can't run without the network. The amount and review screens are copies of the shipped layout with the new line added.</li>
<li><b>Shown as text only.</b> Notifications (they are system UI), the backup step inside a signer change (the app's existing Back up flow), and the reworded "How it's protected" point about the public balance.</li>
<li><b>The cancel is not a guarantee.</b> Signers who approved with other software can hold back their part of it. The design says so in "How it's enforced" and on 2 of 2 vaults, and shows "Sent anyway" when it happens.</li>
<li><b>One signer can cancel every waiting payment.</b> The only remedy is removing them, which takes k approvals and moves the money. The design states this in one line where it bites. It does not make it lighter.</li>
<li><b>Open.</b> Whether a signer change can be taken back by its proposer. Whether an unapproved policy change lapses. Who can move money that arrives at the old address once few old signers remain. Whether "around 10:00" is honest over a 7-day wait.</li>
<li><b>Not checked.</b> A real device, screen readers, right-to-left languages, the desktop app.</li>
</ul>
<p>The full specification, with every screen's copy, how it is reached and what the app's code needs, is in <code>DESIGN.md</code>. The audit of the shipped app and the earlier drafts is in <code>AUDIT.md</code>.</p>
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
