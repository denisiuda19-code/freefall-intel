#!/usr/bin/env python3
"""Check that every Mach-O file in Freefall.app runs on an Intel Mac with
macOS 13.4 or later: it has an x86_64 slice that needs macOS 13.4 or older.

    python3 scripts/ci/check_intel.py path/to/Freefall.app
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

MAX = (13, 4)
MAGICS = {b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"}


def is_macho(p: Path) -> bool:
    try:
        with p.open("rb") as f:
            return f.read(4) in MAGICS
    except OSError:
        return False


def version(s: str) -> tuple[int, ...]:
    return tuple(int(x) for x in s.split("."))


def main() -> int:
    app = Path(sys.argv[1])
    bad, n = [], 0
    for p in sorted(app.rglob("*")):
        if p.is_symlink() or not p.is_file() or not is_macho(p):
            continue
        n += 1
        archs = subprocess.run(["lipo", "-archs", str(p)], capture_output=True, text=True).stdout.split()
        if "x86_64" not in archs:
            bad.append(f"{p.relative_to(app)}: no x86_64 ({' '.join(archs) or 'unknown'})")
            continue
        out = subprocess.run(["otool", "-arch", "x86_64", "-l", str(p)], capture_output=True, text=True).stdout
        mins = re.findall(r"\bminos ([\d.]+)", out) + re.findall(
            r"cmd LC_VERSION_MIN_MACOSX\s+cmdsize \d+\s+version ([\d.]+)", out
        )
        for m in mins:
            if version(m)[:2] > MAX:
                bad.append(f"{p.relative_to(app)}: needs macOS {m}")
                break
    print(f"checked {n} Mach-O files")
    for b in bad:
        print("  " + b)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
