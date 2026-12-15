# Porting the 32X core to Game Bub (rev4)

Status of milestone M1 (fit study): the RTL is adapted and the Vivado flow is written, but **no
Vivado or Questa run has happened yet**. Neither tool is installed on the development machine
(`../installers` does not exist, and the disk has about 9 GB free, too little for a 25-30 GB
Vivado install). The numbers below are a block RAM inventory, Verilator lint and Verilator
simulation; every Vivado number is still to be measured. Commands to get them:

```sh
tools/container/run.sh install-vivado && tools/container/run.sh install-questa
tools/container/run.sh vivado -mode batch -source synth/synth_s32x.tcl   # build/synth/*.rpt
for b in fb_sram sdram sdram_front vdp; do tools/container/run.sh sim/run.sh $b; done
```

Target: xc7a100tcsg324-1 (63,400 LUTs, 126,800 FFs, 135 RAMB36, 240 DSP48E1), clk_sys 53.693 MHz
and clk_ram 107.386 MHz from one MMCM, NTSC only.

## 1. Fit

### Block RAM (estimate, the binding constraint)

Core memories after the compatibility layer (`rtl/gamebub/compat`), in RAMB36 equivalents
(a RAMB18 counts 0.5):

| Memory | Geometry | Primitive | RAMB36 |
|---|---|---|---|
| 68000 work RAM (`gen.sv`, 2 x `dpram #(15)`) | 2 x 32K x 8 | 32K x 1 cascades | 16 |
| VDP VRAM (`gen.sv`, `dpram #(16,8)`) | 64K x 8 | 32K x 1 cascades | 16 |
| Z80 RAM (`gen.sv`, `dpram #(13)`) | 8K x 8 | 8K x 4 | 2 |
| VDP CRAM, VSRAM, sprite info, sprite cache (`vdp_mem.v`, `obj_cache`) | 64 x 9, 32 x 22, 64 x 7, 64 x 35, 4 x 128 x 8 | RAMB18 or LUTRAM | 0-4 |
| FX68K microcode and nanocode ROMs | 1024 x 17, 336 x 68 | RAMB18, RAMB36 | 1.5 |
| YM2612 sine and exponent tables (`jt12`) | 256 x 12, 256 x 10 | ROM, LUT or RAMB18 | 0-1 |
| SH-2 caches, 2 CPUs (`CACHE_RAM`) | 2 x 4 x 1K x 8 | RAMB18 | 4 |
| SH-2 cache tags, LRU, register file | 64 x 20, 64 x 6, 16 x 32 | LUTRAM (altdpram) | 0 |
| 32X SH-2 BIOS (`SHROM`, loaded by patch 0011) | 2K x 16 | RAMB36 | 1 |
| 32X 68K BIOS (`MDROM`), palette (`VDPPAL`) | 128 x 16, 256 x 16 (true dual port) | RAMB18 | 1 |
| 32X VDP FIFO, PWM FIFOs, SDRAM line buffer and write queue | small | LUTRAM, registers | 0 |
| 32X framebuffers, cart ROM, 32X SDRAM, cart save memory | external | SRAM / SDRAM | 0 |
| **Core** | | | **about 42-47** |

Framework (fixed cost, from `framework/src/main/scala/platform/handheld/HandheldTop.scala` and
`framework/verilog/handheld/common.xdc`):

| Memory | 15-bit color | 12-bit color |
|---|---|---|
| 2 framebuffers, 320 x 224 = 71,680 entries each, `ram_decomp power` | 2 x 35 (2K x 18 cascades) | 2 x 35 if decomposed the same way; 2 x 27 if Vivado splits 9 + 3 bits (4K x 9 and 8K x 4) |
| Overlay, 360 x 240 x 2 bits | 5.5-6 | 5.5-6 |
| SPI XpmFifoAsync, 2 x 512 deep | 1 | 1 |
| **Framework** | **about 77** | **61-77** |

| Total | 15-bit | 12-bit |
|---|---|---|
| Core + framework | about 119-124 of 135 | about 103-124 of 135 |

So the estimate fits at 15-bit color with about 11-16 RAMB36 to spare, which is why this study
continued instead of stopping. The Gamebub-MegaDrive-Core result (92 RAMB36 + 14 RAMB18 with
openXC7, 12-bit color, the same Genesis memories in block RAM) agrees with the 12-bit row. If the
real number comes out tight, the largest single saving is the 64 KB 68000 work RAM (16 RAMB36):
the MD core's `md_sram_64k` shows it can live in the SRAM, which here has room above the save area
but shares bandwidth with the framebuffers.

### LUT, FF, DSP and timing

Not measured (no Vivado). For scale: the Pocket build of the same graph is about 17.0k of 18.48k
Cyclone V ALMs with the area trims this port does not apply. `synth/synth_s32x.tcl` writes
`util.rpt`, `util_hier.rpt` (hierarchy depth 4: gen, S32X, SH-2s, VDPs, sdram, fb_sram),
`ram.rpt`, `timing.rpt` (worst setup and hold for clk_sys at 18.624 ns and clk_ram at 9.312 ns)
and `clock_interaction.rpt`. Set `S32X_IMPL=1` for post-route timing of the OOC netlist.

## 2. Simulation

| Bench | Vendored, before changes (Questa) | Game Bub version |
|---|---|---|
| `sim/fb_sram` | not run (no Questa) | Verilator: PASS |
| `sim/vdp` (differential, upstream VDP + fb_sram) | not run (no Questa) | not run: builds under Verilator, but the upstream VDP's register bus never acknowledges there (below) |
| `sim/sdram` | not run (no Questa) | not run: Verilator does not model the bench's tristate bus |
| `sim/sdram_front` | not run (no Questa) | not run: same |

Other benches: `sim/system` (and `sim/regress`, which runs it) now drives the Game Bub ports, with
the SRAM model and the Pocket's `s32x_save_ram.sv` as the cart save memory; it needs Questa, the
BIOS dumps and test ROMs, and has not been run here. `sim/save_ram` is unchanged. `sim/memtest` is
removed with the Pocket's memory self-test it covered.

`sim/vdp` under Verilator: `VDP.sv` declares initialized variables inside its register `always`
block (`bit [2:0] ACCESS_WAIT = 0;`), which SystemVerilog makes static and Verilator 5.032 does
not, so every bench bus access times out. It is a simulator gap, not an fb_sram result: the
differential VDP check is still owed to Questa.

The vendored benches were tried under Verilator at commit 22c10e0 too; they do not build there
(registered `'Z` buses, a Verilator internal error on `break` in `do/while`). Those are Verilator
limits, not bench failures, so the brief's "stop if a vendored sim fails" did not trigger, but the
baseline is unconfirmed until Questa runs.

`sim/fb_sram` with the Game Bub SRAM model (`sim/common/gb_sram_model.sv`: 10 ns access, board
delays, and checks for every write-pulse, setup, hold, turnaround and bus-contention rule): 37 ms
of random SH-2 traffic, 229,420 display reads, 33,533 SH-2 reads, 100,596 FIFO writes, 118,306
fill writes, 95 swaps, no data or timing errors. Worst latency, request to captured data:

| Path | Worst | Deadline |
|---|---|---|
| SH-2 read | 3.25 MCLK | 6 MCLK |
| Display read | 4.25 MCLK | 8 MCLK |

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

- **No Vivado result yet.** Everything in section 1 is an estimate; Vivado may infer some small
  memories differently (the `dpram_dif` RAMs have no `ram_style`, and constant-tied write ports
  must fold away for them to become LUTRAM or simple dual port).
- **Vendored baseline unconfirmed.** The Questa runs of the four vendored benches are pending.
- **Timing at 107 MHz.** The Pocket met it on Cyclone V with location constraints; Vivado on a -1
  Artix-7 is untested. `fb_sram`'s IOB registers and ODDR help the SRAM pins; the SDRAM pins need
  their own IOB packing in M2.
- **Use before declaration.** Several upstream files (`CACHE.sv`, `sdram.sv`, `VDP.sv`) use names
  before declaring them. Quartus accepts it; Vivado warns (Synth 8-6901) and is expected to accept
  it, but the first Vivado run must confirm.
- **Initialized variables inside `always` blocks** (`VDP.sv`, `32X.sv`, `gen.sv`, `sdram.sv`): static with a
  power-up value in Quartus. Verilator gets this wrong (section 2); check in the first Vivado run that
  they become registers with that initial value, not logic re-initialized every cycle.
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
