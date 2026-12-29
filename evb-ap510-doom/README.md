# Doom on the Apollo510 EVB

**Bare-metal Doom on the Ambiq Apollo510 EVB (Cortex-M55) with a 35 FPS attract loop.**

The board boots into Doom's attract loop
(title screen, then demos 1–3) on the round AMOLED, with live metrics above and below the picture. No input and no sound.

<img src="docs/demo.gif" width="480" alt="Doom title screen, screen melt and demo 1 running on the round display">

Longer video on YouTube: [Ambiq AP510 running Doom](https://www.youtube.com/watch?v=N9UmPUonLIE)

![Apollo510 EVB with the AP510DISP card showing the Doom title screen](docs/evb-title-screen.jpg)

## Bridger Watch

Run `make bw` from `evb-ap510-doom/` on Linux with GNU Make, Python 3 and the same Arm compiler and
WAD inputs as the EVB build. This target runs locally without Docker, a probe or the EVB vendor sources.
Copy **only** `build/bw/doom.bin`
to `0:/demos/doom.bin` on an AC2531 EVT1 running the matching BWDM v1 launcher.
Select **Doom Demo** in the developer menu. Hold BACK to reset.

Keep the ELF and map for diagnostics. The RAM application contains the
prepared WAD and has no board startup, vectors, physical storage or GPU
driver. Its unprivileged entry uses the fixed mailbox in `bw/bw_demo_abi.h`.
Keep this header in sync with the watch and bump the ABI for incompatible changes.
The embedded CRC catches damaged copies. Only install trusted builds.

All J-Link targets and `build/doom.bin` below are for the EVB only.

## What you need

Use this firmware only on the original Apollo510 EVB (`AP510NFA-CBR`).
The Apollo510B EVB uses GPIO63 for its radio and has a different display reset pin.
For that board, select the `evb-ap510b-doom` demo.

- Apollo510 EVB with the AP510DISP display card fitted.
- A USB cable from your PC to the EVB's on-board J-Link (the USB-C port next to the SEGGER logo).
- Linux (Fedora or Ubuntu tested) with `make`, `git` and Docker usable without sudo, and a udev rule that gives your user
  access to SEGGER probes (USB vendor `1366`). `make setup` checks all of this and prints the exact commands for anything that
  is missing.

The build runs in a container image built from `tools/Dockerfile`, as your user, so files in `build/` are yours. Building the
image downloads SEGGER J-Link and **accepts the SEGGER J-Link license** on your behalf.

## Usage

```
git clone https://github.com/mariobaldini/ambiq-demos.git
cd ambiq-demos/evb-ap510-doom
make setup     # once: check docker + udev rule, build the image, build the firmware
make flash     # build, then program the app and the WAD; the board restarts into Doom
make swo       # watch the log: boot messages, one metrics line per second (Ctrl-C to stop)
```

The first EVB build fetches the pinned [vendor sources](tools/fetch-vendors.sh) into `ambiq/`, the Arm toolchain
into `tools/` and the shareware `doom1.wad` into `build/dl/`. Only this demo folder is mounted in the container.

| Target       | What it does                                                        |
|--------------|---------------------------------------------------------------------|
| `make setup` | docker + udev checks, build the image, `make build`                 |
| `make build` | build into `build/`                                                 |
| `make bw`    | build the Bridger Watch application into `build/bw/`                |
| `make flash` | build, then program the app and the 3.4 MB WAD (about 20 s)         |
| `make reset` | reset and start the board                                           |
| `make swo`   | show the SWO log                                                    |
| `make clean` | delete `build/` (toolchain, vendor sources and image stay)           |

Options:

- `DOOM_ARGS='-timedemo demo1'` passes extra Doom arguments (baked into the build). Example: `make flash DOOM_ARGS='-timedemo demo1'`
  plays demo 1 as fast as possible, then shows the result on screen.
- `JLINK_SN=<serial>` picks a probe when more than one is connected.

## On-screen metrics

Updated once per second, also printed on SWO:

| Metric     | Meaning                                                        |
|------------|----------------------------------------------------------------|
| `FPS`      | frames per second (the attract loop is capped at 35)           |
| `CPU LOAD` | percentage of time outside the game's sleep calls              |
| `GAME`     | ms of game work per frame                                      |
| `GPU`      | ms waiting for the GPU to finish the previous frame            |
| `DSI`      | ms waiting for the previous panel transfer                     |
| `ZONE`     | free Doom zone memory                                          |

## How it works

- The EVB keeps the 320×200 drawing buffer, light tables and 16 recently used floor and ceiling textures in fast
  CPU memory (DTCM). The column and span loops process four pixels at a time.
- The CPU copies each finished frame to memory the GPU can read. While the CPU draws the next frame, the GPU scales
  the copy to 360×270 in one of two 468×468 RGB888 buffers. The display controller sends the other buffer over MIPI DSI.
- The system timer wakes the CPU between game ticks. The Bridger Watch target keeps its own sleep and display calls.
- `tools/wadprep.py` turns `doom1.wad` into `build/wad.bin`: sound and music data dropped, lumps 4-byte aligned, plus a CRC32
  header the firmware checks at boot. The WAD stays in MRAM and Doom reads lumps from there in place; the MPU makes it
  read-only.

```
doom/          doomgeneric, with small patches for this port
ambiq/         Ambiq HAL, CMSIS, NemaGFX (downloaded, ignored)
bw/            Bridger Watch port, linker script and image packer
src/           the port: startup, linker script, board, DSI panel, GPU, display, metrics, WAD in MRAM, newlib syscalls
tools/         Dockerfile, vendor pins, WAD preparation and the downloaded toolchain
docs/          photos and the demo GIF
firmware.mk    the build, run inside the container by Makefile
build/         all output (ignored): doom.elf/.bin/.map, wad.bin, J-Link scripts
```
