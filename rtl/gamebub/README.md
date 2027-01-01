# Game Bub specific RTL

## shell/

The console in the Game Bub framework. `chisel/src/S32xCore.scala` declares the framework's interfaces
and instantiates `gb_s32x_shell`; the define `GENESIS_ONLY` leaves the 32X out.

| File | What it does | Bench |
|---|---|---|
| `gb_s32x_shell.sv` | top: connects the parts below to `s32x_system`, SDRAM power-up wait, unused ports tied off | `sim/genesis` (`VARIANT=s32x` for the full one) |
| `gb_clocks.sv` | one MMCM for all clocks, with the SDRAM pin clock's phase | `sim/genesis` (not the display and SPI clocks: Vivado's timing report shows their periods) |
| `gb_host.sv` | HostV0: commands, settings, ROM and 32X BIOS loaders, and the ROM read-back check (red screen when it fails) | `sim/gb_host` |
| `gb_save.sv` | the cart's save memory: SRAM in the SDRAM, EEPROM in LUT RAM, and the 64 KB save file that the host loads and reads back | `sim/gb_save`, `sim/gb_host` |
| `gb_sram_check.sv` | power-up test of the SRAM that holds the 32X framebuffers (magenta screen when it fails) | `sim/sram_check` |
| `gb_video.sv` | VideoV0: 320 x 224 at 15 bits, 256-wide modes centered | `sim/gb_video` |
| `gb_input.sv` | InputExtendedV0: 3- and 6-button pads, two layouts | `sim/gb_input` |

## compat/

Vivado replacements for the Intel primitives in the patched S32X_MiSTer graph. Synthesis only
(`synth/files.f`); the Questa benches compile the originals against Intel's altera_mf models. The
Verilator build of `sim/vdp` uses `altera_compat.sv` in their place (it compiles; see `PORTING.md`
for why that bench does not run under Verilator).

| File | Replaces | Notes |
|---|---|---|
| `altera_compat.sv` | `altsyncram`, `altdpram`, `scfifo`, `altddio_out` | Derived from Florin's `gb169/compat/altera_compat.sv` (gamebub-saturn, GPL-3.0-or-later) |
| `s32x_bram.sv` | `dpram`, `dpram_dif`, `obj_cache` (`bram.vhd`), `mlab` (`mlab.vhd`) | Written for this port; modeled on `md_bram.sv` (Gamebub-MegaDrive-Core) |

Differences from Florin's Saturn version, all for the 32X's instances:

- `altsyncram` reads write-first on the port that writes, as `NEW_DATA_NO_NBE_READ` asks. The
  Saturn version is read-first, which was fine for its area-only builds but not for a playable
  core.
- Every 32X `altsyncram` has a single byte-enable lane, so wider byte enables, mixed widths,
  output registers and init files are elaboration errors instead of approximations. The 32X BIOS
  memories take no init file in synthesis: patch 0011 loads them at run time.
- `scfifo` is new: the 32X VDP's 8 x 35 show-ahead command FIFO (`VDPFIFO`, an MLAB in Quartus).
- `altddio_out` is new: `sdram.sv` forwards `SDRAM_CLK` through it; here it is an ODDR per bit.
- Florin's small-memory rule is kept: a memory of at most 2048 bits that is not true dual port goes
  to distributed RAM, as Quartus would put it in an MLAB.

`s32x_bram.sv` keeps the VHDL entities' names, generic order (upstream instantiates them
positionally) and port defaults, so `gen.sv` and `vdp_mem.v` connect unchanged. `md_bram.sv` could
not be used as is: its `dpram` has no port defaults (`gen.sv` leaves `enable_a`, `enable_b` and
`data_b` open, which Vivado ties to 0) and stores whole bytes only (the VDP uses 7-, 9- and 35-bit
RAMs). The mixed-width `dpram_dif` maps the narrow port's lower address to the wide word's low bits,
Altera's mapping: the Genesis VDP reads the even VSRAM entry (plane A) from bits 10:0. `sim/compat_ram`
checks it against Intel's model.
