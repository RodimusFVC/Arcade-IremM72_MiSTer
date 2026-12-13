<p align="center">
  <img src="Useful Information/RType.png" width="260">
  <img src="Useful Information/BattleChopper.png" width="260">
  <img src="Useful Information/NinjaSpirit.png" width="260">
  <img src="Useful Information/ImageFight.png" width="260">
  <img src="Useful Information/LegendOfHeroTonma.png" width="260">
  <img src="Useful Information/XMultiply.png" width="260">
  <img src="Useful Information/DragonBreed.png" width="260">
  <img src="Useful Information/AirDuel.png" width="260">
  <img src="Useful Information/HammerinHarry.png" width="260">
  <img src="Useful Information/MajorTitle.png" width="260">
  <img src="Useful Information/RTypeII.png" width="260">
  <img src="Useful Information/CosmicCop.png" width="260">
  <img src="Useful Information/LightningSwords.png" width="260">
  <img src="Useful Information/PoundForPound.png" width="260">
</p>

<h1 align="center">IremM72 FPGA Core</h1>

<p align="center">
  Arcade hardware implementation for MiSTer FPGA
</p>

---

## Overview

FPGA implementation of Irem's **M72** family of arcade boards, from **R-Type (1987)** to **Cosmic Cop and Lightning
Swords (1991)**: the M72, M81, M82, M84 and M85 boards, including the M84 version with an NEC V35 main CPU and the
M72 sets protected by an i8751 microcontroller. One core runs them all; the .mra you launch selects the game and its
board.

This core targets MiSTer FPGA and aims for accurate gameplay behavior, video timing, and sound reproduction.

---

## Core Information

| Field        | Value |
|--------------|--------|
| Core Name    | IremM72 |
| Developer    | Irem |
| Players      | 1–2 alternating |

## Games

14 games, plus 35 other versions in `_alternatives`:

| Game | Year | Genre | MAME set | Other versions (`_alternatives`) |
|------|------|-------|----------|----------------------------------|
| R-Type | 1987 | Shooter | `rtype` | R-Type (Japan), R-Type (Japan Prototype), R-Type (US), R-Type (World Bootleg), R-Type (Japan, Bootleg M82 Conversion) |
| Battle Chopper | 1987 | Shooter | `bchopper` | Mr. HELI No Daibouken (Japan) |
| Ninja Spirit | 1988 | Platform | `nspirit` | Saigo No Nindou (Japan) |
| Image Fight | 1988 | Shooter | `imgfight` | Image Fight (Japan), Image Fight (Japan, Bootleg) |
| Legend Of Hero Tonma | 1989 | Platform | `loht` | Legend Of Hero Tonma (Japan), Legend Of Hero Tonma (Japan, Bootleg With I8751), Legend Of Hero Tonma (World, Bootleg With I8751) |
| X Multiply | 1989 | Shooter | `xmultipl` | X Multiply (Japan, M72 Hardware) |
| Dragon Breed | 1989 | Shooter | `dbreed` | Dragon Breed (World, M72 Hardware), Dragon Breed (Japan, M72 Hardware) |
| Air Duel | 1990 | Shooter | `airduel` | Air Duel (World, M72 Hardware), Air Duel (Japan, M72 Hardware), Air Duel (US Location Test, M82 Hardware) |
| Hammerin' Harry | 1990 | Platform | `hharry` | Hammerin' Harry (US, M84 Hardware), Hammerin' Harry (World, M84 Hardware Bootleg), Hammerin' Harry (Playmark Bootleg), Daiku No Gensan (Japan, M72 Hardware), Daiku No Gensan (Japan, M82 Hardware), Daiku No Gensan (Japan, M84 Hardware, Set 1), Daiku No Gensan (Japan, M84 Hardware, Set 2) |
| Major Title | 1990 | Sports | `majtitle` | Major Title (Japan) |
| R-Type II | 1989 | Shooter | `rtype2` | R-Type II (Japan), R-Type II (Japan, Revision C), R-Type II (Japan, Bootleg M82 Conversion) |
| Cosmic Cop | 1991 | Shooter | `cosmccop` | Armed Police Unit Gallop (Japan, M84 Hardware), Armed Police Unit Gallop (Japan, M72 Hardware) |
| Lightning Swords | 1991 | Platform | `ltswords` | Ken-Go (World), Ken-Go (Japan) |
| Pound For Pound | 1990 | Sports | `poundfor` | Pound For Pound (US), Pound For Pound (Japan) |

Air Duel, Image Fight and Pound For Pound are vertical games.

---

## Controls

Default MiSTer gamepad mapping:

| Games | D-Pad / Joystick | A | B | X | Y | Select | Start | Right Shoulder | Left Shoulder |
|-------|------------------|---|---|---|---|--------|-------|----------------|---------------|
| All games except Pound For Pound | Move (8-way) | Fire | Button 2 | Button 3 | Button 4 | Insert Coin | 1 Player Start | 2 Player Start | Pause |
| Pound For Pound | Trackball: mouse, or the stick / D-pad with *Stick/D-pad Drives = Trackball* | Fire | Button 2 | – | – | Insert Coin | 1 Player Start | 2 Player Start | Pause |

---

## Features

- Arcade-accurate CPU timing
- Sprite priority, raster effects and per-line scrolling
- Five arcade boards in one core (M72, M81, M82, M84 with V30 or V35 CPU, M85)
- i8751 protection microcontroller and Z80 sound with YM2151 and sample DAC
- High score saving support on every game
- Trackball support for Pound For Pound (mouse or analog stick, adjustable speed)
- Flip Screen option: the whole picture turned 180° in the core (HDMI and analog)
- Artwork versions of R-Type, R-Type II and Hammerin' Harry in `_artwork`
- MiSTer-compatible .mra provided
- Verified ROM definitions with checksums

---

## ROM Requirements

ROM files are **not included**.

To use this arcade core, you must provide legally obtained ROM files.

To simplify setup:

- `.mra` files are provided in the **Releases** section.
- The `.mra` specifies all required ROM files along with checksums.
- The ROM `.zip` filename corresponds to the naming convention used by the MAME project.

For setup instructions and environment configuration, refer to:

MiSTer Arcade ROM guide:  
https://github.com/MiSTer-devel/Main_MiSTer/wiki/Arcade-Roms

---

## Installation

1. Copy the core `.rbf` file to your MiSTer `/_Arcade/cores` folder.
2. Copy the `.mra` files to your MiSTer `/_Arcade` folder, including the `_alternatives` folder (other versions of
   the games) and, if wanted, the `_artwork` folder.
3. Place the appropriate ROM `.zip` files in your `/games/mame` directory.
4. Launch the core from the MiSTer Arcade menu.

---

## Legal Notice

This project contains **no copyrighted game data**.

Users are responsible for obtaining and using ROM files in accordance with applicable laws.

Do not request ROM files in issues or discussions.

---

## Credits

FPGA core development: RodimusFVC 
Original arcade games © Irem Corporation

---
