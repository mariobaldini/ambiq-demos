# Doodle guesser on the Apollo510B EVB

These are the open tasks carried over from haltk. Each task links to its current implementation steps in the
[demo task list](../todo.md). Use that list for priorities, new IDs and board checks. Record completed work in
[the results](../done.md).

## Reliability and speed

<a id="t-doodle-827"></a>

- **T-DOODLE-827 — [Test the full drawing loop](../todo.md#t-doodle-827).** For each of three seeds, replay 20,000 events on the PC.
  Compare every partial repaint with a full repaint. Verify that the test catches a missing `gallery.stop` when new ink arrives,
  then run the board check.

<a id="t-doodle-828"></a>

- **T-DOODLE-828 — [Run the board for eight hours](../todo.md#t-doodle-828).** Repeat a digit, the word `ambiq` and a pictured object
  with the [scripted finger](record-2026-12-28/finger.patch). Count completed pictures and touch pauses. Require one startup,
  no critical errors and consistent guesses across repeats. Leave the visitor image installed.

<a id="t-doodle-831"></a>

- **T-DOODLE-831 — [Finish a logo in under one second](../todo.md#t-doodle-831).** Measure both the painter and the time from
  finger lift to the completed logo. The [latest board check](record-2026-12-30-finger.md) measured 1,540 ms for the slowest picture.
  Bring both times below 1,000 ms and preserve every picture checksum.

## Tests with a person

<a id="t-doodle-796"></a>

- **T-DOODLE-796 — [Score drawings made on the panel](../todo.md#t-doodle-796).** Expand the
  [panel trial](record-2026-12-30-person.md) with the current weights. Cover 30 objects, all digits, ten letters, `ambiq` and `ces`.
  Record first-choice and top-three results by group and flag any incorrect pictures or logos.

<a id="t-doodle-825"></a>

- **T-DOODLE-825 — [Correct pictures flagged by T-DOODLE-796](../todo.md#t-doodle-825).**
  Retrain or replace the affected pictures. Verify the board checksums against the trainer and have a person inspect each change.

## Behaviour that the maintainer decided on 2026-12-31

The [Zephyr variant](../../evb-ap510b-doodle-draw-zephyr/README.md) has all of it. These tasks bring it to this variant.
The [order of the strokes](../wontfix.md#t-doodle-822) stays out.

<a id="t-doodle-823"></a>

- **T-DOODLE-823 — [Show `not sure` for a weak guess](../todo.md#t-doodle-823).** Below the limit the title is `not sure`, the bars stay
  and no picture appears. Test the display and the console, and verify the board.

<a id="t-doodle-829"></a>

- **T-DOODLE-829 — [Clear the screen between visitors](../todo.md#t-doodle-829).** Clear after 60 seconds without a touch, and never
  during a drawing. Confirm it on the panel.

<a id="t-doodle-824"></a>

- **T-DOODLE-824 — [Heart and stick figure](../todo.md#t-doodle-824).** Install the network of 191 names with its two new pictures. Have
  three people draw each of the two five times. Keep a name only if at least 12 of the 15 guesses are right.

<a id="t-doodle-832"></a>

- **T-DOODLE-832 — [A bare bar is the number 1](../todo.md#t-doodle-832).** The same network gives an upright bar that name. `q` and `9`,
  and `8` and the snowman, stay separate names.

## Booth and later work

<a id="t-doodle-830"></a>

- **T-DOODLE-830 — [Verify each booth board](../todo.md#t-doodle-830).** Identify and enroll the units, check the clock setting
  on each and compare its report with the PC. Record the clock and the time for a guess for each board.

<a id="t-doodle-833"></a>

- **T-DOODLE-833 — [Read words written with separate letters](../todo.md#t-doodle-833).** Start with a plan when the maintainer
  requests it. Keep joined handwriting classified as `writing`. Record how many of ten handwritten words of four to six letters
  the board reads correctly.
