# Doodle guesser for the Apollo510B EVB

Draw with a finger on the round display kit of the Apollo510 boards. Each time you lift the finger, a neural network on the board names
your drawing. The best guess stands above the drawing, and three bars show the top three. The line at the top shows how long the guess
took. Touch **clear** to start again. The board needs no phone, PC or network.

The network knows 189 names:

- 151 objects of the game "Quick, Draw!", from airplane to wine glass: things that people draw often, and no two that look alike
- the digits 0 to 9 and the letters of the alphabet without o, as capitals or small letters
- the written words `ambiq` and `ces`, and `writing` for every other written word

A letter o and a zero without a line through it are a `circle`, since nobody can tell the three apart. `number 0` is the zero with a
line through it.

[model.zig](app/doodle/model.zig) lists them. A short list is a choice: with the 345 objects of the game the first
guess was right for 82 of 100 test drawings, and with this list it is right for 92.

The board also paints what it guessed. A small colour picture of the guess appears in a free corner of the drawing for each
object, each digit and each letter. For the words `ambiq` and `ces` the logo grows over the whole drawing. The board stores no
image for this. Each of the 188 pictures has a small network of its own, which computes the colour of a pixel from its place.

## Build and flash

The default board is the Apollo510B EVB. The Apollo510 EVB has the same display kit, so add `BOARD=apollo510_evb` for it.
The demo is a [haltk](haltk/README.md) app. haltk is a submodule of this folder and brings the Zig toolchain, the board support and
the tools that flash the board. Fetch it once from the root of this repository:

```sh
git submodule update --init evb-ap510b-doodle-draw-haltk/haltk
```

[Enrol the board](haltk/tools/qualify/ap510/README.md#enrol-a-board) before the first `make flash`. Run from this folder:

```sh
make build
make flash
make monitor
```

The console prints the top three of each guess. The networks leave no room for a Debug program, so every profile of this demo
builds the ReleaseSafe image, and a Debug build stops with a message.

The network is sized for the fastest setting of the processor: `make` builds for the 250 MHz clock, and the sums of the networks use
the vector instructions (Helium). The port switches to 250 MHz only with
[the trim that was measured on the board](haltk/tools/qualify/ap510/README.md#select-the-cpu-clock), and a chip with another trim stops
during startup. `FAST=false` builds for 96 MHz. The installer accepts only a board that runs at 96 MHz, so run `make board-restore`
before the next `make flash`.

| Memory                    | Used     | Holds                                                                            |
| :------------------------ | :------- | :------------------------------------------------------------------------------- |
| MRAM, of 4,000 KB         | 3,158 KB | the program, 2,414 KB of weights and 343 KB of picture networks                  |
| DTCM, of 512 KB           | 381 KB   | the values of the network, the network of one picture, the sketch and the system |
| SSRAM bank 0, of 1,024 KB | 930 KB   | the two frames of the screen                                                     |
| SSRAM bank 1, of 1,024 KB | 389 KB   | the ink, the picture over the drawing and the small picture                      |

On the Apollo510B EVB a guess takes 0.43 s, a small picture about 60 ms and a logo 1.5 s in the self-check
([record](docs/record-2026-12-30-finger.md)). There is no heap. The demo builds for the Apollo510 EVB and has not run on it.

## How it works

| Part                                  | Work                                                                                 |
| :------------------------------------ | :----------------------------------------------------------------------------------- |
| [sketch.zig](app/doodle/sketch.zig)   | keeps the strokes: up to 4096 points in 128 strokes                                  |
| [ink.zig](app/doodle/ink.zig)         | draws the soft ink on a canvas in memory                                             |
| [picture.zig](app/doodle/picture.zig) | turns the strokes into a picture of 64 × 64 pixels, whatever their size and place    |
| [network.zig](app/doodle/network.zig) | runs the network with 8-bit weights in short steps, so new ink never waits long      |
| [kernels.zig](app/vector/kernels.zig) | the sums of the layers, as plain loops that the compiler turns into vector code      |
| [scores.zig](app/doodle/scores.zig)   | picks the top three and their shares                                                 |
| [game.zig](app/doodle/game.zig)       | connects touches, ink and guesses                                                    |
| [painter.zig](app/doodle/painter.zig) | paints one picture from its network, a few rows in each step                         |
| [model.zig](app/doodle/model.zig)     | lists the names and the layers of the network                                        |
| [gallery.zig](app/doodle/gallery.zig) | chooses the picture of a guess and its place, and takes it away when new ink arrives |
| [view.zig](app/doodle/view.zig)       | paints the screen                                                                    |

A drawing holds up to 128 strokes. A touch on a full drawing clears it, as a touch on **clear** does, so the board never ignores
a finger.

All of it runs on the PC too, without a board. [The PC tool](tools/main.zig) uses the same files to test the network and to draw
previews, so both give the same numbers.

### The network that guesses

The network has 17 convolution layers of 3 × 3 with 16 to 256 channels. Six pairs of them add their input to their output, and four
halve the picture. One dense layer follows the mean of the last 256 channels. A guess takes 291 million multiplications with
2,446,992 weights.

The learning drawings come from the game "Quick, Draw!", from scanned handwriting and from characters written with a pen. [The
training tools](../evb-ap510b-doodle-draw-zephyr/training-tools/README.md#where-the-drawings-come-from) turn them into the ink of the
board.

On the 18,900 test drawings, 100 of each name, the first guess is right for 91.6% and the top three contain the name for 97.7%. The
network often confuses the letter l with the digit 1 and the letter i, and the letter q with the digit 9. The test characters are
scanned handwriting. The pen characters of 20 writers and the pen digits of 14 more writers took no part in the learning: of them the
first guess is right for 95.8% of the digits, 93.8% of the capital letters and 94.0% of the small letters, and the top three for
97% or more.

Before the pen characters, the board named a handwritten 1, a capital A and the word AMBIQ from a finger as objects
([record](docs/record-2026-12-30-person.md)), and the first guess was right for 5.5% of these pen digits and 1.1% of these capital
letters. [The record of the change](docs/record-2026-12-30-finger.md) has the numbers. [T-DOODLE-837](todo.md#t-doodle-837) stays
open until a person has written all characters on the panel.

### The networks that paint

A picture network is a few dense layers with 8-bit weights: two hidden layers of 24 units for a small picture and three of 64 units
for a logo. Its inputs are sines and cosines of the place of a pixel. Its outputs are one score for each colour of a small palette, and
the pixel is the mix of the palette by these scores. The board computes the scores for every second pixel and fills in the others. A
small picture is 96 × 96 pixels and takes 1.7 KB. A logo is 392 × 242 pixels and takes 12 KB. All arithmetic is in whole numbers, so
the board, the PC tool and [the trainer](../evb-ap510b-doodle-draw-zephyr/training-tools/paint.py) paint the same bytes.

A picture is an approximation of its source, with soft edges and without the finest details. The small picture appears in the corner
with the least ink. A logo appears only when the network gives its word at least half of the share.

haltk and the app are built without the vector instructions. [The build file](build.zig) builds `app/vector/kernels.zig` as a library of
its own for a processor with them, always optimized, and its functions take a pointer.

## Check the board against the PC

```sh
zig=$(haltk/tools/build/project/zig.sh haltk/config/toolchain.zon)
"$zig" build flash -Dprofile=release -Dself-check=true -Dap510-cpu-high-performance=true
D=app/doodle
"$zig" build doodle -- check --samples $D/samples.bin --weights $D/weights.bin --pack $D/pictures.bin
```

The first image guesses 189 stored drawings at each start, one of each name, and paints every picture. It prints its report on the
console after about two minutes. The second command prints the report of the PC. The digest covers all 35,721 scores, and
each picture is compared with the checksum of the trainer, so equal lines mean equal arithmetic:

```text
189 drawings, first guess right 174, top three right 183, digest 8622c672
pictures 188 of 188 as on the PC
```

## Try a drawing on the PC

`guess` names a drawing that you type: one stroke on each line, as `x,y` points on the drawing area of 392 × 242 pixels. With
`-Dprint-ink=true` the board prints each drawing on its console after the guess, and `guess --console` guesses every drawing of a
captured console again. So a drawing that the board named wrong becomes a test for the next weights.

```sh
"$zig" build flash -Dprofile=release -Dprint-ink=true -Dap510-cpu-high-performance=true
D=app/doodle
"$zig" build doodle -- guess --strokes seven.txt --weights $D/weights.bin
"$zig" build doodle -- guess --console console.txt --weights $D/weights.bin
```


## Train it again

The files `weights.bin`, `samples.bin` and `pictures.bin` in `app/doodle/` are complete, so the demo builds without a training. The
[training tools](../evb-ap510b-doodle-draw-zephyr/training-tools/README.md) are in the folder of the Zephyr variant. They made these files.

The PC tool also builds the fonts from [the strokes of each letter](tools/letters.zig), and it paints the screen after the guess of a
stored drawing:

```sh
"$zig" build doodle -- letters --out app/doodle/letters.bin
"$zig" build doodle -- preview --samples app/doodle/samples.bin --weights app/doodle/weights.bin --pack app/doodle/pictures.bin \
    --object cat --out temp/cat.ppm
```

`"$zig" build test` runs the tests of the network, the app and the PC tool with the board's host suites.

## Credit

The weights and the stored drawings in `app/doodle/samples.bin` are made from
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

The stroke fonts are two of the Hershey Fonts. The Hershey Fonts were originally created by Dr. A. V. Hershey while working at the
U. S. National Bureau of Standards. The format of the font data that the tool reads was originally created by James Hurt,
Cognition, Inc., 900 Technology Park Drive, Billerica, MA 01821.

The small pictures in `app/doodle/pictures.bin` are derived from [Twemoji](https://github.com/twitter/twemoji) 14.0.2, Copyright 2020
Twitter, Inc and other contributors, whose graphics are under the
[Creative Commons Attribution 4.0 International license](https://creativecommons.org/licenses/by/4.0/). Changes: each graphic got a
grey line, a dark background and a size of 96 × 96 pixels, and a small network approximates it.

The logos of Ambiq and CES belong to their owners.
