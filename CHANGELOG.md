# Changelog

## [Unreleased]

## [0.2.0] - 2027-01-01

First release, for Game Bub rev 4 with firmware 1.1.0 or later.

### Added

- 32X games, with the three BIOS files loaded from the core's folder.
- Genesis / Mega Drive games.
- 3- and 6-button pads with two button layouts, and settings for the region, the FM chip, and the audio filter.
- Memory checks before a game starts: solid red if the game did not load correctly, and solid magenta if the
  memory for the 32X picture failed.

### Known limits

- Cartridge saves are not kept.
- NTSC only.
