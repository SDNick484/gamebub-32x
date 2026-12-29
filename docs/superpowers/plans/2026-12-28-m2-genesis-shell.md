# M2 Genesis-only shell: implementation plan

**Goal:** a timing-clean Genesis-only bitstream for Game Bub rev 4 and an SD card folder to test it with.

**Spec:** `docs/superpowers/specs/2026-12-28-m2-genesis-shell-design.md` (approved). Its constraints apply to
every task. Executed in one session, in order; each task ends green, committed, and pushed.

## Review focus

Cases the spec implies that are easy to miss. Each has a test in the task named.

1. A ROM whose size is not a multiple of 4: the tail is written and the check still passes (task 3).
2. A second ROM load without a new bitstream: checksum, size, and red screen start over (task 3).
3. Run or reset arriving while the read-back is still going: the console waits for it (task 3).
4. A game switching between 256 and 320 wide in mid-frame: every line still gets 320 pixels (task 4).
5. A pad unplugged or the menu open: no button stays held (task 5).

## Tasks

- [ ] **1. Reproducible framework build.** `tools/container/`: add `openjdk-21-jdk-headless`, `curl`, and
  `edalize==0.6.7` to the Dockerfile; `run.sh` mounts `CACHE_DIR` (default `../cache`) at `/opt/cache` and points
  mill, coursier, and firtool there. Check: `HandheldTop DemoCore 4` generates Verilog through `run.sh`, and a
  second run downloads nothing. README updated.
- [ ] **2. SDRAM pins.** Patch 0015 and the matching ports in `s32x_system.sv` under `SDRAM_SPLIT_DQ`:
  `clk_sdram`, `SDRAM_DQ_I`, `SDRAM_DQ_O`, `SDRAM_DQ_OE`; plus `rom_wr_busy` and the loader port's read side.
  Bench `sim/sdram_pins`: shifted pin clock, setup and hold checks at the chip, single reads, line reads, writes,
  and the same latency as before the patch. The existing `sdram` and `sdram_front` benches still pass.
- [ ] **3. Host block.** `rtl/gamebub/shell/gb_host.sv`, bench `sim/gb_host` against `sdram.sv` and the chip
  model: every command and its status, unknown commands, settings, byte order, paced writes, read-back pass and
  fail (a corrupted word), and review focus 1 to 3.
- [ ] **4. Video bridge.** `rtl/gamebub/shell/gb_video.sv`, bench `sim/gb_video` with a model of the framework's
  framebuffer writer: 320 and 256 wide, 224 and 240 lines, vblank changing inside a line, red screen, focus 4.
- [ ] **5. Input map.** `rtl/gamebub/shell/gb_input.sv`, bench `sim/gb_input`: both layouts, two pads, focus 5.
- [ ] **6. Shell and Chisel classes.** `rtl/gamebub/shell/gb_s32x_shell.sv` (MMCM, delays, wiring),
  `chisel/src/S32xCore.scala`. Bench `sim/genesis`: pad-test ROM loaded through the host port, a frame captured
  from the video port, backdrop color checked for no button and for X, Y, and Z. No BIOS files.
- [ ] **7. Bitstream.** `synth/build_bitstream.py`, `synth/bitstream.tcl`, `synth/gamebub.xdc`: Genesis-only to a
  tagged `.bit` with timing met, and the full 32X variant through synthesis. Checks from the spec's Build section.
- [ ] **8. Metadata and package.** `metadata/*.json`, `tools/package.sh` to `dist/<core id>/`.
- [ ] **9. Documents and PR.** `PORTING.md`, `CLAUDE.md`, `NOTICE.txt`, `rtl/patches/README.md`; the full check list
  rerun; PR against `main` with the hardware test request; Workbench log.
