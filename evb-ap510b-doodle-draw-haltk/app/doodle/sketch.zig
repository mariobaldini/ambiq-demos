const std = @import("std");
const picture = @import("picture.zig");

/// The strokes of the current drawing, in the pixels of the drawing area.
pub fn Sketch(comptime point_limit: usize, comptime stroke_limit: usize) type {
    return struct {
        const Self = @This();

        points: [point_limit]picture.Point = undefined,
        ends: [stroke_limit]u16 = undefined,
        count: u16 = 0,
        strokes: u16 = 0,
        open: bool = false,

        /// Starts a stroke, or continues the open one. False means that the drawing did not change.
        pub fn add(self: *Self, point: picture.Point) bool {
            if (self.count == point_limit) return false;
            if (self.open) {
                const last = self.points[self.count - 1];
                if (@abs(point.x - last.x) < 2 and @abs(point.y - last.y) < 2) return false;
            } else {
                if (self.strokes == stroke_limit) return false;
                self.strokes += 1;
                self.open = true;
            }
            self.points[self.count] = point;
            self.count += 1;
            self.ends[self.strokes - 1] = self.count;
            return true;
        }

        pub fn lift(self: *Self) void {
            self.open = false;
        }

        /// True when the drawing takes no stroke more.
        pub fn full(self: *const Self) bool {
            return self.count == point_limit or self.strokes == stroke_limit;
        }

        pub fn clear(self: *Self) void {
            self.count = 0;
            self.strokes = 0;
            self.open = false;
        }

        pub fn drawing(self: *const Self) picture.Drawing {
            return .{ .points = self.points[0..self.count], .ends = self.ends[0..self.strokes] };
        }

        const line_points = 12;
        pub const line_bytes = 8 + line_points * 14;

        /// `told` counts the points that the lines before this one gave.
        pub fn line(self: *const Self, told: *u16, buffer: *[line_bytes]u8) ?[]const u8 {
            if (told.* >= self.count) return null;
            var stroke: usize = 0;
            while (self.ends[stroke] <= told.*) stroke += 1;
            const last = @min(self.ends[stroke], told.* + line_points);
            var used = std.fmt.printInt(buffer, stroke, 10, .lower, .{});
            buffer[used] = ':';
            used += 1;
            for (self.points[told.*..last]) |point| {
                for ([_]i16{ point.x, point.y }, " ,") |number, before| {
                    buffer[used] = before;
                    used += 1 + std.fmt.printInt(buffer[used + 1 ..], number, 10, .lower, .{});
                }
            }
            told.* = last;
            return buffer[0..used];
        }
    };
}

const Small = Sketch(5, 2);

test "points join one stroke until the finger lifts" {
    var sketch: Small = .{};
    try std.testing.expect(sketch.add(.{ .x = 1, .y = 2 }));
    try std.testing.expect(sketch.add(.{ .x = 8, .y = 2 }));
    sketch.lift();
    try std.testing.expect(sketch.add(.{ .x = 3, .y = 9 }));
    const drawing = sketch.drawing();
    try std.testing.expectEqualSlices(u16, &.{ 2, 3 }, drawing.ends);
    try std.testing.expectEqual(picture.Point{ .x = 8, .y = 2 }, drawing.points[1]);
    try std.testing.expectEqual(picture.Point{ .x = 3, .y = 9 }, drawing.points[2]);
}

test "a finger that rests adds no points" {
    var sketch: Small = .{};
    try std.testing.expect(sketch.add(.{ .x = 1, .y = 2 }));
    try std.testing.expect(!sketch.add(.{ .x = 2, .y = 3 }));
    try std.testing.expect(sketch.add(.{ .x = 3, .y = 2 }));
    try std.testing.expectEqual(2, sketch.drawing().points.len);
}

test "a full sketch keeps its strokes and refuses more" {
    var sketch: Small = .{};
    for (0..5) |index| try std.testing.expect(sketch.add(.{ .x = @intCast(index * 10), .y = 0 }));
    try std.testing.expect(!sketch.add(.{ .x = 90, .y = 0 }));
    sketch.lift();
    try std.testing.expect(sketch.full());
    try std.testing.expect(!sketch.add(.{ .x = 90, .y = 0 }));
    try std.testing.expectEqualSlices(u16, &.{5}, sketch.drawing().ends);

    sketch.clear();
    try std.testing.expect(!sketch.full());
    for (0..2) |index| {
        try std.testing.expect(sketch.add(.{ .x = @intCast(index * 10), .y = 0 }));
        sketch.lift();
    }
    try std.testing.expect(sketch.full());
    try std.testing.expect(!sketch.add(.{ .x = 90, .y = 0 }));
    try std.testing.expectEqualSlices(u16, &.{ 1, 2 }, sketch.drawing().ends);
}

test "clear starts again, also in the middle of a stroke" {
    var sketch: Small = .{};
    try std.testing.expect(sketch.add(.{ .x = 1, .y = 2 }));
    sketch.clear();
    try std.testing.expectEqual(0, sketch.drawing().points.len);
    try std.testing.expectEqual(0, sketch.drawing().ends.len);
    try std.testing.expect(sketch.add(.{ .x = 1, .y = 2 }));
    try std.testing.expectEqualSlices(u16, &.{1}, sketch.drawing().ends);
}

test "the console lines of a drawing give the number of each stroke and its points, twelve on a line" {
    var sketch: Sketch(40, 3) = .{};
    for (0..14) |index| try std.testing.expect(sketch.add(.{ .x = @intCast(3 * index), .y = 7 }));
    sketch.lift();
    try std.testing.expect(sketch.add(.{ .x = 391, .y = 241 }));
    var told: u16 = 0;
    var buffer: [Sketch(40, 3).line_bytes]u8 = undefined;
    try std.testing.expectEqualStrings("0: 0,7 3,7 6,7 9,7 12,7 15,7 18,7 21,7 24,7 27,7 30,7 33,7", sketch.line(&told, &buffer).?);
    try std.testing.expectEqualStrings("0: 36,7 39,7", sketch.line(&told, &buffer).?);
    try std.testing.expectEqualStrings("1: 391,241", sketch.line(&told, &buffer).?);
    try std.testing.expectEqual(null, sketch.line(&told, &buffer));
}
