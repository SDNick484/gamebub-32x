#!/usr/bin/env bash
# Verilator lint of the Vivado source set (synth/files.f and shell_files.f), a quick check that needs no Vivado.
# VHDL entities are replaced by lint/vhdl_stubs.sv and ODDR by sim/common/xilinx_sim.sv.
# Sources are copied to build/lint with their translate_off/translate_on regions removed, as
# Vivado skips them and Verilator does not.
# Not a substitute for synthesis: Vivado and Verilator accept different SystemVerilog subsets.
# Run in the container: tools/container/run.sh synth/lint.sh
set -euo pipefail
cd "$(dirname "$0")"
../tools/prepare_upstream.sh
out=../build/lint
rm -rf "$out" && mkdir -p "$out"
srcs=()
n=0
while read -r f; do
    case "$f" in ''|\#*|*.vhd) continue ;; esac
    n=$((n + 1))
    dst="$out/$(printf '%03d' $n)_$(basename "$f")"
    python3 - "$f" "$dst" <<'PY'
import re, sys
t = open(sys.argv[1], errors='replace').read()
t = re.sub(r'//\s*(synopsys|synthesis|pragma)\s+translate_off.*?//\s*(synopsys|synthesis|pragma)\s+translate_on[^\n]*',
           lambda m: '\n' * m.group(0).count('\n'), t, flags=re.S)
open(sys.argv[2], 'w').write(t)
PY
    srcs+=("$dst")
done < <(cat files.f shell_files.f)
# The FX68K microcode ROMs are read by relative name, as in the Vivado run directory.
cp ../rtl/S32X_MiSTer/rtl/FX68K/microrom.mem ../rtl/S32X_MiSTer/rtl/FX68K/nanorom.mem "$out/"
lint() {   # <top module> <defines...>
    local top=$1; shift
    echo "lint: $top $*"
    verilator --lint-only --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
        -Wno-UNOPTFLAT -Wno-INITIALDLY -Wno-BLKANDNBLK -Wno-COMBDLY -Wno-SIDEEFFECT -DSYNTHESIS "$@" --top-module "$top" \
        ../sim/common/xilinx_sim.sv lint/vhdl_stubs.sv "${srcs[@]}"
}
# The console alone, then the shell around it: Genesis only, and with the 32X
lint s32x_system
lint gb_s32x_shell -DSDRAM_SPLIT_DQ -DGENESIS_ONLY
lint gb_s32x_shell -DSDRAM_SPLIT_DQ
echo "lint: OK"
