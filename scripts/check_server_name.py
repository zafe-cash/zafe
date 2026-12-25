#!/usr/bin/env python3
import json
import os
import re
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "app/lib/src/core/config"


def server_url(network):
    name = (ROOT / "infra/relay/bonsai/name.txt").read_text().strip()
    if name.endswith(".invalid"):
        sys.exit("infra/relay/bonsai/name.txt has no name yet (docs/two-servers.md)")
    return f"https://{name}" if network == "main" else f"https://testnet.{name}"


def app_urls(network):
    if network == "main":
        text = (CONFIG / "network_config.dart").read_text()
        return re.findall(r"kMainnetRelayUrl\s*=\s*'([^']+)'", text)
    text = (CONFIG / "relay_presets.dart").read_text()
    block = re.search(r"kTestnetRelayPresets = \[(.*?)\];", text, re.S)
    urls = re.findall(r"url: '([^']+)'", block.group(1)) if block else []
    build = os.environ.get("ZAFE_RELAY_URL")
    return urls + ([build] if build else [])


def relay_api():
    text = (ROOT / "crates/zafe-proto/src/version.rs").read_text()
    return int(re.search(r"const RELAY_API: u16 = (\d+);", text).group(1))


def answered(url):
    with urllib.request.urlopen(f"{url}/v1/info", timeout=10) as r:
        return json.load(r)["versions"]["relay_api"]


def check_live(url, tries):
    want, last = relay_api(), None
    for left in range(tries, 0, -1):
        try:
            got = answered(url)
            if got == want:
                print(f"{url} answers relay API {got}")
                return
            last = f"answers relay API {got}, this commit speaks {want}"
        except (OSError, ValueError, KeyError) as e:
            last = str(e)
        if left > 1:
            time.sleep(10)
    sys.exit(f"{url}: {last}")


def main():
    args = sys.argv[1:]
    if len(args) != 2 or args[0] not in ("--live", "--release") or args[1] not in ("main", "test"):
        sys.exit("usage: check_server_name.py --live|--release main|test")
    mode, network = args
    url = server_url(network)
    if mode == "--release":
        found = app_urls(network)
        if not found or any(u != url for u in found):
            sys.exit(f"the app offers {', '.join(found) or 'no server'}, not {url} (app/lib/src/core/config)")
    check_live(url, 30 if mode == "--live" else 2)


if __name__ == "__main__":
    main()
