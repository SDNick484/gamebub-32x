# Sourced by the Questa run scripts, in the container or on the host: finds Questa and its license.
# Sets and exports QUESTA_BIN and SALT_LICENSE_SERVER; values already set win (the container's
# entry point and run.sh set both). Otherwise it looks next to the repo first, in the layout of
# tools/container/README.md, so that nothing depends on where $HOME is:
#   Questa   $EDA_DIR (default ../eda), /opt/eda, then Quartus's default ~/altera_lite
#   license  the only *.dat in $INSTALLERS_DIR (default ../installers), then
#            ~/.altera.quartus/questa_lic.dat
_parent=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
if [ -z "${QUESTA_BIN:-}" ]; then
    for _root in "${EDA_DIR:-$_parent/eda}"/intelFPGA /opt/eda/intelFPGA "${HOME:-}"/altera_lite; do
        QUESTA_BIN=$(ls -d "$_root"/*/questa_fse/bin 2>/dev/null | sort -V | tail -1 || true)
        [ -z "$QUESTA_BIN" ] || break
    done
    if [ -z "$QUESTA_BIN" ]; then
        echo "Questa not found: run tools/container/run.sh install-questa, or set QUESTA_BIN" >&2
        exit 1
    fi
fi
if [ -z "${SALT_LICENSE_SERVER:-}" ]; then
    mapfile -t _dats < <(ls -1 "${INSTALLERS_DIR:-$_parent/installers}"/*.dat 2>/dev/null)
    if [ "${#_dats[@]}" -eq 1 ]; then
        SALT_LICENSE_SERVER=${_dats[0]}
    elif [ -f "${HOME:-}/.altera.quartus/questa_lic.dat" ]; then
        SALT_LICENSE_SERVER=$HOME/.altera.quartus/questa_lic.dat
    else
        echo "Questa license not found: set SALT_LICENSE_SERVER to the .dat file" >&2
        exit 1
    fi
fi
export QUESTA_BIN SALT_LICENSE_SERVER
