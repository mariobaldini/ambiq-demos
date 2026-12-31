# A person draws on the doodle guesser, 2026-12-30

Board: Apollo510B EVB revision 2.0 with the round display module, at 250 MHz, with the weights of
[the record of this day](record-2026-12-30.md). The maintainer drew with a finger and named what each drawing was. The console was
recorded with `ap510-vcom observe product`. Each line has the three best guesses after a stroke.

## What the person drew

| Drawing                               | Meant     | First guess                   | Result                                     |
| :------------------------------------ | :-------- | :---------------------------- | :----------------------------------------- |
| the digit 1 with a flag and a foot    | 1         | floor lamp, then triangle     | wrong, the digit is not in the top three   |
| the capital letter A in three strokes | A         | triangle, then tent, mountain | wrong, the letter is not in the top three  |
| the word AMBIQ in capitals, twice     | ambiq     | animal migration              | wrong; `ambiq` was first after one stroke  |
| the word CES                          | ces       | ces                           | right; the logo was complete after 3.7 s   |
| a house                               | house     | house                         | right, with its picture                    |

The person said: "numbers and letters recognition seem not to be working", and asked for a faster logo.

## Console

```text
doodle: floor lamp, triangle, crayon in 466 ms, on the screen after 545 ms
doodle: house, church, barn in 465 ms, on the screen after 528 ms
doodle: its picture is complete after 721 ms
doodle: mountain, tent, triangle in 465 ms, on the screen after 537 ms
doodle: mountain, animal migration, writing in 465 ms, on the screen after 550 ms
doodle: writing, animal migration, mountain in 466 ms, on the screen after 550 ms
doodle: animal migration, writing, mountain in 465 ms, on the screen after 560 ms
doodle: ambiq, animal migration, bird in 466 ms, on the screen after 540 ms
doodle: animal migration, bird, ambiq in 466 ms, on the screen after 554 ms
doodle: knee, nose, squiggle in 465 ms, on the screen after 528 ms
doodle: ces, writing, squiggle in 465 ms, on the screen after 528 ms
doodle: its picture is complete after 3689 ms
doodle: triangle, tent, mountain in 465 ms, on the screen after 538 ms
doodle: its picture is complete after 695 ms
```

## What this shows

- A guess takes 465 ms and is on the screen after about 540 ms, in every line.
- A small picture is complete about 700 ms after the lift, and a logo after 3.7 s. The self-check paints a logo in 1.5 s, so the
  loop of the app adds the rest.
- The test of the network gives 81.6% first guesses, and it has only drawings of the training sources. The digits and the letters
  come from scanned handwriting that the tool traces into strokes. This session is the first with characters from a finger. It
  does not show the cause yet.

## Not covered

No count over the 30 objects, the ten digits and ten letters that the task asks for. The strokes of the person were not stored,
so the drawings cannot be guessed again on the PC.
