# Doodle guesser for the Apollo510B EVB on Zephyr

Draw with a finger on the round display kit of the Apollo510B EVB. Each time you lift the finger, a neural network on the board names
your drawing. The best guess stands above the drawing, and three bars show the top three. When the best guess has less than 40% of the
whole, the screen says `not sure` and shows no picture. The line at the top shows how long the guess took. Touch **clear** to start
again. The board needs no phone, PC or network.

A demo starts after a minute without a touch, or when you hold **clear** for three seconds. The screen first tells the size of the
networks, how many objects they recognize and draw, and how long a guess takes on average. Then the board draws one example of each
name by itself, guesses it and paints its picture, round and round. Touch the screen to stop the demo: the canvas is empty, and a
finger that moves on draws at once.

This folder is the demo as a Zephyr app in C. It needs the Ambiq west workspace and nothing else of this repository: the network, the
screen, the tests and the trained files are all here. [The haltk variant](../evb-ap510b-doodle-draw-haltk/) is the same demo on
another system, and neither folder uses a file of the other.

The image runs on the board: its self-check prints the lines of the PC ([record](docs/record-2026-12-31-network.md)). With the network
before this one, the 49 guesses of a person's drawings were those of the PC ([record](docs/record-2026-12-31-person.md)).
[todo.md](todo.md) lists the open work.

The network knows 191 names:

- 153 objects, from airplane to wine glass: things that people draw often, and no two that look alike. The drawings come from the game
  "Quick, Draw!". The game has no heart and no stick figure, so [the tools](training-tools/README.md) make those drawings, and half of
  the stick figures are the standing people of the game's `yoga`
- the digits 0 to 9 and the letters of the alphabet without o, as capitals or small letters
- the written words `ambiq` and `ces`, and `writing` for every other written word

A letter o and a zero without a line through it are a `circle`, since nobody can tell the three apart. `number 0` is the zero with a
line through it. With two lines or more the app takes that name away and shows the next best one.
[model.c](src/doodle/model.c) lists the names.

The board also paints what it guessed. A small colour picture of the guess appears in a free corner of the drawing for each object,
each digit and each letter. For the words `ambiq` and `ces` the logo grows over the whole drawing. The board stores no image for
this. Each of the 190 pictures has a small network of its own, which computes the colour of a pixel from its place.

## Build and flash

The build needs three things beside this folder:

- the west workspace `ambiqzephyr` of Ambiq beside this folder or beside the repository, or its path in `AMBIQZEPHYR`
- the LVGL module in that workspace: run `west update lvgl` there once
- the Zephyr SDK 0.17.4 in the folder `zephyr-sdk-0.17.4` of the workspace, or its path in `ZEPHYR_SDK_INSTALL_DIR`

```sh
bash build.sh app
bash flash.sh
```

`build.sh` prints the SHA-256 of `build/app/zephyr/zephyr.bin`. `flash.sh` writes that image with J-Link Commander at `0x00410000`,
the start of the application in MRAM, and starts it. It takes another image as its argument. `JLINK` names the J-Link Commander
program and `JLINK_SERIAL` the probe when the PC has several. `west flash` is not used. The console is UART1 on the serial port of
the J-Link, with 115200 baud.

Words after `app` add a test to the image, and each set of words has its own folder under `build/`:

| Word     | The image                                                                                         |
| :------- | :------------------------------------------------------------------------------------------------ |
| `check`  | guesses the 191 stored drawings and paints every picture at each start, and prints its report      |
| `ink`    | prints each drawing on the console after its guess, as text for the `guess` command of the PC tool |
| `script` | draws the files of [data/fingers](data/fingers) through the touch input, then starts and stops the demo in each way |
| `screen` | as `script`, and prints the pixels of the panel after each drawing and in each part of the demo    |

`bash build.sh panel` builds four colour bars and a print of each touch, without LVGL, for a first look at a new board.

### Before an image goes to a board

A default Zephyr image for this board starts the Bluetooth radio over SPI. With Bluetooth off in the configuration, that start does
not skip the update of the radio's firmware. [prj.conf](prj.conf) therefore sets `CONFIG_BT=n` and
`CONFIG_SOC_APOLLO510B_EM9305_EXTREF_INIT=n`, and [the overlay](ap510b.overlay) turns off the PSRAM bus, both SD buses, USB, the
watchdog and the audio converter. `build.sh` stops when one of these options is on or when the image links radio code, and
`flash.sh` writes only an image that passed these checks.

## Memory and time

| Memory                         | Used     | Holds                                                                                  |
| :----------------------------- | :------- | :------------------------------------------------------------------------------------- |
| MRAM, 4,032 KB for the program | 3,914 KB | the program with LVGL and five fonts, 3,067 KB of weights, 347 KB of picture networks  |
| DTCM, of 496 KB                | 285 KB   | the values of the network and the network of one picture                               |
| RAM, of 1,536 KB               | 973 KB   | the drawing, the two pictures over it, the memory of LVGL and a buffer of the screen   |

The network fills the program memory on purpose, and about 118 KB stay free for more code. On the Apollo510B EVB a guess takes 0.45 s,
a small picture about 50 ms more and a logo 1.5 s more. The image asks for the high performance mode of the processor, and the sums of
the networks use the vector instructions (Helium). The engine keeps its memory in fixed places. LVGL has a pool of 64 KB for its
widgets.

## How it works

| Part                              | Work                                                                                      |
| :-------------------------------- | :---------------------------------------------------------------------------------------- |
| [main.c](src/main.c)              | the loop: LVGL, a slice of the guess, a slice of the picture, a step of the demo          |
| [ui.c](src/ui.c)                  | the screen as LVGL widgets: title, time, canvas with the ink, pictures, bars and button   |
| [port.c](src/port.c)              | LVGL on Zephyr's display driver and on the touch chip                                     |
| [pad.c](src/pad.c)                | starts the touch chip and reads its reports                                               |
| [touch.c](src/doodle/touch.c)     | follows the first finger through the reports of the touch chip                            |
| [sketch.c](src/doodle/sketch.c)   | keeps the strokes: up to 4096 points in 128 strokes                                       |
| [picture.c](src/doodle/picture.c) | turns the strokes into a picture of 64 × 64 pixels, whatever their size and place         |
| [net.c](src/doodle/net.c)         | runs the network with 8-bit weights in short steps, so new ink never waits long           |
| [kernels.c](src/doodle/kernels.c) | the sums of the layers: Helium on the board, plain C on the PC                            |
| [scores.c](src/doodle/scores.c)   | picks the top three and their shares, and says when the best one is weak                  |
| [game.c](src/doodle/game.c)       | connects touches, strokes and guesses                                                     |
| [lines.c](src/doodle/lines.c)     | counts the straight lines of a drawing, for the rule of the zero                          |
| [painter.c](src/doodle/painter.c) | paints one picture from its network, a few rows in each step                              |
| [gallery.c](src/doodle/gallery.c) | chooses the picture of a guess and its place                                              |
| [model.c](src/doodle/model.c)     | lists the names and the layers of the network                                             |
| [check.c](src/doodle/check.c)     | the self-check: guesses the stored drawings and adds every score to a digest              |
| [tour.c](src/doodle/tour.c)       | the finger of the demo: goes along the stored drawings in small steps                     |
| [data/](data)                     | the trained weights, the stored drawings, the picture networks and the scripted drawings  |

The files of `src/doodle` use only the C library, so they also run on the PC. A drawing holds up to 128 strokes. A touch on a full
drawing clears it, as a touch on **clear** does, so the board never ignores a finger.

The network has 19 convolution layers of 3 × 3 with 16 to 256 channels. Seven pairs of them add their input to their output, and four
halve the picture. One dense layer follows the mean of the last 256 channels. A guess takes 333 million multiplications with
3,111,056 weights.

The demo needs no training and no room in the networks. `data/tour.bin` holds one test drawing for each name in 16 KB: the one that
the network recognizes most clearly. The finger of the demo goes through the same code as a person's, so each name and each picture
on the screen is a real guess. `samples.bin` is not used for it, because the self-check needs drawings that nobody chose, and the
network names some of them wrongly.

### LVGL and the panel

The screen is made of LVGL widgets, and LVGL paints it with the processor. `port.c` is this demo's own connection of LVGL to the
panel, in place of the one that the workspace has. The workspace's connection keeps a whole frame in memory and sends all of it to
the panel at each refresh when the processor paints, which is 219,024 pixels for one short line of ink. `port.c` sends
only the part that changed. The word AMBIQ in 398 touch reports, its guess and its logo went to the panel in 434 parts, and the panel
took them in 37 ms altogether. The buffer of LVGL holds a whole screen, because the panel showed a dark line where a screen of several
parts had its last one ([record](docs/record-2026-12-31-person.md#the-dark-line)).

`pad.c` drives the touch chip in place of the workspace's driver, which reads the chip at a wrong address since a change of the I2C
driver ([record](docs/record-2026-12-31-person.md#the-touch-panel)).

The graphics processor is off in [panel.overlay](panel.overlay): the demo does not use it, and it would take 1.3 MB of RAM for its
work. The maintainer [decided against it](wontfix.md#t-zdoodle-009).

## Tests

```sh
make test
make check
make qemu-test
bash build.sh app check
```

- `make test` builds the 15 test files of [tests/](tests) twice for the PC: with checks of memory use and arithmetic, and at the
  level of the board.
- `make check` builds [the PC tool](tools/doodle.c) and compares its report with [data/check.txt](data/check.txt). It also
  draws the whole demo and fails when a drawing of `data/tour.bin` gets another name than its own or a weak guess.
- `make qemu-test` runs the tests of `kernels.c` on an emulated Cortex-M55, since the PC does not build the Helium code. It needs the
  west workspace. It also fails when the compiler puts two sums of a round in a row, which the processor runs slower.
- The image of the last command prints the same two lines as `make check` on its console after about two minutes. The digest
  covers all 36,481 scores, and each picture is compared with the checksum of its trainer, so equal lines mean equal arithmetic:

```text
191 drawings, first guess right 177, top three right 185, digest dba0d020
pictures 190 of 190 as on the PC
```

## Try a drawing on the PC

`guess` names a drawing that you type: one stroke on each line, as `x,y` points on the drawing area of 392 × 242 pixels. It takes the
points as a finger on the board would give them. An image with the word `ink` prints each drawing on its console in this form.

```sh
make tool
build/pc/doodle guess data/weights.bin data/fingers/house.txt
```

## Train it again

The files in `data/` are complete, so the demo builds without a training. [training-tools](training-tools/README.md) has the tools that
made them. They are written in Zig and Python, and neither the demo nor its tests use them.

## Work and results

[todo.md](todo.md) has the open work, [done.md](done.md) the results and [wontfix.md](wontfix.md) what was decided against.
The records are in `docs/`: [the demo of the held button](docs/record-2026-12-31-demo.md),
[a person at the panel](docs/record-2026-12-31-person.md), [the C app on the board](docs/record-2026-12-30-c.md) and
[the first speed study](docs/speed-2026-12-30.md).

## Credit

The weights in `data/weights.bin` and the stored drawings in `data/samples.bin` and `data/tour.bin` are made from
[the Quick, Draw! Dataset](https://github.com/googlecreativelab/quickdraw-dataset) by Google, Inc., under the
[Creative Commons Attribution 4.0 International license](https://creativecommons.org/licenses/by/4.0/). Changes: a selection of the
drawings, stored in another format, and the weights of a network trained on them.

The digits, the letters and the words are made from EMNIST ByClass: G. Cohen, S. Afshar, J. Tapson and A. van Schaik, "EMNIST: an
extension of MNIST to handwritten letters", 2017, [arXiv:1702.05373](https://arxiv.org/abs/1702.05373). EMNIST comes from NIST Special
Database 19.

They are also made from two datasets of the UCI Machine Learning Repository, both under the
[Creative Commons Attribution 4.0 International license](https://creativecommons.org/licenses/by/4.0/): D. Llorens, A. Marzal and
J. Vilar, "UJI Pen Characters (Version 2)", 2008, [doi:10.24432/C5FG8S](https://doi.org/10.24432/C5FG8S), and E. Alpaydin and
F. Alimoglu, "Pen-Based Recognition of Handwritten Digits", 1996, [doi:10.24432/C5MG6K](https://doi.org/10.24432/C5MG6K). Changes:
the characters were leaned, widened, turned and bent, and the weights of a network were trained on them.

The stroke fonts of the training are two of the Hershey Fonts. The Hershey Fonts were originally created by Dr. A. V. Hershey while
working at the U. S. National Bureau of Standards. The format of the font data was originally created by James Hurt, Cognition, Inc.,
900 Technology Park Drive, Billerica, MA 01821.

The small pictures in `data/pictures.bin` are derived from [Twemoji](https://github.com/twitter/twemoji) 14.0.2, Copyright 2020
Twitter, Inc and other contributors, whose graphics are under the
[Creative Commons Attribution 4.0 International license](https://creativecommons.org/licenses/by/4.0/). Changes: each graphic got a
grey line, a dark background and a size of 96 × 96 pixels, and a small network approximates it. The picture of the table was drawn
for this demo.

The logos of Ambiq and CES belong to their owners.
