import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

FEED_FORMAT = 1
PLATFORMS = {"windows-x64", "linux-x64-appimage", "linux-x64-deb", "macos-arm64"}
VERSION = re.compile(r"^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$")


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def version(text: str) -> tuple[int, int, int]:
    m = VERSION.match(text)
    if not m:
        sys.exit(f"version {text!r} is not like 1.2.3")
    return tuple(int(p) for p in m.groups())


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--network", required=True, choices=["main", "test"])
    p.add_argument("--version", required=True)
    p.add_argument("--minimum", required=True)
    p.add_argument("--critical", required=True, choices=["true", "false"])
    p.add_argument("--sequence", required=True, type=int)
    p.add_argument("--expires", required=True, type=int)
    p.add_argument("--notes", required=True)
    p.add_argument("--base-url", required=True)
    p.add_argument("--file", action="append", default=[], metavar="PLATFORM=PATH")
    p.add_argument("--out", required=True)
    a = p.parse_args()
    if version(a.minimum) > version(a.version):
        sys.exit(f"minimum {a.minimum} is above version {a.version}")
    for url in (a.notes, a.base_url):
        if not url.startswith("https://") or any(c.isspace() for c in url):
            sys.exit(f"{url!r} is not a plain https:// URL")
    if a.sequence <= 0:
        sys.exit("sequence must be positive")
    if a.expires <= a.sequence:
        sys.exit("expires must come after the sequence")
    files = {}
    for spec in a.file:
        platform, _, path = spec.partition("=")
        if platform not in PLATFORMS:
            sys.exit(f"unknown platform {platform!r} (one of {sorted(PLATFORMS)})")
        if platform in files:
            sys.exit(f"{platform} given twice")
        f = Path(path)
        files[platform] = {
            "url": f"{a.base_url.rstrip('/')}/{f.name}",
            "sha256": sha256(f),
            "size": f.stat().st_size,
        }
    if not files:
        sys.exit("no --file given")
    feed = {
        "format": FEED_FORMAT,
        "network": a.network,
        "sequence": a.sequence,
        "expires": a.expires,
        "version": a.version,
        "minimum": a.minimum,
        "critical": a.critical == "true",
        "notes": a.notes,
        "files": files,
    }
    Path(a.out).write_text(json.dumps(feed, indent=2, sort_keys=True) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
