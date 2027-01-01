# Sega 32X for Game Bub

A Sega 32X core for the [Game Bub](https://gamebub.net) **rev 4**. It plays 32X games and, because the 32X is an
add-on for it, Genesis / Mega Drive games.

It is a port of [S32X_MiSTer](https://github.com/MiSTer-devel/S32X_MiSTer) by Sergey Dvodnenko (srg320) and
others, by way of the [Analogue Pocket port](https://github.com/armyofgnomes/analogue-pocket-32x).

> **Leave the game or power off from the menu to keep a save.** That is when it is written to the card. After a
> pulled battery, the card still has the save from before you started.

## What you need

- A Game Bub rev 4 with firmware 1.1.0 or later. Other revisions are not supported.
- Your own games. None are included.
- Your own three 32X BIOS files. None are included, and the core does not start without them, even for
  Genesis games.

| File name (exactly this) | Size | CRC-32 |
|---|---|---|
| `32X_G_BIOS.BIN` (68000) | 256 bytes | `5c12eae8` |
| `32X_M_BIOS.BIN` (master SH-2) | 2,048 bytes | `dd9c46b8` |
| `32X_S_BIOS.BIN` (slave SH-2) | 1,024 bytes | `bfda1fe5` |

## Install

1. Download `SDNick484.Sega32X-<version>.zip` from the
   [releases page](https://github.com/SDNick484/gamebub-32x/releases) and unzip it.
2. Copy the `SDNick484.Sega32X` folder into the `cores` folder of the microSD card. Keep the folder's name.
3. Copy the three BIOS files into that same folder:

   ```
   cores/
     SDNick484.Sega32X/
       32X_G_BIOS.BIN
       32X_M_BIOS.BIN
       32X_S_BIOS.BIN
       core.json
       ...
   ```

4. Copy your games anywhere else on the card, unzipped. Their names must end in `.32x`, `.md`, `.gen`, or
   `.bin`, in lowercase.
5. Put the card in with the Game Bub off, turn it on, and choose "Sega 32X".

To update, replace the folder and add the BIOS files again.

## Controls

| Genesis | Game Bub, "Y B A" (default) | Game Bub, "B A R" |
|---|---|---|
| A, B, C | Y, B, A | B, A, R |
| X, Y, Z | L, X, R | Y, X, L |
| Start | Start | Start |
| Mode | Select | Select |

The core's menu has the button layout, a 3-button pad for games that don't accept the 6-button one, the region
(applied at reset), the FM chip, the audio filter, and Reset.

## Saves

A game that saves on its cartridge gets a file next to it with the same name and the extension `.sav`:
`Game.32x` and `Game.sav`. It is written when you leave the game or power off from the menu, and only if the game
wrote to its save memory.

- The file is 64 KB, the same as the one from MiSTer's S32X core: copy that save next to the game under the game's name.
- Saves from Mega Drive cores (MiSTer's, or the Game Bub's) have the same name but another layout. This core
  refuses them, and any file of another size, and leaves them as they are. If you also play a game in a Mega
  Drive core, keep a second copy of it in another folder for this one.
- Two games with the same name share one save, so don't keep `Game.md` and `Game.32x` in the same folder.
- Don't cut the power while the Game Bub is leaving a game or powering off: the file is being written.
- Keep copies of saves that matter to you.

## What has been tested

On one rev 4 with firmware 1.1.0: Kolibri, Knuckles' Chaotix, Star Wars Arcade, the homebrew
[Powder Riot](https://github.com/ziadgit/powder-riot-32x), and several Genesis games. Picture and sound were
correct. Saves worked in a 32X game, NBA Jam, and Shining Force II. Loading a save from MiSTer, and refusing one from a
Mega Drive core, have only been tested in simulation. Most of the 32X library has not been tried yet, so reports are welcome: open an
[issue](https://github.com/SDNick484/gamebub-32x/issues) with the game, what you saw, and your firmware version.

Known limits:

- No save states. Cartridge saves are new, and not yet tested on many games.
- Three Genesis games with larger save chips can't save: NFL Quarterback Club '96, College Slam, and Frank Thomas Big
  Hurt Baseball.
- NTSC (60 Hz) only. A Europe-only game can start in an untested 50 Hz mode: set the region to USA or Japan.
- The Dock has not been tested.
- No Sega CD, so no 32X CD games.

## If something goes wrong

| What you see | What it means |
|---|---|
| The core is not listed | The folder is not inside `cores`, or it was renamed. Turn the power off and on after changing the card |
| "Cannot open file 32X ..." | A BIOS file is missing from the core's folder, or has another name |
| Solid red | The game did not read back correctly from memory. Start it again |
| Solid magenta | The memory for the 32X picture failed its check at power-up. Turn the power off and on |
| "File Cart save wrong size", or "Core command 0301 failed" | The `.sav` file next to the game is from another core or damaged. Move it away to start without it |
| Black for more than 2 seconds | Check the BIOS files against the table above, then try another game |

If red or magenta comes back, please open an issue.

## Building it

Everything runs in a container, with your own copies of Vivado (and Questa, for the simulations):

```sh
git clone --recurse-submodules https://github.com/SDNick484/gamebub-32x.git
cd gamebub-32x
tools/container/run.sh build                            # the image; then install the tools, see its README
tools/container/run.sh synth/build_bitstream.py s32x    # the bitstream
tools/package.py                                        # the SD card folder, in dist/s32x/
```

[tools/container/README.md](tools/container/README.md) covers the setup, and [PORTING.md](PORTING.md) how the
port works, its measurements, and its open risks. Changes are in [CHANGELOG.md](CHANGELOG.md).

## Credits and license

The console is the work of srg320, Sorgelig, Kitrinx, Jorge Cwik (fx68k), Jose Tejada (JT12, JT89), and the other
S32X_MiSTer contributors. The Analogue Pocket port is by armyofgnomes, parts of the Vivado work come from
Florin's Saturn port for Game Bub, and the Game Bub and its framework are by Eli Lipsitz.

This project is licensed under the GPL-3.0 ([LICENSE](LICENSE)). [NOTICE.txt](NOTICE.txt) lists every third-party
part with its license.

Sega, Genesis, Mega Drive, and 32X are trademarks of their owner. This project is not affiliated with Sega.
