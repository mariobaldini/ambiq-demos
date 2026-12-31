const std = @import("std");
const doodle = @import("doodle");
const graphics = @import("graphics");
const letters = @import("letters.zig");
const view = doodle.view;

pub const side = view.side;
pub const Screen = [side * side]u32;

/// Paints the parts of the screen inside `areas` the way the board does.
pub fn paint(screen: *Screen, pack: *const graphics.resources.Pack, state: *const view.State, layers: view.Layers, areas: []const graphics.Rect) !void {
    var scratch: [side * 4]u8 = undefined;
    var target = try graphics.Target.init(.{ .storage = .{ .argb8888 = screen }, .width = side, .height = side, .stride = side, .scratch = &scratch });
    try view.paint(&target, pack, state, layers, areas);
}

/// The memory of the two pictures that the app keeps beside the game.
pub const Pictures = struct {
    whole: [view.whole_bytes]u8 = @splat(0),
    small: [view.small_bytes]u8 = @splat(0),

    pub fn layers(self: *const Pictures, playing: *const view.Playing) view.Layers {
        return .{ .ink = &playing.canvas.pixels, .whole = &self.whole, .small = &self.small };
    }
};

pub const full = view.full;
pub const canvas = view.canvas;

/// The screen as a binary PPM file. Pixels outside the round glass are gray.
pub fn image(gpa: std.mem.Allocator, screen: *const Screen) ![]u8 {
    const header = std.fmt.comptimePrint("P6\n{d} {d}\n255\n", .{ side, side });
    const bytes = try gpa.alloc(u8, header.len + side * side * 3);
    @memcpy(bytes[0..header.len], header);
    for (screen, 0..) |pixel, index| {
        const x = @as(i32, @intCast(index % side)) * 2 - (side - 1);
        const y = @as(i32, @intCast(index / side)) * 2 - (side - 1);
        const color = if (x * x + y * y > side * side) 0x606060 else pixel;
        bytes[header.len + index * 3 ..][0..3].* = .{ @truncate(color >> 16), @truncate(color >> 8), @truncate(color) };
    }
    return bytes;
}

/// A game with the memory that the app gives it.
pub fn game(gpa: std.mem.Allocator) !*view.Playing {
    const playing = try gpa.create(view.Playing);
    playing.* = .{ .canvas = try gpa.create(view.Playing.Canvas), .buffers = try gpa.create(doodle.model.Net.Buffers) };
    playing.reset();
    return playing;
}

const Fixture = struct {
    bytes: []u8,
    pack: graphics.resources.Pack,
    playing: *view.Playing,
    pictures: *Pictures,

    fn init() !Fixture {
        const gpa = std.testing.allocator;
        const bytes = try letters.build(gpa, &letters.screen);
        const pictures = try gpa.create(Pictures);
        pictures.* = .{};
        return .{ .bytes = bytes, .pack = try graphics.resources.Pack.open(bytes), .playing = try game(gpa), .pictures = pictures };
    }

    fn layers(self: *const Fixture) view.Layers {
        return self.pictures.layers(self.playing);
    }

    fn deinit(self: *Fixture) void {
        std.testing.allocator.destroy(self.pictures);
        std.testing.allocator.free(self.bytes);
        std.testing.allocator.destroy(self.playing.canvas);
        std.testing.allocator.destroy(self.playing.buffers);
        std.testing.allocator.destroy(self.playing);
    }
};

test "every name fits on the screen" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const screen = try std.testing.allocator.create(Screen);
    defer std.testing.allocator.destroy(screen);
    for (0..doodle.model.names.len) |class| {
        const guess: doodle.scores.Guess = .{ .class = @intCast(class), .per_mille = 1000 };
        const state: view.State = .{ .guesses = @splat(guess), .milliseconds = 99999, .inked = true };
        paint(screen, &fixture.pack, &state, fixture.layers(), &view.answers) catch |err| {
            std.debug.print("{s}: {s}\n", .{ doodle.model.names[class], @errorName(err) });
            return err;
        };
    }
}

test "after each change the painted parts give the same screen as painting all of it" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const gpa = std.testing.allocator;
    const parts = try gpa.create(Screen);
    defer gpa.destroy(parts);
    const whole = try gpa.create(Screen);
    defer gpa.destroy(whole);
    const playing = fixture.playing;
    var state: view.State = .{};
    var areas: [3]graphics.Rect = undefined;
    try paint(parts, &fixture.pack, &state, fixture.layers(), &.{full});

    const stroke = [_]?doodle.picture.Point{ .{ .x = 100, .y = 120 }, .{ .x = 300, .y = 200 }, .{ .x = 429, .y = 329 }, null };
    const clear = [_]?doodle.picture.Point{ .{ .x = 234, .y = 440 }, null };
    for (0..2) |_| {
        for (stroke) |point| {
            try paint(parts, &fixture.pack, &state, fixture.layers(), state.follow(playing.touch(point), &areas));
            try paint(whole, &fixture.pack, &state, fixture.layers(), &.{full});
            try std.testing.expectEqualSlices(u32, whole, parts);
        }
        state.guesses = .{ .{ .class = 3, .per_mille = 800 }, .{ .class = 1, .per_mille = 150 }, .{ .class = 2, .per_mille = 0 } };
        state.milliseconds = 123;
        try paint(parts, &fixture.pack, &state, fixture.layers(), &view.answers);
        try paint(whole, &fixture.pack, &state, fixture.layers(), &.{full});
        try std.testing.expectEqualSlices(u32, whole, parts);
        for (clear) |point| try paint(parts, &fixture.pack, &state, fixture.layers(), state.follow(playing.touch(point), &areas));
        try std.testing.expectEqual(null, state.guesses);
        try paint(whole, &fixture.pack, &state, fixture.layers(), &.{full});
        try std.testing.expectEqualSlices(u32, whole, parts);
    }
}

test "nothing that the player needs lies outside the round glass" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const screen = try std.testing.allocator.create(Screen);
    defer std.testing.allocator.destroy(screen);
    for (doodle.model.names, 0..) |name, class| {
        const guess: doodle.scores.Guess = .{ .class = @intCast(class), .per_mille = 1000 };
        // The widest notes: four digits of milliseconds, or many seconds, up to the longest time that the state holds.
        const times = [_]u32{ 8888, 88_888_888, std.math.maxInt(u32) };
        const state: view.State = .{ .guesses = @splat(guess), .milliseconds = times[class % times.len], .inked = true };
        try paint(screen, &fixture.pack, &state, fixture.layers(), &.{full});
        const empty = screen[0];
        // The corners of the canvas lie under the edge of the glass, and they have the color around the paper.
        const around = screen[@as(usize, @intCast(canvas.y)) * side + @as(usize, @intCast(canvas.x))];
        try std.testing.expect(around != screen[(side / 2) * side + side / 2]);
        for (screen, 0..) |pixel, index| {
            const x = @as(i32, @intCast(index % side)) * 2 - (side - 1);
            const y = @as(i32, @intCast(index / side)) * 2 - (side - 1);
            if (x * x + y * y <= (side - 8) * (side - 8) or pixel == empty or pixel == around) continue;
            std.debug.print("{s} has a pixel at {d}, {d}\n", .{ name, index % side, index / side });
            return error.OutsideTheGlass;
        }
    }
}

test "an image has three bytes for each pixel, and gray corners" {
    const screen = try std.testing.allocator.create(Screen);
    defer std.testing.allocator.destroy(screen);
    @memset(screen, 0xff112233);
    const bytes = try image(std.testing.allocator, screen);
    defer std.testing.allocator.free(bytes);
    const header = "P6\n468 468\n255\n";
    try std.testing.expectEqualStrings(header, bytes[0..header.len]);
    try std.testing.expectEqual(header.len + 468 * 468 * 3, bytes.len);
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x60, 0x60 }, bytes[header.len..][0..3]);
    try std.testing.expectEqualSlices(u8, &.{ 0x11, 0x22, 0x33 }, bytes[header.len + (234 * 468 + 234) * 3 ..][0..3]);
}

test "a new guess paints all of its letters, whatever the name" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const parts = try std.testing.allocator.create(Screen);
    defer std.testing.allocator.destroy(parts);
    const whole = try std.testing.allocator.create(Screen);
    defer std.testing.allocator.destroy(whole);
    for (doodle.model.names, 0..) |name, class| {
        const guess: doodle.scores.Guess = .{ .class = @intCast(class), .per_mille = 1000 };
        var state: view.State = .{ .inked = true };
        try paint(parts, &fixture.pack, &state, fixture.layers(), &.{full});
        state = .{ .guesses = @splat(guess), .milliseconds = 99999, .inked = true };
        try paint(parts, &fixture.pack, &state, fixture.layers(), &view.answers);
        try paint(whole, &fixture.pack, &state, fixture.layers(), &.{full});
        if (std.mem.eql(u32, parts, whole)) continue;
        std.debug.print("{s}: letters reach outside the areas of a new guess\n", .{name});
        return error.OutsideTheAreas;
    }
}

fn expect_same(fixture: *const Fixture, state: *const view.State, parts: *Screen, whole: *Screen, areas: []const graphics.Rect) !void {
    try paint(parts, &fixture.pack, state, fixture.layers(), areas);
    try paint(whole, &fixture.pack, state, fixture.layers(), &.{full});
    try std.testing.expectEqualSlices(u32, whole, parts);
}

fn color_at(screen: *const Screen, x: i32, y: i32) u32 {
    return screen[@as(usize, @intCast(y)) * side + @as(usize, @intCast(x))] & 0xffffff;
}

test "a small picture appears in each corner of the canvas and leaves with the next ink" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const gpa = std.testing.allocator;
    const parts = try gpa.create(Screen);
    defer gpa.destroy(parts);
    const whole = try gpa.create(Screen);
    defer gpa.destroy(whole);
    // Pure green in RGB565, low byte first.
    const green = [2]u8{ 0xe0, 0x07 };
    const sheet = fixture.playing.canvas.pixels[(121 * @as(usize, canvas.width) + 300) * 2 ..][0..2].*;
    const half = 50 * view.small_side;
    var state: view.State = .{ .inked = true, .guesses = @splat(.{ .class = 3, .per_mille = 333 }) };
    try paint(parts, &fixture.pack, &state, fixture.layers(), &.{full});
    const middle = .{ canvas.x + 196, canvas.y + 121 };
    const paper = color_at(parts, middle[0], middle[1]);
    for (view.corners, 0..) |place, corner| {
        const inside = .{ place.x + 40, place.y + 40 };
        try std.testing.expectEqual(paper, color_at(parts, inside[0], inside[1]));

        // The picture grows over the paper below it: its first rows, then the others.
        for (0..view.small_bytes / 2) |index| fixture.pictures.small[2 * index ..][0..2].* = if (index < half) green else sheet;
        try expect_same(&fixture, &state, parts, whole, &.{state.show_small(@intCast(corner), .{ .first = 0, .count = 50 })});
        try std.testing.expectEqual(0x00ff00, color_at(parts, inside[0], inside[1]));
        try std.testing.expectEqual(paper, color_at(parts, place.x, place.y + 95));
        for (half..view.small_bytes / 2) |index| fixture.pictures.small[2 * index ..][0..2].* = green;
        try expect_same(&fixture, &state, parts, whole, &.{state.show_small(@intCast(corner), .{ .first = 50, .count = 46 })});
        try std.testing.expectEqual(0x00ff00, color_at(parts, place.x, place.y + 95));
        try std.testing.expectEqual(0x00ff00, color_at(parts, place.x + 95, place.y));
        try std.testing.expectEqual(paper, color_at(parts, place.x - 1, place.y + 40));
        try std.testing.expectEqual(paper, color_at(parts, place.x + 96, place.y + 40));

        var areas: [3]graphics.Rect = undefined;
        const damage = state.follow(fixture.playing.touch(.{ .x = @intCast(middle[0]), .y = @intCast(middle[1]) }), &areas);
        _ = fixture.playing.touch(null);
        try std.testing.expectEqual(view.Picture.none, state.picture);
        try expect_same(&fixture, &state, parts, whole, damage);
        try std.testing.expectEqual(paper, color_at(parts, inside[0], inside[1]));
        try std.testing.expect(color_at(parts, middle[0], middle[1]) != paper);
    }
}

test "a picture over the canvas grows row by row and leaves with the next ink" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const gpa = std.testing.allocator;
    const parts = try gpa.create(Screen);
    defer gpa.destroy(parts);
    const whole = try gpa.create(Screen);
    defer gpa.destroy(whole);
    var state: view.State = .{ .inked = true, .guesses = @splat(.{ .class = 3, .per_mille = 333 }) };
    _ = fixture.playing.touch(.{ .x = canvas.x + 60, .y = canvas.y + 200 });
    _ = fixture.playing.touch(null);
    try paint(parts, &fixture.pack, &state, fixture.layers(), &.{full});
    const inked = color_at(parts, canvas.x + 60, canvas.y + 200);

    // The picture starts as the ink, and its rows turn white from the top.
    @memcpy(&fixture.pictures.whole, &fixture.playing.canvas.pixels);
    const stride = @as(usize, canvas.width) * 2;
    @memset(fixture.pictures.whole[0 .. 100 * stride], 0xff);
    try expect_same(&fixture, &state, parts, whole, &.{state.show_rows(.{ .first = 0, .count = 100 })});
    try std.testing.expectEqual(0xffffff, color_at(parts, canvas.x + 60, canvas.y + 50));
    try std.testing.expectEqual(inked, color_at(parts, canvas.x + 60, canvas.y + 200));
    @memset(fixture.pictures.whole[100 * stride ..], 0xff);
    try expect_same(&fixture, &state, parts, whole, &.{state.show_rows(.{ .first = 100, .count = canvas.height - 100 })});
    try std.testing.expectEqual(0xffffff, color_at(parts, canvas.x + 60, canvas.y + 200));

    var areas: [3]graphics.Rect = undefined;
    const damage = state.follow(fixture.playing.touch(.{ .x = canvas.x + 300, .y = canvas.y + 30 }), &areas);
    try std.testing.expectEqual(view.Picture.none, state.picture);
    try expect_same(&fixture, &state, parts, whole, damage);
    try std.testing.expectEqual(inked, color_at(parts, canvas.x + 60, canvas.y + 200));
    try std.testing.expect(color_at(parts, canvas.x + 60, canvas.y + 50) != 0xffffff);
}

test "the four places of the small picture lie inside the round corners of the canvas" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const screen = try std.testing.allocator.create(Screen);
    defer std.testing.allocator.destroy(screen);
    var state: view.State = .{ .inked = true };
    try paint(screen, &fixture.pack, &state, fixture.layers(), &.{full});
    const paper = color_at(screen, canvas.x + 200, canvas.y + 120);
    const ends = [_][2]i32{ .{ 0, 0 }, .{ 95, 0 }, .{ 0, 95 }, .{ 95, 95 } };
    for (view.corners) |place| {
        for (ends) |end| try std.testing.expectEqual(paper, color_at(screen, place.x + end[0], place.y + end[1]));
    }
}

test "the time of the guess stays clear of the tallest letters of every name" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const screen = try std.testing.allocator.create(Screen);
    defer std.testing.allocator.destroy(screen);
    for (0..doodle.model.names.len) |class| {
        var state: view.State = .{ .inked = true, .milliseconds = 1888, .guesses = @splat(.{ .class = @intCast(class), .per_mille = 333 }) };
        try paint(screen, &fixture.pack, &state, fixture.layers(), &.{full});
        // The note is orange and the name nearly white: red is high in both, and blue only in the name.
        var note_end: usize = 0;
        var name_start: usize = side;
        for (0..@intCast(canvas.y)) |y| for (0..side) |x| {
            const color = screen[y * side + x];
            const red = (color >> 16) & 255;
            const blue = color & 255;
            if (red < 200) continue;
            if (blue >= 120) {
                name_start = @min(name_start, y);
                continue;
            }
            note_end = @max(note_end, y);
            // The note lies at the top of the round glass, two pixels or more inside its edge.
            const across = @as(i64, @intCast(2 * x + 1)) - side;
            const down = @as(i64, @intCast(2 * y + 1)) - side;
            try std.testing.expect(across * across + down * down <= (side - 4) * (side - 4));
        };
        try std.testing.expect(note_end != 0 and name_start != side);
        if (note_end + 1 >= name_start) {
            std.debug.print("{s}: the note ends in row {d} and the name starts in row {d}\n", .{ doodle.model.names[class], note_end, name_start });
            return error.TestUnexpectedResult;
        }
    }
}
