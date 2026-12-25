#!/usr/bin/env python3
import base64
import functools
import http.server
import json
import struct
import subprocess
import sys
import tempfile
import threading
import wave
from pathlib import Path

RUIDO = "0.2.3"
THEME = "glass"
RATE = 44_100
GAIN = 3.3
MOMENTS = {
    "pay_approve": ("success", "subtle"),
    "pay_ready": ("success", "normal"),
    "pay_sent": ("success", "strong"),
    "pay_received": ("notify", "normal"),
    "pay_failed": ("error", "normal"),
    "pay_warning": ("warning", "normal"),
}
OUT = Path(__file__).parent / "wav"
PAGE = """<!doctype html><title>render</title><script type="module">
import { renderToBuffer } from "./package/dist/index.js";
import * as themes from "./package/dist/themes.js";
window.render = async (cue, emphasis) => {
  const b = await renderToBuffer(cue, { theme: themes["%s"], emphasis, sampleRate: %d });
  const l = b.getChannelData(0), r = b.getChannelData(1);
  const mono = Float32Array.from(l, (v, i) => (v + r[i]) / 2);
  return btoa(Array.from(new Uint8Array(mono.buffer), (c) => String.fromCharCode(c)).join(""));
};
document.title = "ready";
</script>""" % (THEME, RATE)


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


def browser(*args):
    done = subprocess.run(
        ["agent-browser", "--session", "zafe-sounds", *args],
        capture_output=True, text=True, timeout=50, check=True,
    )
    return done.stdout


def samples(encoded):
    raw = base64.b64decode(json.loads(encoded))
    values = [v * GAIN for v in struct.unpack(f"<{len(raw) // 4}f", raw)]
    last = max(i for i, v in enumerate(values) if abs(v) > 0.001)
    values = values[: last + 1]
    fade = min(len(values), RATE // 50)
    for i in range(fade):
        values[-1 - i] *= i / fade
    return values


def write(name, values):
    peak = max(map(abs, values))
    if peak > 1:
        sys.exit(f"{name} clips at {peak:.2f}")
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(struct.pack(f"<{len(values)}h", *(round(v * 32767) for v in values)))
    print(f"{name}  {len(values) / RATE:.2f} s  peak {peak:.2f}")


def main():
    OUT.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["npm", "pack", "--silent", f"@anaarsonist/ruido@{RUIDO}"], cwd=tmp, check=True)
        subprocess.run(["tar", "xzf", next(Path(tmp).glob("*.tgz")).name], cwd=tmp, check=True)
        (Path(tmp) / "index.html").write_text(PAGE)
        handler = functools.partial(Quiet, directory=tmp)
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            browser("open", f"http://127.0.0.1:{server.server_port}/")
            for name, (cue, emphasis) in MOMENTS.items():
                write(name, samples(browser("eval", f"window.render('{cue}', '{emphasis}')")))
        finally:
            browser("close")
            server.shutdown()


main()
