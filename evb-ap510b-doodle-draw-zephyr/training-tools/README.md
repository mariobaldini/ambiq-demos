# Tools of the doodle guesser

These tools train the networks of the doodle guesser: one network that names a drawing, and 190 small ones that paint the picture of
a guess. A person who only builds or flashes a demo does not need them, because each demo keeps its trained files.

The two demos use only the trained files: [doodle-draw on Zephyr](../README.md) and
[doodle-draw on haltk](../../evb-ap510b-doodle-draw-haltk/README.md). The tools use no other file of a demo, so this folder also works
alone. The demo on Zephyr stays in C: its build takes nothing from this folder.

| Part                         | Work                                                                       |
| :--------------------------- | :------------------------------------------------------------------------- |
| [engine/](engine)            | the network as the board runs it: strokes, picture, layers, names, painter |
| [src/main.zig](src/main.zig) | the program `doodle`: downloads, drawings, 8-bit weights, scores           |
| [train.py](train.py)         | trains the network that names a drawing                                    |
| [paint.py](paint.py)         | trains the networks that paint, and packs them                             |

The trainer, the program and the board use the same picture of a drawing and the same whole-number arithmetic, so all give the same
scores.

## Build

The tools need Zig 0.18.0-dev.1385: unpack `https://ziglang.org/builds/zig-x86_64-linux-0.18.0-dev.1385+f20d3fbca.tar.xz` and set `zig`
to the program in it. The two trainers need Python 3 with PyTorch. Run all commands from this folder:

```sh
mkdir -p temp
"$zig" build        # zig-out/bin/doodle
"$zig" build test
"$zig" build doodle -- names
```

`doodle` without a command prints its commands and options.

## Where the drawings come from

The objects come from drawings that people made for the game ["Quick, Draw!"](https://quickdraw.withgoogle.com/data). The digits and
the letters come from two kinds of sources, about half of the learning drawings from each:

- scanned handwriting of [EMNIST](https://www.nist.gov/itl/products-and-services/emnist-dataset), which the tool traces into strokes
- characters that people wrote with a pen on a tablet, [UJI Pen Characters](https://doi.org/10.24432/C5FG8S) and
  [pen digits](https://doi.org/10.24432/C5MG6K), and the characters of two stroke fonts. The tool leans, widens, turns and bends
  each of them a little, so no two learning drawings are equal.

`number 0` holds only zeros with exactly one line. A letter i or l that is one bare bar stays out of its file, since the bar is the
number 1. The game has no heart and no standing person, so the tool makes the hearts and half of the stick figures. The other half are
the people of the game's name `yoga` that stand upright. Loops with two or three lines join the wheels.

The tool draws each character as the board draws ink. It writes words with these characters: the two words that the network knows
by name, and random words for `writing`. The line of a learning word climbs, falls and wanders, as the line of a finger does.

## Train it again

The drawings are not in this repository. `fetch` downloads the 152 files of the game, 2.5 GB in all, and checks them against
[the list](src/drawings.zon). `characters` makes the 42 files of the digits, the letters, the circles, the
figures and the words from two folders, and it checks the SHA-256 of each file:

- `--emnist`: the four ByClass files of EMNIST. Download `https://biometrics.nist.gov/cs_links/EMNIST/gzip.zip` and unpack them.
- `--pens`: `ujipenchars2.txt` from `https://archive.ics.uci.edu/static/public/177/uji+pen+characters+version+2.zip`,
  `pendigits-orig.tra` and `pendigits-orig.tes` from
  `https://archive.ics.uci.edu/static/public/81/pen+based+recognition+of+handwritten+digits.zip` (run `uncompress` on the two `.Z`
  files), and `futural.jhf` and `cursive.jhf` from the folder `hershey-fonts` of `https://github.com/kamalmostafa/hershey-fonts`.

`pens` scores the weights on the pen characters of the writers that the learning never saw.

The training runs on a graphics card with [train.py](train.py), which needs Python 3 with PyTorch. The two Python files of this folder
are the trainers, because a graphics card trains a network of this size in about half a day. `train.py` gets its pictures from the
`doodle` program, so the network learns from the pictures that the board makes.

```sh
"$zig" build doodle -- fetch --data temp/drawings
"$zig" build doodle -- characters --emnist temp/emnist --pens temp/pens --data temp/drawings
"$zig" build
python3 -I train.py --tool zig-out/bin/doodle --data temp/drawings --out temp/model.f32 \
    --layers "c16 d48 r2 d96 r2 d192 r3 d256 f191" --each 100000 --epochs 14 --shake 0.03 --quick 0.5 --stretch 0.2
"$zig" build doodle -- quantize --data temp/drawings --model temp/model.f32 --out temp/weights.bin
"$zig" build doodle -- test --data temp/drawings --weights temp/weights.bin
"$zig" build doodle -- pens --pens temp/pens --weights temp/weights.bin
"$zig" build doodle -- samples --data temp/drawings --out temp/samples.bin
"$zig" build doodle -- tour --data temp/drawings --weights temp/weights.bin --out temp/tour.bin
```

`train.py` writes the weights as numbers with a fraction, and `quantize` makes the 8-bit weights of the board from them. It refuses a
model whose layers differ from `engine/model.zig`, and it names the `--layers` words of `model.zig`. The first 100 drawings of each file are
test drawings, and the next 300 choose the settings. The training uses neither.

Three options make the learning drawings look like those of a quick finger on a small screen. `--shake` bends the lines and moves each
stroke a little. `--quick` cuts corners and leaves out small lines of the objects. `--stretch` makes a drawing wider or taller.

`train.py` also writes the names of the model to `model.f32.names`. With `--start old.f32 --rate 0.01 --epochs 3 --each 30000` it
goes on from a trained model instead of from random weights, also when the names changed: each name that the old model knows keeps
its scores. The first weights of the 189 names were made that way in half an hour, from the model of the 384 names. A higher rate
than 0.01 destroys the old model.

The weights in `data/` come from the `train.py` command above. It took seven hours on one graphics card.
[The record](../docs/record-2026-12-31-network.md) compares them with a training on rougher drawings and with the network before.

[Give the new files to the demo](#give-the-files-to-a-demo) when the scores are better.

To change the layers, edit `spec` in [model.zig](engine/model.zig). To change the names, edit the labels there and run `fetch`,
`characters`, `record`, the training, `quantize`, `samples` and `tour`. `record` writes the list `src/drawings.zon`.

## Give the files to a demo

A new training changes `weights.bin` and `tour.bin`, the clearest test drawing of each name for the demo of the Zephyr app. New names
also change `samples.bin` and `pictures.bin`. Copy the changed files:

```sh
cp temp/weights.bin temp/samples.bin temp/tour.bin ../data/
"$zig" build doodle -- check --samples ../data/samples.bin --weights ../data/weights.bin --pack ../data/pictures.bin
```

The last command prints the two lines that a board must print in its self-check. The Zephyr demo keeps them in `data/check.txt`.

`engine/` has the network a third time, beside the C code of the Zephyr demo and the Zig code of the haltk demo. A change of the
picture of a drawing goes into all three. The names and the layers are those of the Zephyr demo. The haltk demo still has the network
before this one, with 189 names. Give it the new files only together with their names and layers
([T-DOODLE-824](../../evb-ap510b-doodle-draw-haltk/todo.md#t-doodle-824)).

## Paint the pictures again

[pictures.tsv](pictures.tsv) names the Twemoji file of each small picture. The targets were made with ImageMagick
from the SVG files of Twemoji 14.0.2: the emoji at 344 pixels in a tile of 384 pixels, a grey line of `#8294a6` around it, the paper
colour `#17212e` behind it, and the tile scaled to 96 pixels. The line keeps dark parts visible on the dark paper. Twemoji has no
table, so [table.svg](table.svg) is a drawing of these demos. The two logos were trained from pictures of 392 × 242 pixels on
white, which are not in this repository.

[paint.py](paint.py) trains one network for each target and packs them. Its head describes the arithmetic and the
file format.

```sh
python3 -I paint.py --target cat.ppm --palette-from cat-384.ppm --background 17212e --hidden 24,24 --freqs 5 \
    --colors 8 --factor 2 --steps 16000 --out cat.npz
python3 -I paint.py --target logo.ppm --background ffffff --hidden 64,64,64 --freqs 7 --colors 8 --factor 2 \
    --steps 8000 --out logo.npz
python3 -I paint.py --pack temp/pictures.bin --list list.tsv
python3 -I paint.py --check temp/pictures.bin
```

Each line of `list.tsv` is a label of `model.zig`, a tab and the network file. A picture of 96 × 96 pixels appears in a corner, and a
picture of the size of the drawing appears over it. The board refuses other sizes.

## Credit

The sources of the drawings and the pictures, their licences and the changes are in
[the credits of the demo](../README.md#credit).
