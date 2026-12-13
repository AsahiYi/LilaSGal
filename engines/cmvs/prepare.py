#!/usr/bin/env python3
"""[Codex 2026-12-14] Apply reversible build patches to a fresh git archive only."""
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
if (root / ".git").exists():
    raise SystemExit("use an exported tree, never patch the checkout")

def patch(path, old, new):
    file = root / path
    data = file.read_text()
    if data.count(old) != 1:
        raise SystemExit(f"unexpected upstream layout in {path}: {old!r}")
    file.write_text(data.replace(old, new))

# Keep the installed startup bytecode, including the v1.03 update.cpz mounts.
amatsu = "crates/cmvs-patch/src/amatsutsumi.rs"
original = r's.bytes == b"\x83A\x83}\x83c\x83c\x83~"'
patch(amatsu, original, original + " || " + original[:-1] + '[ver.1.03]"')
