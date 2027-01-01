# CLAUDE.md

Guidance for Claude (and humans) working in this repository.

## Project goal

A **Sega 32X core** (Genesis/Mega Drive + 32X) for **Game Bub rev4** (Artix-7 xc7a100tcsg324-1,
Vivado), ported from the Analogue Pocket core (armyofgnomes/analogue-pocket-32x), which wraps
MiSTer-devel/S32X_MiSTer. The owner does all on-device testing; Claude cannot run bitstreams, so
every hardware-facing change needs a clear test request for the owner.

`PORTING.md` is the plan and status: fit numbers, simulation results, what replaces the Pocket
glue, open risks and the M2 steps. **Start there.** Milestones: M1 fit study (done),
M2 bring-up on hardware (steps 1 and 3 done: Genesis and 32X games run on the owner's unit; step 2, cart
saves, works in the owner's first tests; `PORTING.md` lists the checks still open).

## Repository layout

```
framework/                Game Bub framework submodule. Never modify (Game Bub rule)
chisel/, build.mill, mill Game Bub core shell (Chisel, from gamebub/core-example)
metadata/                 Core metadata for the Game Bub firmware
rtl/S32X_MiSTer/          Upstream submodule, pinned; patched at build time, never committed in
rtl/patches/              Patches to upstream, applied in name order (README lists each)
rtl/s32x/                 Console wrapper (s32x_system), fb_sram, s32x_sdram_front (from the Pocket)
rtl/gamebub/compat/       Vivado replacements for the Intel primitives (README)
rtl/gamebub/shell/        The console in the Game Bub framework: clocks, host, video, input (README)
synth/                    Bitstream build: build_bitstream.py, bitstream.tcl, gamebub*.xdc; out-of-context
                          flow: synth_s32x.tcl, s32x_ooc.xdc; files.f, shell_files.f, lint.sh
sim/                      Testbenches: sim/run.sh (Questa), sim/run_verilator.sh (smoke runs)
tools/container/          Build container (Vivado, Questa, Verilator); README
tools/prepare_upstream.sh Resets the submodule to its pin and applies rtl/patches
tools/package.py          Built bitstream + metadata -> dist/<variant>/<core id>/ for the SD card
README.md, CHANGELOG.md   For users; the version is in metadata/core.json and the changelog
build/                    Generated output (gitignored)
bios/                     Local BIOS dumps for the simulations (gitignored)
```

## Commands

Everything runs in the container (`tools/container/README.md` for setup and the Questa license):

```sh
tools/container/run.sh build                                      # image, once
tools/container/run.sh synth/lint.sh                              # Verilator lint of the Vivado sources (fast)
tools/container/run.sh vivado -mode batch -source synth/synth_s32x.tcl   # OOC synthesis -> build/synth/
tools/container/run.sh env S32X_IMPL=1 vivado -mode batch -source synth/synth_s32x.tcl   # with routing
tools/container/run.sh synth/build_bitstream.py s32x              # bitstream -> build/bitstream/s32x/ (--synth-only: size)
tools/container/run.sh synth/build_bitstream.py genesis           # the same without the 32X, for debugging
tools/package.py --with-bios                                      # SD card folder -> dist/s32x/ (never publish it)
tools/package.py --release                                        # zip for a GitHub release, no BIOS -> dist/release/
tools/container/run.sh sim/run.sh fb_sram                         # Questa bench (fb_sram, sdram, sdram_front, vdp, gb_save, ...)
tools/container/run.sh sim/genesis/run.sh                         # Questa: the whole Genesis-only shell, 11 cases
tools/container/run.sh env VARIANT=s32x sim/genesis/run.sh        # Questa: the whole shell with the 32X, 8 cases (needs bios/, roms/)
tools/container/run.sh sim/run_verilator.sh fb_sram               # Verilator smoke run (fb_sram only)
```

Benches write into `build/` and some reset the submodule: run several at once only in separate copies of
the tree. Questa is the reference simulator; Verilator runs are smoke tests only. Report which one produced
a result.

## Patch workflow

S32X_MiSTer is a git submodule pinned to a commit. Never commit inside it. Every local change is a
patch in `rtl/patches/`, applied in order by `tools/prepare_upstream.sh` (the synthesis, lint and
simulation scripts run it first). To add one:

1. `git -C rtl/S32X_MiSTer checkout -- .` and apply the existing series (`tools/prepare_upstream.sh`),
   then save the files you will touch as the base.
2. Edit the submodule files.
3. Write the diff of only your change against that base as `rtl/patches/NNNN-name.patch`
   (`git diff` from a clean checkout includes the earlier patches for files they touch).
4. Run `tools/prepare_upstream.sh` to confirm the whole series applies to a clean checkout, and add
   a row to `rtl/patches/README.md`.

Patches 0001-0012 are the Pocket's and stay (0008 depends on 0002's CL3/tRCD3). 0013 is Vivado
syntax only; 0014 removes inferred latches from the SH-2 (inference only); 0015 gives the SDRAM pins I/O registers (cycle-identical). 0016 makes the cart's serial EEPROM model follow the data sheets (saves).
The CL2 restore is planned as 0017 or later, only after hardware validates CL3.
Porting rule for Florin's SH-2 Vivado fixes: syntax and inference only. If a fix would change SH-2
behavior, stop and ask the owner.

## Block RAM budget rule

Block RAM is the binding constraint: **framework + core must stay at or below 135 RAMB36** (a
RAMB18 counts half). The framework's fixed cost is 76.5 RAMB36 at 15-bit color (two 320 x 224
framebuffers, the overlay and the SPI FIFOs) and the core measures 46.5, so 12 are left. Before adding any
memory to the core, check its RAMB36 cost and update the inventory in `PORTING.md` section 1;
after any change that can move memories, rerun `synth_s32x.tcl` and read `build/synth/ram.rpt`.
Prefer the external memories: the cart ROM and 32X SDRAM go in SDRAM chip 0, the 32X framebuffers
in SRAM words 0x00000-0x1FFFF, cart saves in SDRAM chip 0 from 0x1800000 (`gb_save.sv`), never block
RAM. Do not apply the Pocket's area/audio trims (area_aggressive, audio_lite, no_genmix).

## Conventions

- **Never commit BIOS or ROM data**, including `.mif`/`.hex` conversions. The bitstream carries no
  BIOS: the firmware loads the three files at run time through patch 0011's load port. The
  `BIOS_MIF` preload (`tools/gen_bios_mif.py` into the gitignored `build/bios_mif/`) is for
  simulation only.
- Clocks: clk_sys 53.693 MHz (MCLK), clk_ram 107.386 MHz, one MMCM with aligned rising edges.
  clk_ram samples clk_sys requests only on the edge in mid clk_sys cycle (`sys_tog`), which the
  XDC's multicycle hold exceptions rely on. NTSC only.
- `rtl/gamebub/compat` is used only for synthesis; the Questa benches use the Intel models.
- Licensing: the project is GPL-3.0. `NOTICE.txt` lists every third-party component in the
  bitstream; update it with any new third-party code. Florin's gamebub-saturn code is
  GPL-3.0-or-later; check any other source's license before copying from it (see `PORTING.md`).
- Reference repos are read-only, in `../ref` (mounted at `/work/ref` in the container).
