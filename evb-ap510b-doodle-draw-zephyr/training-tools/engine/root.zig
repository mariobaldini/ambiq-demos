//! The network of the doodle guesser: what a drawing is, how it becomes a picture, the layers, the sums in 8 bits, the names
//! and the painter of the pictures. The boards compute the same numbers, so the scores of the tools are the scores of a board.
pub const check = @import("check.zig");
pub const game = @import("game.zig");
pub const ink = @import("ink.zig");
pub const model = @import("model.zig");
pub const network = @import("network.zig");
pub const painter = @import("painter.zig");
pub const picture = @import("picture.zig");
pub const scores = @import("scores.zig");
pub const sketch = @import("sketch.zig");

test {
    _ = check;
    _ = game;
    _ = ink;
    _ = model;
    _ = network;
    _ = painter;
    _ = picture;
    _ = scores;
    _ = sketch;
}
