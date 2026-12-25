#!/usr/bin/env python3
import shutil
import sys
from pathlib import Path

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
for wav in sorted((Path(__file__).parent / "wav").glob("pay_*.wav")):
    shutil.copyfile(wav, out / wav.name)
