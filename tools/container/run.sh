#!/usr/bin/env bash
# Build and run the Game Bub 32X build container. See tools/container/README.md.
#
#   tools/container/run.sh build              build the image (OS, libraries, Verilator)
#   tools/container/run.sh install-vivado     install Vivado from ../installers into $EDA_DIR
#   tools/container/run.sh install-questa     install Questa Starter from ../installers into $EDA_DIR
#   tools/container/run.sh shell              interactive shell
#   tools/container/run.sh <command...>       run one command, e.g. run.sh sim/run.sh fb_sram
#
# Environment (all optional):
#   EDA_DIR         host directory for the installed vendor tools  (default: ../eda next to the repo)
#   INSTALLERS_DIR  host directory with the installers and license (default: ../installers)
#   REF_DIR         host directory with the reference repos       (default: ../ref)
#   QUESTA_LICENSE  license file name inside INSTALLERS_DIR       (default: the only *.dat there)
#   QUESTA_MAC      NIC address the Questa license is locked to, given to the container as its
#                   MAC address (aa:bb:cc:dd:ee:ff). Keep it out of the repo: export it in your shell.
#   IMAGE           image name                                    (default: gamebub-32x-eda)
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
parent=$(dirname "$repo")
IMAGE=${IMAGE:-gamebub-32x-eda}
EDA_DIR=${EDA_DIR:-$parent/eda}
INSTALLERS_DIR=${INSTALLERS_DIR:-$parent/installers}
REF_DIR=${REF_DIR:-$parent/ref}

die() { echo "run.sh: $*" >&2; exit 1; }

cmd=${1:-shell}

if [ "$cmd" = build ]; then
    exec docker build --build-arg USER_UID="$(id -u)" --build-arg USER_GID="$(id -g)" \
        -t "$IMAGE" "$here"
fi

docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE not found: run '$0 build' first"
mkdir -p "$EDA_DIR"

mounts=(-v "$repo:/work/gamebub-32x" -v "$EDA_DIR:/opt/eda")
[ -d "$REF_DIR" ] && mounts+=(-v "$REF_DIR:/work/ref:ro")
[ -d "$INSTALLERS_DIR" ] && mounts+=(-v "$INSTALLERS_DIR:/installers:ro")

envs=()
if [ -d "$INSTALLERS_DIR" ]; then
    lic=${QUESTA_LICENSE:-}
    if [ -z "$lic" ]; then
        mapfile -t dats < <(cd "$INSTALLERS_DIR" && ls -1 ./*.dat 2>/dev/null | sed 's#^\./##')
        [ "${#dats[@]}" -eq 1 ] && lic=${dats[0]}
    fi
    [ -n "$lic" ] && envs+=(-e "SALT_LICENSE_SERVER=/installers/$lic" -e "LM_LICENSE_FILE=/installers/$lic")
fi
opts=(--rm --init --hostname gamebub-32x-eda)
[ -n "${QUESTA_MAC:-}" ] && opts+=(--mac-address "$QUESTA_MAC")
[ -t 0 ] && opts+=(-it)

run() { docker run "${opts[@]}" "${mounts[@]}" "${envs[@]}" "$IMAGE" "$@"; }

case "$cmd" in
shell)
    run bash
    ;;
install-vivado)
    [ -d "$INSTALLERS_DIR" ] || die "no installers directory at $INSTALLERS_DIR (set INSTALLERS_DIR)"
    run bash -s <<'EOS'
set -euo pipefail
cfg=/work/gamebub-32x/tools/container/vivado_install_config.txt
stage=/opt/eda/.staging/vivado
# Accepted forms, first match wins: an extracted installer directory (has xsetup), the offline
# "single file download" archive (*.tar.gz / *.tar), or the web installer (*.bin).
xsetup=$(find /installers -maxdepth 3 -name xsetup -type f 2>/dev/null | head -1)
if [ -z "$xsetup" ]; then
    archive=$(ls -1 /installers/*Unified*.tar.gz /installers/*Unified*.tar /installers/*Vivado*.tar.gz 2>/dev/null | head -1 || true)
    webinst=$(ls -1 /installers/*Unified*.bin /installers/*Vivado*.bin 2>/dev/null | head -1 || true)
    rm -rf "$stage"; mkdir -p "$stage"
    if [ -n "$archive" ]; then
        echo "extracting $archive (needs about its own size again in $stage)"
        tar -xf "$archive" -C "$stage"
    elif [ -n "$webinst" ]; then
        echo "unpacking web installer $webinst"
        sh "$webinst" --keep --noexec --target "$stage"
        echo "The web installer downloads during install and needs an AMD account token:"
        "$stage/xsetup" -b AuthTokenGen
    else
        echo "no Vivado installer found in /installers" >&2; exit 1
    fi
    xsetup=$(find "$stage" -maxdepth 3 -name xsetup -type f | head -1)
fi
echo "installer: $xsetup"
"$xsetup" --agree XilinxEULA,3rdPartyEULA --batch Install --config "$cfg"
rm -rf /opt/eda/.staging
ls -d /opt/eda/Xilinx/*/Vivado /opt/eda/Xilinx/Vivado/* 2>/dev/null
EOS
    ;;
install-questa)
    [ -d "$INSTALLERS_DIR" ] || die "no installers directory at $INSTALLERS_DIR (set INSTALLERS_DIR)"
    run bash -s <<'EOS'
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
EOS
    ;;
vivado-configgen)
    # Writes a fresh install_config.txt for the installer at hand (interactive), if the template
    # in vivado_install_config.txt doesn't match your Vivado version.
    run bash -c 'x=$(find /installers /opt/eda/.staging -maxdepth 4 -name xsetup -type f 2>/dev/null | head -1); "$x" -b ConfigGen && cp ~/.Xilinx/install_config.txt /work/gamebub-32x/tools/container/vivado_install_config.generated.txt'
    ;;
*)
    run "$@"
    ;;
esac
