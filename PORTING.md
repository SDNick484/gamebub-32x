# Porting the 32X core to Game Bub (rev4)

Status of milestone M1 (fit study): **done, and it fits.** Vivado 2025.2 synthesizes and routes the
core out of context, timing is met, and the core plus the framework need 123 of 135 RAMB36 at 15-bit
color. The four Questa benches pass on the vendored Pocket versions and on the Game Bub versions.
Nothing has run on hardware yet. To reproduce (install the tools first, `tools/container/README.md`):

```sh
tools/container/run.sh env S32X_IMPL=1 vivado -mode batch -source synth/synth_s32x.tcl   # build/synth/*.rpt
for b in fb_sram sdram sdram_front vdp; do tools/container/run.sh sim/run.sh $b; done
```

Target: xc7a100tcsg324-1 (63,400 LUTs, 126,800 FFs, 135 RAMB36, 240 DSP48E1), clk_sys 53.693 MHz
and clk_ram 107.386 MHz from one MMCM, NTSC only.

## 1. Fit

### Block RAM (measured, the binding constraint)

In RAMB36 equivalents (a RAMB18 counts 0.5):

| | 15-bit color | 12-bit color |
|---|---|---|
| Core (`s32x_system`: 37 RAMB36 + 19 RAMB18) | 46.5 | 46.5 |
| Framework | 76.5 (75 + 3 RAMB18) | 59.5 (57 + 5 RAMB18) |
| **Total, of 135** | **123** (91%) | **106** (79%) |
| Free | 12 | 29 |

So 15-bit color fits, and 12-bit color is a fallback worth 17 RAMB36. If more is needed, the largest
single saving is the 64 KB 68000 work RAM (16 RAMB36): the MD core's `md_sram_64k` shows it can live
in the SRAM, which here has room above the save area but shares bandwidth with the framebuffers.

The two halves were synthesized separately and added; the first integrated build (M2) must confirm the
sum. The framework number is the whole rev 4 top (`top_handheld`), generated from the unmodified
framework with the demo core's video port set to 320 x 224 at each depth, and synthesized with the
framework's own constraints. The demo core itself uses no block RAM.

Core memories (`build/synth/ram.rpt`):

| Memory | Geometry | RAMB36 |
|---|---|---|
| 68000 work RAM (`gen.sv`, 2 x `dpram #(15)`) | 2 x 32K x 8 | 16 |
| VDP VRAM (`gen.sv`, `dpram #(16,8)`) | 64K x 8 | 16 |
| Z80 RAM (`gen.sv`, `dpram #(13)`) | 8K x 8 | 2 |
| VDP sprite info, VSRAM | 64 x 35, 64 x 11 | 2 |
| VDP sprite cache, CRAM, sprite visibility | 4 lanes of 128, 64 x 9, 64 x 7 | 3 (6 RAMB18) |
| FX68K microcode (the nanocode ROM went to LUTs) | 1024 x 17 | 0.5 |
| YM2612 sine and exponent tables (`jt12`) | 256 x 12, 256 x 10 | 1 |
| SH-2 caches, 2 CPUs (`CACHE_RAM`) | 2 x 4 x 1K x 8 | 4 |
| 32X SH-2 BIOS (`SHROM`, loaded by patch 0011) | 2K x 16 | 1 |
| 32X 68K BIOS (`MDROM`), palette (`VDPPAL`) | 128 x 16, 256 x 16 | 1 |
| SH-2 cache tags, LRU, register files, 32X VDP and PWM FIFOs, SDRAM line buffer | small | 0 (LUTRAM, registers) |
| 32X framebuffers, cart ROM, 32X SDRAM, cart save memory | external | 0 (SRAM, SDRAM) |
| **Core** | | **46.5** |

The VDP's small memories (sprite info, VSRAM, sprite cache, CRAM, visibility) take 5 RAMB36 and are
almost empty. Each has a single write port, so they could move to LUTRAM; not tried.

Framework memories:

| Memory | 15-bit color | 12-bit color |
|---|---|---|
| 2 framebuffers, 320 x 224 = 71,680 entries each | 2 x 35 | 2 x 26.5 |
| Overlay, 360 x 240 x 2 bits | 5.5 | 5.5 |
| 2 SPI FIFOs (`XpmFifoAsync`) | 1 | 1 |
| **Framework** | **76.5** | **59.5** |

### Logic (measured, routed out of context)

| Block | LUT | FF | RAMB36 | RAMB18 | DSP |
|---|---|---|---|---|---|
| **`s32x_system`** | **24,860** (39%) | **16,204** (13%) | **37** | **19** | **32** (13%) |
| `S32X` | 14,243 | 7,832 | 1 | 10 | 14 |
| - `MSH` (master SH-2) | 6,559 | 3,406 | 0 | 4 | 7 |
| - `SSH` (slave SH-2) | 6,825 | 3,401 | 0 | 4 | 7 |
| - `s32x_if` | 510 | 744 | 1 | 1 | 0 |
| - `S32X_VDP` | 247 | 264 | 0 | 1 | 0 |
| `gen` (Genesis) | 9,976 | 7,007 | 36 | 9 | 18 |
| - `M68K` | 3,213 | 1,472 | 0 | 1 | 0 |
| - `fm` (YM2612) | 1,728 | 1,237 | 0 | 2 | 0 |
| - `vdp` | 1,529 | 1,344 | 2 | 6 | 0 |
| - `Z80` | 1,489 | 355 | 0 | 0 | 0 |
| `cart` | 110 | 115 | 0 | 0 | 0 |
| `s32x_sdram_front` | 110 | 222 | 0 | 0 | 0 |
| `sdram` | 167 | 650 | 0 | 0 | 0 |
| `fb_sram` | 51 | 193 | 0 | 0 | 0 |

The framework top adds about 2,700 LUTs without the demo core.

### Timing (measured, out of context)

Worst slack in ns, all constraints met:

| Clock | Synthesis: setup | hold | Routed: setup | hold |
|---|---|---|---|---|
| clk_sys, 53.693 MHz (18.624 ns) | 2.195 | 0.172 | 0.456 | 0.038 |
| clk_ram, 107.386 MHz (9.312 ns) | 3.518 | 0.207 | 2.735 | 0.098 |
| clk_sys to clk_ram | 3.018 | 0.244 | 1.033 | 0.240 |
| clk_ram to clk_sys | 2.869 | 0.295 | 1.404 | 0.155 |

**These numbers leave out the paths through 216 latches.** Four `always_comb` cases in each SH-2's
`SH_core.sv` (`temp`, `SCR_VAL`, `MA_ADDR`, `MA_WD`) cover only the enum's named values, so Vivado
infers latches gated by pipeline registers, not a clock, and does not time through them. `SH_pkg.sv`
never produces the missing values. A measurement copy with the last named value of each case made
the `default` has no latches, so every path is timed: clk_sys setup is 1.355 ns after synthesis and
**0.851 ns routed** (clk_ram 2.809, clk_sys to clk_ram 0.907), with the same block RAM. So the untimed
paths hide no violation, but each build would have to be trusted on that point (section 5).

## 2. Simulation

All four benches pass in Questa Altera Starter 2025.2, on the vendored Pocket sources before any
change (commit 22c10e0) and on the Game Bub versions:

| Bench | Vendored (Pocket) | Game Bub |
|---|---|---|
| `sim/fb_sram` | PASS | PASS |
| `sim/sdram` | PASS, 2 passes, 0 model errors | the same |
| `sim/sdram_front` | PASS, 71,810 read and 12,184 write beats, read miss 14.3 MCLK average, 82.0 worst | the same |
| `sim/vdp` (differential, upstream VDP + fb_sram) | PASS, 6 frames, 0 pixel mismatches | PASS, 6 frames, 0 pixel mismatches |

The last three did not compile with the Pocket's `sim/run.sh` as it was: Questa 2025.2 rejects
upstream's implicitly static variables (vlog-2244, a suppressible error). The vendored runs passed the
flag through `VLOG_DEFS`, with no file changed; `sim/run.sh` now has it, as `sim/system/run.sh`
already did.

`fb_sram`, worst latency from request to captured data, in MCLK:

| Path | Deadline | Pocket version, Questa | Game Bub, Questa | Game Bub, Verilator |
|---|---|---|---|---|
| SH-2 read | 6 | 4.25 | 3.25 | 3.25 |
| Display read | 8 | 6.25 | 4.25 | 4.25 |

Other benches: `sim/system` (and `sim/regress`, which runs it) drives the Game Bub ports, with the SRAM
model and the Pocket's `s32x_save_ram.sv` as the cart save memory; it needs the BIOS dumps and test
ROMs, and has not been run here. `sim/save_ram` is unchanged. `sim/memtest` is removed with the
Pocket's memory self-test it covered.

Verilator stays a smoke test for `fb_sram` only: it does not keep `VDP.sv`'s initialized variables
static, so `sim/vdp` never gets a bus acknowledge there, and it does not build the sdram benches'
tristate buses.

The Game Bub SRAM model (`sim/common/gb_sram_model.sv`) has 10 ns access and board delays, and checks
every write-pulse, setup, hold, turnaround and bus-contention rule over 37 ms of random traffic.

The arbitration is the Pocket's (SH-2 read, then display read, then writes; only an SH-2 read may
abort a display read); only the pin layer changed (section 3).

## 3. What changed for Game Bub

- `rtl/s32x/fb_sram.sv`: the framebuffer SRAM pin layer is Florin's (`saturn_sram_fb.sv`): fabric
  stage, IOB output and input registers, WE from an ODDR (falls mid first clk_ram cycle, rises mid
  second), one word per two clk_ram cycles and an idle cycle on each bus turnaround. Pins are the
  framework's SramV0 signals; the framebuffers are SRAM words 0x00000-0x1FFFF.
- `rtl/s32x/s32x_system.sv`: SramV0 ports; the cart save memory leaves block RAM (the Pocket's
  `s32x_save_ram.sv` is no longer instantiated) and its two buses become ports for the shell to put
  in SRAM words 0x20000-0x3FFFF or SDRAM; the memory self-test variant is gone; `GENESIS_ONLY`
  stays for the M2 bring-up.
- `rtl/patches/0013-vivado-syntax.patch`: syntax only (see `rtl/patches/README.md`). Of Florin's
  SH-2 Vivado fixes, the `DMAC.sv` array rewrite applies; the `WDT.sv` fixes are already in this
  upstream revision; `DBG_BREAK` is DEBUG-only here. His VEC_ADDR adder (GB-184, never passed its
  equivalence test), BSC vector-request change (GB-258, functional) and diagnostics are not
  ported. The bare `` `elsif `` in `SH_core.sv` is fixed to `` `else ``, which is what Quartus
  built: a strict preprocessor would drop the register-file read address.
- `rtl/gamebub/compat/`: the Intel primitive replacements (`rtl/gamebub/README.md`).
- `synth/`: OOC flow (`synth_s32x.tcl`, `files.f`, `s32x_ooc.xdc`, `lint.sh`). The XDC carries the
  Pocket's multicycle and false paths over (sdram to the 32X interface, mid-edge sampling
  registers, the line buffer).
- `tools/container/`: the build container.

## 4. Replacing the Pocket glue (M2 plan)

The Pocket-only parts (`core_top.v`, agg23's loaders and I2S, the PLL) are not ported. Their Game
Bub counterparts, following the MD core's shell (`chisel/src/megadrive/HandheldMegaDrive.scala`):

| Pocket | Game Bub |
|---|---|
| APF data slots: ROM, 3 BIOS files, saves | HostV0: the firmware writes the ROM to SDRAM chip 0 through `rom_wr*`, the three BIOS files through patch 0011's `bios_wr*` port (none in the bitstream), and the save file into SRAM words 0x20000-0x3FFFF while the core is held in reset; it reads the save back the same way |
| `sound_i2s.sv` | AudioV0 (MD's `md_audio_bridge.sv` pattern): `audio_l/r` at the core rate into the framework |
| video formatter, scaler slots | VideoV0 through an `md_video_bridge.sv`-style bridge: the core's 320 x 224 (or 256 x 224) RGB with `ce_pix` written into the framework framebuffer at 15-bit color |
| pad mapping | InputExtendedV0 (MD's `md_pad_io.sv`): 3- and 6-button pads |
| `pll_core.v` | Game Bub MMCM (MD's `Mmcm.scala`): 53.693 and 107.386 MHz, rising edges aligned |
| SDRAM pins | SdramV0 (`dataIn/dataOut/dataDir`): an adapter around `sdram.sv`'s `SDRAM_DQ`; chip 0 only, CL3 / tRCD 3 (patch 0002) until hardware validates CL2 (planned patch 0014+) |
| `s32x_save_ram.sv` (block RAM) | a small arbiter giving `cart_sram_*` (with `cart_sram_busy`) and `cart_eeprom_*` the SRAM upper half, interleaved with `fb_sram`'s idle slots; or `sdram.sv` port 2 as on MiSTer |

### M2 steps

1. Genesis only (`GENESIS_ONLY`): MMCM, HostV0 ROM load, VideoV0, AudioV0, InputExtendedV0,
   SDRAM adapter. Boot a Genesis game on hardware; confirm SDRAM at CL3 and video timing.
2. Add saves (SRAM upper half) and check them across power cycles.
3. Turn the 32X on: fb_sram on the real SRAM, BIOS loading, the 32X test set from the Pocket's
   `docs/game-matrix.md`. Compare against the Pocket on the same games.
4. After hardware validation at CL3, patch 0014: CL2 (and the matching 0008 line-read timing).

## 5. Open risks

- **SH-2 latches.** The paths through them are untimed (section 1). Giving the four cases in `SH_core.sv`
  a `default` would close the gap; it is an inference fix for values that never occur, but it touches
  the SH-2, so it waits for the owner's decision.
- **Out-of-context numbers.** Block RAM is the sum of two separate builds, and routed timing has no I/O,
  clock tree or framework around it. With 12 RAMB36 free and 0.46 ns routed slack, the integrated M2
  build has to confirm both.
- **SDRAM and SRAM pins.** Their timing is excluded here. `fb_sram`'s IOB registers and ODDR help the
  SRAM pins; the SDRAM pins need their own IOB packing in M2.
- **Vivado accepts what Quartus did.** Use before declaration (`CACHE.sv`, `sdram.sv`, `VDP.sv`) and
  initialized variables inside `always` blocks synthesize with warnings only (Synth 8-6901, 8-10180).
  That the latter power up with their initial values is not checked in the netlist.
- **`dpram_dif` lane order** follows Altera's documented mapping but is not yet compared against
  Intel's simulation model.
- **SRAM bandwidth for saves.** Cart SRAM accesses must share the SRAM with the framebuffers
  without breaking the 6 MCLK SH-2 read deadline; the arbiter is M2 work.
- **Licensing of the MD core.** Its LICENSE is the GPL-2.0 text with no "or later", while it is
  derived from GPL-3.0 code. Nothing from it is copied here (its shell is the model for M2); if M2
  copies any of it, clarify with its author first.
- **Florin's GB-258 BSC fix** (functional, SH-2 vector requests) is not ported; if a 32X game
  shows the symptom it fixed on the Saturn, revisit.

## 6. Files reused, by source

| From | Files | License |
|---|---|---|
| armyofgnomes/analogue-pocket-32x @ bf1ca098 | `rtl/s32x/` (s32x_system, fb_sram, s32x_sdram_front, s32x_save_ram), `rtl/patches/0001-0012`, `sim/`, `tools/prepare_upstream.sh`, `tools/gen_bios_mif.py` | GPL-3.0 |
| MiSTer-devel/S32X_MiSTer @ b438679 | submodule `rtl/S32X_MiSTer`, patched at build time | per file (`NOTICE.txt`) |
| gamebub-saturn (Florin) | `saturn_sram_fb.sv` pin layer (in `fb_sram.sv`), `gb169/compat/altera_compat.sv` (in `rtl/gamebub/compat/altera_compat.sv`), the `DMAC.sv` fix (in patch 0013), `synth_saturn.tcl` (model for `synth/synth_s32x.tcl`) | GPL-3.0-or-later |
| Gamebub-MegaDrive-Core | design reference only: `md_bram.sv` (model for `s32x_bram.sv`), the shell files for M2 | GPL-2.0 text (see risks) |
| gamebub/core-example | repo template, `framework/` submodule (unmodified) | CERN-OHL-S-2.0, or GPL-2.0-or-later (used here, for GPL-3.0 compatibility) or CERN-OHL-W-2.0 by `framework/LICENSE` |
