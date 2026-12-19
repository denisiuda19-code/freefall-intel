#!/usr/bin/env python3
"""Write scripts/brain-lock-intel.txt: the DMG brain's hash lock for Intel Macs
on macOS 13 or later (freefall-intel).

Same packages and versions as scripts/brain-lock.txt (the Apple silicon lock),
but each package keeps only the SHA-256 of files an Intel Mac on macOS 13 can
install with CPython 3.13: pure wheels, and x86_64 or universal2 wheels built
for macOS 13.0 or older. A wheel for macOS 14 and newer (numpy's Accelerate
build, for one) is left out, so the build machine (macOS 15) cannot pick a
wheel that would not load on the user's Mac. Packages in SOURCE_BUILDS have no
Intel wheel and keep their sdist hash only; the build compiles them.

    python3 scripts/intel_lock.py          rewrite the lock (needs pypi.org)
"""

from __future__ import annotations

import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "scripts" / "brain-lock.txt"
OUT = ROOT / "scripts" / "brain-lock-intel.txt"
SOURCE_BUILDS = {"cryptography"}
MAX_MACOS = (13, 0)
PY = (3, 13)


def pins(text: str) -> list[tuple[str, str]]:
    return re.findall(r"^([A-Za-z0-9_.\-]+)==([A-Za-z0-9_.+\-]+)", text, re.M)


def python_ok(tag: str, abi: str) -> bool:
    for t in tag.split("."):
        if t in ("py3", "py2.py3") or t.startswith("py3"):
            return True
        m = re.fullmatch(r"cp3(\d+)", t)
        if m and (int(m.group(1)) == PY[1] or (abi == "abi3" and int(m.group(1)) <= PY[1])):
            return True
    return False


def platform_ok(plat: str) -> bool:
    if plat == "any":
        return True
    for p in plat.split("."):
        m = re.fullmatch(r"macosx_(\d+)_(\d+)_(x86_64|universal2|intel)", p)
        if m and (int(m.group(1)), int(m.group(2))) <= MAX_MACOS:
            return True
    return False


def wheel_ok(filename: str) -> bool:
    parts = filename[:-4].split("-")
    if len(parts) < 5:
        return False
    py, abi, plat = parts[-3], parts[-2], parts[-1]
    if abi not in ("none", "abi3") and abi != f"cp3{PY[1]}":
        return False
    return python_ok(py, abi) and platform_ok(plat)


def main() -> int:
    out = []
    for name, version in pins(SRC.read_text(encoding="utf-8")):
        with urllib.request.urlopen(f"https://pypi.org/pypi/{name}/{version}/json", timeout=30) as r:
            files = json.load(r)["urls"]
        if name.lower() in SOURCE_BUILDS:
            keep = [f for f in files if f["packagetype"] == "sdist"]
        else:
            keep = [f for f in files if f["filename"].endswith(".whl") and wheel_ok(f["filename"])]
        if not keep:
            print(f"error: {name}=={version} has nothing an Intel Mac on macOS 13 can install", file=sys.stderr)
            return 1
        hashes = sorted({f["digests"]["sha256"] for f in keep})
        out.append(f"{name}=={version} \\\n" + " \\\n".join(f"    --hash=sha256:{h}" for h in hashes) + "\n")
        print(f"{name}=={version}: " + ", ".join(f["filename"] for f in keep))
    OUT.write_text("".join(out), encoding="utf-8")
    print(f"wrote {OUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
