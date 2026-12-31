const std = @import("std");
const ink = @import("ink.zig");
const network = @import("network.zig");
const picture = @import("picture.zig");
const scores = @import("scores.zig");
const sketch = @import("sketch.zig");

/// The canvas has its first corner at `x` and `y` of the screen. A touch inside `clear`, in pixels of the screen, removes the drawing.
pub const Layout = struct { x: i16, y: i16, look: ink.Look, clear: ink.Area };

pub const Change = union(enum) {
    none,
    /// The pixels of the screen whose ink can differ.
    ink: ink.Area,
    cleared,
};

fn inside(area: ink.Area, point: picture.Point) bool {
    return point.x >= area.x and point.y >= area.y and point.x < area.x + area.width and point.y < area.y + area.height;
}

pub fn Game(comptime Net: type, comptime layout: Layout) type {
    return struct {
        const Self = @This();
        pub const Canvas = ink.Canvas(layout.look);
        const paper: ink.Area = .{ .x = layout.x, .y = layout.y, .width = layout.look.width, .height = layout.look.height };

        /// The ink is large and seldom read, and the buffers of the network must be fast. The app gives each its own memory.
        canvas: *Canvas,
        buffers: *Net.Buffers,
        sketch: sketch.Sketch(4096, 128) = .{},
        guesses: ?[3]scores.Guess = null,
        /// The finger that cleared the screen does nothing more until it is lifted.
        finger: enum { up, down, spent } = .up,
        work: enum { none, waiting, picture, network } = .none,
        run: Net.Run = .{},
        scratch: picture.Scratch = undefined,
        seen: picture.Picture = undefined,
        raw: [Net.outputs]i32 = undefined,

        pub fn reset(self: *Self) void {
            self.canvas.clear();
            self.sketch.clear();
            self.guesses = null;
            self.work = .none;
        }

        /// Takes the position of the finger on the screen, or null once it is lifted.
        pub fn touch(self: *Self, finger: ?picture.Point) Change {
            const point = finger orelse {
                self.finger = .up;
                self.sketch.lift();
                if (self.work == .waiting) self.work = .picture;
                return .none;
            };
            if (self.finger == .spent) return .none;
            const first = self.finger == .up;
            self.finger = .down;
            if (!inside(paper, point)) {
                self.sketch.lift();
                if (!first or !inside(layout.clear, point)) return .none;
                self.reset();
                self.finger = .spent;
                return .cleared;
            }
            // A full drawing would ignore the finger from here on, so the touch starts over like a touch on clear.
            if (first and self.sketch.full()) {
                self.reset();
                self.finger = .spent;
                return .cleared;
            }
            const local: picture.Point = .{ .x = point.x - layout.x, .y = point.y - layout.y };
            const from = if (self.sketch.open) self.sketch.points[self.sketch.count - 1] else local;
            if (!self.sketch.add(local)) return .none;
            self.work = .waiting;
            var area = self.canvas.stroke(from, local);
            area.x += paper.x;
            area.y += paper.y;
            return .{ .ink = area };
        }

        /// True while `step` has work to do.
        pub fn guessing(self: *const Self) bool {
            return self.work == .picture or self.work == .network;
        }

        /// Does one bounded piece of the work. It returns true when `guesses` is new.
        pub fn step(self: *Self, weights: *const Net.Weights) bool {
            switch (self.work) {
                .none, .waiting => return false,
                .picture => {
                    picture.render(self.sketch.drawing(), &self.scratch, &self.seen);
                    self.run = .{};
                    self.work = .network;
                    return false;
                },
                .network => {
                    if (!Net.step(&self.run, weights, &self.seen, self.buffers, &self.raw)) return false;
                    self.guesses = scores.rank(&self.raw);
                    self.work = .none;
                    return true;
                },
            }
        }
    };
}

const Tiny = network.Network(.{ .side = picture.side, .layers = &(network.down(2) ++ [_]network.Layer{ .mean, .{ .dense = 4 } }) });
const Test = Game(Tiny, .{
    .x = 20,
    .y = 30,
    .look = .{ .width = 100, .height = 80, .brush = 2, .corner = 0, .around = 0, .paper = 0, .ink = 0xffffff },
    .clear = .{ .x = 40, .y = 120, .width = 60, .height = 20 },
});

fn tiny_weights() !Tiny.Weights {
    var weights: Tiny.Weights = undefined;
    var prng = std.Random.DefaultPrng.init(4);
    const random = prng.random();
    var kernel: [2 * 9]i8 = undefined;
    for (&kernel) |*weight| weight.* = random.int(i8);
    const used = try network.write_layer(&weights, 128, &.{ 100, -50 }, &.{ 1 << 30, 1 << 30 }, &.{ 36, 36 }, null, &kernel);
    _ = try network.write_layer(weights[used..], 0, &.{ 1, 2, 3, 4 }, &.{ 1 << 30, 1 << 30, 1 << 30, 1 << 30 }, &.{ 30, 30, 30, 30 }, null, &.{ 3, -2, 1, 5, -4, 2, 7, 1 });
    return weights;
}

/// The game with the memory that the app keeps outside it.
const Bench = struct {
    canvas: Test.Canvas = .{},
    buffers: Tiny.Buffers = undefined,
    game: Test = undefined,

    fn start(self: *Bench) *Test {
        self.game = .{ .canvas = &self.canvas, .buffers = &self.buffers };
        self.game.reset();
        return &self.game;
    }
};

fn finish(game: *Test, weights: *const Tiny.Weights) !usize {
    for (1..1000) |steps| if (game.step(weights)) return steps;
    return error.NoGuess;
}

fn dark(game: *const Test) bool {
    return std.mem.allEqual(u8, &game.canvas.pixels, 0);
}

test "a finger draws ink at its place on the screen" {
    var bench: Bench = .{};
    const game = bench.start();
    try std.testing.expect(dark(game));
    try std.testing.expectEqual(Change{ .ink = .{ .x = 58, .y = 58, .width = 5, .height = 5 } }, game.touch(.{ .x = 60, .y = 60 }));
    try std.testing.expectEqual(Change{ .ink = .{ .x = 58, .y = 58, .width = 15, .height = 5 } }, game.touch(.{ .x = 70, .y = 60 }));
    try std.testing.expectEqual(Change.none, game.touch(.{ .x = 70, .y = 61 }));
    try std.testing.expect(!dark(game));
    try std.testing.expectEqual(picture.Point{ .x = 50, .y = 30 }, game.sketch.drawing().points[1]);
}

test "a lifted finger starts a guess that equals the direct one" {
    var bench: Bench = .{};
    const game = bench.start();
    const weights = try tiny_weights();
    try std.testing.expect(!game.step(&weights));
    _ = game.touch(.{ .x = 40, .y = 40 });
    _ = game.touch(.{ .x = 80, .y = 90 });
    try std.testing.expect(!game.guessing());
    _ = game.touch(null);
    try std.testing.expect(game.guessing());
    try std.testing.expectEqual(Tiny.steps + 1, try finish(game, &weights));
    try std.testing.expect(!game.guessing());

    var scratch: picture.Scratch = undefined;
    var seen: picture.Picture = undefined;
    picture.render(game.sketch.drawing(), &scratch, &seen);
    var buffers: Tiny.Buffers = undefined;
    var raw: [4]i32 = undefined;
    Tiny.infer(&weights, &seen, &buffers, &raw);
    try std.testing.expect(raw[0] != raw[1]);
    try std.testing.expectEqual(scores.rank(&raw), game.guesses.?);

    // A finger that only rests on the glass afterwards changes nothing.
    _ = game.touch(.{ .x = 5, .y = 5 });
    _ = game.touch(null);
    try std.testing.expect(!game.guessing());
}

test "new ink stops a guess, and the next lift starts it again" {
    var bench: Bench = .{};
    const game = bench.start();
    const weights = try tiny_weights();
    _ = game.touch(.{ .x = 40, .y = 40 });
    _ = game.touch(null);
    try std.testing.expect(!game.step(&weights));
    _ = game.touch(.{ .x = 60, .y = 40 });
    try std.testing.expect(!game.guessing());
    try std.testing.expectEqual(null, game.guesses);
    _ = game.touch(null);
    try std.testing.expectEqual(Tiny.steps + 1, try finish(game, &weights));
    try std.testing.expectEqual(2, game.sketch.drawing().ends.len);
}

test "leaving the canvas ends the stroke, and coming back starts another" {
    var bench: Bench = .{};
    const game = bench.start();
    _ = game.touch(.{ .x = 100, .y = 60 });
    try std.testing.expectEqual(Change.none, game.touch(.{ .x = 120, .y = 60 }));
    try std.testing.expect(!game.guessing());
    _ = game.touch(.{ .x = 100, .y = 90 });
    _ = game.touch(null);
    try std.testing.expectEqualSlices(u16, &.{ 1, 2 }, game.sketch.drawing().ends);
    try std.testing.expect(game.guessing());
}

test "a touch on clear removes the drawing, its guess and the ink" {
    var bench: Bench = .{};
    const game = bench.start();
    const weights = try tiny_weights();
    _ = game.touch(.{ .x = 40, .y = 40 });
    _ = game.touch(null);
    _ = try finish(game, &weights);
    try std.testing.expectEqual(Change.cleared, game.touch(.{ .x = 60, .y = 125 }));
    try std.testing.expect(dark(game));
    try std.testing.expectEqual(null, game.guesses);
    try std.testing.expectEqual(0, game.sketch.drawing().points.len);
    // The same touch does not clear twice, and it cannot draw when it slides into the canvas.
    try std.testing.expectEqual(Change.none, game.touch(.{ .x = 60, .y = 125 }));
    try std.testing.expectEqual(Change.none, game.touch(.{ .x = 60, .y = 60 }));
    _ = game.touch(null);
    try std.testing.expect(!game.guessing());
    try std.testing.expect(game.touch(.{ .x = 60, .y = 60 }) == .ink);
}

test "a touch on a drawing with all its strokes starts over, and the next touch draws" {
    var bench: Bench = .{};
    const game = bench.start();
    for (0..128) |tap| {
        try std.testing.expect(game.touch(.{ .x = 30 + @as(i16, @intCast(tap % 80)), .y = 40 }) == .ink);
        _ = game.touch(null);
    }
    try std.testing.expectEqual(Change.cleared, game.touch(.{ .x = 60, .y = 60 }));
    try std.testing.expect(dark(game));
    try std.testing.expectEqual(0, game.sketch.drawing().points.len);
    try std.testing.expectEqual(Change.none, game.touch(.{ .x = 70, .y = 60 }));
    _ = game.touch(null);
    try std.testing.expect(!game.guessing());
    try std.testing.expect(game.touch(.{ .x = 60, .y = 60 }) == .ink);
}

test "a stroke ends when the drawing has all its points, and the next touch starts over" {
    var bench: Bench = .{};
    const game = bench.start();
    for (0..4096) |step| try std.testing.expect(game.touch(.{ .x = 30 + @as(i16, @intCast((step * 2) % 80)), .y = 40 }) == .ink);
    try std.testing.expectEqual(Change.none, game.touch(.{ .x = 60, .y = 90 }));
    try std.testing.expectEqual(4096, game.sketch.drawing().points.len);
    _ = game.touch(null);
    try std.testing.expect(game.guessing());
    try std.testing.expectEqual(Change.cleared, game.touch(.{ .x = 60, .y = 60 }));
    try std.testing.expect(!game.guessing());
    try std.testing.expectEqual(0, game.sketch.drawing().points.len);
}

test "a stroke that slides over clear keeps the drawing" {
    var bench: Bench = .{};
    const game = bench.start();
    _ = game.touch(.{ .x = 60, .y = 100 });
    try std.testing.expectEqual(Change.none, game.touch(.{ .x = 60, .y = 125 }));
    try std.testing.expectEqual(1, game.sketch.drawing().points.len);
}
