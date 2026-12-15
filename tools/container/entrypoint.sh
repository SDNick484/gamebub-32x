#!/usr/bin/env bash
# Container entrypoint: put whichever vendor tools are installed under /opt/eda on PATH, then run
# the command (default: an interactive shell).

# Vivado: 2025.1 and later install to <root>/<version>/Vivado, older releases to
# <root>/Vivado/<version>. Take the newest of either layout.
vivado_settings=$(ls -d /opt/eda/Xilinx/*/Vivado/settings64.sh /opt/eda/Xilinx/Vivado/*/settings64.sh 2>/dev/null | sort -V | tail -1)
if [ -n "$vivado_settings" ]; then
    # shellcheck disable=SC1090
    source "$vivado_settings"
fi

# Questa (Intel FPGA Starter Edition): the sims read QUESTA_BIN.
if [ -z "${QUESTA_BIN:-}" ]; then
    questa_bin=$(ls -d /opt/eda/intelFPGA*/*/questa_fse/bin /opt/eda/intelFPGA*/questa_fse/bin 2>/dev/null | sort -V | tail -1)
    [ -n "$questa_bin" ] && export QUESTA_BIN=$questa_bin
fi
[ -n "${QUESTA_BIN:-}" ] && export PATH=$QUESTA_BIN:$PATH

exec "$@"
