#!/usr/bin/env bash
# Run a Questa (Intel FPGA Starter Edition) testbench.
# Usage: [VLOG_DEFS=+define+X=1] sim/run.sh <bench>     e.g. sim/run.sh fb_sram
# Each bench is sim/<bench>/ with a files.f (paths relative to the repo root) and tb_<bench>.sv.
# Needs the free Questa license. sim/common/questa_env.sh finds Questa and the license.
set -euo pipefail

bench=${1:?usage: sim/run.sh <bench>}
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/sim/common/questa_env.sh"

# Optional per-bench preparation step
if [ -x "$repo/sim/$bench/prep.sh" ]; then "$repo/sim/$bench/prep.sh"; fi

work=$repo/build/sim/$bench
mkdir -p "$work"
cd "$work"
rm -rf work
"$QUESTA_BIN/vlib" work >/dev/null
files=$(sed -e 's/#.*//' -e '/^\s*$/d' "$repo/sim/$bench/files.f" | sed "s#^#$repo/#")
# Precompiled Intel libraries: altera_mf always; a bench's libs.txt adds more (e.g. altera_lnsim)
libs=(-L "$QUESTA_BIN/../intel/verilog/altera_mf")
if [ -f "$repo/sim/$bench/libs.txt" ]; then
    for l in $(sed -e 's/#.*//' "$repo/sim/$bench/libs.txt"); do libs+=(-L "$QUESTA_BIN/../intel/verilog/$l"); done
fi
# Defines that a bench always needs: sim/<bench>/defs.txt
defs=""
if [ -f "$repo/sim/$bench/defs.txt" ]; then defs=$(cat "$repo/sim/$bench/defs.txt"); fi
# 2244: upstream's initialized variables in always blocks are implicitly static, as Quartus builds
# them; Questa 2025.2 makes that an error unless told otherwise (sim/system/run.sh does the same).
"$QUESTA_BIN/vlog" -sv -quiet -suppress 2244 "${libs[@]}" $defs ${VLOG_DEFS:-} $files "$repo/sim/$bench/tb_$bench.sv"
"$QUESTA_BIN/vsim" -c -quiet "${libs[@]}" ${VSIM_ARGS:-} "tb_$bench" -do "run -all; quit -f" | tee sim.log | grep -vE "^# (Loading|//)"
grep -q "^# PASS" sim.log
