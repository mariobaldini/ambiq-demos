const std = @import("std");
const network = @import("network.zig");
const picture = @import("picture.zig");
const scores = @import("scores.zig");

pub const point_limit = 512;
pub const stroke_limit = 64;

/// One stored drawing: its class in two bytes, its count of strokes, then for each stroke its count of points, all x and all y.
pub const Sample = struct { class: u16, points: []picture.Point, ends: []u16, size: usize };

/// The points must lie between 0 and 255, and each stroke has at most 255 of them. Returns null when the drawing does not fit.
pub fn store(out: []u8, class: u16, drawing: picture.Drawing) ?usize {
    if (drawing.ends.len > stroke_limit or drawing.points.len > point_limit) return null;
    if (out.len < 3 + drawing.ends.len + 2 * drawing.points.len) return null;
    std.mem.writeInt(u16, out[0..2], class, .little);
    out[2] = @intCast(drawing.ends.len);
    var size: usize = 3;
    var first: usize = 0;
    for (drawing.ends) |end| {
        const stroke = drawing.points[first..end];
        first = end;
        if (stroke.len > 255) return null;
        out[size] = @intCast(stroke.len);
        size += 1;
        for (stroke, out[size..][0..stroke.len], out[size + stroke.len ..][0..stroke.len]) |point, *x, *y| {
            if (point.x < 0 or point.x > 255 or point.y < 0 or point.y > 255) return null;
            x.* = @intCast(point.x);
            y.* = @intCast(point.y);
        }
        size += 2 * stroke.len;
    }
    return size;
}

pub fn load(bytes: []const u8, points: *[point_limit]picture.Point, ends: *[stroke_limit]u16) ?Sample {
    if (bytes.len < 3 or bytes[2] > stroke_limit) return null;
    const strokes = bytes[2];
    var size: usize = 3;
    var count: u16 = 0;
    for (ends[0..strokes]) |*end| {
        if (size == bytes.len) return null;
        const length = bytes[size];
        size += 1;
        if (bytes.len - size < 2 * @as(usize, length) or point_limit - count < length) return null;
        for (points[count..][0..length], bytes[size..][0..length], bytes[size + length ..][0..length]) |*point, x, y| point.* = .{ .x = x, .y = y };
        size += 2 * @as(usize, length);
        count += length;
        end.* = count;
    }
    return .{ .class = std.mem.readInt(u16, bytes[0..2], .little), .points = points[0..count], .ends = ends[0..strokes], .size = size };
}

pub const Report = struct { drawings: u32 = 0, first: u32 = 0, third: u32 = 0, digest: u32 = 0 };

/// The board and the PC print their reports with the same words, so a person or a script can compare them.
pub const report_text = "{d} drawings, first guess right {d}, top three right {d}, digest {x}";

/// Guesses stored drawings one by one. Two machines agree when their reports agree, because the digest covers every score.
pub fn Check(comptime Net: type) type {
    return struct {
        const Self = @This();

        rest: []const u8,
        report: Report = .{},
        hash: std.hash.Crc32 = .init(),
        points: [point_limit]picture.Point = undefined,
        ends: [stroke_limit]u16 = undefined,
        scratch: picture.Scratch = undefined,
        seen: picture.Picture = undefined,
        raw: [Net.outputs]i32 = undefined,

        /// Guesses the next drawing. It returns false after the last one.
        pub fn step(self: *Self, weights: *const Net.Weights, buffers: *Net.Buffers) bool {
            const sample = load(self.rest, &self.points, &self.ends) orelse return false;
            self.rest = self.rest[sample.size..];
            picture.render(.{ .points = sample.points, .ends = sample.ends }, &self.scratch, &self.seen);
            Net.infer(weights, &self.seen, buffers, &self.raw);
            for (self.raw) |score| {
                var word: [4]u8 = undefined;
                std.mem.writeInt(i32, &word, score, .little);
                self.hash.update(&word);
            }
            var hash = self.hash;
            const guesses = scores.rank(&self.raw);
            self.report.drawings += 1;
            self.report.first += @intFromBool(guesses[0].class == sample.class);
            for (guesses) |guess| self.report.third += @intFromBool(guess.class == sample.class);
            self.report.digest = hash.final();
            return true;
        }
    };
}

test "a stored drawing comes back as it was" {
    var bytes: [40]u8 = undefined;
    const points = [_]picture.Point{ .{ .x = 0, .y = 255 }, .{ .x = 7, .y = 9 }, .{ .x = 30, .y = 31 } };
    const size = store(&bytes, 300, .{ .points = &points, .ends = &.{ 2, 3 } }).?;
    try std.testing.expectEqualSlices(u8, &.{ 44, 1, 2, 2, 0, 7, 255, 9, 1, 30, 31 }, bytes[0..size]);
    var loaded: [point_limit]picture.Point = undefined;
    var ends: [stroke_limit]u16 = undefined;
    const sample = load(bytes[0..size], &loaded, &ends).?;
    try std.testing.expectEqual(300, sample.class);
    try std.testing.expectEqual(size, sample.size);
    try std.testing.expectEqualSlices(picture.Point, &points, sample.points);
    try std.testing.expectEqualSlices(u16, &.{ 2, 3 }, sample.ends);
}

test "a drawing that does not fit is refused, and a cut one does not load" {
    var bytes: [600]u8 = undefined;
    const points = [_]picture.Point{ .{ .x = 0, .y = 255 }, .{ .x = 7, .y = 9 } };
    try std.testing.expectEqual(null, store(bytes[0..7], 1, .{ .points = &points, .ends = &.{2} }));
    const size = store(&bytes, 1, .{ .points = &points, .ends = &.{2} }).?;
    var loaded: [point_limit]picture.Point = undefined;
    var ends: [stroke_limit]u16 = undefined;
    for (0..size) |length| try std.testing.expectEqual(null, load(bytes[0..length], &loaded, &ends));
    const long: [256]picture.Point = @splat(.{ .x = 1, .y = 1 });
    try std.testing.expectEqual(null, store(&bytes, 1, .{ .points = &long, .ends = &.{256} }));
}

test "the report counts right guesses and depends on every score" {
    const Tiny = network.Network(.{ .side = picture.side, .layers = &.{ .mean, .{ .dense = 4 } } });
    var weights: Tiny.Weights = undefined;
    // Without weights the scores are the biases, so class 1 always wins and class 0 is last.
    _ = try network.write_layer(&weights, 0, &.{ -5, 9, 3, 4 }, &@as([4]i32, @splat(1 << 30)), &@as([4]u8, @splat(30)), null, &@as([4]i8, @splat(0)));
    var bytes: [100]u8 = undefined;
    var size: usize = 0;
    for ([_]u16{ 1, 0, 3 }) |class| size += store(bytes[size..], class, .{ .points = &.{.{ .x = 1, .y = 1 }}, .ends = &.{1} }).?;
    var check: Check(Tiny) = .{ .rest = bytes[0..size] };
    var steps: usize = 0;
    var buffers: Tiny.Buffers = undefined;
    while (check.step(&weights, &buffers)) steps += 1;
    try std.testing.expectEqual(3, steps);
    const expected: [3][4]i32 = @splat(.{ -5, 9, 3, 4 });
    try std.testing.expectEqual(Report{ .drawings = 3, .first = 1, .third = 2, .digest = std.hash.Crc32.hash(std.mem.asBytes(&expected)) }, check.report);

    _ = try network.write_layer(&weights, 0, &.{ -5, 9, 3, 5 }, &@as([4]i32, @splat(1 << 30)), &@as([4]u8, @splat(30)), null, &@as([4]i8, @splat(0)));
    var other: Check(Tiny) = .{ .rest = bytes[0..size] };
    while (other.step(&weights, &buffers)) {}
    try std.testing.expect(other.report.digest != check.report.digest);
}
