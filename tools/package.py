#!/usr/bin/env python3
"""Package a built bitstream with the metadata for the SD card: dist/<variant>/<core id>/, and dist/padtest.md.

    tools/package.py [s32x|genesis] [--with-bios]      # after synth/build_bitstream.py

Copy dist/<variant>/<core id>/ to cores/ on the card. The folder name must be the core's id, or the firmware
doesn't list it. Both variants have the same id, so the card holds one of them. The s32x variant needs the
three BIOS files of files.json in that folder; --with-bios adds the local dumps in bios/, for your own card
only: never publish that folder. padtest.md is our own test program (sim/system/roms/make_padtest.py), no game.
"""
import argparse
import json
import re
import shutil
import subprocess
import sys
import zlib
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SETTINGS_ADDR, RESET_ADDR = 0x2004, 0x2000
# CRC-32 of the known good dumps. The firmware checks only the size, and a bad one gives a black screen.
BIOS_CRC = {"32X_G_BIOS.BIN": 0x5C12EAE8, "32X_M_BIOS.BIN": 0xDD9C46B8, "32X_S_BIOS.BIN": 0xBFDA1FE5}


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
    for f in files["files"]:
        kinds = ("filename" in f, f.get("user_selected", False), f.get("dependent_on_0", False))
        if sum(kinds) != 1 or len(f.get("filename", "")) > 32:
            fail(f"{f['label']}: needs one of a filename of up to 32 characters, user_selected, or dependent_on_0")
        if f.get("dependent_on_0") and not f.get("extensions"):
            fail(f"{f['label']}: needs the extension that replaces the ROM's")
        if int(f["address"], 16) % 4:
            fail(f"{f['label']}: the address is not a multiple of 4")
    if files["files"][0]["id"] != 0:
        fail("the ROM must be the first file, with id 0")
    if any(not f["read_only"] for f in files["files"][:-1]):
        fail("only the last file can be written back: a game without saves ends the firmware's saving there")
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
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("variant", nargs="?", default="s32x", choices=("s32x", "genesis"))
    parser.add_argument("--with-bios", action="store_true", help="add the dumps in bios/, for your own card only")
    args = parser.parse_args()
    variant = args.variant
    bitstream = REPO / "build/bitstream" / variant / "core.bit"
    if not bitstream.exists():
        fail(f"{bitstream} is missing: run synth/build_bitstream.py {variant} first")
    names = ("core.json", "files.json", "settings.json")
    core, files, settings = (json.loads((REPO / "metadata" / n).read_text()) for n in names)
    bios = [f for f in files["files"] if "filename" in f]
    if variant == "genesis":                     # no 32X, so no BIOS and no 32X games
        core["metadata"]["name"] += " (Genesis only)"
        files["files"] = [f for f in files["files"] if f not in bios]
        files["files"][0]["label"] = "Genesis ROM"
        files["files"][0]["extensions"].remove("32x")
        bios = []
    check(core, files, settings)
    revision = re.search(rb";GitRev=([^;\0]+)", bitstream.read_bytes()[:1024])
    if not revision:
        fail(f"{bitstream} has no revision tag")

    out = REPO / "dist" / variant / core["metadata"]["id"]
    if out.exists():                             # nothing left over from an earlier run, BIOS files above all
        shutil.rmtree(out)
    out.mkdir(parents=True)
    for name, data in zip(names, (core, files, settings)):
        (out / name).write_text(json.dumps(data, indent="\t") + "\n")
    for name in ("LICENSE", "NOTICE.txt"):       # the notices have to travel with the bitstream
        shutil.copyfile(REPO / name, out / name)
    shutil.copyfile(bitstream, out / core["bitstreams"][0]["filename"])
    if args.with_bios:
        for f in bios:
            source = REPO / "bios" / f["filename"]
            if not source.exists() or source.stat().st_size != int(f["exact_size"], 16):
                fail(f"{source} is missing or has the wrong size")
            if zlib.crc32(source.read_bytes()) != BIOS_CRC[f["filename"]]:
                fail(f"{source} is not the known good dump")
            shutil.copyfile(source, out / f["filename"])
    subprocess.run([sys.executable, REPO / "sim/system/roms/make_padtest.py", REPO / "dist/padtest.md"],
                   check=True, stdout=subprocess.DEVNULL)
    print(f"{out.relative_to(REPO)}: revision {revision[1].decode()}")
    for f in sorted(out.iterdir()):
        print(f"  {f.name}  {f.stat().st_size} bytes")
    for f in bios:
        if not (out / f["filename"]).exists():
            print(f"  still needed there: {f['filename']}, {int(f['exact_size'], 16)} bytes")


if __name__ == "__main__":
    main()
