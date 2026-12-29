# Doom on the Apollo510B EVB · 2026-12-29

The performance PR cut average game work from **5.63 to 3.77 ms per frame** in normal playback.
The 35 Hz cap held both builds near 35 FPS. In the uncapped test, the display transfer became the limiting step.

## Setup

* The baseline is [merge_demos at 3c1ab02](https://github.com/mariobaldini/ambiq-demos/commit/3c1ab022ccb34cc3f5e2ed39af4fabf85df7a507).
  The comparison is [main at a12aa96](https://github.com/mariobaldini/ambiq-demos/commit/a12aa9634f6e028a948fa60299bbd917870c82f3)
  with [PR 1](https://github.com/mariobaldini/ambiq-demos/pull/1).
* Both ran on the same Apollo510B EVB Rev 2.0 with AP510DISP. The two source trees used the same B-specific changes
  for J-Link, GPIO49 for DSI power, GPIO35 for panel reset, the six-column offset and the startup labels.
  Both used one DSI lane, 468 × 468 RGB888 output and brightness 255 of 255.
* Both used Arm GNU Toolchain 13.2.Rel1 and the same three vendor revisions. The prepared WAD was 3,412,520 bytes,
  SHA-256 `8ce6e7fadc645ca9efbe3e4cb1eea09fefacf40e9878a70170988a13c8945d76`.
  Each build kept its own compiler and linker settings, including the PR's switch from newlib-nano to newlib.

## Normal playback

These are averages of 30 distinct one-second reports during the first level of the attract loop.
The [frame samples](frame-samples.csv) include the game tick at each observation.

| Metric | merge_demos | main |
| --- | ---: | ---: |
| FPS | 35.04 | 35.13 |
| Reported CPU load | 26.77% | 13.60% |
| Game work per frame | 5.63 ms | 3.77 ms |
| GPU wait per frame | 1.98 ms | <0.1 ms |
| DSI wait per frame | 0.01 ms | 0.03 ms |
| Application bytes | 380,392 | 450,320 |
| DTCM bytes including stack | 335,808 | 475,984 |

The load counter excludes time inside `DG_SleepMs` in both builds. The baseline busy-waits there and the PR uses WFI.
The counter cannot measure power consumption. The GPU field records how long the CPU waits for the GPU.
The PR overlaps GPU work with the next frame, so a displayed 0.0 ms can still mean the GPU did substantial work.

## Uncapped playback

| Demo | Game ticks | Runs per build | merge_demos FPS | main FPS | Difference |
| --- | ---: | ---: | ---: | ---: | ---: |
| demo1 | 5,026 | 3 | 86.96 | 87.04 | +0.10% |
| demo2 | 3,836 | 1 | 86.45 | 86.51 | +0.06% |
| demo3 | 2,134 | 1 | 84.68 | 84.88 | +0.23% |

In each demo the PR saved just one or two real ticks (29–57 ms). All three demo1 runs on each build
returned the same tick count. The final game buffers matched byte for byte between builds on all three demos.
The [individual timings and frame hashes](timedemos.csv) include unrounded tick counts.

The firmware counts real time at 35 ticks per second. For each completed timedemo, FPS equals the number of game
ticks times 35 divided by elapsed real ticks. The whole-run rate includes startup work inside Doom's timing interval.
The short in-game samples can therefore be higher.

During the second run of demo1, the probe read 12 reports at four-second intervals.
The baseline averaged 5.66 ms of game work, 1.95 ms of GPU wait and 3.48 ms of DSI wait.
The PR averaged 3.80 ms of game work, less than 0.1 ms of GPU wait and 7.23 ms of DSI wait.
The CPU reached the display transfer earlier and spent most of the saving waiting for it.

## Repeating the comparison

Use separate checkouts at the two revisions above. The Doom source is in `ap510-doom/` at 3c1ab02 and at the repository
root at a12aa96. Apply the AP510B changes from this demo before using either historical build on a B board.
Keep the original display pipeline and game code of each revision. Run `make -f firmware.mk -j6 all` for normal playback
and add `DOOM_ARGS='-timedemo demo1'` for the timed run. A new argument regenerates the build header.
Use the AP510B J-Link device and check both the application and WAD after programming.

The comparison used SWD to read the existing `last_line` buffer and game counters at addresses from each ELF.
It did not add profiling code to the game. The CPU framebuffer check covers the final 320 × 200 indexed game image.
It excludes the independently drawn performance overlay, panel output and intermediate frames.
