import re
import shutil
import subprocess
import time
from pathlib import Path

from .device import ROOT, FlowError, Session

FLOWS = ("join_vault", "create_vault")


def _setup(s: Session):
    s.h.run("stop")
    s.h.run("start")
    s.app.fresh()
    s.app.on("/welcome")


def join_vault(s: Session):
    _setup(s)
    app, h = s.app, s.h
    app.tap("Join with an invite")
    app.on("/join")
    app.fill(h.invite())
    app.tap("Join vault")
    app.tap("Not now")
    h.run("join-all")
    h.run("seal")
    words = re.search(r"^safety words: (.+)$", h.run("words", timeout=600), re.M).group(1).split()
    shown = app.wait("Safety words", timeout=120)
    deadline = time.monotonic() + 120
    while not all(w in shown.label for w in words):
        if time.monotonic() > deadline:
            raise FlowError(f"the app's words aren't the CLI's {words}: {shown.label}")
        time.sleep(1)
        shown = app.wait("Safety words")


def _member(s: Session, who: str):
    shutil.rmtree(Path(s.h.env.get("ZAFE_HARNESS_DIR", Path.home() / ".cache/zafe-harness")) / who, ignore_errors=True)
    s.h.cli(who, "init")


def create_vault(s: Session):
    _setup(s)
    app, h = s.app, s.h
    for who in ("D", "E"):
        _member(s, who)
    app.tap("Create a vault")
    app.on("/create")
    app.fill("Payroll", 0)
    app.fill("Ana", 1)
    app.tap("Create vault")
    app.wait("Invite members", timeout=60)
    app.tap("Copy")
    invite = re.split("[#=]", app.clipboard())[-1].strip()
    for who in ("D", "E"):
        h.cli(who, "vault", "join", invite)
    waits = [subprocess.Popen(["bash", str(ROOT / "scripts/app-harness.sh"), "cli", who, "vault", "members", "--wait"],
                              cwd=ROOT, stdout=subprocess.PIPE, text=True) for who in ("D", "E")]
    outputs = [w.communicate(timeout=300)[0] for w in waits]
    words = {re.search(r"^safety words: (.+)$", o, re.M).group(1) for o in outputs}
    if len(words) != 1:
        raise FlowError(f"CLI members disagree on the safety words: {words}")
    phrase = words.pop()
    app.wait("Safety words", timeout=120)
    app.gone("Waiting for", timeout=120)
    shown = app.wait("Safety words")
    if not all(w in shown.label for w in phrase.split()):
        raise FlowError(f"the app's words aren't the CLI's {phrase}: {shown.label}")
