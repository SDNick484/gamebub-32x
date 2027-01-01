#!/usr/bin/env bash
# Questa run of the whole shell (tb_genesis.sv).
# Usage: sim/genesis/run.sh            all cases, side by side
#        sim/genesis/run.sh +rom=<file> [+frames=N] ...   one run of your own (frame in frame.ppm)
# ONLY="<case> ..." runs only these cases.
# VARIANT=genesis (default): the Genesis-only build with the pad-test and save-test ROMs. Needs no BIOS.
# VARIANT=s32x: with the 32X. Needs bios/32X_{G,M,S}_BIOS.BIN and roms/Kolibri*.32x (or KOLIBRI=<path>), whose
#   start must give the 68K and master SH-2 signatures of sim/regress/golden.txt. About as long as sim/regress; STOP_MS=<n> runs
#   Kolibri longer. ../bios has the files as they are, ../bios_fast sim/system's FAST_BIOS shortcuts.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
source "$repo/sim/common/questa_env.sh"
Q=$QUESTA_BIN
INTEL=$Q/../intel
"$repo/tools/prepare_upstream.sh"
"$repo/sim/sdram/prep.sh" >/dev/null
variant=${VARIANT:-genesis}
defines="+define+SDRAM_SPLIT_DQ"
[ "$variant" = genesis ] && defines="$defines +define+GENESIS_ONLY"
work=$repo/build/sim/$variant
mkdir -p "$work"
cd "$work"
rm -rf work case_*
"$Q/vlib" work >/dev/null
"$Q/vmap" altera_mf "$INTEL/vhdl/altera_mf" >/dev/null
# The same sources as sim/system (Intel primitives, sim-only fixups)
list=$(python3 "$repo/sim/system/gen_files.py")
"$Q/vcom" -quiet -2008 -autoorder $(echo "$list" | awk '$1=="vcom"{print "'"$repo"'/"$2}')
"$Q/vlog" -sv -quiet -suppress 2244,2388 $defines -L altera_mf_ver \
    $(echo "$list" | awk '$1=="vlog"{print "'"$repo"'/"$2}') "$repo/sim/common/sdram_model.sv" \
    "$repo"/rtl/gamebub/shell/*.sv "$repo/sim/genesis/tb_genesis.sv"
python3 "$repo/sim/system/roms/make_padtest.py" padtest.bin
for k in sram eeprom jam mars marsjam; do python3 "$repo/sim/system/roms/make_savetest.py" $k save_$k.bin; done
if [ "$variant" = s32x ]; then
    kolibri=${KOLIBRI:-$(ls "$repo"/roms/Kolibri*.32x | head -1)}
    rm -rf bios bios_fast; cp -r "$repo/bios" bios; cp -r bios bios_fast; chmod -R u+w bios bios_fast
    python3 - bios_fast/32X_M_BIOS.BIN "$kolibri" <<'PY'
# The master BIOS without its SDRAM test and with the cartridge checksum computed here: see sim/system/run.sh
import struct, sys
b, d = bytearray(open(sys.argv[1], 'rb').read()), open(sys.argv[2], 'rb').read()
count = (((struct.unpack('>I', d[0x1A4:0x1A8])[0] - 0x200) >> 1) & 0x3FFFFF) + 1
csum = sum(struct.unpack('>%dH' % count, d[0x200:0x200 + 2 * count].ljust(2 * count, b'\0'))) & 0xFFFF
struct.pack_into('>2H', b, 0x1C0, 0xA024, 0x0009)
struct.pack_into('>5H', b, 0x264, 0x9002, 0xA00D, 0x0009, 0x0009, csum)
open(sys.argv[1], 'wb').write(b)
PY
fi
# Optimize once; the runs share the result
"$Q/vopt" -quiet +initreg+0 -suppress 7063,7061,10000 -L "$INTEL/verilog/altera_mf" -L altera_mf tb_genesis -o tb_opt

run_case() {   # <name> <plusargs...>
    local n=$1; shift
    [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $n "* ]] || return 0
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
if [ "$variant" = genesis ]; then
    run_case none       $rom +want=01CE &
    run_case x          $rom +btn=l1 +want=7C00 &
    run_case y          $rom +btn=x +want=03E0 &
    run_case z          $rom +btn=r1 +want=001F &
    run_case mode       $rom +btn=select +want=7FFF &
    run_case threebtn   $rom +set=4 +want=39CE &
    run_case layout1    $rom +set=8 +btn=y +want=7C00 &
    run_case bad_rom    $rom +corrupt +want=7C00 &
    run_case sram       +rom=../save_sram.bin +save=sram &
    run_case eeprom     +rom=../save_eeprom.bin +save=eeprom &
    run_case jam        +rom=../save_jam.bin +save=jam &
else
    run_case none       $rom +bios=../bios +want=01CE &
    run_case x          $rom +bios=../bios +btn=l1 +want=7C00 &
    run_case bad_rom    $rom +bios=../bios +corrupt +want=7C00 &
    run_case sram       +rom=../save_mars.bin +save=sram +bios=../bios &
    run_case eeprom     +rom=../save_eeprom.bin +save=eeprom +bios=../bios &
    run_case jam        +rom=../save_marsjam.bin +save=jam +bios=../bios &
    run_case bad_sram   $rom +bios=../bios +sram_bad +want=7C1F &
    run_case kolibri    "+rom=$kolibri" +bios=../bios_fast +host_bytes=32768 +sig=20000 +want_fb +stop_ms=${STOP_MS:-72} &
fi
wait
fail=0
for d in case_*; do
    if grep -q '^# PASS' "$d/sim.log"; then res=PASS; else res=FAIL; fail=1; fi
    if [ "$d" = case_kolibri ]; then
        for s in "kolibri_68k 68K first 20000" "kolibri_master master SH-2 first 100"; do
            want=$(awk -v k="${s%% *}" '$1==k {print $2}' "$repo/sim/regress/golden.txt")
            grep -q "signature: ${s#* } reads $want" "$d/sim.log" || { res=FAIL; fail=1; echo "no signature: $s reads $want"; }
        done
    fi
    echo "$res ${d#case_}: $(grep -E 'center color' "$d/sim.log" | sed 's/^# //')"
    [ $res = PASS ] || grep -vE '^# (Loading|//)' "$d/sim.log" | tail -15
done
[ $fail = 0 ] && echo "PASS"
exit $fail
