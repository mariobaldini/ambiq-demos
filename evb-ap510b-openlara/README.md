# OpenLara on the Apollo510B EVB

**A whole first PC level fits the measured storage budget.** I would start with a silent loop in
`LEVEL1.PHD` (Caves), let a touch take over, and reset to the starting position after inactivity.
The speed build leaves **847,172 bytes** of internal MRAM free with a full-size reservation for that file.
There is no reason yet to split the level or add external storage.

This is a **standalone feasibility study** dated 2026-12-29. It uses the Ambiq Zephyr port.
The default program draws a moving test marker with OpenLara's software renderer. It contains an empty level reservation.
It has no game data, audio output, Bluetooth controls, filesystem, or saves. **No board was programmed.**

## What fits

The [Apollo510B][chip] has a Cortex-M55 with 96 and 250 MHz modes, 4 MiB of MRAM and 3.75 MiB of internal working memory.
The [Rev 2.0 guide, section 14][guide] and the [bench records](evidence.txt) agree that U11 has no eMMC.
The fitted 64 MiB MSPI PSRAM is useful while powered. It cannot hold the installed level after power loss.

I counted 4,096,000 bytes for firmware and data, from `0x00410000` up to `0x007f8000` (exclusive).
That keeps the first 64 KiB for boot and leaves the last 32 KiB for the [bench log reservation][tests].
Zephyr's linker reports 4,032 KiB because it includes that last 32 KiB. The check here uses 4,000 KiB.

| AP510B build | Firmware excluding reservation | Reserved for LEVEL1.PHD | Linked image | Remaining |
| --- | ---: | ---: | ---: | ---: |
| Size, `-Os` | 577,930 B | 2,533,634 B | 3,111,564 B | 984,436 B |
| Speed, engine `-O2` | 715,194 B | 2,533,634 B | 3,248,828 B | 847,172 B |

The [engine's file table][sizes] lists PC first-level variants of 2,533,312, 2,533,634 and 2,540,906 bytes.
All three fit with over 800 KiB spare in the speed build. These are recognized file sizes, not measurements of a personal game copy.
The reservation is present in the actual binary, uses no compression, and includes space for any samples already inside the level.
For comparison, the PC gym at 3,237,128 bytes would leave about 140 KiB. The [starting inventory][inventory] also gives the
first level pistols and excludes them in the gym.

The speed build reserves 32 MiB of volatile PSRAM for the engine. It keeps the 320 × 240 RGB565 render buffer
(153,600 bytes) and 468 × 468 panel buffer (438,048 bytes) in internal, noncached SSRAM. The picture is centered at
(74, 114), so the circular edge leaves all four corners visible. The main stack has 64 KiB.
The two SSRAM regions use 417,796 and 728,608 bytes including the stack, buffers and other reservations.
**Internal storage suffices for one level. Internal RAM alone is unproven.** No peak heap measurement exists for a real level yet.

## Engine and controls

The [ESP adapter][adapter] relies on ESP-IDF, an SD card, a PPA scaler and separate game and audio tasks.
The [C++11 engine and RGB565 renderer][renderer] can be built independently. This project replaces the adapter with the
[AP510B board definition][evb], [AP510 display shield][display], a single engine thread and an in-memory stream.
It sends full frames over DSI. On this board [previous measurements](evidence.txt) put a full RGB565 transfer around 12.8 ms.
That figure measures a transfer only. Neither a 15 FPS nor a 30 FPS gameplay result has been measured.

The fork [reads demo bytes][demo] but has no playback loop consuming them. Its `isDemoLevel` flag changes the
[palette layout][layout]. The study drives [OpenLara's inputs][keys] at a fixed 30 ticks per second, independent of
presentation. A 60-second recording at one byte per tick needs only 1,800 bytes. A button sequence recorded against the
same build and level is the simplest route to an unattended demo.

| One-finger gesture | Result |
| --- | --- |
| Hold the upper or lower sector for 140 ms | Walk forward or backward |
| Hold the left or right sector | Turn in place |
| Slide between sectors or into the center | Change direction or stop |
| Single tap | Jump after a 230 ms wait for a possible second tap |
| Two nearby taps | Request one volley. Draw if holstered, wait for readiness, then fire |
| Lift | Release movement |
| Leave untouched for 8 seconds, or press SW3 | Restart the test loop |

The [gesture decoder][pad] uses a 42-pixel center dead zone in 466 × 466 touch coordinates.
It ignores short drags and resists jitter along the diagonals. [Weapon logic][weapons] needs a draw command followed
by action. The adapter releases action when the ammunition counter changes or the request times out.
The one-contact scheme cannot hold a direction and tap simultaneously. SW3 on GPIO29 is the spare button.
SW2 on GPIO46 also selects the bootloader if held during reset.

## What was tested

* [ELF and image checks][tests] verified the CPU, loaded addresses, exact empty reservation, both framebuffers, the PSRAM
  heap, and the linked PC parser, game tick, room renderer, touch and panel drivers. The checks reject audio, Bluetooth
  and the radio clock initialization option. `study_level` is retained for sizing and is never called with the placeholder.
* QEMU's MPS3 AN547 Cortex-M55 ran the real input mapping and triangle rasterizer with a generated test texture.
  Two eight-second loops each produced 240 ticks and 120 frame samples with the same rolling checksum, `54eff90f`.
  The test also checked touch takeover, return to autoplay, and growing a buffer from 2,533,634 to 5,067,268 bytes
  in emulated external memory. QEMU models a different board. It provides no Apollo timing, I²C, MSPI or DSI evidence.
* Host tests covered taps, a second tap crossing the deadline, rotation between sectors, cancellation, clock wrap,
  and simulated weapon states. The renderer and input test passed AddressSanitizer and UndefinedBehaviorSanitizer
  with leak detection disabled because the sandbox blocks thread inspection.
* The sanitizer initially found a read past the [64-byte dither pattern][dither] during startup. The [software upload][upload]
  copies four bytes per pixel. [CMake][cmake] expands the pattern to 64 RGBA pixels in a generated header and substitutes
  a no-video interface. The original checkout stays unchanged.

## What still needs a real level and the EVB

1. Use a user-supplied, trusted PC `LEVEL1.PHD`. The [upstream repository][port] supplies the engine only.
   Validate its length and format before selecting the memory-stream entry at startup. The current program always
   selects the diagnostic. It has no game-file installer.
2. Confirm the first playable frame without title files, movies or sound. Measure maximum stack and heap use,
   simulation time, rasterization time and DSI time separately. Target 30 logic ticks and 15 displayed frames per
   second initially. If rasterization dominates, try 256 × 192, which reduces the pixel count by 36%.
   Compare cache-on performance with this cache-off baseline and keep DMA buffers coherent.
3. Verify physical coordinates, tap latency, movement, jumping and a real shot. The synthetic fixture models readiness.
   Record a short route, reset the world and random state on each repeat, and compare the ending position and heap
   use over many loops. The supplied eight-second sequence is a control test. It does not navigate Caves.

## Reproduce without board access

Run `make check` from `evb-ap510b-openlara/`. The first run uses the cached sources in `build/upstream`, or fetches just
the pinned engine source and notices if absent. Set `OPENLARA` to an existing matching checkout to stay offline.
The build looks for an `ambiqzephyr` west workspace beside the demo folder, then beside the repository.
Set `AMBIQZEPHYR` to the workspace root to use another location.
The check uses its Python virtual environment, Zephyr SDK 0.17.4, host GCC/G++, GNU binutils, CMake, Ninja and
`qemu-system-arm` with `mps3-an547`. It never opens a debug probe or serial port.

| Command | Purpose |
| --- | --- |
| `make board` or `make speed` | Cross-link for `apollo510b_evb` with `ap510_disp` |
| `make host` | Run the gesture and sanitized renderer checks |
| `make m55` | Build the Cortex-M55 emulation target |
| `python3 -I tests/verify.py` | Inspect both images and run the M55 test after building |

The tested [engine][port] is `7372f72b33647887839ac685f8fedf994c233cfd`.
The [Ambiq Zephyr fork][evb] is `3f92dee029afd0b1cc559b3d9e97e4f3dff423e8`, with HAL
`9fa0890b7020a52fa5840d4afc561fbf8091420f`. See the [build record](evidence.txt) for hashes.
The [engine license](notices/OpenLara-LICENSE) and [tinf notice](notices/tinf-license.txt) cover their respective sources.

[port]: https://github.com/alexkid77/openlara_esp32p4/tree/7372f72b33647887839ac685f8fedf994c233cfd
[chip]: https://contentportal.ambiq.com/documents/20123/4530417/Apollo510B-SoC-Datasheet.pdf#page=2
[guide]: https://contentportal.ambiq.com/documents/20123/4530417/Apollo510B-EVB-Quick-Start-Guide-v1.2.pdf/b02dccbf-89e3-52a1-69f0-7b4af3cb662e?download=true&t=1792108330553#page=27
[evb]: https://github.com/AmbiqMicro/ambiqzephyr/blob/3f92dee029afd0b1cc559b3d9e97e4f3dff423e8/boards/ambiq/apollo510b_evb/apollo510b_evb.dts
[display]: https://github.com/AmbiqMicro/ambiqzephyr/tree/3f92dee029afd0b1cc559b3d9e97e4f3dff423e8/boards/shields/ap510_disp
[adapter]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/main/openlara_esp32p4.cpp#L720-L751
[renderer]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/gapi/sw.h#L12-L48
[sizes]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/gameflow.h#L515-L550
[inventory]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/inventory.h#L655-L669
[demo]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/format.h#L3873-L3875
[layout]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/format.h#L3318-L3347
[keys]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/core.h#L980-L1002
[weapons]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/lara.h#L1125-L1199
[dither]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/core.h#L935-L946
[upload]: https://github.com/alexkid77/openlara_esp32p4/blob/7372f72b33647887839ac685f8fedf994c233cfd/components/openlara/src/gapi/sw.h#L103-L105
[cmake]: CMakeLists.txt
[tests]: tests/verify.py
[pad]: src/controls.h
