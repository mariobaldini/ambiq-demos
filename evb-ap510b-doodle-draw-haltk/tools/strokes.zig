//! Reads a drawing that a person typed: one stroke on each line, as `x,y` points in the pixels of the drawing area. A line
//! that starts with `#` is a note. It also reads the drawings that the board prints on its console when the app is built
//! with `-Dprint-ink=true`.
const std = @import("std");
const picture = @import("doodle").picture;

pub fn parse(arena: std.mem.Allocator, text: []const u8) !picture.Drawing {
    var points: std.ArrayList(picture.Point) = .empty;
    var ends: std.ArrayList(u16) = .empty;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "#")) continue;
        const before = points.items.len;
        try take(arena, &points, line);
        if (points.items.len == before) continue;
        if (points.items.len > std.math.maxInt(u16)) return error.TooManyPoints;
        try ends.append(arena, @intCast(points.items.len));
    }
    if (ends.items.len == 0) return error.NoStrokes;
    return .{ .points = points.items, .ends = ends.items };
}

fn take(arena: std.mem.Allocator, points: *std.ArrayList(picture.Point), text: []const u8) !void {
    var words = std.mem.tokenizeAny(u8, text, " \t");
    while (words.next()) |word| {
        const comma = std.mem.indexOfScalar(u8, word, ',') orelse return error.BrokenPoint;
        const x = std.fmt.parseInt(i32, word[0..comma], 10) catch return error.BrokenPoint;
        const y = std.fmt.parseInt(i32, word[comma + 1 ..], 10) catch return error.BrokenPoint;
        if (x < 0 or y < 0 or x > std.math.maxInt(i16) or y > std.math.maxInt(i16)) return error.PointOffTheArea;
        try points.append(arena, .{ .x = @intCast(x), .y = @intCast(y) });
    }
}

pub const Printed = struct {
    drawing: picture.Drawing,
    /// The three names that the board guessed for it.
    said: []const u8,
};

const mark = "doodle: ";

/// The drawings of a console capture, each with the guess that the board printed before it. The board prints a drawing
/// after each guess, so a drawing of three strokes comes three times, one stroke longer each time. A drawing counts only
/// from its guess to its end line with every stroke in turn: the finger may come back before the board printed all of it,
/// and a capture may start in the middle or lose lines.
pub fn console(arena: std.mem.Allocator, text: []const u8) ![]const Printed {
    var printed: std.ArrayList(Printed) = .empty;
    var points: std.ArrayList(picture.Point) = .empty;
    var ends: std.ArrayList(u16) = .empty;
    var stroke: ?u32 = null;
    var whole = false;
    var said: []const u8 = "";
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        const rest = line[(std.mem.indexOf(u8, line, mark) orelse continue) + mark.len ..];
        if (std.mem.indexOf(u8, rest, " ms, on the screen after ") != null) {
            said = rest[0 .. std.mem.lastIndexOf(u8, rest, " in ") orelse rest.len];
            points.clearRetainingCapacity();
            ends.clearRetainingCapacity();
            stroke = null;
            whole = true;
        } else if (std.mem.eql(u8, rest, "ink end")) {
            if (whole and points.items.len != 0) {
                try ends.append(arena, @intCast(points.items.len));
                try printed.append(arena, .{ .drawing = .{ .points = try arena.dupe(picture.Point, points.items), .ends = try arena.dupe(u16, ends.items) }, .said = said });
            }
            whole = false;
        } else if (whole and std.mem.startsWith(u8, rest, "ink ")) {
            const colon = std.mem.indexOfScalar(u8, rest, ':') orelse return error.BrokenPoint;
            const number = std.fmt.parseInt(u32, rest[4..colon], 10) catch return error.BrokenPoint;
            const last = stroke orelse 0;
            if (number != last and (stroke == null or number != last + 1)) {
                whole = false;
                continue;
            }
            if (number != last) try ends.append(arena, @intCast(points.items.len));
            stroke = number;
            try take(arena, &points, rest[colon + 1 ..]);
            if (points.items.len > std.math.maxInt(u16)) return error.TooManyPoints;
        }
    }
    if (printed.items.len == 0) return error.NoPrintedDrawing;
    return printed.items;
}

/// True when the sketch of the game, which keeps `points` points in `strokes` strokes, holds the whole drawing.
pub fn fits(drawing: picture.Drawing, points: usize, strokes: usize) bool {
    return drawing.points.len <= points and drawing.ends.len <= strokes;
}

test "each line of a strokes file is one stroke, and notes and empty lines are skipped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const drawing = try parse(arena.allocator(), "# a seven\n10,20 200,20\n\n200,20 90,180  \n");
    try std.testing.expectEqualSlices(u16, &.{ 2, 4 }, drawing.ends);
    try std.testing.expectEqual(picture.Point{ .x = 10, .y = 20 }, drawing.points[0]);
    try std.testing.expectEqual(picture.Point{ .x = 90, .y = 180 }, drawing.points[3]);
}

test "a strokes file without a point, with a broken point or with a point off the drawing area is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.NoStrokes, parse(arena.allocator(), "# nothing\n\n"));
    try std.testing.expectError(error.BrokenPoint, parse(arena.allocator(), "10,20 30\n"));
    try std.testing.expectError(error.BrokenPoint, parse(arena.allocator(), "10,x\n"));
    try std.testing.expectError(error.PointOffTheArea, parse(arena.allocator(), "10,-1\n"));
    try std.testing.expectError(error.PointOffTheArea, parse(arena.allocator(), "40000,1\n"));
}

test "a console capture gives each printed drawing with the guess that the board made of it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const capture =
        "[info] doodle: ready, 193 objects, 188 pictures\r\n" ++
        "[info] doodle: line, sword, pencil in 465 ms, on the screen after 541 ms\n" ++
        "[info] doodle: ink 0: 10,20 200,20\n" ++
        "[info] doodle: ink end\n" ++
        "[info] doodle: number 7, letter t, sword in 465 ms, on the screen after 540 ms\n" ++
        "[info] doodle: ink 0: 10,20\n" ++
        "[info] doodle: ink 0: 200,20\n" ++
        "[info] doodle: ink 1: 200,20 90,180\n" ++
        "[info] doodle: ink end\n" ++
        "[info] doodle: its picture is complete after 700 ms\n" ++
        // The finger came back before the board had printed all of this drawing.
        "[info] doodle: tent, triangle, mountain in 465 ms, on the screen after 540 ms\n" ++
        "[info] doodle: ink 0: 1,1 2,2\n" ++
        "[info] doodle: cleared\n";
    const printed = try console(arena.allocator(), capture);
    try std.testing.expectEqual(2, printed.len);
    try std.testing.expectEqualStrings("line, sword, pencil", printed[0].said);
    try std.testing.expectEqualSlices(u16, &.{2}, printed[0].drawing.ends);
    try std.testing.expectEqualStrings("number 7, letter t, sword", printed[1].said);
    try std.testing.expectEqualSlices(u16, &.{ 2, 4 }, printed[1].drawing.ends);
    try std.testing.expectEqual(picture.Point{ .x = 90, .y = 180 }, printed[1].drawing.points[3]);
}

test "a capture without a printed drawing names the build option that prints them" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const guess = "[info] doodle: sun, moon, star in 465 ms, on the screen after 541 ms\n";
    try std.testing.expectError(error.NoPrintedDrawing, console(arena.allocator(), "[info] doodle: cleared\n"));
    try std.testing.expectError(error.BrokenPoint, console(arena.allocator(), guess ++ "[info] doodle: ink 0: 1;1\n[info] doodle: ink end\n"));
}

test "another line of the board between the lines of a drawing takes no point away" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const capture =
        "[info] doodle: sun, moon, star in 465 ms, on the screen after 541 ms\n" ++
        "[info] doodle: ink 0: 1,1 2,2 3,3\n" ++
        "[warn] doodle: touch paused with PlatformFailure\n" ++
        "[info] doodle: its picture is complete after 700 ms\n" ++
        "[info] doodle: ink 0: 4,4 5,5\n" ++
        "[info] doodle: ink 1: 6,6\n" ++
        "[info] doodle: ink end\n";
    const printed = try console(arena.allocator(), capture);
    try std.testing.expectEqual(1, printed.len);
    try std.testing.expectEqualSlices(u16, &.{ 5, 6 }, printed[0].drawing.ends);
    try std.testing.expectEqualStrings("sun, moon, star", printed[0].said);
}

test "a drawing whose first lines the capture lacks is left out" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const guess = "[info] doodle: sun, moon, star in 465 ms, on the screen after 541 ms\n";
    const whole = guess ++ "[info] doodle: ink 0: 9,9\n[info] doodle: ink end\n";
    // The capture starts inside a drawing.
    const late = try console(arena.allocator(), "[info] doodle: ink 1: 4,4 5,5\n[info] doodle: ink end\n" ++ whole);
    try std.testing.expectEqual(1, late.len);
    try std.testing.expectEqual(picture.Point{ .x = 9, .y = 9 }, late[0].drawing.points[0]);
    // The console lost the lines of the second stroke.
    const torn = try console(arena.allocator(), guess ++ "[info] doodle: ink 0: 1,1\n[info] doodle: ink 2: 4,4\n[info] doodle: ink end\n" ++ whole);
    try std.testing.expectEqual(1, torn.len);
    try std.testing.expectEqual(picture.Point{ .x = 9, .y = 9 }, torn[0].drawing.points[0]);
}

test "a drawing fits the game when it has no more strokes and points than the sketch of the board keeps" {
    const points: [6]picture.Point = @splat(.{ .x = 1, .y = 1 });
    try std.testing.expect(fits(.{ .points = &points, .ends = &.{ 2, 4, 6 } }, 6, 3));
    try std.testing.expect(!fits(.{ .points = &points, .ends = &.{ 2, 4, 6 } }, 5, 3));
    try std.testing.expect(!fits(.{ .points = &points, .ends = &.{ 2, 4, 6 } }, 6, 2));
}
