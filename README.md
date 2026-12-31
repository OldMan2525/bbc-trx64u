# BBC Micro for TRX64U-MultiCore

The BBC Microcomputer Model B, the Model B+ and the Master 128 for the Commodore 64 Ultimate, as a large core of
[TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore) by Alex Damhuis (Jondalar). Built on host release 0.4.0, the menu on SDK 0.10.0.
Each release has two files: `bbc.cor` for the XC7A50T and `bbc_100T.cor` for the XC7A100T. The 100T file runs on real hardware too (2026-12-31), the same as the other one.

**State: early and experimental.** The three machines run on a C64 Ultimate, games start from disk and programs save to it. Other parts have only run in simulation so far:
see [What was checked](#what-was-checked). Reports are welcome as GitHub issues: the model, the file's name, what you did and what you saw.

## What it has

- **Three machines**, chosen in the menu: Model B, Model B+ (shadow RAM) and Master 128 (shadow RAM, 4 + 8 KB private RAM, clock and CMOS RAM).
- **Processor**: 6502A or 65C12, right to the bus cycle, with the slow cycles on the 1 MHz bus; 2, 4 or 8 MHz.
- **Picture**: all modes, teletext with rounded characters, split screens and hardware scrolling, VideoNuLA palettes (not its attribute modes). 720 x 540 points of the machine's own picture.
- **Sound**: SN76489, Hybrid Music 5000 (16 channels, stereo), the cassette's own noise.
- **Disks**: two drives with `.ssd`, `.dsd`, `.adf`, `.adl`, `.adm`, `.ads` images, 8271 or 1770 on the Model B. Reading, writing and formatting; what the machine writes goes back into the file.
- **Hard disks**: two SCSI disks (`.dat`) for ADFS.
- **SD card**: a `BEEB.MMB` as it is, or an image of a FAT card with one on it, for MMFS.
- **Cassette**: `.uef` tapes (plain or gzip) at real or six times real speed, with the motor relay.
- **65C102 second processor** on the Tube, 4 MHz or as fast as its RAM goes.
- **Sideways RAM** (64 KB) and four sockets for ROMs of your own.
- **Input**: the C64 keyboard, USB keyboards, joysticks in the C64 ports and USB pads as analogue joysticks or as keys, a USB mouse as an AMX mouse.
- Blank DFS, ADFS and hard disk images from the menu, SHIFT + BREAK and CTRL + BREAK from the menu, and starting a disk straight from the file browser.

## ROMs

No ROM is in this repository or in the `.cor`. Put your own into the folder `roms` of the core's folder on the stick (it is made at the first start). Names in one row are
alternatives, the first one found counts.

| File | What | Needed for |
|---|---|---|
| `os12.rom` (`os120.rom`, `os.rom`) | OS 1.20, 16 KB | Model B |
| `basic2.rom` (`basic.rom`) | BASIC II, 16 KB | Model B, Model B+ |
| `bpos.rom` | OS 2.00 of the B+, 16 KB | Model B+ |
| `mos320.rom` (`mos3.20`) | the Master's 128 KB ROM, OS first | Master 128 |
| `dfs1770.rom` (`dfs226.rom`) | Acorn 1770 DFS | disks on the Model B and B+ (1770) |
| `dfs8271.rom` (`dfs.rom`) | Acorn DFS 0.9 to 1.2 | disks on the Model B (8271) |
| `bpdfs.rom` | DFS of the B+ (else `dfs1770.rom`) | optional |
| `adfs130.rom` (`adfs.rom`) | ADFS 1.30 | ADFS on the Model B and B+, optional |
| `mmfs.rom` or `swmmfs.rom` | MMFS for the user port | SD card on the Model B and B+ |
| `mammfs.rom` | MMFS for the Master (memory mapped) | SD card on the Master |
| `tube65c102.rom` (`tube6502.rom`) | client ROM, 2 or 4 KB | second processor |
| `ample.rom` | AMPLE | Music 5000, optional |

When the ROMs of the chosen model are missing, the core starts another model whose ROMs are there and says so. With no complete set of ROMs, a message says which files to copy and where.

## Keys

The C64 keyboard is mapped by what is printed on the keys, so symbols come out as you see them. The rest:

| C64 | BBC |  | C64 | BBC |
|---|---|---|---|---|
| RUN/STOP | ESCAPE |  | F1 to F8 | f1 to f8 |
| RESTORE | BREAK (with SHIFT or CTRL as there) |  | C= + 0 to 9 | f0 to f9 |
| left arrow | TAB |  | C= + left arrow | CAPS LOCK |
| INST/DEL | DELETE |  | C= + @ | SHIFT LOCK |
| CLR/HOME, C= + DEL | COPY |  | C= + : ; | { } |
| SHIFT + : ; | [ ] |  | C= + / (+ SHIFT) | \ (and the bar) |
| up arrow | ^ |  | C= + up arrow, C= + £ | ~, _ |

A USB keyboard is mapped by position: F1 to F9 are f1 to f9, F10 is f0, F12 is BREAK, END, INSERT and HOME are COPY, F11 is SHIFT LOCK; the number pad is the Master's.

### Joysticks and USB pads

A joystick in a C64 port and a USB pad both act as the BBC's analogue joystick (full left, middle or right) and, as *Joystick 1* and *Joystick 2* choose, as keys. Several sets of keys are
ready; *Own keys* uses the five keys set with *Own key: up, down, left, right, fire*. The other buttons of a pad, as an Xbox pad has them:

| Pad | BBC |  | Pad | BBC |
|---|---|---|---|---|
| A | fire |  | Start | RETURN |
| B | second fire button |  | Back | ESCAPE |
| X | SPACE |  | LB | SHIFT |
| Y | COPY |  | RB | CTRL |

**If a pad does nothing, run *Map buttons, pad 1* first** (Input page): the pads tried so far needed it. *Map buttons, pad 1* and *pad 2* put these, and TAB, DELETE, f0 and BREAK, on other buttons; *Pad map* switches between that and the default.

The menu: C= + RESTORE (SCROLL LOCK or WIN + F12 on a USB keyboard). C= + R resets, C= + and - set the volume, C= + P changes the picture size.

## Hints

- *Mount FD0 and start* in the file browser puts a disk in and presses SHIFT + BREAK. On a Model B *Start disk at power-on* does it at each start.
- Disk images often end after their last file. When a disk is mounted the core makes such a file whole (zeros at its end), because what the machine writes behind the end could not be
  saved. *Disks write protected* keeps the files as they are.
- Cassette: insert the tape, then type `*TAPE` and `CHAIN""`.
- Master with a hard disk: type `*CONFIGURE HARD` once, then reset from the menu. Without it `*ADFS` looks at the floppy drive first, and waits for a disk (ESCAPE ends that).
- `*ADFS` with neither hard disk nor floppy waits as the real one does.
- Protected disks (`.fsd`, `.hfe`, `.scp`) are not supported.
- *Video system* chooses 50 or 60 Hz for HDMI and the A/V port. The BBC's own picture stays at 50 Hz, so PAL is right for it.
- The A/V port at 60 Hz has room for about 224 lines, the BBC draws 250 or 256. The core leaves out one line in every character row, where it hurts the letters least: the empty line above
  the characters in MODE 7, an empty line in MODE 3 and 6, and in the other modes lines 5 and 6 of the eight become one. HDMI shows every line.
- A monitor that cuts off the top and bottom at 50 Hz: *50 Hz on the A/V port* = *Fitted, as at 60 Hz* (Video page) gives the same shorter picture at 50 Hz, without the unevenness of
  50 pictures on a 60 Hz screen.

## What was checked

On a C64 Ultimate:

- Model B, B+ and Master 128 start and change over with one reset; picture on HDMI and on the A/V port at 50 and 60 Hz, sound;
- games from `.ssd` images; saving a BASIC program to an image and loading it again;
- the C64 keyboard, and an Xbox pad after its buttons were mapped.

Not tried on a C64 Ultimate yet, so the places to look for bugs: cassette, ADFS, formatting, hard disk, SD card, second processor, Music 5000, the Master's clock and CMOS RAM, joysticks in the
C64 ports, the mouse.

In simulation, with the original ROMs:

- the processor against 186,000 test vectors, every bus cycle; all of Tom Seddon's timing tests (81 cases on the Model B, 87 on the Master); the interrupt
  timing test gives 1070, inside the 1066 to 1072 of a real one;
- Model B, B+ and Master 128 to their prompts; MODE 0, 1, 2 and 7, the teletext test page; Elite with its split screen and Arkanoid from disk;
- catalogue, SAVE and CHAIN with the 8271 and the 1770; formatting with the 8271 and the 1770; ADFS on a blank floppy and a blank hard disk; MMFS with both kinds of card; the Welcome tape at the fast speed;
- the second processor (BASIC in it, disks through the Tube), a tone on the Music 5000;
- registers, frame buffers, keyboards, disk start, Freeze and the CMOS RAM of the whole core.

## Building

`cores/bbc` goes into a checkout of TRX64U-MultiCore v0.4.0. `cores/bbc/mono/build.sh` makes the bitstream for the XC7A50T (Vivado 2024.1); for the XC7A100T `tools/mono_part.py` of that tree exchanges the chip. `tools/sdk_core_app.sh` of that tree links the menu from the
SDK package 0.10.0, `tools/pack_large_cor.sh` puts both into the `.cor`. The benches are in `cores/bbc/sim` (verilator) and `cores/bbc/app/tests` (g++).

## Licence

GPL-3.0-or-later ([LICENSE](LICENSE)). Where files come from: [PROVENANCE.md](PROVENANCE.md), who made what: [CREDITS.md](CREDITS.md).
