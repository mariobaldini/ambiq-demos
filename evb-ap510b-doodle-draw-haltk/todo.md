# Doodle guesser on the Apollo510B EVB

This list holds the open work of [the doodle guesser](README.md): a person draws on the round panel, and a neural network on the board
names the drawing and paints a picture of it. The demo runs at the Ambiq booth of CES 2027, so it must never stop in front of a
visitor. It builds in ReleaseSafe only.

**Next free ID: T-DOODLE-842.** A finished task moves to [done.md](done.md) as one line.

[The record](docs/record-2026-12-30-finger.md) has the state: 189 names, 188 painted pictures, 91.63% first guesses on the test
drawings, 0.43 s for a guess. The demo is a haltk app, and haltk is the submodule `haltk/` of this folder.
[Its list for this board](haltk/docs/todo/ap510b-todo.md) has the work of the board itself and
[its rules](haltk/docs/todo/ap510b-todo.md#rules-for-this-board), which also hold here. Two of its tasks touch the demo: the touch
pauses of [T-801](haltk/docs/todo/ap510b-todo.md#t-801) and the restore before each `make flash` of
[T-804](haltk/docs/todo/ap510b-todo.md#t-804).

## Order of work

| Step | Scope                   | T-DOODLE tasks                                                   | Needs                            |
| :--- | :---------------------- | :--------------------------------------------------------------- | :------------------------------- |
| 0    | Characters by a finger  | [837](#t-doodle-837)                                             | a person                         |
| 1    | Proof for the booth     | [827](#t-doodle-827), [828](#t-doodle-828), [831](#t-doodle-831) | nothing                          |
| 2    | A person at the panel   | [796](#t-doodle-796), then [825](#t-doodle-825)                  | a person who draws               |
| 3    | What visitors see       | [823](#t-doodle-823), [829](#t-doodle-829)                       | nothing                          |
| 4    | The newer network       | [824](#t-doodle-824), [832](#t-doodle-832)                       | nothing                          |
| 5    | The booth               | [830](#t-doodle-830)                                             | the boards                       |
| 6    | The move out of haltk   | [835](#t-doodle-835), [836](#t-doodle-836)                       | haltk on GitHub                  |
| —    | Later                   | [833](#t-doodle-833)                                             | the maintainer's start           |

The booth shows the [Zephyr variant](../evb-ap510b-doodle-draw-zephyr/README.md), which already has the decisions of the maintainer from
2026-12-31. The tasks of steps 3 and 4 bring the same behaviour and
[its newer network](../evb-ap510b-doodle-draw-zephyr/docs/record-2026-12-31-network.md) of 191 names to this variant.

## Steps of every task

Every task below that changes code or data follows these steps. The commands run in this folder. The files in `src/`, the trainers and
`pictures.tsv` are in [the training tools](../evb-ap510b-doodle-draw-zephyr/training-tools/README.md). They have a copy of `app/doodle` in
`engine/`, so a change of the names, the layers or the picture goes into both:

1. Set `zig=$(haltk/tools/build/project/zig.sh haltk/config/toolchain.zon)`. Write the test first, run `"$zig" build test` and see the
   new test fail for the expected reason.
2. Change the code until `"$zig" build test` passes. Then run `make check`.
3. Run `make board-restore`, then the two commands of
   [Check the board against the PC](README.md#check-the-board-against-the-pc). `make monitor` shows the
   board's report after about two minutes. Both of its lines must equal the PC's: the 189 drawings with their digest, and the pictures.
4. Run `make board-restore` and `make flash`, so that the image for visitors stays on the board. The console then prints
   `doodle: ready, 189 objects, 188 pictures`.
5. Put the new numbers into the README and into a new record in `docs/`, with the SHA-256 of each changed data file and of
   the two images.

## Tasks

<a id="t-doodle-837"></a>

- **T-DOODLE-837 — A person checks the digits, the letters and the words from a finger.** A person drew the digit 1, the capital
  letter A and the word AMBIQ on the panel, and the board named a floor lamp, a triangle and an animal migration
  ([record](docs/record-2026-12-30-person.md)). The characters were learned from scanned handwriting alone. The learning now has pen
  characters too, and the weights on the board name 94% to 96% of the pen characters of writers that it never saw
  ([record](docs/record-2026-12-30-finger.md)). No person has written on the panel since.
  **Where:** the image with `-Dprint-ink=true`, a capture of its console, and `guess --console`.
  **Steps:**
  1. A person writes each digit, each letter once as a capital and once small, and the words `ambiq`, `AMBIQ` and `ces` on the
     panel, and says what each drawing was. Keep the console capture in `docs/` beside the record.
  2. Score the capture with `guess --console` and every later set of weights, so the count never falls. The weights of before the
     change cannot guess it, because their names differ.
  3. For each character that the board names wrong more than once, look at its learning drawings in `src/pens.zig` and
     `src/characters.zig`, and add the missing form.
  **Done when** the record gives how many of the person's drawings were right as first guess and within the top three, and the two
  drawings of the first session, the 1 and the A, are right.

<a id="t-doodle-796"></a>

- **T-DOODLE-796 — Drawings by a person on the doodle guesser.** [The demo](README.md) names drawings of
  other people on the PC and on the board with equal scores. Nobody has scored drawings made with a finger on the panel, and nobody
  has looked at the painted pictures and logos on it.
  **Fix:** install the ReleaseSafe image and keep the console with `ap510-vcom observe product`. A person draws 30 objects of the list,
  each digit, ten letters and the words `ambiq` and `ces`, one after the other, and touches **clear** after each. Note what the person
  meant next to the guess on the console, and whether the picture or the logo appeared and looked right.
  **Constraint:** a person at the board.
  **Done when** a record gives, for the objects, the digits, the letters and the words, how many were right as first guess and how many
  were within the top three, and names each picture that looked wrong.

<a id="t-doodle-823"></a>

- **T-DOODLE-823 — "not sure" for a weak guess.** The board names its best guess also for a scribble, so a visitor sees a wrong name stated
  as a fact. Only a logo already needs a share of 500 per mille (`sure` in `app/doodle/gallery.zig`).
  **Constraint:** the maintainer agreed to it on 2026-12-31. The Zephyr variant measured its limit: 40% hides 1.2% of the right guesses and
  29.5% of the wrong ones. Measure it again here only for the older network.
  **Steps:**
  1. Extend the `test` command of `src/main.zig`: for each limit from 200 to 600 per mille in steps of 50, print the share
     of the test drawings whose best share reaches the limit, and the share of right first guesses among them. Test first with a
     small set of scores. Propose the lowest limit with nine right guesses of ten.
  2. `app/doodle/view.zig`: the title is `not sure` when the best share is below the limit. The three bars stay. Tests first: the
     title of a weak guess, and `not sure` in the tests of `tools/preview.zig` that paint every name.
  3. `app/doodle/gallery.zig`: `start` paints no picture for a weak guess. Test first.
  4. `app/main.zig`: the console line of a weak guess starts with `doodle: not sure,`.
  **Done when** the tests pass, the board check passes, and the README states the limit and the two shares.

<a id="t-doodle-824"></a>

- **T-DOODLE-824 — Heart and stick figure.** The network of this variant knows neither, so both get another name. The maintainer chose
  these two on 2026-12-31, and no arrow, check mark, plus or question mark. The Zephyr variant has a larger network of 191 names with both.
  **Steps:**
  1. Copy the names and the layers of [engine/model.zig](../evb-ap510b-doodle-draw-zephyr/training-tools/engine/model.zig) to
     `app/doodle/model.zig`, and `weights.bin`, `samples.bin` and `pictures.bin` of
     [its data folder](../evb-ap510b-doodle-draw-zephyr/data) to the files of this app. The weights grow by 669,074 bytes, so check first
     that the image fits.
  2. Follow the steps of the list above. The report must be the one in the Zephyr variant's `data/check.txt`.
  3. Three people draw each of the two five times at the panel. A name stays only when 12 of the 15 are right.
  **Done when** the board prints that report and the record has the counts of the people's drawings.

<a id="t-doodle-825"></a>

- **T-DOODLE-825 — Pictures that look wrong.** Train and guitar are the weakest pictures: 27.7 and 28.2 dB against their targets,
  while the mean of all is 39.8 dB. Six pictures show something else than the name says: campfire (fire), fork (fork and knife),
  sword (dagger), cup (cup with straw), bridge (bridge at night) and square (blue square).
  **Needs:** the pictures that [T-DOODLE-796](#t-doodle-796) names as wrong. A picture may differ from its target; the person's eye decides.
  **Steps:**
  1. For a picture with noisy lines, train again with `--factor 1`, then with `--freqs 7`, and keep the result with the highest
     `psnr` of the JSON line of `--log`. Wider layers gave no clear gain: an earlier trial with `--hidden 32,32` reached 27.65 dB
     for house plant. `--factor 1` computes every pixel, so the picture takes about four times as long to grow.
  2. For a picture of the wrong thing, choose another Twemoji graphic, or remove the line from `pictures.tsv` and from
     the list of the pack.
  3. Pack all networks again with `paint.py --pack` and run `paint.py --check`. Then follow steps 2 to 5 of the list above.
     `"$zig" build test` compares every picture of the pack with the checksum of the trainer.
  **Done when** the board paints all pictures with the checksums of the trainer and the person accepts each changed picture.

<a id="t-doodle-827"></a>

- **T-DOODLE-827 — Random play on the PC.** The loop of `app/main.zig` joins the touches, the guess, the picture and the screen. Host tests
  cover each part, but not the loop, and a failed safety check on the board stops the demo.
  **Steps:**
  1. Move the body of the loop into a file of `app/doodle/` that the PC can test. It takes the finger and the time, and returns the
     areas to show. `app/main.zig` keeps the touch read, the display call and the log.
  2. Add a test to `tools/preview.zig`: 20,000 random events from a seed. A finger at any place of the screen, also on
     **clear** and outside the glass, lifts, waits of random length, guesses that run to their end and guesses that meet new ink.
  3. After each event, the screen painted from the returned areas equals a full repaint. The test `after each change the painted
     parts give the same screen as painting all of it` has the comparison.
  4. Run the test with three seeds. Prove it: remove the call of `gallery.stop` at new ink and see the test fail.
  **Done when** the test passes with three seeds, the mutation fails it, and the board check still passes.

<a id="t-doodle-828"></a>

- **T-DOODLE-828 — Eight hours on the board.** No run of the demo was longer than a few minutes.
  **Steps:**
  1. Bring [the scripted finger](docs/record-2026-12-28/finger.patch) to the present `app/main.zig`. In a
     loop it draws a digit, the word `ambiq` and an object with a picture from `samples.bin`, waits for the picture, and touches
     **clear**. The patch stays in the record and is not part of the demo.
  2. Install that image and keep the console for eight hours with `ap510-vcom observe product`.
  3. Count the guesses, the lines `its picture is complete`, the lines `touch paused` ([T-801](haltk/docs/todo/ap510b-todo.md#t-801)) and
     the lines
     `doodle: ready`. One `ready` line means that the board did not restart.
  **Done when** the record has eight hours with one `ready` line, no `[critical]` line and the same guess for each repeat of a drawing.
  Install the image for visitors afterwards.

<a id="t-doodle-829"></a>

- **T-DOODLE-829 — A clean screen for the next visitor.** A drawing stays until someone touches **clear**, so the next visitor adds
  ink to the drawing of the last one. The panel is an AMOLED, and a picture that stays for days can leave a mark.
  **Constraint:** the maintainer decided on 2026-12-31: after 60 seconds without a touch the screen clears and the demo starts. The Zephyr
  variant has that demo, and this variant has none, so here the screen only clears.
  **Steps:**
  1. Test first in `app/doodle/game.zig`: `touch` also takes the time, and a drawing without a touch for longer than the limit
     clears as a touch on **clear** does. A drawing in work and an empty screen do not clear.
  2. `app/main.zig` passes `htk.time.uptime()`.
  **Done when** the tests pass and a person sees the screen clear after the agreed time.

<a id="t-doodle-830"></a>

- **T-DOODLE-830 — Each board of the booth.** The image switches to 250 MHz only with the trim that was measured on one board,
  [as the port requires](haltk/tools/qualify/ap510/README.md#select-the-cpu-clock). A board with another trim stops during startup.
  **Constraint:** the booth gets Apollo510B EVBs, as the maintainer decided on 2026-12-31.
  [T-804](haltk/docs/todo/ap510b-todo.md#t-804) still asks for `make board-restore` before each `make flash`.
  **Steps for each board:**
  1. [Enrol it](haltk/tools/qualify/ap510/README.md#enrol-a-board) and run the board check of the list above. An Apollo510 EVB takes
     `BOARD=apollo510_evb`; the demo builds for it and has not run on it.
  2. When the board stops during startup, build with `FAST=false`. The earlier network of 345 objects took 1.07 s for a guess at
     96 MHz, so measure the time of this one.
  3. For 250 MHz on that board, repeat the measurement of
     [the clock record](haltk/tests/evidence/ap510b-cpu-clock-2026-12-29/results.md). A route header holds one trim, so a second trim
     for the same board type needs the maintainer's decision.
  **Done when** each board of the booth prints the PC's report, and the record names its clock and its time for a guess.

<a id="t-doodle-831"></a>

- **T-DOODLE-831 — A logo in less than one second.** In the self-check a logo grows in 1.5 s and a small picture in about 60 ms. When
  a person drew `ces`, the logo was complete 3.7 s after the lift and a small picture after 0.7 s
  ([record](docs/record-2026-12-30-person.md)), so the loop of the app adds more than the painter needs. The person asked for a
  faster logo. Since then the app paints a picture in pieces of 40 ms instead of 8 ms, so it updates the screen a fifth as often. No
  person has written a word on the panel since, so the new time of a logo is not measured. The sums of each layer use the vector
  instructions (`kernels.dense`), but `scaled` and the mix of the palette for each pixel in `app/doodle/painter.zig` are plain code.
  **Steps:**
  0. A person writes `ces` on the panel. The console line `its picture is complete after … ms` gives the new time.
  1. Measure first: the self-check prints the time of the layers and of the pixels for one logo, and the app prints how long the
     painter worked and how long it waited between its steps.
  2. Move the larger part into `app/vector/kernels.zig`. Read Arm's description of the vector instructions first: the scaling is
     a product of 64 bits with rounding. Test first: the new function equals the plain formula for random inputs.
  3. Give the painter the time that the loop spends between its steps, as far as a finger still gets its ink without a visible delay.
  **Done when** the slowest picture takes less than 1,000 ms in the board's report, a logo is complete less than 1,000 ms after the
  lift in the app, and all pictures keep their checksums.

<a id="t-doodle-832"></a>

- **T-DOODLE-832 — Characters that look alike.** The letter l, the letter i and the number 1 are one bare bar, and the letter q
  and the number 9, the number 8 and a snowman have nearly the same strokes, so the first guess is often the other one. On the test
  drawings the first guess is right for 29% of the letter l and 39% of the letter i, and for 92% of all. An upright bar of 160
  pixels in the PC tool is the number 1 with 34.5%, the letter i with 26.8% and the letter l with 23.6%.
  **Constraint:** the maintainer decided on 2026-12-31: a bare upright bar is the `number 1`, and `q` and `9`, and `8` and the snowman, stay
  separate names. The network of the Zephyr variant learned it, so its files end this task together with
  [T-DOODLE-824](#t-doodle-824).
  **Done when** the tests pass, the board check passes, and an upright bar on the board is the `number 1`.

<a id="t-doodle-833"></a>

- **T-DOODLE-833 — Read a written word.** The board knows the words `ambiq` and `ces`. Every other word is `writing`.
  **Fix:** cut the ink into letters at the gaps along the line, guess each letter with the same network among the letters and digits
  only, and show the word. Joined handwriting has no gaps and stays `writing`.
  **Constraint:** the maintainer starts it, with a plan first.
  **Done when** a person writes ten words of four to six separate letters, and the record gives how many the board read right.

<a id="t-doodle-835"></a>

- **T-DOODLE-835 — The submodule names a haltk commit that is not on GitHub.** `haltk/` is at commit `a7313468` of the branch `v0.4`,
  which exists only on the PC of the bench. A clone on another PC cannot fetch it, so it cannot build the demo.
  **Fix:** when haltk is pushed, move the submodule to a commit that GitHub has and run the checks again: `make build`, `make check`,
  `make test` and the report of the PC.
  **Done when** a fresh clone of this repository on another PC builds the image and its tests pass.

<a id="t-doodle-836"></a>

- **T-DOODLE-836 — The PC tool reads a private file of haltk.** [build.zig](build.zig) takes `haltk/core/graphics/native/native.zig` for
  the tests and for the PC tool, so that the PC paints with the code of the board. haltk promises apps only its public interface.
  **Fix:** ask haltk for a public name of its graphics code for PC tests, then use that name.
  **Done when** `build.zig` names no path below `haltk/core`.
