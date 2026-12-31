# Record of 2026-12-31: the larger network of 191 names

Board, tools and workspace as in [the record of the C app](record-2026-12-30-c.md).

## Three networks

A finger on the small panel draws with less detail than the drawings of "Quick, Draw!". So two new networks learned from drawings that
the trainer made rougher, and both are larger than the one before: they have a third pair of layers with 192 channels and 3,111,056
weights in place of 2,446,992. Both had 14 passes over 100,000 drawings of each name, about seven hours on one graphics card.

| Network | Names | Learned from                                                   |
| :------ | ----: | :------------------------------------------------------------- |
| before  |   189 | the drawings as they are, turned and stretched a little        |
| mild    |   191 | slightly rough drawings: `--shake 0.03 --quick 0.5 --stretch 0.2` |
| strong  |   191 | very rough drawings: `--shake 0.04 --quick 1 --stretch 0.2`    |

First guess right with the 8-bit weights, in percent:

| Drawings                                                                    | before |  mild | strong |
| :-------------------------------------------------------------------------- | -----: | ----: | -----: |
| test drawings, the 189 common names                                         |  92.03 | 91.90 |  91.56 |
| the same, made rough: bent lines, cut corners, lost lines                   |  84.95 | 88.62 |  89.48 |
| the same, 90 pixels large with a trembling line                             |  68.56 | 73.21 |  74.04 |
| a person's 32 drawings on the panel, each turned and stretched in 40 ways   |  89.61 | 94.38 |  92.27 |
| pen digits of writers that the learning never saw                           |   95.8 |  96.4 |   96.5 |
| pen capital letters of such writers                                         |   93.8 |  92.3 |   92.6 |
| pen small letters of such writers                                           |   94.0 |  92.9 |   93.7 |

`mild` is installed. It is the best one on the only strokes of a real finger, it loses 0.1 points on the plain drawings, and it gains
almost four points on the rough ones. The person's drawings come from one hand, so more people at the panel may change this order. The
pen letters lost one point.

What changed for the person's 37 drawings: the two loops with a cross are a `wheel` now and were `number 0`. An `A` whose lowest line
closes the shape is a `triangle` now.

## A weak guess

The screen says `not sure` when the best guess has less than 40% of the whole. Measured with the installed network on 19,100 plain and
9,550 rough test drawings, and on 6,600 drawings of 165 things that are not among the 191 names:

| Limit | right guesses hidden, plain | rough | wrong guesses hidden, plain | rough | unknown things hidden |
| ----: | --------------------------: | ----: | --------------------------: | ----: | --------------------: |
|   20% |                        0.2% |  0.2% |                       10.1% | 10.3% |                 11.4% |
|   30% |                        0.5% |  0.8% |                       17.6% | 18.6% |                 24.0% |
|   40% |                        1.2% |  2.0% |                       29.5% | 32.1% |                 36.1% |
|   50% |                        2.5% |  3.8% |                       43.8% | 48.0% |                 46.8% |

Between 40% and 50% the limit hides as many right guesses as wrong ones. Most things without a name still get a wrong name.

## The board

The self-check of the image `app check ink screen` printed the two lines of `make check`:

```text
doodle: check 191 drawings, first guess right 177, top three right 185, digest dba0d020
doodle: 443415 us for each drawing, 85257 ms for all
doodle: pictures 190 of 190 as on the PC, 1376 ms for the slowest
doodle: main left 29152 of 32768 bytes of its stack unused
doodle: ready, 191 names, 190 pictures
```

A guess takes about 0.45 s, against 0.40 s with the smaller network. The scripted finger then drew the files of `data/fingers`. The
printed screen of the scribble has the title `not sure`, the three bars and no picture:

```text
doodle: triangle, tent, mountain in 447 ms
doodle: house, church, horse in 447 ms
doodle: number 7, letter q, carrot in 447 ms
doodle: mouse, frog, cloud in 449 ms
doodle: not sure
doodle: ambiq, castle, sheep in 447 ms
```

The same finger ended the demo in each way, and the demo started again after the minute of rest:

```text
doodle: demo starts, 448 ms for a guess on average
doodle: demo stopped
doodle: no touch for 60 s
doodle: demo starts, 448 ms for a guess on average
doodle: snake, snail, mouse in 449 ms
doodle: demo stopped
doodle: diamond, number 1, pizza in 449 ms
```

The first stop was a tap, and it left an empty canvas. The second was a stroke, and the board guessed that stroke. In the image with
the self-check the demo first started at once, because the check takes longer than a minute. The minute now begins when the board is ready.

The program with this network takes 4,008,380 of the 4,128,768 bytes, so 120,388 stay free.

### A whole round

The image `app ink` started its demo by itself after a minute of rest, and nobody touched it for more than half an hour. The console was
recorded in pieces of 580 seconds. All 191 drawings of `data/tour.bin` got the three names of `make check`, in the order of the file, and
the first drawing followed the last. No guess was weak, each took 447 to 452 ms, and the board started once. A round takes about 17 minutes.

## Files

| File                | Bytes     | SHA-256                                                            |
| :------------------ | --------: | :----------------------------------------------------------------- |
| `data/weights.bin`  | 3,140,711 | `7e67694694d25112f171498f254289163953288cf6ead1ffb6004ea62b8bf992` |
| `data/samples.bin`  |    15,810 | `35dbff548a62c9f03ef085f00733b818d3d98b5e9e7bd3138563039fd3123b9e` |
| `data/tour.bin`     |    16,796 | `53b951f216b45f7bb95dbd5e81693e2798a83200661d7130d8f0220ce55776c3` |
| `data/pictures.bin` |   355,684 | `246da2a99953ebef1e4afc32549c955c0ea9568d0342a2f9b5c86ec5c4fea339` |
| `app ink screen`    | 4,010,588 | `588405aebeeca52564e986e77ab2107a38b9267339158bd13d4c8acd2273a303` |
| `app ink`           | 4,008,380 | `d802ee70c189ebbe6b35b04f4dab996fac00bfc01c102b0bbdb449c5f192c819` |
