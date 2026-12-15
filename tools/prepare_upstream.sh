#!/usr/bin/env bash
# Reset the S32X_MiSTer submodule to its pinned commit and apply our patches from
# rtl/patches/ (in name order). Idempotent; run by the synthesis flow (synth/synth_s32x.tcl) and
# the sims that compile upstream sources, or by hand.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
sub=rtl/S32X_MiSTer
patches=$repo/rtl/patches

cd "$repo"
if [ ! -e "$sub/.git" ]; then
    git submodule update --init "$sub"
fi
pinned=$(git ls-files -s "$sub" | awk '{print $2}')
git -C "$sub" checkout -q --force "$pinned"
git -C "$sub" clean -fdq
for p in "$patches"/*.patch; do
    [ -e "$p" ] || continue
    git -C "$sub" apply "$p"
done
echo "S32X_MiSTer at ${pinned:0:7} with $(ls "$patches"/*.patch 2>/dev/null | wc -l) patch(es) applied"
