#!/usr/bin/env bash
# Install Questa Starter into /opt/eda/intelFPGA/<version> from the installer in /installers. Runs
# in the container, with or without a terminal: tools/container/run.sh install-questa
set -euo pipefail
inst=$(ls -1 /installers/QuestaSetup-*-linux.run 2>/dev/null | head -1 || true)
[ -n "$inst" ] || { echo "no QuestaSetup-*-linux.run in /installers" >&2; exit 1; }
ver=$(basename "$inst" | sed -E 's/QuestaSetup-([0-9.]+std|[0-9.]+pro|[0-9.]+)[.-].*/\1/')
dest=/opt/eda/intelFPGA/$ver
mkdir -p "$dest"
# The .run installer insists on being executable; the installers directory is mounted read-only.
cp "$inst" /tmp/questa_setup.run && chmod +x /tmp/questa_setup.run
/tmp/questa_setup.run --mode unattended --accept_eula 1 --installdir "$dest"
rm -f /tmp/questa_setup.run
ls -d "$dest"/questa_fse/bin
