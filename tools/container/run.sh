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
#   CACHE_DIR       host directory for the mill, coursier and firtool downloads (default: ../cache)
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
CACHE_DIR=${CACHE_DIR:-$parent/cache}

die() { echo "run.sh: $*" >&2; exit 1; }

cmd=${1:-shell}

if [ "$cmd" = build ]; then
    exec docker build --build-arg USER_UID="$(id -u)" --build-arg USER_GID="$(id -g)" \
        -t "$IMAGE" "$here"
fi

docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE not found: run '$0 build' first"
mkdir -p "$EDA_DIR" "$CACHE_DIR"

mounts=(-v "$repo:/work/gamebub-32x" -v "$EDA_DIR:/opt/eda" -v "$CACHE_DIR:/opt/cache")
[ -d "$REF_DIR" ] && mounts+=(-v "$REF_DIR:/work/ref:ro")
[ -d "$INSTALLERS_DIR" ] && mounts+=(-v "$INSTALLERS_DIR:/installers:ro")

# Vivado's usage reporting lists the host's devices through libudev when routing or a bitstream
# finishes, and in a container that aborts it ("realloc(): invalid pointer") unless the system's
# libudev is loaded first.
envs=(-e LD_PRELOAD=/lib/x86_64-linux-gnu/libudev.so.1)
# The Chisel build's downloads persist in CACHE_DIR: containers are removed after each run.
envs+=(-e XDG_CACHE_HOME=/opt/cache -e COURSIER_CACHE=/opt/cache/coursier)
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
# stdin reaches the container only from a terminal (docker refuses -t without one), so never feed
# run() a heredoc or a pipe: put container-side scripts in files, as the install commands do.
[ -t 0 ] && opts+=(-it)

run() { docker run "${opts[@]}" "${mounts[@]}" "${envs[@]}" "$IMAGE" "$@"; }

case "$cmd" in
shell)
    run bash
    ;;
install-vivado)
    [ -d "$INSTALLERS_DIR" ] || die "no installers directory at $INSTALLERS_DIR (set INSTALLERS_DIR)"
    run /work/gamebub-32x/tools/container/install_vivado.sh
    ;;
install-questa)
    [ -d "$INSTALLERS_DIR" ] || die "no installers directory at $INSTALLERS_DIR (set INSTALLERS_DIR)"
    run /work/gamebub-32x/tools/container/install_questa.sh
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
