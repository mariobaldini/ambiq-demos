# Doodle guesser on Zephyr: open work

This list holds the open work of [the doodle guesser on Zephyr](README.md): a person draws on the round panel, and a neural network on
the board names the drawing and paints a picture of it. [The newest record](docs/record-2026-12-31-network.md) has what runs today. A
finished task moves to [done.md](done.md) as one line.

**Next free ID: T-ZDOODLE-021.**

| Step | Task                            | Needs                                  |
| :--- | :------------------------------ | :------------------------------------- |
| 1    | [T-ZDOODLE-001](#t-zdoodle-001) | a person at the panel                  |
| 2    | [T-ZDOODLE-019](#t-zdoodle-019) | several people at the panel            |
| 3    | [T-ZDOODLE-006](#t-zdoodle-006) | the board for eight hours              |
| —    | [T-ZDOODLE-007](#t-zdoodle-007) | the board                              |

<a id="t-zdoodle-001"></a>

- **T-ZDOODLE-001 — A person looks at the small windows.** The panel lost the first two rows of a window once, at the end of a screen of
  several windows ([record](docs/record-2026-12-31-person.md#the-dark-line)). The full screen is clean now, as a person confirmed.
  Whether the small windows of the ink, the bars and the pictures lose rows is not checked: old and new rows often look the same.
  **Where:** `flush` and `whole_words` in `src/port.c`.
  **Steps:**
  1. Draw a house. The title, the bars and the small picture must have clean upper edges. If an edge misses rows or shows old ones,
     let `whole_words` begin each window two rows higher.
  2. Write `ambiq`, look at the logo, and touch `clear`.
  **Done when** a person confirms both steps, best with a photo of each.

<a id="t-zdoodle-006"></a>

- **T-ZDOODLE-006 — A long run.** The image ran for a few minutes at a time.
  **Fix:** let the scripted finger repeat its four drawings without an end, as a new word of `build.sh`, and run it for eight hours.
  Count the guesses on the console.
  **Done when** the record has eight hours of scripted drawings without a stop and with the same guesses in each round.

<a id="t-zdoodle-007"></a>

- **T-ZDOODLE-007 — The clock under Zephyr.** The mode register has the value of 250 MHz, and the frequency was not measured.
  **Fix:** count a loop of known length against the 32,768 Hz timer.
  **Done when** the record has the frequency in the high performance mode.

<a id="t-zdoodle-019"></a>

- **T-ZDOODLE-019 — A person draws what the new network learned.** The larger network with 191 names runs on the board and equals the PC
  ([record](docs/record-2026-12-31-network.md)). On the PC it is the best of three on one person's drawings. Nobody has drawn on the
  panel with it.
  **Steps:** several people draw with the image `app ink`: an upright bar, a heart, a stick figure, a circle, a circle with one line, a
  circle with a cross, an `A`, and five things of their choice. Save the console and guess the drawings again with the command `guess`
  of [the tools](training-tools/README.md).
  **Done when** the bar is `number 1`, the heart and the stick figure have their names, the crossed circle is no `number 0`, and the record
  has the count of right first guesses for each person.
