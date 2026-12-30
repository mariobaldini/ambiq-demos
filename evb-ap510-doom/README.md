# Doom on the Apollo510 EVB

Fit the AP510DISP display card to J7 and connect the USB port next to the SEGGER logo.
The board boots straight into the silent title screen and three looping demos at maximum brightness (255).

Use this build on the original Apollo510 EVB (`AP510NFA-CBR`). GPIO58 powers the display and GPIO63 resets it.
The Apollo510B uses GPIO63 for its radio. Use `evb-ap510b-doom` for that board.

## Build and flash

On x86-64 Ubuntu or Fedora, start with GNU Make and Git installed. From the demo folder run

```sh
cd ~/code/ambiq-demos/evb-ap510-doom
make setup
make build
make flash
```

Run `make setup` once. It installs missing host packages using apt or dnf, sets up local USB access if needed,
and runs the first build. If J-Link is missing, setup asks for the [SEGGER license](https://www.segger.com/downloads/jlink/)
before installing the pinned tools in `tools/jlink/`. For an unattended installation after reviewing and accepting
the license, run `ACCEPT_SEGGER_LICENSE=yes make setup`. Reconnect the EVB if setup adds a USB rule.

`make build` is useful when you only want the files. **`make flash` already runs the build.** It checks the chip ID,
programs and verifies `build/doom.bin` and `build/wad.bin`, then restarts the board.
Select a specific probe with `make flash JLINK_SN=<serial>` when more than one is connected.

| Command | Purpose |
| --- | --- |
| `make build` | Build natively without a probe. |
| `make build-docker` | Build the same files using Docker and Ubuntu 24.04. No USB access is passed into Docker. |
| `make reset` | Restart the selected EVB. |
| `make swo` | Read the SWO log. Press Ctrl-C to stop. |
| `make flash DOOM_ARGS='-timedemo demo1'` | Run a single uncapped benchmark. Replace `demo1` with `demo2` or `demo3`. |
| `make flash` | Restore normal playback after a benchmark. |
| `make clean` | Delete `build/`, including the WAD cache. Keep the toolchain and vendors. |

The first native or Docker build uses the [pinned vendors](tools/fetch-vendors.sh) in `ambiq/`,
Arm GNU 13.2.Rel1 in `tools/` and the shareware `doom1.wad` in `build/dl/`. Cached inputs are reused.
The build checks the hashes of downloads. Set `JOBS=4` to limit parallel compilation.
For a manual build, install Bash, GNU Make, Git, curl, CA certificates, Python 3, tar, xz, coreutils,
awk and diffutils. Flashing also uses J-Link, flock and USB permissions. Docker is optional.

## Bridger Watch

`make bridger` builds **`build/bridger/doom.bin`** for the AC2531 EVT1 BWDM v1 launcher.
It runs locally with the Arm toolchain and WAD inputs, without EVB vendors, Docker or J-Link.
The one file includes the prepared WAD. Keep its matching ELF and map for diagnostics.

To refresh the bundled file, set `fw` to your **`mario/doom_demo` checkout** of `bw-firmware` and run
the following from `evb-ap510-doom/`.

```sh
fw="$HOME/bridger/bw-firmware"
make bridger &&
    test "$(git -C "$fw" branch --show-current)" = mario/doom_demo &&
    cmp bw/bw_demo_abi.h "$fw/watch-os/src/apps/misc/doom/logic/bw_demo_abi.h" &&
    cp build/bridger/doom.bin "$fw/watch-os/resources/device/demos/doom.bin"
```

The installed file is `0:/demos/doom.bin`. Select **Doom Demo** in the developer menu. Hold BACK to reset.
Only install trusted files. The CRC checks for damage. Never flash `build/doom.bin` to the watch.

| Build | Watch behavior |
| --- | --- |
| `make bridger` | Fast drawing, direct 320×200 mailbox output and interpolated gameplay targeting 60 FPS. |
| `make bridger BRIDGER_SMOOTH=0` | Same output path and drawing improvements with 35 Hz playback. |
| `make bw` | Original 35 Hz profile in `build/bw/doom.bin`. |

The watch application uses clock, sleep and present requests through [BWDM v1](bw/bw_demo_abi.h).
The watch OS owns the GPU, display, framebuffer addresses and electrical settings. Its GPU scales to
408×306 on a 408×500 display. New firmware can send just 408×308 pixels when the metrics are unchanged.
Build it with `make os-raw REV=evt1` at the firmware root. Add `DOOM_PARTIAL=0` to compare full transfers.
Installing the guest alone on older firmware keeps that firmware's display behavior.

## Playback and metrics

Game logic stays at 35 updates per second. During gameplay the renderer interpolates the camera, weapon
and moving sprites between updates. The EVB uses the panel's refresh signal on GPIO33. A missing signal
falls back to the game tick rate. Titles, transitions and timedemos keep their own timing.

The EVB keeps the 320×200 drawing buffer, lighting tables and 16 frequently used floor and ceiling textures in DTCM.
The GPU scales the image to 360×270 inside a pair of 468×468 RGB888 buffers. Normal transfers send the aligned
364×272 game region. A full frame refreshes the two metric strips when they change.
[WAD preparation](tools/wadprep.py) removes music and sound data, aligns the remaining data and adds a CRC.

| Metric | On-screen report, updated once per second |
| --- | --- |
| `FPS` | Frames submitted per second. An uncapped timedemo measures throughput beyond the panel refresh rate. |
| `CPU LOAD` | Percentage of time outside sleep calls, including the time spent waiting on hardware. |
| `GAME` | Milliseconds of game work per frame. |
| `GPU` | Milliseconds waiting for the GPU. |
| `DSI` | Milliseconds waiting for or starting the display transfer. |
| `ZONE` | Free Doom zone memory. |

## Original EVB footage

<img src="docs/demo.gif" width="480" alt="Doom title screen, screen melt and demo 1 running on the round display">

See the longer video on YouTube in [Ambiq AP510 running Doom](https://www.youtube.com/watch?v=N9UmPUonLIE)

![Apollo510 EVB with the AP510DISP card showing the Doom title screen](docs/evb-title-screen.jpg)
