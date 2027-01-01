# Porting the 32X core to Game Bub (rev4)

Status: **M1 (fit study) is done, and it fits. M2 step 1 (Genesis only) is done: it runs on a Game Bub
rev 4** (section 4, "Hardware results"). **Step 3 (the 32X) is done too: 32X games run on the
same unit**, at 123 of 135 RAMB36 with all timing met. **Cart saves (step 2) work on it in
the first tests**; some checks are still open. Section 4 describes the shell and its build.

To build the core and its SD card folder (`dist/s32x/`; `genesis` instead of `s32x` leaves the 32X out):

```sh
tools/container/run.sh synth/build_bitstream.py s32x
tools/package.py --with-bios      # adds the local BIOS dumps: for your own card, never to publish
```

To reproduce the M1 numbers (install the tools first, `tools/container/README.md`):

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

The two halves were first synthesized separately and added. The integrated builds in the real shell
(`synth/build_bitstream.py`) confirm the sum: 112 RAMB36 + 22 RAMB18 = **123** for the full 32X variant
(routed), and 111 RAMB36 + 12 RAMB18 = **117** for Genesis only (routed). The shell itself uses
no block RAM. The framework number is the whole rev 4 top (`top_handheld`), generated from the unmodified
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
| 32X framebuffers, cart ROM, 32X SDRAM, cart SRAM | external | 0 (SRAM, SDRAM) |
| Cart EEPROM (`gb_save`) | 512 x 8 | 0 (LUTRAM) |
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
| **`s32x_system`** | **25,079** (40%) | **15,985** (13%) | **37** | **19** | **32** (13%) |
| `S32X` | 14,479 | 7,615 | 1 | 10 | 14 |
| - `MSH` (master SH-2) | 6,635 | 3,300 | 0 | 4 | 7 |
| - `SSH` (slave SH-2) | 7,000 | 3,290 | 0 | 4 | 7 |
| - `s32x_if` | 490 | 744 | 1 | 1 | 0 |
| - `S32X_VDP` | 247 | 264 | 0 | 1 | 0 |
| `gen` (Genesis) | 9,984 | 7,005 | 36 | 9 | 18 |
| - `M68K` | 3,236 | 1,471 | 0 | 1 | 0 |
| - `fm` (YM2612) | 1,753 | 1,237 | 0 | 2 | 0 |
| - `vdp` | 1,508 | 1,344 | 2 | 6 | 0 |
| - `Z80` | 1,478 | 355 | 0 | 0 | 0 |
| `cart` | 112 | 115 | 0 | 0 | 0 |
| `s32x_sdram_front` | 83 | 222 | 0 | 0 | 0 |
| `sdram` | 168 | 650 | 0 | 0 | 0 |
| `fb_sram` | 53 | 193 | 0 | 0 | 0 |

The framework top adds about 2,700 LUTs without the demo core.

### Genesis-only build in the shell (measured, routed)

`synth/build_bitstream.py genesis`, the whole rev 4 top: 13,308 LUT (21%), 10,034 FF (8%), 111 RAMB36 +
12 RAMB18 (117 of 135), 18 DSP. Worst slack in ns, all constraints met:

| Clock or pins | Setup | Hold |
|---|---|---|
| clk_sys, 53.693 MHz | 1.327 | 0.024 |
| clk_ram, 107.386 MHz (with the SDRAM read pins) | 0.877 | 0.029 |
| SPI, 168.75 MHz | 0.704 | 0.018 |
| Display, 29.53 MHz | 14.667 | 0.122 |
| HDMI pixel clock, 27 MHz | 17.792 | 0.087 |
| Board clock, 50 MHz | 11.935 | 0.131 |
| SDRAM pins out: registers in the I/O cells | 3.5 | 1.5 |
| SDRAM pins out: data direction, a fabric register | 0.347 | 1.823 |
| SDRAM pins in | 0.877 | 0.939 |

### Full 32X build in the shell (measured, routed)

`synth/build_bitstream.py s32x`, commit 9596fa8, the whole rev 4 top: 28,098 LUT (44%), 18,470 FF (15%),
112 RAMB36 + 22 RAMB18 (123 of 135), 32 DSP. Worst slack in ns, all constraints met:

| Clock or pins | Setup | Hold |
|---|---|---|
| clk_sys, 53.693 MHz | 0.250 | 0.021 |
| clk_ram, 107.386 MHz (with the memories' read pins) | 0.341 | 0.117 |
| SPI, 168.75 MHz | 1.031 | 0.121 |
| SDRAM pins out (worst: data direction) | 0.687 | 1.522 |
| SDRAM pins in | 0.877 | 0.939 |
| SRAM pins out, for reads | 0.531 | 0.599 |
| SRAM pins out, for writes (against WE) | 2.807 | 3.858 |
| SRAM pins in | 0.341 | 1.795 |

### Both builds with cart saves (measured, routed)

Commit c347714, the whole rev 4 top, all constraints met. `gb_save` takes 113 LUTs (64 of them are the EEPROM),
67 registers, and no block RAM. Worst slack in ns:

| | 32X: setup | hold | Genesis only: setup | hold |
|---|---|---|---|---|
| clk_sys, 53.693 MHz | 0.231 (inside the slave SH-2) | 0.020 | 1.410 | 0.028 |
| clk_ram, 107.386 MHz | 0.341 | 0.028 | 0.877 | 0.140 |
| SDRAM pins out (worst: data direction) | 0.553 | 1.522 | 0.205 | 1.522 |
| SDRAM pins in | 0.877 | 0.939 | 0.877 | 0.939 |
| SRAM pins out, for reads | 0.531 | 0.599 | | |
| Size | 28,461 LUT, 123 of 135 RAMB36 | | 13,587 LUT, 117 of 135 | |

The slowest path through the save logic has 1.19 ns left.

### Timing (measured, out of context)

Worst slack in ns, all constraints met:

| Clock | Synthesis: setup | hold | Routed: setup | hold |
|---|---|---|---|---|
| clk_sys, 53.693 MHz (18.624 ns) | 1.355 | 0.172 | 0.851 | 0.028 |
| clk_ram, 107.386 MHz (9.312 ns) | 3.281 | 0.207 | 2.809 | 0.112 |
| clk_sys to clk_ram | 1.307 | 0.244 | 0.907 | 0.289 |
| clk_ram to clk_sys | 3.759 | 0.295 | 1.752 | 0.119 |

The netlist has no latches, so every internal path is timed. Without patch 0014 Vivado inferred 216 in
the SH-2s, gated by pipeline registers, and did not time the paths through them. The patch gives
four `case` statements a `default` for enum values that the decoder never produces: `Decode()` was run
in Questa for all 65,536 opcodes with every state, branch condition and version (2,097,152 cases).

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

The M2 shell has its own benches, all passing in Questa:

| Bench | What it checks |
|---|---|
| `sim/gb_host` | commands, settings, ROM and BIOS load at the firmware's fastest rate, the read-back check with every kind of damage, and the save file: load, read back, no file when nothing was written, closed and running states |
| `sim/gb_save` | the save memory through the real `sdram.sv`, SRAM and EEPROM carts, with random traffic on the other ports and a read-back at a random moment (24 rounds) |
| `sim/gb_video` | each video mode pixel by pixel in the framework's 320 x 224 frame |
| `sim/gb_input` | every button in both layouts |
| `sim/sdram_pins` | patch 0015's pin layer with the shifted chip clock, setup and hold at the chip, fast and slow corner |
| `sim/eeprom` | `cart.sv` and its EEPROM model (patch 0016) against the data sheets' protocol, for every wiring and chip size, directly and through the 32X's bank |
| `sim/genesis` | the whole Genesis-only shell: SDRAM power-up, ROM load, the pad-test ROM's picture for each button and setting, and the red screen for a damaged ROM (8 cases), plus a whole save's life with our own save-test ROM, for SRAM, a 24C01, and a 24C02 wired as in the 32X NBA Jam TE: blank, read back without a halt, loaded, kept over a console reset, read back after a halt (3 cases) |
| `sim/genesis` with `VARIANT=s32x` | the same with the 32X: files through the host port, SRAM check, pad-test ROM (2 cases), red and magenta screens, and Kolibri to its first 32X framebuffer writes, with every BIOS word compared with the files, and the 3 save cases, two of them through the 32X's bank |
| `sim/sram_check` | the SRAM power-up check: 14 pin faults found, a good chip passes (all 256K words with `GOOD_ONLY`) |
| `sim/compat_ram` | `dpram_dif` against Intel's altsyncram model, random traffic |

Patch 0015 was also run in lockstep with the previous `sdram.sv`: 143,348 cycles, 0 differences.

Other benches: `sim/system` (and `sim/regress`, which runs it) drives the Game Bub ports, with the SRAM
model and the Pocket's `s32x_save_ram.sv` as the cart save memory; it needs the BIOS dumps and test
ROMs. `sim/regress` gives the Pocket's golden values (all five, Questa). Its `kolibri_sh2` value covers the
bus cycles of both SH-2s, whose order changes when the console starts a few hundred clocks later, so it only
holds for that bench; `sim/genesis` checks the master's BIOS reads instead. `sim/save_ram` is unchanged. `sim/memtest` is removed with the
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
  `s32x_save_ram.sv` is only used by `sim/system` and `sim/save_ram`) and its two buses become ports, with `sdram.sv` port 2
  next to them for the shell's `gb_save.sv`; the memory self-test variant is gone; `GENESIS_ONLY`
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
- `rtl/patches/0014-sh2-case-defaults.patch`: removes the latches Vivado inferred in the SH-2 (section 1),
  inference only.

## 4. The Game Bub shell (M2)

`rtl/gamebub/shell` (files and benches in `rtl/gamebub/README.md`), under the framework's rev 4 board top.

| Host address | Use |
|---|---|
| `0x00002000` | write 1: console reset |
| `0x00002004` | settings: [1:0] region, [2] 3-button pad, [3] second layout, [4] YM3438, [6:5] audio filter |
| `0x30000000` | cart ROM, up to 8 MB, into SDRAM chip 0 |
| `0x40000000` | cart save, 64 KB, while its file is open |
| `0x50000000` | 32X BIOS files: master SH-2 (2 KB), slave (1 KB) at `0x50000800`, 68000 (256 bytes) at `0x50001000` |
| `0xF0000000` | command buffer |

After the ROM is loaded the shell reads it back from the SDRAM and compares a position-dependent sum; the
console starts only when it matches, and the screen is solid red when it doesn't. A gross SDRAM fault
therefore shows as red. A pass doesn't rule out marginal timing: the check reads the ROM once, through the
loader's port, and a game reads for hours through another.

With the 32X, the shell also tests the SRAM once after power-up (`gb_sram_check.sv`): all 256K words through
`fb_sram`'s own pins, with data that depends on the address and with separate byte writes, 0.23 s in all. The
screen is solid magenta when it fails. It tests one access at a time, without the traffic of a game.

The BIOS files are required for every game, Genesis games too. The firmware looks for them in the core's
folder and names a missing one, or one of the wrong size, on its own screen.

**Cart saves** (`gb_save.sv`). Cart SRAM is on `sdram.sv` port 2 at 0x1800000, where MiSTer has it, and a
serial EEPROM's 512 bytes are in LUT RAM. The file is that of MiSTer's S32X core: 64 KB, each byte of save memory in an odd byte
and 0xFF in the even ones, next to the game with the extension `.sav`. The firmware loads it after the ROM and
writes it back when the player leaves the game or powers off from the menu. Details that matter:

- The firmware (1.1.0) halts the core before it leaves a game, but not before a power-off. So "file read start"
  (0x302) stops the console itself, until the next run command, and waits for a write in progress.
- If the game wrote nothing to its save memory since the load, 0x302 returns an error. The firmware then doesn't
  open the file: games without saves leave no `.sav`, and an existing one is not rewritten. A size of 0 would make
  it cut the file to nothing. The error also ends the firmware's list of files to save, so the save is the
  last entry of `files.json` (`tools/package.py` checks that).
- `exact_size` is 64 KB. The firmware names a file of any other size on its error screen and leaves it
  alone, instead of loading part of it and overwriting it later.
- The Mega Drive cores (MiSTer's current one, and the Game Bub's) use the same file name and size, but pack the
  bytes. Loaded here, such a file would look damaged to the game, which would then overwrite it. So a file with
  anything but 0xFF in an even byte makes "file write end" (0x301) fail: the firmware shows "Core command 0301
  failed", and the file stays as it is.
- MiSTer's S32X core never saved the EEPROM, so there is no file of its to match there. Patch 0016 makes the EEPROM
  model follow the data sheets for the 24C02 and 24C04 carts, which did not work at all before.
- The firmware takes any failure to open the `.sav` for a missing file. After a passing card error a game would start
  without its save, and the next save would replace the file. The core can't tell.
- A game that writes to save memory only to see whether it is there gets a 64 KB file too.

Things to know:

- Saves reach the card only when the player leaves the game or powers off from the menu. After a battery
  pull or a crash, the card still has the save from before the session; a cut while the firmware writes the file can
  damage it, because the firmware overwrites it in place.
- The firmware sends whole 32-bit words, so the last 1 to 3 bytes of a ROM whose size is not a multiple of
  4 never reach the core. Seen in the firmware's source; ROM dumps have even sizes, mostly powers of two.
- The game keeps running while the firmware's menu is open.
- A PAL-only cart starts in 50 Hz mode with region "Auto". The project is NTSC only and that mode is not
  tested; region "USA" or "Japan" forces 60 Hz.

SDRAM pins: every pin has its register in the I/O cell, except the shared output enable. The chip gets
its own MMCM clock, 233.18 degrees (6.03 ns) behind clk_ram, chosen from the routed timing: reads
have about 0.9 ns of margin on both sides, and the outputs more. The exception is the output enable: the
framework takes one direction bit for all 16 data pins, so it is a fabric register, and its setup margin
changes a little with every build. The constraints (`synth/gamebub.xdc`) are the
data sheet's -6 figures plus the Saturn port's trace allowances; the rev 4 traces are not measured.
`synth/exception_checks.tcl` fails the build when a constraint matches nothing.

SRAM pins (`synth/gamebub_32x.xdc`): every pin has its register in the I/O cell, again except the shared
output enable. Reads are split at the pins: the address is out within 8.5 ns, the chip (IS61WV25616, 10 ns
grade) takes 10 ns, 0.5 ns is allowed for the traces, and the data is taken 18.6 ns after the address was
sent. Writes are timed against WE as a clock at its own pin. Not covered by a constraint: the gap between
the chip and the FPGA driving the bus, which the controller's idle cycle provides (`sim/fb_sram` checks it).

### Hardware results

**Cart saves.** 2027-01-01, one Game Bub rev 4. Request: the eight tests of PR #8, with the packaged full build
(commit c347714). Run and observed by the owner.

| Test | Reported |
|---|---|
| Saves in a 32X game (the game was not named) | "work as expected" |
| NBA Jam, EEPROM (the version was not named) | the save worked |
| Shining Force 2 (Genesis), a new game started on this core | the save worked, "and persisted across restarts" |
| The Reset test (save, Reset from the menu, the save is still there) | done, no problem reported |
| Kolibri, a game without saves | "no issues", and no `.sav` |
| 30 minutes of play, so that the unit is warm | "everything played fine" |
| A save made with MiSTer's S32X core | not tested yet |

Not reported: whether the restarts included a power-off from the menu, and a refused Mega Drive core save.

**32X.** 2027-01-01, one Game Bub rev 4, firmware v1.1.0, the packaged full build (commit 9596fa8, SDRAM at
CL3). Run and observed by the owner, who reported: "32x works great, sounds are correct, graphics look correct,
speed seems accurate."

| Test | Reported |
|---|---|
| Kolibri, Knuckles' Chaotix, Star Wars Arcade, and Powder Riot (homebrew) | played, and covered by the report above, with no separate result for each. Kolibri and Star Wars Arcade ran for several minutes each |
| Reset from the menu, several times | works |
| Genesis games on this build | still work |
| 30 minutes of one 32X game, so that the unit is warm | done later, with no problems: see "Cart saves" above |
| Five starts from power off | no issues |

A game starts only after the ROM and SRAM checks pass. Not tested: the Dock, a second
unit, and 50 Hz mode.

**Genesis only.** 2027-01-01, one Game Bub rev 4, firmware v1.1.0. Bitstream from commit 60a1ef1 (Genesis only,
SDRAM at CL3). Run and observed by the owner.

| Test | Reported |
|---|---|
| 240p Test Suite | loads; the picture looks good, sound works, and the buttons work |
| Follow-up request: the suite's controller, RGB, and 320 and 256-wide grid screens; Sonic 2 for 10 minutes with sound, then Reset; Ultimate Mortal Kombat 3 (4 MB) started five times | "everything works great", with no separate result for each item |

A game starts only after the ROM read-back check passes, so each start is also a pass of that check.

Not reported or not tested: the dock, the "3 buttons" and other settings, a unit that has been running for hours, a second
unit, 50 Hz mode, and saves. `padtest.md` was not reported; the test suite's controller
test covers more.

The first try failed to list the core because its folder was not inside `cores/`. The firmware skips a core
it can't read, or whose folder name doesn't match its id, without a message, and it mounts the card only at
power-up.

### Replacing the Pocket glue

The Pocket-only parts (`core_top.v`, agg23's loaders and I2S, the PLL) are not ported. Their Game
Bub counterparts, following the MD core's shell (`chisel/src/megadrive/HandheldMegaDrive.scala`):

| Pocket | Game Bub |
|---|---|
| APF data slots: ROM, 3 BIOS files, saves | HostV0: the firmware writes the ROM to SDRAM chip 0 through `rom_wr*`, the three BIOS files through patch 0011's `bios_wr*` port (none in the bitstream), and the save file through `gb_save.sv` while the console is stopped; it reads the save back the same way |
| `sound_i2s.sv` | AudioV0 (MD's `md_audio_bridge.sv` pattern): `audio_l/r` at the core rate into the framework |
| video formatter, scaler slots | VideoV0 through an `md_video_bridge.sv`-style bridge: the core's 320 x 224 (or 256 x 224) RGB with `ce_pix` written into the framework framebuffer at 15-bit color |
| pad mapping | InputExtendedV0 (MD's `md_pad_io.sv`): 3- and 6-button pads |
| `pll_core.v` | Game Bub MMCM (MD's `Mmcm.scala`): 53.693 and 107.386 MHz, rising edges aligned |
| SDRAM pins | SdramV0 (`dataIn/dataOut/dataDir`): an adapter around `sdram.sv`'s `SDRAM_DQ`; chip 0 only, CL3 / tRCD 3 (patch 0002) until hardware validates CL2 (planned patch 0017+) |
| `s32x_save_ram.sv` (block RAM) | `gb_save.sv`: cart SRAM on `sdram.sv` port 2 as on MiSTer, the EEPROM in LUT RAM |

### M2 steps

1. Genesis only (`GENESIS_ONLY`): MMCM, HostV0 ROM load, VideoV0, AudioV0, InputExtendedV0,
   SDRAM adapter. **Done**, and running on hardware ("Hardware results" above).
2. Cart saves, in the SDRAM: **built, and working in the first hardware tests** ("Hardware results" above). Still
   open: a save from MiSTer, and the checks listed there as not reported.
3. Turn the 32X on (before step 2, by the owner's decision): fb_sram on the real SRAM, BIOS loading, the 32X
   test set from the Pocket's `docs/game-matrix.md`. **Done**, and running on hardware ("Hardware
   results" above). Still to do: the game list, one by one. Compare against the Pocket on the same games.
4. After longer use at CL3 on hardware, patch 0017: CL2 (and the matching 0008 line-read timing).

## 5. Open risks

- **SDRAM pins.** Timing is met with assumed trace delays. One unit works at CL3 ("Hardware results"),
  which shows that the clock phase is usable, not how much margin it has: it also ran for 30 minutes without problems, but
  other units are not tested. If the read-back check fails on one, the phase in `gb_clocks.sv` is the first thing to change.
- **SRAM pins.** Timing is met with an assumed 0.5 ns for the traces, and one unit works ("Hardware
  results"), which doesn't show how much margin there is. The power-up check finds a dead or grossly late chip, not one that fails only under a game's traffic.
- **Block RAM addresses from registers with asynchronous reset** (DRC REQP-1839 and 1840, the VDP's
  counters and FIFO): a console reset can disturb a VRAM or CRAM word. Games write both after a reset.
- **Vivado accepts what Quartus did.** Use before declaration (`CACHE.sv`, `sdram.sv`, `VDP.sv`) and
  initialized variables inside `always` blocks synthesize with warnings only (Synth 8-6901, 8-10180).
  That the latter power up with their initial values is not checked in the netlist.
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
| gamebub-saturn (Florin) | `saturn_sram_fb.sv` pin layer (in `fb_sram.sv`), `gb169/compat/altera_compat.sv` (in `rtl/gamebub/compat/altera_compat.sv`), the `DMAC.sv` fix (in patch 0013), `synth_saturn.tcl` (model for `synth/synth_s32x.tcl`), the SDRAM pin constraints of `saturn.xdc` (in `synth/gamebub.xdc`) | GPL-3.0-or-later |
| Gamebub-MegaDrive-Core | design reference only: `md_bram.sv` (model for `s32x_bram.sv`), the shell files for M2 | GPL-2.0 text (see risks) |
| gamebub/core-example | repo template, `framework/` submodule (unmodified) | CERN-OHL-S-2.0, or GPL-2.0-or-later (used here, for GPL-3.0 compatibility) or CERN-OHL-W-2.0 by `framework/LICENSE` |
