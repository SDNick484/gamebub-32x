# M2 step 1: Genesis-only shell and first bitstream (design)

Issue #1. Approved by the owner on 2026-12-28, including patch 0015 and the ROM read-back check.

## Intent

Prove clocks, ROM loading, SDRAM at CL3, video, audio, and input on a Game Bub rev 4 with the
Genesis alone, before the 32X adds its own problems. The result is a bitstream and an SD card folder
the owner can test. Nothing counts as working on hardware until the owner reports it.

Not in this step: saves, BIOS loading, the 32X on hardware, PAL clocks, CL2.

## Constraints

- `framework/` and the `rtl/S32X_MiSTer` submodule are never modified or committed in; upstream changes are
  patches in `rtl/patches`.
- The Mega Drive core is a design reference only (GPL-2.0 text, no "or later"): no code is copied.
  The Saturn port's Game Bub files are GPL-3.0-or-later and may be reused with credit in `NOTICE.txt`.
- Stop and report if the integrated build exceeds 135 RAMB36, if timing misses by more than about
  0.5 ns after normal fixes, if the framework would have to change, or if a fix needs a functional
  change to the SH-2 or the 32X VDP.

## Approaches

1. **SystemVerilog shell, thin Chisel class (chosen).** The logic is in `rtl/gamebub/shell/`, so Questa
   tests the code that ships. Chisel only declares the framework interfaces.
2. Shell logic in Chisel, like the Mega Drive core. Every bench would need generated Verilog first.
3. For the build, a staged source directory passed to the framework's `build_core.py`. Rejected: it
   can't set the file order, VHDL-2008, or the `GENESIS_ONLY` define.

## Modules

| Module | Job |
|---|---|
| Chisel core classes | Declare ClocksV0, VideoV0, AudioV0, HostV0, InputExtendedV0 (2 slots), SdramV0 (1 chip). Two variants: Genesis-only (no SRAM interface, so the framework deselects the SRAM) and full 32X |
| Shell top | MMCM, power-up delay, resets, and wiring of the blocks below to `s32x_system` |
| Host block | Address map, commands, 32-bit host writes to 16-bit ROM writes paced by the SDRAM's busy, ROM read-back check |
| Video bridge | Core pixels to VideoV0 |
| Input map | Framework buttons to the core's pad format |

## Clocks

One MMCM: 50 MHz x 23.625 = 1181.25 MHz VCO (the -1 speed grade allows 600 to 1200 MHz).

| Clock | Divider | MHz |
|---|---|---|
| clk_sys | 22 | 53.6932 |
| clk_ram, rising edges aligned with clk_sys | 11 | 107.3864 |
| SDRAM pin clock, phase about 213 degrees | 11 | 107.3864 |
| SPI | 7 | 168.75 (the framework wants more than 160) |
| Display | 40 | 29.53 (allowed: 25.8 to 35.0) |

The SDRAM phase starts from the Saturn port's window, measured on one rev 4 board at 114.58 MHz:
3.01 to 8.44 ns. Scaled to 107.39 MHz it is roughly 3.6 to 9.0 ns; 212.73 degrees is 5.50 ns. MMCM
steps are 4.09 degrees. Pin timing decides the final value.

## SDRAM (patch 0015)

`sdram.sv` gets split data pins and a separate pin clock input (under a define, so the existing benches
keep the inout port), one I/O register per pin, and a free-running input register on DQ. Read latency
in clk_ram cycles does not change. The planned CL2 restore becomes 0016 or later.

The controller has no power-up wait of its own. The shell holds its init for 200 us and reports
"initializing" to the host until enough refreshes have run. Chip 1 stays deselected.

## Host map

| Address | Use |
|---|---|
| `0x00002000` | write 1: console reset |
| `0x00002004` | settings: region, pad type, button layout, FM chip, audio filter |
| `0x30000000` | ROM, up to 8 MB |
| `0x40000000`, `0x50000000` | reserved for saves and BIOS |
| `0xF0000000` | command buffer, 8 words |

Commands: get status, setup complete, run, halt, focus, and file write start and end for the ROM. Any
other command returns an error. The game keeps running behind the firmware's menu.

**ROM read-back check.** The shell sums the words as they are written, reads the ROM back from SDRAM
after the load, and compares. The console stays in reset until the check ends. Commands are answered
during the check, because the firmware times out after 10 to 100 ms. A mismatch shows a solid red screen.

## Video, audio, input

- 320x224, 15-bit color (the top 5 bits keep all 15 Genesis levels distinct). 256-wide lines get 32 black
  pixels on each side; 240-line modes are cropped to the middle 224. No memory.
- The VDP's vblank changes 16 pixels before the end of a line, so the bridge decides at the start of
  each line whether it is visible.
- Audio goes straight to AudioV0.
- 6-button pads by default: A/B/C on Y/B/A, X/Y/Z on L/X/R, Mode on Select. Settings offer 3-button pads
  and a second layout (A/B/C on B/A/R, X/Y/Z on Y/X/L).

## Build

The container gets a JDK, curl, and `edalize==0.6.7`; caches live in `<parent>/cache`, outside the repo
and `$HOME`. Our Vivado script reads the board file list and the bitstream tagging from the framework's
`build_core.py`, and the core's list from `synth/files.f`. It fails on black boxes, on a timing exception
that matches no cells, and on pin registers that are not in I/O cells.

## Verification

- Questa benches: host block, video bridge, input map, SDRAM pin layer, and the whole Genesis-only
  shell running the pad-test ROM (a new bench, because `sim/system` always loads the BIOS files).
- The four existing benches and `synth/lint.sh` still pass.
- A timing-clean Genesis-only bitstream, and synthesis of the full 32X variant in the same shell to
  confirm the 123 RAMB36 sum.

## Main risk

The rev 4 board traces have not been measured. The SDRAM pin constraints use the data sheet plus the
Saturn port's trace allowances, so passing timing does not prove the pins work.
