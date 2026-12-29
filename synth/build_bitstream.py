#!/usr/bin/env python3
"""Build the core for the Game Bub rev 4: Verilog from the framework's Chisel, then Vivado.

    tools/container/run.sh synth/build_bitstream.py genesis               # bitstream, Genesis only
    tools/container/run.sh synth/build_bitstream.py s32x --synth-only     # size of the full 32X variant

Output goes to build/bitstream/<variant>/: core.bit, the reports, and build.log. The framework stays
unmodified: its build_core.py gives the board's file list, part, and defines, and the version tags in the
bitstream header. Its own build() isn't used, because it can't set the file order, VHDL-2008, or a define.
"""
import argparse
import os
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
FRAMEWORK = REPO / "framework"
sys.path.insert(0, str(FRAMEWORK / "scripts"))
import build_core  # noqa: E402

VARIANTS = {   # name: (Chisel class, extra defines, extra constraints)
    "genesis": ("GenesisCore", ["GENESIS_ONLY"], []),
    "s32x": ("S32xCore", [], ["gamebub_32x.xdc"]),
}


def file_list(path: Path) -> list[Path]:
    lines = (line.split("#")[0].strip() for line in path.read_text().splitlines())
    return [(path.parent / line).resolve() for line in lines if line]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("variant", choices=VARIANTS)
    parser.add_argument("--synth-only", action="store_true", help="stop after synthesis and its reports")
    args = parser.parse_args()
    core_class, extra_defines, extra_xdc = VARIANTS[args.variant]
    target = next(t for t in build_core.TARGETS if t.name == "gamebub_rev4")

    out = REPO / "build" / "bitstream" / args.variant
    out.mkdir(parents=True, exist_ok=True)
    bitstream = out / "core.bit"
    bitstream.unlink(missing_ok=True)
    os.chdir(REPO)
    subprocess.run(["tools/prepare_upstream.sh"], check=True)

    generated = out / "generated"
    subprocess.run([build_core.MILL_PATH, "-i", "--no-build-lock", "root.runMain", target.main_class, core_class,
                    *target.chisel_args, f"--target-dir={generated}"], check=True, stdout=subprocess.DEVNULL)

    # files.f first: it starts with the packages. The framework's Verilog doesn't depend on ours.
    core = file_list(REPO / "synth/files.f") + file_list(REPO / "synth/shell_files.f")
    board = [FRAMEWORK / f for f in target.files]
    chisel = [generated / line for line in (generated / "filelist.f").read_text().split()]
    # Our constraints refer to the board's clocks, so they come last.
    xdc = [f for f in board if f.suffix == ".xdc"]
    xdc += [REPO / "synth" / f for f in ["gamebub.xdc", *extra_xdc]]
    groups = {
        "vhdl_files": [f for f in core if f.suffix == ".vhd"],
        "verilog_files": [f for f in core + chisel + board if f.suffix in (".v", ".sv")],
        "mem_files": sorted((REPO / "rtl/S32X_MiSTer/rtl/FX68K").glob("*.mem")),
        "xdc_files": xdc,
    }
    missing = [str(f) for files in groups.values() for f in files if not f.exists()]
    if missing:
        sys.exit("Missing sources: " + ", ".join(missing))
    defines = ["SYNTHESIS=1", "SDRAM_SPLIT_DQ=1"] + [f"{d}=1" for d in target.verilog_defines + extra_defines]
    with open(out / "sources.tcl", "w") as f:
        print(f"set variant {args.variant}\nset part {target.part}\nset top {target.top_module}", file=f)
        print(f"set synth_only {int(args.synth_only)}\nset defines {{{' '.join(defines)}}}", file=f)
        for name, files in groups.items():
            print(f"set {name} {{\n" + "\n".join(f"    {{{p}}}" for p in files) + "\n}", file=f)

    log = out / "build.log"
    result = subprocess.run(["vivado", "-mode", "batch", "-notrace", "-nojournal", "-log", str(log),
                             "-source", str(REPO / "synth/bitstream.tcl")], cwd=out, stdout=subprocess.DEVNULL)
    lines = log.read_text(errors="replace").splitlines()
    print("\n".join(line for line in lines if line.startswith(("RESULT", "ERROR", "CRITICAL WARNING", "Constraint check"))))
    if result.returncode != 0:
        print("\n".join(lines[-15:]))
        sys.exit(f"Vivado failed, see {log}")
    if args.synth_only:
        return

    # The tags the framework puts in the header, plus a mark for uncommitted changes
    dirty = subprocess.run(["git", "status", "--porcelain", "--ignore-submodules=dirty"], capture_output=True, text=True).stdout.strip()
    revision = build_core.get_git_revision() + ("-dirty" if dirty else "")
    data = bytearray(bitstream.read_bytes())
    build_core.insert_bitstream_metadata(data, f";GitRev={revision};FwHash={build_core.get_framework_hash()}")
    bitstream.write_bytes(data)
    print(f"{bitstream}: {len(data)} bytes, revision {revision}")


if __name__ == "__main__":
    main()
