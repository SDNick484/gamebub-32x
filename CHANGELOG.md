# Changelog

## [Unreleased]

## [0.3.0] - 2027-01-01

First public release, for Game Bub rev 4 with firmware 1.1.0 or later. It has everything listed under 0.2.0, and
cartridge saves.

### Added

- Cartridge saves, for games with battery-backed memory or a serial EEPROM: a 64 KB `.sav` file next to the game, in the
  format of MiSTer's S32X core. It is written when you leave the game or power off from the menu.

### Known limits

- Three Genesis games with larger EEPROMs can't save: NFL Quarterback Club '96, College Slam, and Frank Thomas Big
  Hurt Baseball.
- NTSC only.

## [0.2.0] - 2027-01-01

For Game Bub rev 4 with firmware 1.1.0 or later. Not published: 0.3.0 is the first public release.

### Added

- 32X games, with the three BIOS files loaded from the core's folder.
- Genesis / Mega Drive games.
- 3- and 6-button pads with two button layouts, and settings for the region, the FM chip, and the audio filter.
- Memory checks before a game starts: solid red if the game did not load correctly, and solid magenta if the
  memory for the 32X picture failed.

### Known limits

- Cartridge saves are not kept.
- NTSC only.
