# Record of 2026-12-30: a short list of names and characters from a pen

A person at the panel had drawn a 1, a capital A and the word AMBIQ, and the board had named a floor lamp, a triangle and an animal
migration ([record](record-2026-12-30-person.md)). The person then asked for fewer names that score better, and for a network for the
drawings of many different fingers. This record has the cause, the change and the numbers.

## The cause

The network had learned the digits and the letters from scanned handwriting alone (EMNIST ByClass, traced into strokes). Such a
character has round loops where a finger draws corners, and its 1 is almost always a bare line. The proof is on the PC, with the
weights that the board had (`35f7e937…`, 384 names):

| Drawings that the learning never saw                           | First guess right | Top three right   |
| :------------------------------------------------------------- | :---------------- | :---------------- |
| 36 clean block characters, drawn as a finger would             | 1 of 36           | 2 of 36           |
| 3,898 pen digits of 14 writers (pen digits, test part)         | 214 (5.5%)        | 432 (11.1%)       |
| 1,040 pen capitals of 20 writers (UJI Pen Characters, `tst`)   | 11 (1.1%)         | 40 (3.8%)         |
| 1,040 pen small letters of the same 20 writers                 | 28 (2.7%)         | 55 (5.3%)         |

A clean 1 with a flag and a foot was `floor lamp` with 82.7%, and a clean capital A was `eiffel tower` with 89.6%. The picture of
64 × 64 pixels that the network gets was not the cause: the same code makes it for the learning and for the board.

## The change

- **Names:** 193 in place of 384. 154 objects that people draw often, and no two that look alike: mug and coffee cup left for cup,
  van, pickup truck and school bus for truck and bus, violin and cello for guitar, and so on. The 36 characters, `ambiq`, `ces` and
  `writing` stay. The picture pack has the 188 pictures of these names.
- **Pen characters:** `tools/pens.zig` reads UJI Pen Characters (Version 2), the pen digits and two Hershey stroke fonts, and it
  leans, widens, turns and bends each character. `characters --pens` gives every character about as many pen drawings as scanned ones:
  1,015,700 beside 814,255. Only the writers of the learning parts take part, so the other writers stay a test.
- **Words:** the learning words take these characters too, and their line climbs, falls and wanders. The words of the test keep a
  calm line and have random numbers of their own, so a later change of the learning leaves them as they are.
- **Tools:** `guess --strokes` names a typed drawing, `pens` scores the held writers, `-Dprint-ink=true` lets the board print each
  drawing, and `guess --console` guesses a captured console again. `train.py --start` goes on from a stored model.
- **App:** a picture is painted in pieces of 40 ms instead of 8 ms, so the screen is updated a fifth as often while a logo grows.

## Controls

| Control                                                                                  | Result                                    |
| :--------------------------------------------------------------------------------------- | :---------------------------------------- |
| First 400 records (test and settings) of the 36 character files and of `writing`         | equal to the files of before              |
| First 400 records of `ambiq` and `ces`                                                   | new, by design: their own random numbers  |
| `paint.py --pack` with the old list of 282 pictures                                      | the old pack, SHA-256 `0625306c…`         |
| `train.py --start` with the old model, the old names and the old data, before any step   | 81.58% and 93.42%, as its training ended  |
| `train.py --start` with a rate of 0.1 and of 0.03                                        | loss `nan`: the rate must be 0.01 or less |

## The numbers

The weights on the board went on from the model of the 384 names for three passes of 30,000 drawings of each name, at a rate of
0.01, in 29 minutes on one graphics card.

| Weights                                  | Test drawings: first guess, top three | Pen digits     | Pen capitals   | Pen small letters |
| :--------------------------------------- | :------------------------------------ | :------------- | :------------- | :---------------- |
| before, 384 names (`35f7e937…`)          | 81.59%, 93.40% of 38,400              | 5.5%, 11.1%    | 1.1%, 3.8%     | 2.7%, 5.3%        |
| before, counted for the 193 names only   | 91.00%, 97.35% of 57,900 (settings)   | —              | —              | —                 |
| after one minute of learning             | 90.45%, 97.41% of 19,300              | 63.7%, 86.7%   | 84.0%, 92.3%   | 83.4%, 91.3%      |
| now on the board (`298d492a…`)           | 90.94%, 97.60% of 19,300              | 89.8%, 97.6%   | 92.5%, 97.2%   | 92.4%, 97.5%      |

The second row is the old model without the scores of the removed names, on the drawings that choose the settings, before any
learning. It shows that the short list alone gives nine points. The test characters are scanned handwriting, so the test alone
does not show the gain of the pen characters.

With the weights on the board, 35 of the 36 clean block characters are right as first guess and all 36 within the top three (the 0
is `letter o` first). The 1 with a flag and a foot is `number 1`. Four layouts of AMBIQ and two of CES are `ambiq` and `ces`. A bare
upright line is `letter i`, `letter l`, `number 1`, in this order.

The names with the fewest right first guesses on the test: letter l 25% (64% number 1), letter i 40% (55% number 1), letter o 46%
(53% number 0), number 0 65%, dog 66%, letter g 69%, letter q 69%, bird 74%, moon 75%.

## On the board

Apollo510B EVB Rev 2.0, 250 MHz, ReleaseSafe. The self-check image:

```text
[info] doodle: check 193 drawings, first guess right 179, top three right 189, digest 7f7ac3bb
[info] doodle: 431492 us for each drawing
[info] doodle: pictures 188 of 188 as on the PC, 13830 ms for all, 1541 ms for the slowest
[info] doodle: main used 4936 of 16384 bytes of stack
[info] doodle: ready, 193 objects, 188 pictures
```

The PC prints `193 drawings, first guess right 179, top three right 189, digest 7f7ac3bb` and `pictures 188 of 188 as on the PC`
for the same files. The image without options uses 3,234,564 of 4,096,000 bytes of MRAM and 389,784 of 524,288 bytes of DTCM.

| File                                         | SHA-256                                                            |
| :------------------------------------------- | :----------------------------------------------------------------- |
| `app/doodle/weights.bin`                     | `298d492aa83d1931f30d8f402ebf9458bc26d1cc0bbce599a788b4d784bcd542` |
| `app/doodle/samples.bin`                     | `5dabad98e2db8ddd5b6a1b21b7c75349c0393ac51cfdd5de2e1ac61cb83e8a5c` |
| `app/doodle/pictures.bin`                    | `f49cf14374e62e53a8a7426f09e246f6dd6ba8eab1bd20b10bb2db3fba594d9a` |
| self-check image `product.bin`               | `07c710f56babb77ba680ef48ec2287739025e4811730f3b5644009dbfd57ae6a` |
| image with `-Dprint-ink=true`, on the board  | `f083977aee1f4eb04357c9e15731bf9542de6f72394e07d5f880225cac21ad72` |

One install of the last image stopped with `NotLP96` after its data was written and compared: the probe's reset timed out, so the
app ran and switched the clock before the installer looked. The same install passed when it was repeated after a restore.

## Later that day: a circle, a zero with a line, and a table

The person decided three things: a letter o and a zero without a line are a `circle`, and `number 0` is the zero with a line through
it; the three objects without a picture leave the list (the Eiffel Tower, hot air balloon, lighthouse); and the table keeps its name
and gets a picture that was drawn for this demo ([table.svg](../../evb-ap510b-doodle-draw-zephyr/training-tools/table.svg)).

- **Names:** 189. 151 objects, the 10 digits, 25 letters without o, `ambiq`, `ces` and `writing`.
- **Circle:** `characters` writes the scanned and the pen forms of the letter o and of the plain zero into the file
  `circle written`, and the learning counts them as `circle` beside the circles of the game. The zero of the learning has a line.
- **Pictures:** 188, one for every name but `writing`. The pack has 351,440 bytes.
- **Weights:** the model went on for three passes of 30,000 drawings of each name on one graphics card.

| Weights                         | Test drawings: first guess, top three | Pen digits   | Pen capitals | Pen small letters |
| :------------------------------ | :------------------------------------ | :----------- | :----------- | :---------------- |
| 193 names (`298d492a…`)         | 90.94%, 97.60% of 19,300              | 89.8%, 97.6% | 92.5%, 97.2% | 92.4%, 97.5%      |
| 189 names (`fa311c8d…`)         | 91.42%, 97.65% of 18,900              | 94.8%, 98.8% | 93.5%, 97.2% | 93.4%, 98.4%      |

The names with the fewest right first guesses on the test are now the letter l with 29%, the letter i with 37% and the dog with 66%.
A zero with a line from the PC tool is `number 0` with 87%. An upright bar is `number 1` with 31%, `letter i` with 25% and `letter l`
with 22%.

The self-check image on the Apollo510B EVB printed all five lines, and the image for a person printed the last one:

```text
[info] doodle: check 189 drawings, first guess right 175, top three right 185, digest ccfe0716
[info] doodle: 431285 us for each drawing
[info] doodle: pictures 188 of 188 as on the PC, 13832 ms for all, 1541 ms for the slowest
[info] doodle: main used 4920 of 16384 bytes of stack
[info] doodle: ready, 189 objects, 188 pictures
```

The PC prints `189 drawings, first guess right 175, top three right 185, digest ccfe0716` and `pictures 188 of 188 as on the PC` for
the same files.

| File                                         | SHA-256                                                            |
| :------------------------------------------- | :----------------------------------------------------------------- |
| `app/doodle/weights.bin`                     | `fa311c8d3a3ec7180d9def215326365b6e0e60544120949851a3f3b8f3a9bc85` |
| `app/doodle/samples.bin`                     | `0c12548e00826f47172f3ed7d8b12a14b5e30b8883cb43fdc55450aa2ea0e155` |
| `app/doodle/pictures.bin`                    | `d3dec552c270b01f6356fca95cbdf456ef92c1a4d2c35f382d1faa01f74cdfb4` |
| self-check image `product.bin`               | `6e5c6bff4cd60ce356ea5dff74edfd094adee4ea1edd7cf3d2540d4e532372e5` |
| image with `-Dprint-ink=true`                | `33c31f13d3e64e6515dc21c3f5b53b47fa9130d939ef48c1eacd8faae99a2632` |

The first two installs of these images wrote and compared their data, and their console stayed empty. The board had run an image
of another system before. After a power cycle of the board's USB port both installs printed the lines above.

## Later that night: the weights of the long training

The weights above went on from the model of the 384 names for three passes. A training of the 189 names from random weights ran
beside them: 12 passes of 100,000 drawings of each name, 28 minutes for a pass on one graphics card, 5.6 hours in all. Its weights
stay, because they name more of the test drawings and more of the pen characters:

| Weights                                    | Test drawings: first guess, top three | Pen digits   | Pen capitals | Pen small letters |
| :----------------------------------------- | :------------------------------------ | :----------- | :----------- | :---------------- |
| 3 passes after the old model (`fa311c8d…`) | 91.42%, 97.65% of 18,900              | 94.8%, 98.8% | 93.5%, 97.2% | 93.4%, 98.4%      |
| 12 passes from random, now (`604a7448…`)   | 91.63%, 97.72% of 18,900              | 95.8%, 99.0% | 93.8%, 97.3% | 94.0%, 98.0%      |

- **Test drawings:** 17,318 right first guesses against 17,278, and 18,470 within the top three against 18,455.
- **Pen characters of writers that the learning never saw:** 40 more of the 3,898 digits, 4 more of the 1,040 capitals and 7 more
  of the 1,040 small letters are right as first guess. The top three of the small letters lose 4 drawings.
- **Checking drawings before the 8 bits:** 91.42% and 97.37%, against 91.14% and 97.35%.
- **Clean block characters and words from the PC tool:** both weights name the 36 characters, the 1 with a foot, the crossed zero,
  four layouts of AMBIQ and two of CES the same and right. The 0 and the O are `circle`.
- **Stored drawings, one of each name:** 174 and 183 of 189, against 175 and 185. These are one and two fewer.
- **Fewest right first guesses on the test:** letter l 29%, letter i 39%, letter q 67%, dog 69%, letter g 73%.
- **An upright bar of 160 pixels:** `number 1` with 34.5%, `letter i` with 26.8%, `letter l` with 23.6%.

A console capture of a person's characters does not exist yet, so the new weights were not compared on one.

The self-check image on the Apollo510B EVB printed all five lines, and the image for a person printed the last one:

```text
[info] doodle: check 189 drawings, first guess right 174, top three right 183, digest 8622c672
[info] doodle: 431089 us for each drawing
[info] doodle: pictures 188 of 188 as on the PC, 13827 ms for all, 1540 ms for the slowest
[info] doodle: main used 4920 of 16384 bytes of stack
[info] doodle: ready, 189 objects, 188 pictures
```

The PC prints `189 drawings, first guess right 174, top three right 183, digest 8622c672` and `pictures 188 of 188 as on the PC` for
the same files.

| File                                         | SHA-256                                                            |
| :------------------------------------------- | :----------------------------------------------------------------- |
| `app/doodle/weights.bin`                     | `604a74482946085bb536539e266d760ad3a179b7daa380597d5031b9d0ff4513` |
| self-check image `product.bin`               | `c086ea26315b64b05b109d5523665200133938d434ee5c932f8ec035fe03e129` |
| image with `-Dprint-ink=true`                | `f1b979c4828877568733313493cf2fadb0210d1757f31b679c8db2c3b0315b80` |

The stored drawings and the pictures did not change. The board had run an image of another system again, and the console of the
first two installs stayed empty again. A power cycle of the board's USB port before the restore of the bench image did not help,
and one after it did.

## Limits

- No person has drawn on the panel with these weights. The times of a logo and of a small picture in the app are not measured.
- A character that looks like another one stays a guess between the two: l, i and 1, q and 9, z and 2.
- The stroke fonts give one form of each character. A form that neither the pen writers nor the scans have stays unknown.

## Commands

```sh
zig=$(haltk/tools/build/project/zig.sh haltk/config/toolchain.zon)
"$zig" build test
"$zig" build doodle -- characters --emnist temp/emnist --pens temp/pens --data temp/drawings
python3 -I tools/train.py --tool temp/doodle/bin/doodle --data temp/drawings --out temp/doodle/model.f32 \
    --layers "c16 d48 r2 d96 r2 d192 r2 d256 f193" --each 30000 --epochs 3 --start old.f32 --rate 0.01
python3 -I tools/train.py --tool temp/doodle/bin/doodle --data temp/drawings --out temp/doodle/model.f32 \
    --layers "c16 d48 r2 d96 r2 d192 r2 d256 f189" --each 100000 --epochs 12
"$zig" build doodle -- quantize --data temp/drawings --model temp/doodle/model.f32 --out app/doodle/weights.bin
"$zig" build doodle -- test --data temp/drawings --weights app/doodle/weights.bin
"$zig" build doodle -- pens --pens temp/pens --weights app/doodle/weights.bin
"$zig" build doodle -- check --samples app/doodle/samples.bin --weights app/doodle/weights.bin --pack app/doodle/pictures.bin
```
