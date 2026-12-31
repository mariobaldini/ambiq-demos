const std = @import("std");

pub const side = 64;
pub const Picture = [side * side]u8;
pub const Point = struct { x: i16, y: i16 };

/// `ends[i]` is the index one past the last point of stroke `i`.
pub const Drawing = struct { points: []const Point, ends: []const u16 };

const fine = 4;
const grid = side * fine;
const box = 240;
const margin = (grid - box) / 2;
const reach = 3;
const brush_limit = 10;

/// One bit for each cell of the fine grid.
pub const Scratch = [grid * grid / 8]u8;

comptime {
    // The cells of one pixel in a row then lie in one byte.
    std.debug.assert(8 % fine == 0);
}

pub fn render(drawing: Drawing, scratch: *Scratch, out: *Picture) void {
    @memset(scratch, 0);
    var pen: Pen = .{ .scratch = scratch };
    if (drawing.points.len != 0) trace(drawing, &pen);
    shrink(scratch, out);
}

/// The picture in `count` parts by the order of drawing. Each part holds an equal share of the marks of the brush, and the
/// first part holds the start of the first stroke.
pub fn render_parts(comptime count: usize, drawing: Drawing, scratch: *Scratch, out: *[count]Picture) void {
    var pen: Pen = .{ .scratch = scratch, .share = .nothing };
    if (drawing.points.len != 0) trace(drawing, &pen);
    const total = pen.made;
    for (out, 0..) |*part, index| {
        @memset(scratch, 0);
        pen = .{ .scratch = scratch, .share = .{ .part = .{ .index = index, .count = count, .total = total } } };
        if (total != 0) trace(drawing, &pen);
        shrink(scratch, part);
    }
}

const Pen = struct {
    scratch: *Scratch,
    /// The marks of the brush so far, drawn or not.
    made: usize = 0,
    share: union(enum) { all, nothing, part: struct { index: usize, count: usize, total: usize } } = .all,

    fn draws(self: *Pen) bool {
        const mark = self.made;
        self.made += 1;
        return switch (self.share) {
            .all => true,
            .nothing => false,
            .part => |part| mark * part.count / part.total == part.index,
        };
    }
};

fn shrink(scratch: *const Scratch, out: *Picture) void {
    for (out, 0..) |*pixel, index| {
        const top = (index / side) * fine;
        const left = (index % side) * fine;
        var covered: u32 = 0;
        for (0..fine) |row| {
            const cell = (top + row) * grid + left;
            covered += @popCount((scratch[cell / 8] >> @intCast(cell % 8)) & ((1 << fine) - 1));
        }
        pixel.* = @intCast((covered * 255 + fine * fine / 2) / (fine * fine));
    }
}

const Axis = struct {
    low: i32,
    start: i32,

    fn init(low: i32, high: i32, extent: i32) Axis {
        return .{ .low = low, .start = margin + @divFloor(box - scale(high - low, extent), 2) };
    }

    fn place(self: Axis, value: i32, extent: i32) i32 {
        return self.start + scale(value - self.low, extent);
    }

    fn scale(length: i32, extent: i32) i32 {
        return @divFloor(length * 2 * box + extent, 2 * extent);
    }
};

fn trace(drawing: Drawing, pen: *Pen) void {
    var left: i32 = drawing.points[0].x;
    var right = left;
    var top: i32 = drawing.points[0].y;
    var bottom = top;
    for (drawing.points) |point| {
        left = @min(left, point.x);
        right = @max(right, point.x);
        top = @min(top, point.y);
        bottom = @max(bottom, point.y);
    }
    const extent = @max(right - left, bottom - top, 1);
    const across = Axis.init(left, right, extent);
    const down = Axis.init(top, bottom, extent);
    var first: usize = 0;
    for (drawing.ends) |end| {
        const stroke = drawing.points[first..end];
        first = end;
        if (stroke.len == 0) continue;
        var x = across.place(stroke[0].x, extent);
        var y = down.place(stroke[0].y, extent);
        stamp(pen, x, y);
        for (stroke[1..]) |point| {
            const next_x = across.place(point.x, extent);
            const next_y = down.place(point.y, extent);
            line(pen, x, y, next_x, next_y);
            x = next_x;
            y = next_y;
        }
    }
}

fn line(pen: *Pen, from_x: i32, from_y: i32, to_x: i32, to_y: i32) void {
    const run: i32 = @intCast(@abs(to_x - from_x));
    const fall: i32 = -@as(i32, @intCast(@abs(to_y - from_y)));
    const step_x: i32 = if (from_x < to_x) 1 else -1;
    const step_y: i32 = if (from_y < to_y) 1 else -1;
    var x = from_x;
    var y = from_y;
    var drift = run + fall;
    while (x != to_x or y != to_y) {
        const twice = 2 * drift;
        if (twice >= fall) {
            drift += fall;
            x += step_x;
        }
        if (twice <= run) {
            drift += run;
            y += step_y;
        }
        stamp(pen, x, y);
    }
}

fn stamp(pen: *Pen, x: i32, y: i32) void {
    if (!pen.draws()) return;
    const scratch = pen.scratch;
    var dy: i32 = -reach;
    while (dy <= reach) : (dy += 1) {
        var dx: i32 = -reach;
        while (dx <= reach) : (dx += 1) {
            if (dx * dx + dy * dy > brush_limit) continue;
            const cell: usize = @intCast((y + dy) * grid + x + dx);
            scratch[cell / 8] |= @as(u8, 1) << @intCast(cell % 8);
        }
    }
}

fn expect_picture(points: []const Point, ends: []const u16, expected: *const Picture) !void {
    var scratch: Scratch = undefined;
    var actual: Picture = undefined;
    render(.{ .points = points, .ends = ends }, &scratch, &actual);
    try std.testing.expectEqualSlices(u8, expected, &actual);
}

fn at(row: usize, column: usize) usize {
    return row * side + column;
}

test "an empty drawing gives a black picture" {
    const expected: Picture = @splat(0);
    try expect_picture(&.{}, &.{}, &expected);
}

test "one point becomes one brush mark in the middle" {
    var expected: Picture = @splat(0);
    expected[at(31, 31)] = 96;
    expected[at(31, 32)] = 143;
    expected[at(32, 31)] = 143;
    expected[at(32, 32)] = 207;
    try expect_picture(&.{.{ .x = 300, .y = -20 }}, &.{1}, &expected);
}

test "a level line fills the width and stays in the middle row" {
    var expected: Picture = @splat(0);
    expected[at(31, 1)] = 96;
    expected[at(32, 1)] = 143;
    for (2..62) |column| {
        expected[at(31, column)] = 191;
        expected[at(32, column)] = 255;
    }
    expected[at(31, 62)] = 143;
    expected[at(32, 62)] = 207;
    try expect_picture(&.{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } }, &.{2}, &expected);
}

test "an upright line is the level line turned" {
    var scratch: Scratch = undefined;
    var level: Picture = undefined;
    var upright: Picture = undefined;
    render(.{ .points = &.{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } }, .ends = &.{2} }, &scratch, &level);
    render(.{ .points = &.{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 10 } }, .ends = &.{2} }, &scratch, &upright);
    try std.testing.expectEqual(@as(u8, 191), upright[at(10, 31)]);
    for (0..side) |row| for (0..side) |column| try std.testing.expectEqual(level[at(column, row)], upright[at(row, column)]);
}

test "a diagonal line covers each pixel by its distance" {
    var scratch: Scratch = undefined;
    var actual: Picture = undefined;
    render(.{ .points = &.{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 10 } }, .ends = &.{2} }, &scratch, &actual);
    try std.testing.expectEqual(@as(u8, 255), actual[at(10, 10)]);
    try std.testing.expectEqual(@as(u8, 159), actual[at(10, 11)]);
    try std.testing.expectEqual(@as(u8, 159), actual[at(11, 10)]);
    try std.testing.expectEqual(@as(u8, 0), actual[at(10, 12)]);
    try std.testing.expectEqual(@as(u8, 0), actual[at(12, 10)]);
}

test "two strokes stay apart" {
    var scratch: Scratch = undefined;
    var actual: Picture = undefined;
    const points = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } };
    render(.{ .points = &points, .ends = &.{ 1, 2 } }, &scratch, &actual);
    try std.testing.expectEqual(@as(u8, 0), actual[at(32, 31)]);
    try std.testing.expectEqual(@as(u8, 143), actual[at(32, 1)]);
    try std.testing.expectEqual(@as(u8, 207), actual[at(32, 2)]);
    try std.testing.expectEqual(@as(u8, 207), actual[at(32, 62)]);
    try std.testing.expectEqual(@as(u8, 0), actual[at(32, 63)]);
}

test "the size and the place of a drawing do not change its picture" {
    var scratch: Scratch = undefined;
    var small: Picture = undefined;
    var large: Picture = undefined;
    render(.{ .points = &.{ .{ .x = 0, .y = 0 }, .{ .x = 7, .y = 3 }, .{ .x = 2, .y = 9 } }, .ends = &.{ 2, 3 } }, &scratch, &small);
    render(.{ .points = &.{ .{ .x = -500, .y = 40 }, .{ .x = -150, .y = 190 }, .{ .x = -400, .y = 490 } }, .ends = &.{ 2, 3 } }, &scratch, &large);
    try std.testing.expectEqualSlices(u8, &small, &large);
    try std.testing.expect(small[at(2, 8)] != 0);
}

test "the shorter side sits in the middle" {
    var scratch: Scratch = undefined;
    var actual: Picture = undefined;
    const points = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 }, .{ .x = 10, .y = 5 }, .{ .x = 0, .y = 5 }, .{ .x = 0, .y = 0 } };
    render(.{ .points = &points, .ends = &.{5} }, &scratch, &actual);
    // The level sides run on fine rows 68 and 188, the upright sides on fine columns 8 and 248.
    for (0..side) |row| {
        const expected: u8 = switch (row) {
            16, 46 => 191,
            17, 47 => 255,
            else => 0,
        };
        try std.testing.expectEqual(expected, actual[at(row, 32)]);
    }
    for ([_]usize{ 0, 3, 32, 60, 63 }) |column| try std.testing.expectEqual(@as(u8, 0), actual[at(32, column)]);
    try std.testing.expectEqual(@as(u8, 191), actual[at(32, 1)]);
    try std.testing.expectEqual(@as(u8, 255), actual[at(32, 2)]);
    try std.testing.expectEqual(@as(u8, 191), actual[at(32, 61)]);
    try std.testing.expectEqual(@as(u8, 255), actual[at(32, 62)]);
}

test "the thirds of a level line follow the pen from left to right" {
    var scratch: Scratch = undefined;
    var parts: [3]Picture = undefined;
    render_parts(3, .{ .points = &.{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 } }, .ends = &.{2} }, &scratch, &parts);
    // The pen makes 241 marks from fine column 8 to 248, so the parts change near the pixels 22 and 42.
    for ([_]usize{ 10, 32, 55 }, 0..) |column, part| {
        for (&parts, 0..) |*picture, index| try std.testing.expectEqual(@as(u8, if (index == part) 255 else 0), picture[at(32, column)]);
    }
    render_parts(3, .{ .points = &.{ .{ .x = 10, .y = 0 }, .{ .x = 0, .y = 0 } }, .ends = &.{2} }, &scratch, &parts);
    try std.testing.expectEqual(@as(u8, 255), parts[0][at(32, 55)]);
    try std.testing.expectEqual(@as(u8, 255), parts[2][at(32, 10)]);
    try std.testing.expectEqual(@as(u8, 0), parts[0][at(32, 10)]);
}

test "a later stroke lies in a later part" {
    var scratch: Scratch = undefined;
    var parts: [2]Picture = undefined;
    const points = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 }, .{ .x = 0, .y = 10 }, .{ .x = 10, .y = 10 } };
    render_parts(2, .{ .points = &points, .ends = &.{ 2, 4 } }, &scratch, &parts);
    try std.testing.expectEqual(@as(u8, 255), parts[0][at(2, 32)]);
    try std.testing.expectEqual(@as(u8, 0), parts[0][at(62, 32)]);
    try std.testing.expectEqual(@as(u8, 0), parts[1][at(2, 32)]);
    try std.testing.expectEqual(@as(u8, 255), parts[1][at(62, 32)]);
}

test "single points share the parts by their order" {
    var scratch: Scratch = undefined;
    var parts: [3]Picture = undefined;
    const points = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 5, .y = 5 }, .{ .x = 10, .y = 10 } };
    render_parts(3, .{ .points = &points, .ends = &.{ 1, 2, 3 } }, &scratch, &parts);
    for ([_]usize{ 2, 32, 62 }, 0..) |place, part| {
        for (&parts, 0..) |*picture, index| try std.testing.expectEqual(index == part, picture[at(place, place)] != 0);
    }
}

test "the parts together are the whole picture, and one part is the picture" {
    var scratch: Scratch = undefined;
    var whole: Picture = undefined;
    var parts: [3]Picture = undefined;
    var one: [1]Picture = undefined;
    const points = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 7, .y = 3 }, .{ .x = 2, .y = 9 }, .{ .x = 9, .y = 9 }, .{ .x = 4, .y = 1 } };
    const drawing: Drawing = .{ .points = &points, .ends = &.{ 2, 3, 5 } };
    render(drawing, &scratch, &whole);
    render_parts(3, drawing, &scratch, &parts);
    render_parts(1, drawing, &scratch, &one);
    try std.testing.expectEqualSlices(u8, &whole, &one[0]);
    var inked: [3]usize = @splat(0);
    for (whole, 0..) |pixel, index| {
        var most: u32 = 0;
        var sum: u32 = 0;
        for (&parts, &inked) |*picture, *count| {
            most = @max(most, picture[index]);
            sum += picture[index];
            count.* += @intFromBool(picture[index] != 0);
        }
        try std.testing.expect(most <= pixel and pixel <= sum + 2);
    }
    for (inked) |count| try std.testing.expect(count > 20);
    const empty: Picture = @splat(0);
    render_parts(3, .{ .points = &.{}, .ends = &.{} }, &scratch, &parts);
    for (&parts) |*picture| try std.testing.expectEqualSlices(u8, &empty, picture);
}
