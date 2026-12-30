# Doom on the Apollo510B EVB · 2026-12-29

The display changes raised normal gameplay from **35.13 to 59.48 FPS** on the Apollo510B EVB.
The three uncapped timedemos ran about twice as fast. These results apply to the AP510B EVB with AP510DISP.
The original EVB and the Bridger Watch have separate display configurations.

## Display and interpolation update

| Test | Before PR | With PR | With PR and display changes | Change from PR |
| --- | ---: | ---: | ---: | ---: |
| Normal gameplay | 35.04 FPS | 35.13 FPS | 59.48 FPS | +69.3% |
| Uncapped demo1 | 86.96 FPS | 87.04 FPS | 186.15 FPS | +113.9% |
| Uncapped demo2 | 86.45 FPS | 86.51 FPS | 183.92 FPS | +112.6% |
| Uncapped demo3 | 84.68 FPS | 84.88 FPS | 174.51 FPS | +105.6% |

The update keeps game logic at 35 ticks per second. In normal gameplay, the panel's refresh pulse wakes the
CPU to send the completed frame. Between ticks the renderer interpolates the camera, weapon and moving sprites.
The controller now sends 364 × 272 RGB888 pixels (297,024 bytes) on ordinary frames. This saves 54.8% of the
previous 657,072 bytes. The full 468 × 468 frame still goes out when the performance text changes.

The [30 new samples](refresh-samples.csv) cover the first playable scene at brightness 255. Between the first
and last reads, counters advanced by 1,043 ticks, 1,774 panel pulses and 1,774 changed camera views.
Of those views, 731 came between game ticks. The mean reported load rose from 13.60% to 22.17% while game work
averaged 3.59 ms per frame. A later check after 51,334 transfers found no display window errors or underflows.
These are device counters and timing measurements. They cannot rule out visible tearing.

Uncapped mode skips interpolation and panel pacing. It measures how fast the system processes the recording,
including the display transfers. The physical panel refreshes about 60 times per second. One new run per demo
produced the same final 320 × 200 pixel hashes as both earlier builds. See [raw timings](timedemos.csv).

The test build label `smooth1` identifies the display changes on top of the merged PR. Its normal image used
453,032 bytes of MRAM for the app and 476,104 bytes of DTCM including the stack. The prepared WAD was unchanged.
Use `make flash` for normal playback or `make flash DOOM_ARGS='-timedemo demo1'` for throughput. Repeat with
`demo2` and `demo3`, then run `make flash` again to restore normal playback.

## Original performance PR

The PR cut average game work from **5.63 to 3.77 ms per frame**. The 35 Hz cap held both earlier builds near
35 FPS. In the uncapped test, the display transfer became the limiting step.

### Setup

* The baseline is [merge_demos at 3c1ab02](https://github.com/mariobaldini/ambiq-demos/commit/3c1ab022ccb34cc3f5e2ed39af4fabf85df7a507).
  The comparison is [main at a12aa96](https://github.com/mariobaldini/ambiq-demos/commit/a12aa9634f6e028a948fa60299bbd917870c82f3)
  with [PR 1](https://github.com/mariobaldini/ambiq-demos/pull/1).
* Both ran on the same Apollo510B EVB Rev 2.0 with AP510DISP. The two source trees used the same B-specific changes
  for J-Link, GPIO49 for DSI power, GPIO35 for panel reset, the six-column offset and the startup labels.
  Both used one DSI lane, 468 × 468 RGB888 output and brightness 255 of 255.
* Both used Arm GNU Toolchain 13.2.Rel1 and the same three vendor revisions. The prepared WAD was 3,412,520 bytes,
  SHA-256 `8ce6e7fadc645ca9efbe3e4cb1eea09fefacf40e9878a70170988a13c8945d76`.
  Each build kept its own compiler and linker settings, including the PR's switch from newlib-nano to newlib.

### Normal playback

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

### Uncapped playback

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

### Repeating the original comparison

Use separate checkouts at the two revisions above. The Doom source is in `ap510-doom/` at 3c1ab02 and at the repository
root at a12aa96. Apply the AP510B changes from this demo before using either historical build on a B board.
Keep the original display pipeline and game code of each revision. Run `make -f firmware.mk -j6 all` for normal playback
and add `DOOM_ARGS='-timedemo demo1'` for the timed run. A new argument regenerates the build header.
Use the AP510B J-Link device and check both the application and WAD after programming.

The comparison used SWD to read the existing `last_line` buffer and game counters at addresses from each ELF.
It did not add profiling code to the game. The CPU framebuffer check covers the final 320 × 200 indexed game image.
It excludes the independently drawn performance overlay, panel output and intermediate frames.
