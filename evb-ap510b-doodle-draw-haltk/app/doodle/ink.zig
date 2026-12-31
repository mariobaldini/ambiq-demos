const std = @import("std");
const picture = @import("picture.zig");

pub const Area = struct { x: u32, y: u32, width: u32, height: u32 };

const levels = 64;

fn blends(comptime from: u32, comptime to: u32) [levels + 1]u16 {
    @setEvalBranchQuota(10_000);
    var list: [levels + 1]u16 = undefined;
    for (&list, 0..) |*value, level| value.* = shade(from, to, level);
    return list;
}

fn shade(comptime below: u32, comptime above: u32, level: i32) u16 {
    var value: u16 = 0;
    for ([_]struct { u5, u5 }{ .{ 16, 5 }, .{ 8, 6 }, .{ 0, 5 } }) |channel| {
        const top: i32 = (1 << channel[1]) - 1;
        const from: i32 = @intCast((below >> channel[0]) & 255);
        const to: i32 = @intCast((above >> channel[0]) & 255);
        const mixed = (from * (levels - level) + to * level) * top;
        value = (value << channel[1]) | @as(u16, @intCast(@divFloor(mixed + 255 * levels / 2, 255 * levels)));
    }
    return value;
}

/// `brush` is the radius of the ink and `corner` that of the paper. `around` is the color outside the round corners.
pub const Look = struct { width: u32, height: u32, brush: u32, corner: u32, around: u32, paper: u32, ink: u32 };

/// A canvas of RGB565 pixels, low byte first. The ink must be brighter in green than the paper and the color around it.
pub fn Canvas(comptime look: Look) type {
    const width = look.width;
    const height = look.height;
    const radius = look.brush;
    const green_of = struct {
        fn green(color: u32) u32 {
            return (color >> 8) & 255;
        }
    }.green;
    if (width == 0 or height == 0 or radius == 0 or 2 * look.corner > @min(width, height) or green_of(look.ink) <= @max(green_of(look.paper), green_of(look.around)))
        @compileError("app/doodle/ink.zig: the canvas needs an area, a brush, corners inside the area and ink that is brighter in green than the rest. Correct its look");
    return struct {
        const Self = @This();
        const shades = blends(look.paper, look.ink);
        const edges = blends(look.around, look.paper);
        const reach: i32 = radius;
        // Four times the squared distance where the ink is full, and four times the one where it ends.
        const full: i64 = (2 * radius - 1) * (2 * radius - 1);
        const none: i64 = (2 * radius + 1) * (2 * radius + 1);

        const corner: i32 = look.corner;
        const round_full: i32 = (2 * corner - 1) * (2 * corner - 1);
        const round_none: i32 = (2 * corner + 1) * (2 * corner + 1);
        const round_fade: i32 = @max(1, round_none - round_full);

        pub const paper: u16 = shades[0];

        pixels: [width * height * 2]u8 = undefined,

        /// Twice the distance from the middle of a pixel to the nearest corner center, or 0 between the centers.
        fn beyond(place: usize, length: u32) i32 {
            const middle: i32 = @intCast(2 * place + 1);
            return @max(0, 2 * corner - middle, middle - 2 * (@as(i32, @intCast(length)) - corner));
        }

        pub fn clear(self: *Self) void {
            for (0..width * height) |index| {
                const across = beyond(index % width, width);
                const down = beyond(index / width, height);
                const level = @divFloor((round_none - across * across - down * down) * levels, round_fade);
                const color = if (across == 0 or down == 0) shades[0] else edges[@intCast(std.math.clamp(level, 0, levels))];
                std.mem.writeInt(u16, self.pixels[index * 2 ..][0..2], color, .little);
            }
        }

        /// Gives `count` rows of a picture that lies over the paper the round corners of the paper.
        pub fn round(pixels: *[width * height * 2]u8, first: usize, count: usize) void {
            for (first..first + count) |y| {
                const down = beyond(y, height);
                if (down == 0) continue;
                for ([_]usize{ 0, width - look.corner }) |left| for (left..left + look.corner) |x| {
                    const across = beyond(x, width);
                    const level = std.math.clamp(@divFloor((round_none - across * across - down * down) * levels, round_fade), 0, levels);
                    if (across == 0 or level == levels) continue;
                    const cell = pixels[(y * width + x) * 2 ..][0..2];
                    const inside = std.mem.readInt(u16, cell, .little);
                    var mixed: u16 = 0;
                    inline for (.{ .{ 11, 31 }, .{ 5, 63 }, .{ 0, 31 } }) |channel| {
                        const from: i32 = (edges[0] >> channel[0]) & channel[1];
                        const to: i32 = (inside >> channel[0]) & channel[1];
                        mixed |= @as(u16, @intCast(@divFloor(from * (levels - level) + to * level + levels / 2, levels))) << channel[0];
                    }
                    std.mem.writeInt(u16, cell, mixed, .little);
                };
            }
        }

        /// Draws a line with round ends and returns the pixels that can differ from before.
        pub fn stroke(self: *Self, from: picture.Point, to: picture.Point) Area {
            const left: i32 = @max(0, @min(from.x, to.x) - reach);
            const top: i32 = @max(0, @min(from.y, to.y) - reach);
            const right: i32 = @min(@as(i32, width), @max(from.x, to.x) + reach + 1);
            const bottom: i32 = @min(@as(i32, height), @max(from.y, to.y) + reach + 1);
            if (left >= right or top >= bottom) return .{ .x = 0, .y = 0, .width = 0, .height = 0 };
            const across: i64 = @as(i32, to.x) - from.x;
            const down: i64 = @as(i32, to.y) - from.y;
            const length = across * across + down * down;
            var y = top;
            while (y < bottom) : (y += 1) {
                var x = left;
                while (x < right) : (x += 1) {
                    const dx: i64 = x - from.x;
                    const dy: i64 = y - from.y;
                    const along = dx * across + dy * down;
                    // The squared distance is `far` divided by `unit`, which avoids a division for most pixels.
                    var far: i64 = undefined;
                    var unit: i64 = 1;
                    if (along <= 0) {
                        far = dx * dx + dy * dy;
                    } else if (along >= length) {
                        far = (dx - across) * (dx - across) + (dy - down) * (dy - down);
                    } else {
                        const side = dx * down - dy * across;
                        far = side * side;
                        unit = length;
                    }
                    if (4 * far >= none * unit) continue;
                    const level: usize = if (4 * far <= full * unit) levels else @intCast(@divFloor((none * unit - 4 * far) * levels, (none - full) * unit));
                    const cell = self.pixels[@intCast((y * @as(i32, width) + x) * 2)..][0..2];
                    const old = std.mem.readInt(u16, cell, .little);
                    if ((shades[level] >> 5) & 63 > (old >> 5) & 63) std.mem.writeInt(u16, cell, shades[level], .little);
                }
            }
            return .{ .x = @intCast(left), .y = @intCast(top), .width = @intCast(right - left), .height = @intCast(bottom - top) };
        }
    };
}

const Small = Canvas(.{ .width = 16, .height = 12, .brush = 2, .corner = 0, .around = 0x000000, .paper = 0x000000, .ink = 0xffffff });

fn green(canvas: *const Small, x: usize, y: usize) u16 {
    return (std.mem.readInt(u16, canvas.pixels[(y * 16 + x) * 2 ..][0..2], .little) >> 5) & 63;
}

test "a cleared canvas shows the paper" {
    var canvas: Canvas(.{ .width = 4, .height = 3, .brush = 2, .corner = 0, .around = 0, .paper = 0x104020, .ink = 0xffffff }) = .{};
    canvas.clear();
    // 0x104020 is red 2, green 16 and blue 4 in RGB565.
    for (0..12) |index| try std.testing.expectEqual((2 << 11) | (16 << 5) | 4, std.mem.readInt(u16, canvas.pixels[index * 2 ..][0..2], .little));
}

test "the corners of the paper are round" {
    var canvas: Canvas(.{ .width = 20, .height = 10, .brush = 2, .corner = 4, .around = 0x000000, .paper = 0x00fc00, .ink = 0xffffff }) = .{};
    canvas.clear();
    // The centers of the first pixels of row 0 lie 3.5 above and 3.5, 2.5, 1.5 and 0.5 left of the corner's center.
    // Their squared distances 24.5, 18.5, 14.5 and 12.5 fade from 12.25 (3.5 pixels) to 20.25 (4.5 pixels).
    const expected = [_]u16{ 0, 14, 45, 60, 62 };
    for (expected, 0..) |value, x| for ([_]usize{ x, 19 - x, 9 * 20 + x, 9 * 20 + 19 - x }) |index| {
        try std.testing.expectEqual(value, (std.mem.readInt(u16, canvas.pixels[index * 2 ..][0..2], .little) >> 5) & 63);
    };
    try std.testing.expectEqual(62, (std.mem.readInt(u16, canvas.pixels[(5 * 20) * 2 ..][0..2], .little) >> 5) & 63);
}

test "a point becomes a soft disc" {
    var canvas: Small = .{};
    canvas.clear();
    const area = canvas.stroke(.{ .x = 5, .y = 5 }, .{ .x = 5, .y = 5 });
    // The squared distance fades from full ink at 1.5 pixels, or 2.25, to paper at 2.5 pixels, or 6.25.
    try std.testing.expectEqual(63, green(&canvas, 5, 5));
    try std.testing.expectEqual(63, green(&canvas, 6, 6));
    // (2, 0) has squared distance 4, so (6.25 - 4) / 4 = 0.5625 of the step to full ink, or 35 of 63.
    try std.testing.expectEqual(35, green(&canvas, 7, 5));
    // (2, 1) has 5, so 0.3125 of the step, or 20 of 63.
    try std.testing.expectEqual(20, green(&canvas, 7, 6));
    try std.testing.expectEqual(0, green(&canvas, 8, 5));
    try std.testing.expectEqual(0, green(&canvas, 7, 7));
    try std.testing.expectEqual(Area{ .x = 3, .y = 3, .width = 5, .height = 5 }, area);
}

test "a line is as wide as a point along its whole length" {
    var canvas: Small = .{};
    canvas.clear();
    const area = canvas.stroke(.{ .x = 4, .y = 5 }, .{ .x = 10, .y = 5 });
    for (4..11) |x| {
        const expected = [_]u16{ 0, 35, 63, 63, 63, 35, 0 };
        for (expected, 2..) |value, y| try std.testing.expectEqual(value, green(&canvas, x, y));
    }
    try std.testing.expectEqual(35, green(&canvas, 12, 5));
    try std.testing.expectEqual(0, green(&canvas, 13, 5));
    try std.testing.expectEqual(Area{ .x = 2, .y = 3, .width = 11, .height = 5 }, area);
}

test "a slanted line fades with the distance from its axis" {
    var canvas: Small = .{};
    canvas.clear();
    _ = canvas.stroke(.{ .x = 2, .y = 1 }, .{ .x = 10, .y = 9 });
    try std.testing.expectEqual(63, green(&canvas, 6, 5));
    // (7, 5) is 0.7071 from the axis and (8, 5) 1.4142, both inside 1.5. (9, 5) is 2.1213 away: 4.5 leaves 0.4375, or 28 of 63.
    try std.testing.expectEqual(63, green(&canvas, 7, 5));
    try std.testing.expectEqual(63, green(&canvas, 8, 5));
    try std.testing.expectEqual(28, green(&canvas, 9, 5));
    try std.testing.expectEqual(0, green(&canvas, 10, 5));
}

test "a later line keeps the ink that is already there" {
    var canvas: Small = .{};
    canvas.clear();
    _ = canvas.stroke(.{ .x = 5, .y = 5 }, .{ .x = 5, .y = 5 });
    _ = canvas.stroke(.{ .x = 7, .y = 5 }, .{ .x = 7, .y = 5 });
    try std.testing.expectEqual(63, green(&canvas, 5, 5));
    try std.testing.expectEqual(63, green(&canvas, 7, 5));
    try std.testing.expectEqual(35, green(&canvas, 3, 5));
}

test "ink outside the canvas is cut off" {
    var canvas: Small = .{};
    canvas.clear();
    const corner = canvas.stroke(.{ .x = -1, .y = 0 }, .{ .x = -1, .y = 0 });
    try std.testing.expectEqual(63, green(&canvas, 0, 0));
    try std.testing.expectEqual(Area{ .x = 0, .y = 0, .width = 2, .height = 3 }, corner);
    const far = canvas.stroke(.{ .x = 40, .y = 40 }, .{ .x = 50, .y = 40 });
    try std.testing.expectEqual(0, far.width * far.height);
    for (0..12) |y| try std.testing.expectEqual(0, green(&canvas, 15, y));
}

test "a picture over the paper gets the round corners of the paper" {
    const Sheet = Canvas(.{ .width = 20, .height = 10, .brush = 2, .corner = 4, .around = 0x201008, .paper = 0x40c0f0, .ink = 0xffffff });
    var paper: Sheet = .{};
    paper.clear();
    var over: Sheet = .{};
    const flat = std.mem.readInt(u16, paper.pixels[(5 * 20 + 10) * 2 ..][0..2], .little);
    for (0..200) |index| std.mem.writeInt(u16, over.pixels[index * 2 ..][0..2], flat, .little);
    Sheet.round(&over.pixels, 0, 10);
    var changed: usize = 0;
    for (0..200) |index| {
        const wanted = std.mem.readInt(u16, paper.pixels[index * 2 ..][0..2], .little);
        const got = std.mem.readInt(u16, over.pixels[index * 2 ..][0..2], .little);
        changed += @intFromBool(got != flat);
        // The paper mixes its corners from 8 bits for each color and the picture from 5 or 6, so one step can differ.
        inline for (.{ .{ 11, 31 }, .{ 5, 63 }, .{ 0, 31 } }) |channel| {
            const a: i32 = (wanted >> channel[0]) & channel[1];
            const b: i32 = (got >> channel[0]) & channel[1];
            try std.testing.expect(@abs(a - b) <= 1);
        }
    }
    try std.testing.expect(changed >= 12);

    // Only the named rows change.
    for (0..200) |index| std.mem.writeInt(u16, over.pixels[index * 2 ..][0..2], flat, .little);
    Sheet.round(&over.pixels, 1, 8);
    try std.testing.expectEqual(flat, std.mem.readInt(u16, over.pixels[0..2], .little));
    try std.testing.expectEqual(flat, std.mem.readInt(u16, over.pixels[(9 * 20 + 19) * 2 ..][0..2], .little));
    try std.testing.expect(flat != std.mem.readInt(u16, over.pixels[(1 * 20) * 2 ..][0..2], .little));
}
