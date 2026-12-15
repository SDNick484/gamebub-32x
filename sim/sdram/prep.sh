#!/usr/bin/env bash
# Sim-only copy of upstream sdram.sv with the late declarations (mode, MODE_*, reset) hoisted
# above their first use (and, before patch 0013, the procedurally driven inout SDRAM_DQ routed
# through a register).
# Quartus accepts both idioms; Questa does not. Behavior is unchanged.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
out=$repo/build/sim/sdram_hoisted.sv
mkdir -p "$(dirname "$out")"
python3 - "$repo/rtl/S32X_MiSTer/rtl/sdram.sv" "$out" <<'PY'
import re, sys
src, out = sys.argv[1], sys.argv[2]
lines = open(src, newline='').read().replace('\r\n', '\n').split('\n')
pat = re.compile(r'^\s*(localparam MODE_(NORMAL|RESET|LDM|PRE)\b|reg \[1:0\] mode;|reg \[4:0\] reset=)')
hoist = [l for l in lines if pat.match(l)]
rest = [l for l in lines if not pat.match(l)]
end_ports = rest.index(');')          # end of the module port list
# Patch 0013 already drives the inout SDRAM_DQ from registers; an older tree assigns it
# procedurally, which Questa rejects: route that through SDRAM_DQ_r.
old_dq = any('inout  reg [15:0] SDRAM_DQ,' in l for l in rest)
dq_decl = ['reg [15:0] SDRAM_DQ_r = 16\'hZZZZ;', 'assign SDRAM_DQ = SDRAM_DQ_r;'] if old_dq else []
body = rest[:end_ports + 1] + hoist + dq_decl + rest[end_ports + 1:]
text = '\n'.join(body)
if old_dq:
    text = text.replace('inout  reg [15:0] SDRAM_DQ,', 'inout      [15:0] SDRAM_DQ,')
    text = re.sub(r'(^|[^\w])SDRAM_DQ(\s*<=)', r'\1SDRAM_DQ_r\2', text, flags=re.M)
    text = text.replace('{SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE, SDRAM_DQ} <=', '{SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE, SDRAM_DQ_r} <=')
# FPGA registers power up as 0; give the uninitialized state register that value in simulation.
text = re.sub(r'^(\s*reg\s+\[[23]:0\]\s+state)\s*;', r'\1 = 0;', text, flags=re.M)
open(out, 'w').write(text)
print(f"hoisted {len(hoist)} declarations into {out}")
PY
