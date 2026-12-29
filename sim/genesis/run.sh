#!/usr/bin/env bash
# Questa run of the whole Genesis-only shell with the pad-test ROM (tb_genesis.sv). Needs no BIOS.
# Usage: sim/genesis/run.sh            all cases, side by side
#        sim/genesis/run.sh +rom=<file> [+frames=N] ...   one run of your own (frame in frame.ppm)
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
source "$repo/sim/common/questa_env.sh"
Q=$QUESTA_BIN
INTEL=$Q/../intel
"$repo/tools/prepare_upstream.sh"
"$repo/sim/sdram/prep.sh" >/dev/null
work=$repo/build/sim/genesis
mkdir -p "$work"
cd "$work"
rm -rf work case_*
"$Q/vlib" work >/dev/null
"$Q/vmap" altera_mf "$INTEL/vhdl/altera_mf" >/dev/null
# The same sources as sim/system (Intel primitives, sim-only fixups)
list=$(python3 "$repo/sim/system/gen_files.py")
"$Q/vcom" -quiet -2008 -autoorder $(echo "$list" | awk '$1=="vcom"{print "'"$repo"'/"$2}')
"$Q/vlog" -sv -quiet -suppress 2244,2388 +define+GENESIS_ONLY +define+SDRAM_SPLIT_DQ -L altera_mf_ver \
    $(echo "$list" | awk '$1=="vlog"{print "'"$repo"'/"$2}') "$repo/sim/common/sdram_model.sv" \
    "$repo"/rtl/gamebub/shell/*.sv "$repo/sim/genesis/tb_genesis.sv"
python3 "$repo/sim/system/roms/make_padtest.py" padtest.bin
# Optimize once; the runs share the result
"$Q/vopt" -quiet +initreg+0 -suppress 7063,7061,10000 -L "$INTEL/verilog/altera_mf" -L altera_mf tb_genesis -o tb_opt

run_case() {   # <name> <plusargs...>
    local n=$1; shift
    mkdir -p "case_$n"
    (cd "case_$n" && cp "$repo"/rtl/S32X_MiSTer/rtl/FX68K/*.mem . &&
     "$Q/vsim" -c -quiet -lib ../work -suppress 8315,8360 -L "$INTEL/verilog/altera_mf" -L altera_mf tb_opt "$@" \
        -do "set NumericStdNoWarnings 1; set StdArithNoWarnings 1; run -all; quit -f" > sim.log 2>&1) || true
}
if [ $# -gt 0 ]; then
    run_case own "$@"
    grep -vE '^# (Loading|//)' case_own/sim.log
    grep -q '^# PASS' case_own/sim.log
    exit
fi
# name, extra plusargs, expected color (5 bits each of R, G, B; the console's levels 6 and E give
# 0E and 1F, see color_lut in s32x_system.sv)
rom="+rom=../padtest.bin"
run_case none       $rom +want=01CE &
run_case x          $rom +btn=l1 +want=7C00 &
run_case y          $rom +btn=x +want=03E0 &
run_case z          $rom +btn=r1 +want=001F &
run_case mode       $rom +btn=select +want=7FFF &
run_case threebtn   $rom +set=4 +want=39CE &
run_case layout1    $rom +set=8 +btn=y +want=7C00 &
run_case bad_rom    $rom +corrupt +want=7C00 &
wait
fail=0
for d in case_*; do
    if grep -q '^# PASS' "$d/sim.log"; then res=PASS; else res=FAIL; fail=1; fi
    echo "$res ${d#case_}: $(grep -E 'center color' "$d/sim.log" | sed 's/^# //')"
    [ $res = PASS ] || grep -vE '^# (Loading|//)' "$d/sim.log" | tail -15
done
[ $fail = 0 ] && echo "PASS"
exit $fail
