#!/usr/bin/env python3
import json
import socket
import ssl
import sys
import threading
import time
from pathlib import Path


UNKNOWN_VERSION = 426


def connect(port, name):
    context = ssl.create_default_context()
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    raw = socket.create_connection(("127.0.0.1", port), timeout=20)
    return context.wrap_socket(raw, server_hostname=name)


def response(sock):
    data = b""
    while b"\r\n\r\n" not in data:
        got = sock.recv(4096)
        if not got:
            raise ConnectionError("closed")
        data += got
    head, body = data.split(b"\r\n\r\n", 1)
    fields = dict(
        line.lower().split(b": ", 1) for line in head.split(b"\r\n")[1:] if b": " in line
    )
    while len(body) < int(fields.get(b"content-length", b"0")):
        body += sock.recv(4096)
    return int(head.split()[1]), body, fields.get(b"connection") == b"close"


def main():
    port, name, stop, out = int(sys.argv[1]), sys.argv[2], Path(sys.argv[3]), Path(sys.argv[4])
    seen = {"requests": 0, "failed": 0, "idle_closed": 0, "held": 0, "held_failed": 0, "held_answers": [], "slowest_ms": 0}
    ask = f"GET /health HTTP/1.1\r\nHost: {name}\r\n\r\n".encode()
    slow = f"POST /v1/wait HTTP/1.1\r\nHost: {name}\r\nContent-Length: 20\r\n\r\n".encode()

    def healthy(sock):
        sock.sendall(ask)
        status, body, closing = response(sock)
        return status == 200 and body == b"ok", closing

    def keep_asking():
        sock = None
        while not stop.exists():
            started = time.monotonic()
            good, closing = False, True
            try:
                if sock is not None:
                    try:
                        good, closing = healthy(sock)
                    except OSError:
                        seen["idle_closed"] += 1
                        sock = None
                if sock is None:
                    sock = connect(port, name)
                    good, closing = healthy(sock)
            except OSError:
                good, closing = False, True
            if closing:
                sock = None
            seen["requests"] += 1
            seen["failed"] += not good
            took = int((time.monotonic() - started) * 1000)
            seen["slowest_ms"] = max(seen["slowest_ms"], took)
            time.sleep(0.05)

    def keep_holding():
        while not stop.exists():
            seen["held"] += 1
            try:
                sock = connect(port, name)
                sock.sendall(slow + b"0" * 10)
                time.sleep(20)
                sock.sendall(b"0" * 10)
                status = response(sock)[0]
                seen["held_answers"].append(status)
                seen["held_failed"] += status != UNKNOWN_VERSION
            except OSError:
                seen["held_failed"] += 1

    threads = [threading.Thread(target=t) for t in (keep_asking, keep_holding)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    out.write_text(json.dumps(seen))


if __name__ == "__main__":
    main()
