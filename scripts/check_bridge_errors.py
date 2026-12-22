#!/usr/bin/env python3
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
GLUE = ROOT / "app/lib/src/rust/frb_generated.dart"
UNTYPED = re.compile(r"decodeErrorData: sse_decode_AnyhowException,\s*\),\s*constMeta: k(\w+)ConstMeta")


def main():
    text = GLUE.read_text()
    calls = UNTYPED.findall(text)
    if calls:
        print(f"{len(calls)} bridge calls lose the typed error; write Result<T, ZafeError> in the signature:")
        print("\n".join(sorted(calls)))
        return 1
    print("every bridge call keeps its typed error")
    return 0


if __name__ == "__main__":
    sys.exit(main())
