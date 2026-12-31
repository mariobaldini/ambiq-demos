# Record of 2026-12-31: a person draws, and the touch panel works

Board, tools and workspace as in [the record of the C app](record-2026-12-30-c.md), with the weights of the long training.

## What the person saw first

The maintainer looked at the image `app ink` of the record before (`1f0164d6…`) and reported three faults: a finger drew nothing, the
picture sat a little beside the glass with a green strip at the right edge, and a dark line crossed the button `clear`.

## The touch panel

The scripted finger enters behind the touch driver, so no test had used the driver before. A probe image read the touch chip with the
bytes of the register address in both orders:

| First byte of the address | Name of the chip, from `0x20000014`   | Touch report, from `0x2000002c`       |
| :------------------------ | :------------------------------------ | :------------------------------------ |
| the low one               | `00 00 00 00 00 00 00 00 …`           | `50 0e b0 0d 00 00 33 1b 64 07 7f 5b` |
| the high one              | `03 00 00 00 43 48 53 43 …` ("CHSC")  | `ff 00 01 90 08 10 40 0a 00 00 00 41` |

The touch driver of the workspace (`drivers/input/input_chsc5x.c`) sends the low byte first. Its I2C driver used to turn the bytes
around, and the commit `912a6e15a56` of 2026-11-02 ended that. So the touch driver now reads another address of the chip. The bytes
from there look like a finger that never leaves one place outside the drawing area. The check of the chip at the start accepts the
answer 0 as a known chip, so no message appears.

The workspace stays as it is. [pad.c](../src/pad.c) drives the chip now: it waits 200 ms after the reset, asks for the name and stops
the app with a message when the name is wrong. It sends the address in a transfer of its own, so the order does not depend on the
release of the I2C driver. [touch.c](../src/doodle/touch.c) reads the reports and has 8 tests on the PC. One of them holds the bytes
of the wrong address.

## The place of the picture

The glass shows the memory of the display controller from column 6 on. The workspace sets no offset for this module, so
[panel.overlay](../panel.overlay) sets `x-offset = <6>`. The haltk variant uses the same number.

## The dark line

A photo of the panel showed the line behind the button, over the whole width of the glass. The known edges of the drawing area and the
button put it on the rows 432 and 433. The button hid it only because each touch on `clear` paints the button again.

LVGL painted the screen in windows of 48 rows, and the last one had the 36 rows from 432 on. The line was its first two rows. Two
checks say where they were lost:

- The pixels that LVGL gave to the display driver have the background colour in these rows.
- The display controller has a checksum of the pixels that it sent last. A probe image sent the same random pixels after a window of
  another height and again after one of the same height: 16 pairs of sizes, two rounds. The checksums were equal each time. One
  changed pixel in the first row gave another checksum.

So the controller sent the two rows, and the link or the panel lost them. The panel answers no reads, so the exact place stays
unknown. The app avoids the case now: [port.c](../src/port.c) gives LVGL a buffer of the whole screen, and each change is one window.
That takes 393,120 bytes more RAM, and 63% of the 1.5 MB are in use. The maintainer looked at the glass again: the line is gone. The
photo shows no green strip at the right edge either.

The self-check on the board with this change:

```text
doodle: check 189 drawings, first guess right 174, top three right 183, digest 8622c672
doodle: 398861 us for each drawing, 75943 ms for all
doodle: pictures 188 of 188 as on the PC, 1376 ms for the slowest
doodle: main left 29168 of 32768 bytes of its stack unused
```

The scripted finger drew its four drawings again. The four screens that LVGL sent are equal to those with the windows of 48 rows, pixel
for pixel. `ambiq` with its guess and its logo took 434 windows and 37 ms, and the longest window took 5.9 ms.

## The drawings

The person then drew with a finger. The board guesses after each lift, so a drawing of many strokes has many guesses. The console
has 49 guesses with their drawings ([the lines](record-2026-12-31-person.txt)). `build/pc/doodle guess` gave the same three names in
the same order for all 49.

The finished drawings:

| Drawing                     | Guess                                             |
| :-------------------------- | :------------------------------------------------ |
| house, two times            | `house` 91.6%, 43.9%                              |
| ring, four times            | `circle` 89.9%, 85.0%, 78.8%, 88.9%               |
| ring with a cross or a line | `number 0` 80.7%, 89.0%, 69.0%                    |
| 1, four times               | `number 1` 91.2%, 85.6%, 90.6%, 89.9%             |
| 2 with a loop               | `number 2` 88.2%                                  |
| 2 or z with a sharp corner  | `letter z` 62.4%, then `number 2` 17.2%           |
| ring with slices, two times | `pizza` 90.4%, 91.4%                              |
| animal with four legs       | `dog` 74.7%                                       |
| A, six times                | `letter a`, from 81.7% to 93.3%                   |
| L                           | `letter l` 87.1%                                  |
| CES                         | `ces` 93.7%                                       |
| AMBIQ                       | `ambiq` 87.5%                                     |
| three shapes without a name | `letter a` 32.3%, `sun` 13.3%, `bread` 61.1%      |

A guess took 401 ms to 403 ms.

## Images

| Image                                                |     Bytes | SHA-256                                                            |
| :--------------------------------------------------- | --------: | :----------------------------------------------------------------- |
| `app ink`, touch and column 6, used for the drawings | 3,266,512 | `67ceda148e699eb14a6dfd5cbe4293a844c1c63378a138f44dd4ac5bd43814af` |
| `app check`, whole-screen buffer                     | 3,268,116 | `ce09d98948f21289ac0fb6a79f6292f8e5d3d987ec756ad71adace1794b40732` |
| `app ink screen`, whole-screen buffer                | 3,268,472 | `9808de4f0d795a96c3f8f46804ecdcd393365575af7a9af00a4a49dcd4b12475` |
| `app ink`, whole-screen buffer, on the board         | 3,266,512 | `b95c9f12a54cd5eee385ca45231f344ac794af2a344ca41b48af27a3b049cad0` |

## Limits

- The 49 guesses come from the image before the buffer of the whole screen.
- Why the link or the panel lost the two rows is not known.
- The names of the drawings in the table are read from the strokes. The person did not say them.
