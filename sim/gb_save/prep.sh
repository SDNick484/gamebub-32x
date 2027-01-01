#!/usr/bin/env bash
# Uses the same sim-only copy of the patched sdram.sv as sim/sdram, after applying the patches.
set -euo pipefail
"$(dirname "$0")/../../tools/prepare_upstream.sh"
"$(dirname "$0")/../sdram/prep.sh"
