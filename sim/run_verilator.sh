#!/usr/bin/env bash
# Run a testbench with Verilator (--binary --timing) instead of Questa: a smoke test that needs
# no license. Only fb_sram gives a usable result. vdp builds (rtl/gamebub/compat standing in for
# altera_mf) but upstream VDP.sv's initialized variables inside always blocks are not kept as
# static by Verilator 5.032, so its bus never acknowledges; the sdram benches do not build
# (registered tristate buses). Those need Questa.
# Questa (sim/run.sh) stays the reference: the two simulators order same-time events differently.
# Usage: [VL_DEFS=+define+X=1] [VL_ARGS=+plusarg] sim/run_verilator.sh <bench>    (in the container)
set -euo pipefail
bench=${1:?usage: sim/run_verilator.sh <bench>}
repo=$(cd "$(dirname "$0")/.." && pwd)
if [ -x "$repo/sim/$bench/prep.sh" ]; then "$repo/sim/$bench/prep.sh"; fi
work=$repo/build/vl/$bench
rm -rf "$work" && mkdir -p "$work" && cd "$work"
# Sources go through sim/common/vl_netinit.py (a Verilator-only rewrite of one construct, same
# meaning) into the work directory; the originals are untouched.
mkdir -p src
files=()
n=0
while read -r f; do
    n=$((n + 1))
    dst="src/$(printf '%03d' $n)_$(basename "$f")"
    python3 "$repo/sim/common/vl_netinit.py" "$repo/$f" "$dst"
    files+=("$dst")
done < <(sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$repo/sim/$bench/files.f"; grep -qs "sdram" "$repo/sim/$bench/files.f" && echo "sim/common/altddio_vl.sv"
    # Intel megafunctions: the Vivado compatibility layer stands in for altera_mf
    grep -qs "32X_mem.sv" "$repo/sim/$bench/files.f" && echo "rtl/gamebub/compat/altera_compat.sv"; echo "sim/$bench/tb_$bench.sv")
verilator --binary --timing -j "$(nproc)" -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
    -Wno-BLKANDNBLK -Wno-UNOPTFLAT -Wno-INITIALDLY -Wno-COMBDLY \
    --top-module "tb_$bench" -o "tb_$bench" ${VL_DEFS:-} "${files[@]}" >build.log 2>&1 \
    || { grep -E '%Error' build.log | head -20; exit 1; }
stdbuf -oL "obj_dir/tb_$bench" ${VL_ARGS:-} | tee sim.log
grep -q "PASS" sim.log
