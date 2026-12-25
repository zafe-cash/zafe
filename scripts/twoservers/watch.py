#!/usr/bin/env python3
import json
import socket
import ssl
import sys
import threading
import time
from pathlib import Path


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
    seen = {"requests": 0, "failed": 0, "connections": 0, "slowest_ms": 0}
    ask = f"GET /health HTTP/1.1\r\nHost: {name}\r\n\r\n".encode()

    held = connect(port, name)
    held.sendall(
        f"POST /v1/wait HTTP/1.1\r\nHost: {name}\r\nContent-Length: 20\r\n\r\n".encode() + b"0" * 10
    )

    def keep_asking():
        sock = None
        while not stop.exists():
            started = time.monotonic()
            try:
                if sock is None:
                    sock = connect(port, name)
                    seen["connections"] += 1
                sock.sendall(ask)
                status, body, closing = response(sock)
                if status != 200 or body != b"ok":
                    seen["failed"] += 1
                if closing:
                    sock = None
            except OSError:
                seen["failed"] += 1
                sock = None
            seen["requests"] += 1
            took = int((time.monotonic() - started) * 1000)
            seen["slowest_ms"] = max(seen["slowest_ms"], took)
            time.sleep(0.05)

    asking = threading.Thread(target=keep_asking)
    asking.start()
    started = time.monotonic()
    asking.join()
    held.settimeout(20)
    try:
        held.sendall(b"0" * 10)
        seen["held_request"] = response(held)[0]
    except OSError as e:
        seen["held_request"] = str(e)
    seen["held_seconds"] = round(time.monotonic() - started)
    out.write_text(json.dumps(seen))


if __name__ == "__main__":
    main()
