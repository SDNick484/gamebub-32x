# M2 step 2: cart saves (design)

Approved by the owner on 2027-01-01, including `exact_size` for the save file. Issue #6.

## Intent

A game's battery save (SRAM or serial EEPROM) is loaded from a `.sav` file next to the ROM, and written back
when the player exits the core or powers off from the menu. Losing or damaging a good save is the worst
outcome, so where there is a choice, the design leaves the file alone.

Not in this step: save states, autosave while playing, PAL clocks, CL2.

## Approaches

| | A. SDRAM port 2 (recommended) | B. SRAM upper half | C. Block RAM, as on the Pocket |
|---|---|---|---|
| How | The place MiSTer uses, byte addresses 0x1800000-0x180FFFF. The port exists and is tied off | A third requester in `fb_sram`, words 0x20000-0x3FFFF | `s32x_save_ram.sv` as it is |
| `genesis` variant | The same logic | Has no SRAM pins or `fb_sram`, so it would need them, or a second solution | The same logic |
| 32X framebuffers | Not touched | Shares their bus. The worst SH-2 read is 3.25 of 6 MCLK today, and every save access would add to it | Not touched |
| Power-up SRAM check | Not involved | A save must wait until the check is done (0.23 s) | Not involved |
| Block RAM | 0 | 0 | 8 RAMB36: 131 of 135 |
| Handshake with the 32X | `sdram.sv`'s busy, which `IF.sv` was written for | New | Made for it |
| Main risk | Timing: port 2's inputs are constants today, and the last build had 0.250 ns left on clk_sys | The framebuffer deadlines, which now work on hardware | No room for anything else |

**A.** It keeps the 32X picture path as it was tested on hardware, and both variants get the same code. Cart ROM
latency barely changes: the cart bus does one access at a time, to the ROM or to the SRAM. The 32X SDRAM has
priority over port 2, and can wait for at most one access in progress, as it does for a cart ROM access now.

## Design

**Cart SRAM.** `s32x_system` connects the cart to port 2 as MiSTer does. Each 16-bit word is `{0xFF, data}`, which is
already the file layout: 64 KB, 0xFF in even bytes, and data in odd bytes.

**EEPROM.** It needs its data one clock after the address, which SDRAM can't do. The mapper reaches 256 bytes at
most (address mask 0x7F or 0xFF), so it gets a 256 x 8 LUT RAM: no block RAM, and no copy in the SDRAM. In the file it is
the odd bytes from offset 0, and the rest reads 0xFF. This is the Pocket's layout. MiSTer's 32X core at our pin
keeps the EEPROM in an internal RAM and never saves it, so there is no MiSTer file to match.

**Host access.** A small new module, `gb_save.sv`, serves `0x40000000-0x4000FFFF` for loading and reading back. It
uses the console's memory port only while the console is in reset, so a switch is enough, with no arbitration and no
effect on a running game. Outside an open save file, reads return 0 and writes are ignored.

**Commands.** `FILE_WRITE_START` and `FILE_WRITE_END` accept the save's id, also while the ROM check is running. New:
`FILE_READ_START` and `FILE_READ_END`.

**Consistent read on power-off.** The firmware sends no `CORE_HALT` there, so `FILE_READ_START` stops the console itself,
waits for a save write in progress, and then answers. The console stays stopped until the next
`CORE_RUN`. In firmware v1.1.0 only exit, power-off, reboot, and the critical-battery shutdown read files back, and
none of them returns to the game.

**When a file is written.** The core remembers whether the game has written to its save memory in this session:

- Written: `FILE_READ_START` returns 65,536, and the file is written.
- Not written: it returns an error. The firmware then logs it and stops **before it opens the file**, so
  a game without saves leaves no file, and a save that didn't change is not rewritten. Returning size 0 would be
  wrong: the firmware would create an empty file, or cut a good one to 0 bytes.

This relies on the save being the last file, and the only one written back. It also covers the red and magenta screens:
the game never ran, so the file is not touched.

**`files.json`.** id 4, "Cart save", `dependent_on_0`, `sav`, `optional`, `initialize`, and 2,000 KB/s (33 ms for the
file). A 32-bit word then has 107 MCLK, for two SDRAM accesses of about 15 MCLK at worst.
`tools/package.py` learns this kind of entry, and the `genesis` variant keeps it.

**One change from the issue: `exact_size` 0x10000 instead of `max_size`.** With `max_size`, a shorter `.sav` in another
layout (an emulator's 8 KB file, for example) would load as garbage, and the game could then overwrite it. With
`exact_size` the firmware names the file on its error screen and leaves it alone. A missing file still works. The cost:
a file cut short by a power loss blocks that game until it is removed from the card. MiSTer and the Pocket write 64 KB.

## Changed while building (after the approval)

The final review found two ways to destroy a good save. Both are fixed in the same PR:

- **Saves of Mega Drive cores are refused.** They have the same name and size as ours, but another layout. Loaded
  here, the game would find damaged data and overwrite it. Such a file now fails at `FILE_WRITE_END`, so the game
  doesn't start and the file stays as it is.
- **The EEPROM of the 24C02 carts works now (patch 0016).** In upstream's model a standard read wrote into the memory,
  which did no lasting harm as long as nothing was saved. The patch follows the data sheets, adds the 512 bytes of the
  Genesis NBA Jam TE (so the LUT RAM has 512 bytes), and lets the chip answer through the 32X's bank. It changes `cart.sv`
  and the EEPROM model only.

## Known limits

- The save reaches the card only on exit or power-off from the menu. A hard power cut loses everything
  since the start of the session.
- The firmware overwrites the file in place, so a cut during that write can damage it. The core can't prevent that.
- Stopping the console in the middle of a game's own save leaves that save incomplete, as switching off a real console does.
- A game that only tests for save memory by writing to it gets a 64 KB file.

## Plan

Tests first, in Questa. Each new test must also fail on a deliberately broken copy.

1. `gb_save` and the commands. `sim/gb_host`: load, read back, byte order, an untouched save (error), a missing
   file (all 0xFF), a load during the ROM check, and a read without a halt.
2. Port 2 and the EEPROM RAM in `s32x_system`. A new bench with random console traffic on all ports, `gb_save`
   loads and reads, and a stop during a write. Then `sdram`, `sdram_front`, `sdram_pins`, `vdp`, and lint.
3. The whole shell, both variants: our own test ROM writes a save, the host reads it, and a second run loads it. The
   same for an EEPROM. A console reset keeps both. Then `sim/regress`, whose golden values must not change.
4. Metadata, packager, and docs (`PORTING.md`, `CLAUDE.md`, and the READMEs).
5. Routed bitstreams of both variants from a clean commit, review, and the PR with the hardware test request from the issue.

## Stop and report

Over 135 RAMB36; timing missed by more than about 0.5 ns after normal fixes; the framework would have to
change; a fix would need a functional change to the SH-2 or the 32X VDP.
