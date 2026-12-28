#!/usr/bin/env bash
# Install Vivado into /opt/eda/Xilinx from the installer in /installers. Runs in the container:
#   tools/container/run.sh install-vivado
# With the web installer, run it from a terminal: AuthTokenGen asks for the AMD account.
set -euo pipefail
cfg=$(cd "$(dirname "$0")" && pwd)/vivado_install_config.txt
stage=/opt/eda/.staging/vivado
# Accepted forms, first match wins: an extracted installer directory (has xsetup), the offline
# "single file download" archive (*.tar.gz / *.tar), or the web installer (*.bin).
xsetup=$(find /installers -maxdepth 3 -name xsetup -type f 2>/dev/null | head -1)
if [ -z "$xsetup" ]; then
    archive=$(ls -1 /installers/*Unified*.tar.gz /installers/*Unified*.tar /installers/*Vivado*.tar.gz 2>/dev/null | head -1 || true)
    webinst=$(ls -1 /installers/*Unified*.bin /installers/*Vivado*.bin 2>/dev/null | head -1 || true)
    if [ -z "$archive" ] && [ -n "$webinst" ] && [ ! -t 0 ]; then
        echo "the Vivado web installer asks for an AMD account: run install-vivado from a terminal" >&2
        exit 1
    fi
    rm -rf "$stage"; mkdir -p "$stage"
    if [ -n "$archive" ]; then
        echo "extracting $archive (needs about its own size again in $stage)"
        tar -xf "$archive" -C "$stage"
    elif [ -n "$webinst" ]; then
        echo "unpacking web installer $webinst"
        sh "$webinst" --keep --noexec --target "$stage"
        echo "The web installer downloads during install and needs an AMD account token."
        echo "Type the e-mail in lowercase, or the install fails later (see README.md)."
        "$stage/xsetup" -b AuthTokenGen
    else
        echo "no Vivado installer found in /installers" >&2; exit 1
    fi
    xsetup=$(find "$stage" -maxdepth 3 -name xsetup -type f | head -1)
fi
echo "installer: $xsetup"
"$xsetup" --agree XilinxEULA,3rdPartyEULA --batch Install --config "$cfg"
rm -rf /opt/eda/.staging
# 2025.1 and later install to <root>/<version>/Vivado, older releases to <root>/Vivado/<version>.
found=$(ls -d /opt/eda/Xilinx/*/Vivado/settings64.sh /opt/eda/Xilinx/Vivado/*/settings64.sh 2>/dev/null || true)
[ -n "$found" ] || { echo "the installer finished, but there is no settings64.sh under /opt/eda/Xilinx" >&2; exit 1; }
echo "installed: $found"
