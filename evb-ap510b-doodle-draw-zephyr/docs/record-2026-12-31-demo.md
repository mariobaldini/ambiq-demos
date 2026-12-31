# Record of 2026-12-31: the demo of the held button

Board, tools and workspace as in [the record of the C app](record-2026-12-30-c.md). The network and its weights did not change.

## The drawings

The self-check drawings of `data/samples.bin` are no good for a demo: drawn by the finger of the demo, 19 of the 189 get a wrong name.
`data/tour.bin` holds for each name the test drawing whose score is farthest above every other name. On the PC the demo gives all 189
drawings their own names (`make check`). The finger takes 1.8 s for a drawing on average, and a round takes about 16 minutes.

## The board

The scripted finger of the image `app ink screen` drew its four drawings, held the button for 3.5 s, touched the drawing area during
the demo, pressed the button for a moment and held it again:

```text
doodle: demo starts, 401 ms for a guess on average
doodle: snail, sea turtle, whale in 402 ms
doodle: its picture is complete after 468 ms
doodle: demo stopped
doodle: cleared
doodle: demo starts, 401 ms for a guess on average
```

The printed screens show the facts about the networks, the second drawing without a mark of the touch, and an empty canvas after the
stop. In the round that followed, the first 36 drawings got the three names of the PC in 401 to 403 ms. Then the
console shows a press of `clear` that no script made, and the demo ended.

## Files

| File                       |     Bytes | SHA-256                                                            |
| :------------------------- | --------: | :----------------------------------------------------------------- |
| `data/tour.bin`            |    18,050 | `ef5f10ae0953a79f41f28401fb19cd93438ff8a464ebf225070189c46cbafef2` |
| `app ink screen`           | 3,335,248 | `dfdb9b2f90cba8a703740368ccfeb378e626eb8d74a30ec02abab6f550c5b45d` |
| `app ink`                  | 3,333,120 | `bbef9948cc174dd931d3b452b961b27c0c8e6adeb8f41d3da61af94dcd14a14f` |

## Later that night

The rule of the zero joined the app: with two long lines or more a drawing is never `number 0`. The tests on the PC cover it. The new
image `app ink` has 3,335,040 bytes, SHA-256 `f81bc4a3a956228dd7aa1f663c36876d8e1738aa6dd7a47d7bc90a3573e4f9ae`. It started on the
board and printed `doodle: ready, 189 names, 188 pictures`. Nobody has drawn a crossed loop on it yet.

## Limits

- The board did not finish a whole round that night. It did with the next network ([record](record-2026-12-31-network.md#a-whole-round)).
- The drawings are the clearest ones, so the demo shows what the network can do and not how often it is right.
