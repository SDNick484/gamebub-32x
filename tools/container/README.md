# Build container

An Ubuntu 22.04 image with everything the Vivado flow and the simulations need except the vendor
tools themselves. Vivado (AMD) and Questa Starter (Intel) are installed once, from your own
installers, into a host directory that the container mounts at `/opt/eda`. The image stays small
(under 1 GB with Verilator), and rebuilding it does not reinstall 30 GB of vendor tools.

Tested with Docker on a Linux host (Gentoo). On Windows 11, run everything in a WSL2 distribution
with Docker installed inside it (or Docker Desktop's WSL2 backend), from the WSL2 shell, with the
repo checked out on the WSL2 file system (for example `/home/<user>/src/...`, not `/mnt/c/...`, which
is very slow). Nothing here depends on `$HOME`, which may itself point into `/mnt/c`: paths are found
relative to the repo.

## Layout on the host

```
<parent>/
  gamebub-32x/    this repo             -> /work/gamebub-32x
  ref/            reference repos       -> /work/ref (read-only)
  installers/     vendor installers     -> /installers (read-only)
  eda/            installed tools       -> /opt/eda (created on first use)
  cache/          Chisel build downloads -> /opt/cache (created on first use)
```

`installers/` holds:

- a Vivado installer: the offline "single file download" archive
  (`FPGAs_AdaptiveSoCs_Unified_*.tar` or `.tar.gz`), an already extracted installer directory (one
  with `xsetup`), or the Linux web installer (`*Unified*.bin`, needs an AMD account at install time)
- `QuestaSetup-<version>-linux.run` (Intel FPGA Questa Starter, from the Quartus Prime Lite download
  page)
- the Questa Starter license file (`*.dat`) from the Intel FPGA Self-Service Licensing Center

Every path can be moved with an environment variable: `EDA_DIR`, `INSTALLERS_DIR`, `REF_DIR`,
`CACHE_DIR`.

## Disk space

| What | Size |
|---|---|
| image | about 0.9 GB |
| Vivado ML Standard, Artix-7 only (`vivado_install_config.txt`) | 25-30 GB installed |
| Vivado offline archive, while installing | its own size again (about 100 GB for the full archive) for extraction, freed afterwards |
| Questa Starter | about 5 GB |
| a synthesis run (`build/synth`) | under 1 GB |
| Chisel build downloads (`cache/`) | about 1 GB |

The web installer downloads only the selected devices and so needs far less temporary space than
the full archive.

## First-time setup

```sh
tools/container/run.sh build            # the image (compiles Verilator: a few minutes)
tools/container/run.sh install-vivado   # into $EDA_DIR/Xilinx
tools/container/run.sh install-questa   # into $EDA_DIR/intelFPGA/<version>
```

Run `install-vivado` from a terminal when `installers/` holds the web installer: it asks for your AMD
account (`xsetup -b AuthTokenGen`). The other forms, and `install-questa`, also work without one.
The container-side steps are `install_vivado.sh` and `install_questa.sh` in this directory.

`vivado_install_config.txt` is used as it is and matches Vivado 2025.2. If another release rejects it
(module names change between releases), run `tools/container/run.sh vivado-configgen` after the failed
install, which leaves the unpacked installer in `$EDA_DIR/.staging`. It writes
`vivado_install_config.generated.txt`; replace `vivado_install_config.txt` with it, keeping
`Destination=/opt/eda/Xilinx` and only the Artix-7 module enabled, and retry.

## Questa license

The Questa Starter license is node-locked to a network card's MAC address. The container gets
that address as its own through `QUESTA_MAC`:

```sh
export QUESTA_MAC=aa:bb:cc:dd:ee:ff     # the address the license was issued for
tools/container/run.sh sim/run.sh fb_sram
```

Keep the address and the license file out of the repo: set `QUESTA_MAC` in your shell profile and
leave the `.dat` file in `installers/`. If there is exactly one `*.dat` there, it is used
automatically; otherwise name it with `QUESTA_LICENSE=<file name>`. Vivado ML Standard needs no
license for the xc7a100t.

## Everyday use

```sh
tools/container/run.sh shell                                       # interactive shell
tools/container/run.sh sim/run.sh fb_sram                          # a Questa bench
tools/container/run.sh sim/run_verilator.sh fb_sram                # Verilator smoke run, no license
tools/container/run.sh synth/lint.sh                               # Verilator lint of the Vivado sources
tools/container/run.sh sim/genesis/run.sh                          # Questa: the whole Genesis-only shell
tools/container/run.sh vivado -mode batch -source synth/synth_s32x.tcl
```

The entry point sources the newest Vivado `settings64.sh` it finds under `/opt/eda/Xilinx` and
sets `QUESTA_BIN` for `sim/run.sh`, so both tools are on the path. Files written in the container
belong to your host user (the image is built with your UID and GID).

## Game Bub framework build

The image has the JDK, curl, and `edalize` that the framework needs. mill, the Scala libraries, and
firtool are downloaded on the first run into `CACHE_DIR`, because the container itself is removed
after every run. Later runs need no network. To generate the framework's Verilog for a core class:

```sh
tools/container/run.sh framework/mill -i --no-build-lock root.runMain \
    platform.handheld.HandheldTop DemoCore 4 --target-dir=build/chisel_demo
```

`4` is the board revision; `filelist.f` in the target directory lists the generated files.

## Vivado 2025.2 install notes

- The 2025.2 module for this device family is `Artix-7 FPGAs` (not `Artix-7`); the config in this
  directory was generated by `xsetup -b ConfigGen` for 2025.2.
- With the web installer, type your AMD e-mail in `xsetup -b AuthTokenGen` exactly as your AMD profile
  shows it (all lowercase). Token generation accepts other cases, but the install then fails with
  "Invalid E-mail Address or Authentication Token".
