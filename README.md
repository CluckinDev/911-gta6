# 911

**Call the police, an ambulance or the fire department from your phone.**

A single-player mod for GTA VI on PC.

<!-- Screenshots go here -->

> **Work in progress.** It is playable, but some things are not solved yet. See [Still to fix](#still-to-fix).

Three contacts join your phone. The crews drive to you with their sirens on, and the game's own AI does the rest.

## Features

- **Police**: a patrol car from the local force comes to arrest the people attacking you.
- **Ambulance**: the crew tends to people who are hurt or knocked out nearby.
- **Fire Department**: the crew comes for a fire near you.
- Crews with nothing to do leave after about ten seconds.
- A few more patrols, on foot and by car, using only officers the game already places in that area.

## Requirements

- GTA VI **1.0.2.1**. Other versions are not supported.
- [VISE](https://github.com/letilav0/VISE). Developed with a lightly modified 0.9.5, and not tested yet with the standard version.
- Linux with **PengVIn**. For Windows, see below.

## Install

### Linux (PengVIn)

1. Download `911-1.5.1-pengvin.zip` from the **Releases** page.
2. Extract the `police_911` folder into PengVIn's `mods` folder, usually `~/.local/share/PengVIn/mods`.
3. Turn on VISE and 911 in PengVIn, then restart the game.

### Windows

**Experimental: not tested yet.** The mod is made of VISE scripts only, and VISE runs on Windows, so it should work.

1. Download `911-1.5.1-vise-scripts.zip` from the **Releases** page.
2. Extract it into the folder that already holds VISE's `scripts` folder, and let the folders merge.

If you try it, please open an issue to say how it went.

## Settings

Settings are at the top of the scripts. The names and comments in the code are in French.

- `police_911/scripts/patrouilles.luau`: `MAX_A_PIED` and `MAX_EN_VOITURE` limit the extra patrols; set both to 0 to turn them off.

## Still to fix

- The fire department still needs testing: the truck can get stuck on the way to you.
- What the ambulance crew does on site is left to the game, and it does not always do much.

If you solve one of these, a pull request is very welcome.

## Known limits

- VISE accepts eight contacts from mods at most.

## Build from source

`./build.sh` compiles the small native module with any C compiler and puts the archives in `dist/`.

## Make it yours

Fork it, take it apart, fix what bothers you, or use it as the starting point for your own mod. You do not need to ask. The licence only asks that you keep the credits and share your version's source under the same terms.

## Credits

- PengVIn (GPL-3.0): `pengvin_mod.h`, the mod interface
- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script engine this mod runs on

Vibe-coded with Claude, tested in the game by hand.

## Licence

[GPL-3.0-or-later](LICENSE).

This is an unofficial fan project, not affiliated with Rockstar Games or Take-Two Interactive. It contains no game files.
