# Local patches to S32X_MiSTer

`rtl/S32X_MiSTer` is a git submodule of https://github.com/MiSTer-devel/S32X_MiSTer
pinned to a specific commit (see `git submodule status`). We never commit changes inside it.
Instead, each local modification is a patch here, applied in name order by
`tools/prepare_upstream.sh`. The Vivado flow (`synth/synth_s32x.tcl`) runs it before reading
sources. Patches 0001-0012 come from the Analogue Pocket port unchanged; 0013 on are Game Bub's.

| Patch | Why |
|---|---|
| `0001-bram-no-runtime-mod.patch` | Turn off `ENABLE_RUNTIME_MOD` in `bram.vhd`. That MiSTer debug aid pulls a JTAG hub into the design (~58 ALMs, REQ-ARCH-04) |
| `0002-sdram-pocket-timing.patch` | `sdram.sv`: tRCD 3 cycles and CAS latency 3 at 107 MHz for the Pocket's SDRAM (the values openFPGA-Genesis uses on hardware) |
| `0003-bios-from-generated-mif.patch` | `MDROM.v`/`SHROM.v` load `core/bios_mif/*.mif`, generated from the gitignored `bios/` by `tools/gen_bios_mif.py`, instead of upstream's bundled BIOS `.mif` files (REQ-LEGAL-03, REQ-APF-03a). Since patch 0011 the `.mif` preload is used by the simulations only (`BIOS_MIF`) |
| `0004-export-fb-swap.patch` | `VDP.sv`/`32X.sv`: export the VDP's framebuffer-swap bit `FS` as `FB_FS`, so `fb_sram.sv` knows which framebuffer is being drawn and can prioritize it (REQ-MEM-02) |
| `0006-vdp-fill-after-fifo.patch` | `VDP.sv`: an auto-fill starts only after queued FIFO framebuffer writes have drained, the FIFO doesn't drain during a fill, and `FEN` also covers a fill that is pending. With the SRAM framebuffers, a FIFO write that overlapped a fill start was cut short; upstream also drops such writes (found by `sim/vdp`, REQ-MEM-02) |
| `0007-sdram-mid-edge-sampling.patch` | `sdram.sv`: new `mid` input. Requests come from the clk_sys domain; on the clk_ram edge in mid clk_sys cycle (derived in `s32x_system.sv`) every port's address, data and strobes go straight into input registers, and requests are recognized from those on the next edge. The edge coinciding with clk_sys only re-sampled them under a zero-margin hold check (failed by 0.36 ns), and the long requester paths (68K bus arbiter through the cart mapper) didn't fit in half a cycle with the edge-detect logic in front (failed setup by 0.38 ns). `busy` also covers a sampled request not yet recognized, so it rises when it did before. `core_constraints.sdc` relaxes the hold check on the input registers (REQ-CLK-01) |
| `0008-sdram-line-read.patch` | `sdram.sv`: a port-0 read with `line0` set fetches 8 words with one row activation and 8 back-to-back column reads (auto-precharge on the last), returned on `dout0_line`. `s32x_sdram_front.sv` maps the 32X SDRAM so a 16-byte SH-2 cache line is 8 columns of one row, and fills its line buffer with one such read: a read miss drops from about 72 MCLK (8 single-word requests) to about 14 MCLK (REQ-MEM-03, REQ-S32X-08) |
| `0009-if-rom-wait-rising-edge.patch` | `IF.sv`: `ROM_WAIT` (busy of the cart ROM or cart SRAM port) is sampled on the rising clk_sys edge instead of the falling one. The path from the SH-2 bus address through the cart mapper's SRAM decode had half a cycle and failed setup (−0.43 ns) once the per-game cart quirks were wired up. The arbiter only waits for `ROM_WAIT` to rise and then fall, so this only shifts when the edges are seen (REQ-CLK-01) |
| `0010-cart-eeprom-external.patch` | `cart.sv`: the serial EEPROM's 1 KB storage (an internal `spram`) becomes ports (`EEPROM_A/D/WE/Q`), so `s32x_save_ram.sv` can hold it in the save RAM that the Pocket loads and saves (REQ-SAVE-01). Same one-clock read latency as the `spram` |
| `0011-bios-load-port.patch` | `MDROM.v`/`SHROM.v` become dual-port RAMs with a load port, plumbed out through `IF.sv` and `32X.sv` (`BIOS_WE/A/D`), so the Pocket loads the BIOS from the SD card and the bitstream carries none (REQ-APF-03b). The `.mif` preload remains only under the simulation define `BIOS_MIF`. Supersedes patch 0003's init-file path for synthesis |
| `0012-export-aden.patch` | `IF.sv`/`32X.sv`: export the adapter-enable bit `ADEN`, so `core_top.v` can show the missing-BIOS screen only when a game actually switches to 32X mode (Genesis games don't need the BIOS) |
| `0013-vivado-syntax.patch` | Vivado/strict-SV syntax only, no functional change under Quartus: `SH_core.sv`'s bare `` `elsif `` becomes `` `else `` (what Quartus does with it; a strict preprocessor drops the non-DEBUG `REGS_RAN` assign), `DMAC.sv` (Florin's gamebub-saturn fix) and `teamplayer.sv` get per-element assigns instead of unpacked net arrays declared with initializers, `EEPROM_24CXX.sv` declares its procedurally assigned `dbg_last_state` as `output reg`, `cheatcodes.sv` does the same for the four nets it assigns in `always_comb` (`genie_ovr`, `genie_data`, `dup_index`, `found_dup`), and `sdram.sv` drives its `inout` `SDRAM_DQ` from data and output-enable registers (an inout port must be a net) |
| `0014-sh2-case-defaults.patch` | `SH_core.sv`: the last named value of four `case` statements (`temp`, `SCR_VAL`, `MA_ADDR`, `MA_WD`) becomes the `default`. The cases cover only the enums' named values, so Vivado inferred 108 latches per SH-2 and did not time the paths through them. Inference only: `Decode()` never produces the other values (checked for every opcode, state, branch condition and version) |
| `0015-sdram-iob-pins.patch` | `sdram.sv`: every SDRAM pin gets its own register that Vivado can put in the I/O cell (DQM has copies of `A[12:11]`, and the address is held between commands in a separate copy; read data is captured by one free-running register), and commands power up as NOP. While `init` is high no command goes out (before, the setup also ran at power-up, whatever `init` said), so the shell can give the chip its 200 us wait (with DQM high); the setup then includes the 8 refreshes the data sheet asks for. With `SDRAM_SPLIT_DQ`, the data pins are split into in, out, and output enable, and the chip clock is forwarded from its own input `clk_sdram`, whose phase the Game Bub shell sets. Without the define the ports are unchanged. Cycle-identical to the earlier version, also in read latency (checked in lockstep with random traffic on all four ports) |
| `0016-eeprom-24c02-protocol.patch` | `EEPROM_24CXX.sv`, `cart.sv`: the serial EEPROM follows the data sheets for the 24C02 and 24C04 (NBA Jam, NFL Quarterback Club). Before, the repeated START of a read was taken for data and written into the memory, a read after STOP and START returned an old byte first, and the device and address bytes got no acknowledge. Also the 24C04 of the Genesis NBA Jam TE (map `1111`), and the chip answers through the 32X's bank at 0x900000: a cart sees no A22 and A23, and there the write strobes fall before the cart is selected. The carts with a switch between ROM and EEPROM (maps `1xxx`) keep the ROM at 0x300000 and up. Checked by `sim/eeprom` |

Removed: `0005-sh2-ubc-disable.patch` turned off both SH-2s' User Break Controller (UBC) to save
~245 ALMs, assuming only debuggers use it. Upstream's UBC is just its registers (the break
interrupt is tied off), and After Burner Complete keeps its PWM sample-buffer index in the UBC's
BARA register at 0xFFFFFF40; with the UBC disabled the index never advanced and the PWM-played
sounds (cannon, missiles) were silent. Number 0005 stays unused.

Planned: restore CAS latency 2 (undo the CL3 part of 0002, which 0008's line read timing
depends on) as 0017 or later, only after the Game Bub's W9825G6KH-6 is validated on hardware at CL3.

To add a patch: start from a clean checkout (`git -C rtl/S32X_MiSTer checkout -- .`,
not the patched tree, or the diff will include the existing patches), edit files in the submodule, `git -C rtl/S32X_MiSTer diff > rtl/patches/NNNN-name.patch`,
then run `tools/prepare_upstream.sh` to confirm the full series applies to a clean checkout.

Licensing: S32X_MiSTer has no top-level LICENSE. fx68k, jt12/jt89 and `sdram.sv` are GPLv3,
`gen.sv`, `gen_io.sv`, the multitap files and T80 are BSD-style, the audio filters are MIT, and
the SH-2/32X sources carry no license header. `NOTICE.txt` at the repo root lists every
component that ends up in the bitstream with its license. Keeping upstream as a
submodule means this repo points at that code rather than redistributing it.
