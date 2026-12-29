#!/usr/bin/env python3
"""Package a built bitstream with the metadata for the SD card: dist/<core id>/, and dist/padtest.md.

    tools/package.py [genesis]      # after synth/build_bitstream.py

Copy dist/<core id>/ to cores/ on the card. The folder name must be the core's id, or the firmware
doesn't list it. padtest.md is our own test program (sim/system/roms/make_padtest.py), no game.
"""
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SETTINGS_ADDR, RESET_ADDR = 0x2004, 0x2000


def fail(message: str) -> None:
    sys.exit(f"package: {message}")


def check(core: dict, files: dict, settings: dict) -> None:
    """The limits the firmware's parser has, and that no two settings share a bit."""
    meta = core["metadata"]
    for key in ("id", "name", "author"):
        if not 0 < len(meta[key]) <= 32:
            fail(f"{key} must have 1 to 32 characters")
    if any(len(f["label"]) > 16 or len(f.get("extensions", [])) > 4 for f in files["files"]):
        fail("a file has a label over 16 characters or more than 4 extensions")
    if len(settings["settings"]) > 16:
        fail("more than 16 settings")
    used = 0
    for s in settings["settings"]:
        address = int(s["address"], 16)
        if s["type"] == "action":
            if address != RESET_ADDR:
                fail(f"{s['label']}: unknown address")
            continue
        field = ~int(s["mask"], 16) & 0xFFFFFFFF
        values = [int(i["value"], 16) for i in s["items"]]
        if address != SETTINGS_ADDR or len(values) > 8 or int(s["default"], 16) not in values:
            fail(f"{s['label']}: wrong address, over 8 items, or a default that is not in the list")
        if used & field or any(v & ~field for v in values):
            fail(f"{s['label']}: its bits overlap another setting's, or a value is outside its mask")
        used |= field


def main() -> None:
    variant = sys.argv[1] if len(sys.argv) > 1 else "genesis"
    bitstream = REPO / "build/bitstream" / variant / "core.bit"
    if not bitstream.exists():
        fail(f"{bitstream} is missing: run synth/build_bitstream.py {variant} first")
    names = ("core.json", "files.json", "settings.json")
    core, files, settings = (json.loads((REPO / "metadata" / n).read_text()) for n in names)
    check(core, files, settings)
    revision = re.search(rb";GitRev=([^;\0]+)", bitstream.read_bytes()[:1024])
    if not revision:
        fail(f"{bitstream} has no revision tag")

    out = REPO / "dist" / core["metadata"]["id"]
    out.mkdir(parents=True, exist_ok=True)
    for name in names:
        shutil.copyfile(REPO / "metadata" / name, out / name)
    for name in ("LICENSE", "NOTICE.txt"):       # the notices have to travel with the bitstream
        shutil.copyfile(REPO / name, out / name)
    shutil.copyfile(bitstream, out / core["bitstreams"][0]["filename"])
    subprocess.run([sys.executable, REPO / "sim/system/roms/make_padtest.py", REPO / "dist/padtest.md"],
                   check=True, stdout=subprocess.DEVNULL)
    print(f"{out.relative_to(REPO)}: revision {revision[1].decode()}")
    for f in sorted(out.iterdir()):
        print(f"  {f.name}  {f.stat().st_size} bytes")


if __name__ == "__main__":
    main()
