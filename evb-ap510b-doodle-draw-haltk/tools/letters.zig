const std = @import("std");

pub const characters = " %-.0123456789?abcdefghijklmnopqrstuvwxyz";

/// `height` is the height in pixels of a letter with a full stem, such as l. `weight` is the width in pixels of each stroke.
pub const Font = struct { height: f64, weight: f64 };

/// The fonts of the screen, in the order of `Font` in app/doodle/view.zig.
pub const screen = [_]Font{ .{ .height = 40, .weight = 5 }, .{ .height = 27, .weight = 3.6 }, .{ .height = 16, .weight = 2.2 }, .{ .height = 21, .weight = 2.9 } };

// A full stem is 30 units high and a small letter 20. y grows downward from the baseline, and x starts at the first stem.
const stem = 30.0;

/// Arcs run clockwise on the screen from `from` to `to`, in degrees, and 0 is the right end.
const Stroke = union(enum) {
    line: struct { x0: f64, y0: f64, x1: f64, y1: f64 },
    arc: struct { x: f64, y: f64, across: f64, down: f64, from: f64, to: f64 },
};

fn line(x0: f64, y0: f64, x1: f64, y1: f64) Stroke {
    return .{ .line = .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 } };
}

fn arc(x: f64, y: f64, across: f64, down: f64, from: f64, to: f64) Stroke {
    return .{ .arc = .{ .x = x, .y = y, .across = across, .down = down, .from = from, .to = to } };
}

fn dot(x: f64, y: f64) Stroke {
    return line(x, y, x, y);
}

const bowl = arc(8.5, -10, 8.5, 10, 0, 360);

const Glyph = struct { width: f64, strokes: []const Stroke };

fn glyph(comptime character: u8) Glyph {
    return switch (character) {
        ' ' => .{ .width = 7, .strokes = &.{} },
        '%' => .{ .width = 22, .strokes = &.{ arc(5, -22, 5, 6, 0, 360), arc(17, -6, 5, 6, 0, 360), line(18, -28, 4, 0) } },
        '-' => .{ .width = 10, .strokes = &.{line(0, -10, 10, -10)} },
        '.' => .{ .width = 0, .strokes = &.{dot(0, 0)} },
        '0' => .{ .width = 17, .strokes = &.{arc(8.5, -14, 8.5, 14, 0, 360)} },
        '1' => .{ .width = 8, .strokes = &.{ line(0, -22, 8, -28), line(8, -28, 8, 0) } },
        '2' => .{ .width = 17, .strokes = &.{ arc(8.5, -19.5, 8, 8.5, 190, 395), line(15.05, -14.6, 0, 0), line(0, 0, 17, 0) } },
        '3' => .{ .width = 16, .strokes = &.{ arc(7.5, -21.5, 7, 6.5, 205, 450), arc(7.5, -7.5, 8.5, 7.5, -90, 155) } },
        '4' => .{ .width = 18, .strokes = &.{ line(13, 0, 13, -28), line(13, -28, 0, -8), line(0, -8, 18, -8) } },
        '5' => .{ .width = 17, .strokes = &.{ line(15, -28, 2.5, -28), line(2.5, -28, 1.5, -15), arc(8, -9, 8.5, 9, 222, 505) } },
        '6' => .{ .width = 17, .strokes = &.{ arc(8.5, -8.5, 8.5, 8.5, 0, 360), arc(15, -8.5, 15, 19.5, 180, 262) } },
        '7' => .{ .width = 16, .strokes = &.{ line(0, -28, 16, -28), line(16, -28, 5, 0) } },
        '8' => .{ .width = 17, .strokes = &.{ arc(8.5, -21.5, 7, 6.5, 0, 360), arc(8.5, -7.5, 8.5, 7.5, 0, 360) } },
        '9' => .{ .width = 17, .strokes = &.{ arc(8.5, -19.5, 8.5, 8.5, 0, 360), arc(2, -19.5, 15, 19.5, 0, 82) } },
        '?' => .{ .width = 15, .strokes = &.{ arc(7.5, -21.5, 7.5, 7, 185, 410), arc(13, -9, 5.8, 7.5, 180, 255), dot(7.2, 0) } },
        'a' => .{ .width = 17, .strokes = &.{ bowl, line(17, -20, 17, 0) } },
        'b' => .{ .width = 17, .strokes = &.{ line(0, -30, 0, 0), bowl } },
        'c' => .{ .width = 15, .strokes = &.{arc(8.5, -10, 8.5, 10, 48, 312)} },
        'd' => .{ .width = 17, .strokes = &.{ bowl, line(17, -30, 17, 0) } },
        'e' => .{ .width = 17, .strokes = &.{ line(0, -10, 17, -10), arc(8.5, -10, 8.5, 10, 48, 360) } },
        'f' => .{ .width = 12, .strokes = &.{ line(4, -23, 4, 0), arc(11, -23, 7, 7, 180, 285), line(0, -19, 11, -19) } },
        'g' => .{ .width = 17, .strokes = &.{ bowl, line(17, -20, 17, 1), arc(8.5, 1, 8.5, 8, 0, 150) } },
        'h' => .{ .width = 16, .strokes = &.{ line(0, -30, 0, 0), arc(8, -12, 8, 8, 180, 360), line(16, -12, 16, 0) } },
        'i' => .{ .width = 0, .strokes = &.{ line(0, -20, 0, 0), dot(0, -28.5) } },
        'j' => .{ .width = 6, .strokes = &.{ line(6, -20, 6, 3), arc(0, 3, 6, 6, 0, 95), dot(6, -28.5) } },
        'k' => .{ .width = 15, .strokes = &.{ line(0, -30, 0, 0), line(14, -20, 0, -8), line(5, -12.3, 15, 0) } },
        'l' => .{ .width = 0, .strokes = &.{line(0, -30, 0, 0)} },
        'm' => .{ .width = 26, .strokes = &.{ line(0, -20, 0, 0), arc(6.5, -13.5, 6.5, 6.5, 180, 360), line(13, -13.5, 13, 0), arc(19.5, -13.5, 6.5, 6.5, 180, 360), line(26, -13.5, 26, 0) } },
        'n' => .{ .width = 16, .strokes = &.{ line(0, -20, 0, 0), arc(8, -12, 8, 8, 180, 360), line(16, -12, 16, 0) } },
        'o' => .{ .width = 17, .strokes = &.{bowl} },
        'p' => .{ .width = 17, .strokes = &.{ line(0, -20, 0, 9), bowl } },
        'q' => .{ .width = 17, .strokes = &.{ bowl, line(17, -20, 17, 9) } },
        'r' => .{ .width = 11, .strokes = &.{ line(0, -20, 0, 0), arc(8, -12, 8, 8, 180, 295) } },
        's' => .{ .width = 14, .strokes = &.{ arc(7, -15.2, 6.4, 4.8, 90, 330), arc(7, -5.2, 7, 5.2, -90, 150) } },
        't' => .{ .width = 12, .strokes = &.{ line(4, -27, 4, -6), arc(10, -6, 6, 6, 80, 180), line(0, -20, 11, -20) } },
        'u' => .{ .width = 16, .strokes = &.{ line(0, -20, 0, -8), arc(8, -8, 8, 8, 0, 180), line(16, -20, 16, 0) } },
        'v' => .{ .width = 16, .strokes = &.{ line(0, -20, 8, 0), line(8, 0, 16, -20) } },
        'w' => .{ .width = 25, .strokes = &.{ line(0, -20, 6.2, 0), line(6.2, 0, 12.5, -18), line(12.5, -18, 18.8, 0), line(18.8, 0, 25, -20) } },
        'x' => .{ .width = 15, .strokes = &.{ line(0, -20, 15, 0), line(15, -20, 0, 0) } },
        'y' => .{ .width = 16, .strokes = &.{ line(0, -20, 8, 0), line(16, -20, 4.4, 9) } },
        'z' => .{ .width = 15, .strokes = &.{ line(0, -20, 15, -20), line(15, -20, 0, 0), line(0, 0, 15, 0) } },
        else => unreachable,
    };
}

const shapes = table: {
    var list: [characters.len]Glyph = undefined;
    for (&list, characters) |*shape, character| shape.* = glyph(character);
    break :table list;
};

const Segment = struct {
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,

    fn distance(self: Segment, x: f64, y: f64) f64 {
        const across = self.x1 - self.x0;
        const down = self.y1 - self.y0;
        const length = across * across + down * down;
        const along = if (length == 0) 0 else std.math.clamp(((x - self.x0) * across + (y - self.y0) * down) / length, 0, 1);
        return std.math.hypot(x - self.x0 - along * across, y - self.y0 - along * down);
    }
};

const arc_parts = 32;

fn flatten(gpa: std.mem.Allocator, out: *std.ArrayList(Segment), stroke: Stroke) !void {
    switch (stroke) {
        .line => |part| try out.append(gpa, .{ .x0 = part.x0, .y0 = part.y0, .x1 = part.x1, .y1 = part.y1 }),
        .arc => |part| {
            var last: [2]f64 = undefined;
            for (0..arc_parts + 1) |index| {
                const share = @as(f64, @floatFromInt(index)) / arc_parts;
                const angle = std.math.degreesToRadians(part.from + (part.to - part.from) * share);
                const next = [2]f64{ part.x + part.across * @cos(angle), part.y + part.down * @sin(angle) };
                if (index != 0) try out.append(gpa, .{ .x0 = last[0], .y0 = last[1], .x1 = next[0], .y1 = next[1] });
                last = next;
            }
        },
    }
}

const header_bytes = 64;
const record_bytes = 32;
const glyph_table = 8 + characters.len * 8 + 4;
const font_bytes = glyph_table + characters.len * 2 + characters.len * 8;

fn put(comptime T: type, bytes: []u8, offset: usize, value: T) void {
    std.mem.writeInt(T, bytes[offset..][0..@sizeOf(T)], value, .little);
}

const Mask = struct { left: i32, top: i32, width: u32, height: u32, advance: u32, pixels: []u8 };

fn draw(arena: std.mem.Allocator, font: Font, shape: Glyph) !Mask {
    const scale = font.height / stem;
    const start = font.weight / 2 + scale;
    const advance: u32 = @intFromFloat(@round(shape.width * scale + font.weight + 2 * scale));
    var segments: std.ArrayList(Segment) = .empty;
    for (shape.strokes) |stroke| try flatten(arena, &segments, stroke);
    if (segments.items.len == 0) {
        const pixels = try arena.alloc(u8, 1);
        pixels[0] = 0;
        return .{ .left = 0, .top = 0, .width = 1, .height = 1, .advance = advance, .pixels = pixels };
    }
    var low = [2]f64{ std.math.inf(f64), std.math.inf(f64) };
    var high = [2]f64{ -std.math.inf(f64), -std.math.inf(f64) };
    for (segments.items) |*segment| {
        segment.* = .{ .x0 = segment.x0 * scale + start, .y0 = segment.y0 * scale, .x1 = segment.x1 * scale + start, .y1 = segment.y1 * scale };
        low = .{ @min(low[0], segment.x0, segment.x1), @min(low[1], segment.y0, segment.y1) };
        high = .{ @max(high[0], segment.x0, segment.x1), @max(high[1], segment.y0, segment.y1) };
    }
    const reach = font.weight / 2 + 0.5;
    const left: i32 = @intFromFloat(@floor(low[0] - reach));
    const top: i32 = @intFromFloat(@floor(low[1] - reach));
    const width: u32 = @intCast(@as(i32, @intFromFloat(@ceil(high[0] + reach))) - left);
    const height: u32 = @intCast(@as(i32, @intFromFloat(@ceil(high[1] + reach))) - top);
    const pixels = try arena.alloc(u8, width * height);
    for (pixels, 0..) |*pixel, index| {
        const x = @as(f64, @floatFromInt(left + @as(i32, @intCast(index % width)))) + 0.5;
        const y = @as(f64, @floatFromInt(top + @as(i32, @intCast(index / width)))) + 0.5;
        var nearest = std.math.inf(f64);
        for (segments.items) |segment| nearest = @min(nearest, segment.distance(x, y));
        pixel.* = @intFromFloat(@round(255 * std.math.clamp(reach - nearest, 0, 1)));
    }
    return .{ .left = left, .top = top, .width = width, .height = height, .advance = advance, .pixels = pixels };
}

/// Font `i` of the list becomes entry `i` of the pack. The caller owns the bytes.
pub fn build(gpa: std.mem.Allocator, fonts: []const Font) ![]u8 {
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();
    const entries = fonts.len * (1 + characters.len);
    var total = header_bytes + entries * record_bytes + fonts.len * font_bytes;
    const masks = try arena.alloc(Mask, fonts.len * characters.len);
    for (masks, 0..) |*mask, index| {
        mask.* = try draw(arena, fonts[index / characters.len], shapes[index % characters.len]);
        total += mask.pixels.len;
    }

    const bytes = try gpa.alloc(u8, total);
    @memset(bytes, 0);
    @memcpy(bytes[0..4], "W2MR");
    put(u16, bytes, 4, 2);
    put(u16, bytes, 6, header_bytes);
    put(u32, bytes, 8, @intCast(total));
    put(u32, bytes, 12, @intCast(entries));
    put(u16, bytes, 16, record_bytes);
    put(u32, bytes, 56, header_bytes);
    var end: usize = header_bytes + entries * record_bytes;
    for (0..entries) |entry| {
        const record = bytes[header_bytes + entry * record_bytes ..][0..record_bytes];
        put(u32, record, 12, @intCast(end));
        put(u16, record, 20, 1);
        if (entry < fonts.len) {
            record[0] = 5;
            put(u32, record, 16, font_bytes);
            const payload = bytes[end..][0..font_bytes];
            put(u16, payload, 0, characters.len);
            put(u16, payload, 2, characters.len);
            payload[4] = 1;
            payload[5] = 1;
            for (characters, masks[entry * characters.len ..][0..characters.len], 0..) |character, mask, index| {
                put(u32, payload, 8 + index * 4, character);
                put(u32, payload, 8 + (characters.len + index) * 4, mask.advance << 16);
                put(u16, payload, glyph_table + index * 2, @intCast(index));
                const place = glyph_table + characters.len * 2 + index * 8;
                put(u32, payload, place, @intCast(fonts.len + entry * characters.len + index));
                put(i16, payload, place + 4, @intCast(mask.left));
                put(i16, payload, place + 6, @intCast(mask.top));
            }
            end += font_bytes;
        } else {
            const mask = masks[entry - fonts.len];
            record[0] = 1;
            record[2] = 1;
            put(u32, record, 4, mask.width);
            put(u32, record, 8, mask.height);
            put(u32, record, 16, @intCast(mask.pixels.len));
            @memcpy(bytes[end..][0..mask.pixels.len], mask.pixels);
            end += mask.pixels.len;
        }
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    bytes[40..56].* = digest[0..16].*;
    return bytes;
}

const graphics = @import("graphics");

fn sample(pack: *const graphics.resources.Pack, font: u32, character: u8, x: i32, y: i32) u8 {
    const view = pack.font(font);
    const place = view.placement(view.glyph(view.find(character).?, 0));
    const mask = pack.entry(place.mask).?;
    const column = x - place.dx;
    const row = y - place.dy;
    if (column < 0 or row < 0 or column >= mask.width or row >= mask.height) return 0;
    return mask.payload[@intCast(row * @as(i32, @intCast(mask.width)) + column)];
}

test "the pack opens, and its fonts come first" {
    const bytes = try build(std.testing.allocator, &.{ .{ .height = 30, .weight = 4 }, .{ .height = 15, .weight = 2 } });
    defer std.testing.allocator.free(bytes);
    const pack = try graphics.resources.Pack.open(bytes);
    try pack.verify();
    try std.testing.expectEqual(graphics.resources.Kind.font, pack.entry(0).?.kind);
    try std.testing.expectEqual(graphics.resources.Kind.font, pack.entry(1).?.kind);
    try std.testing.expectEqual(graphics.resources.Kind.mask, pack.entry(2).?.kind);
    var large: i32 = 0;
    var small: i32 = 0;
    try graphics.text.measure(&pack, 0, "cat", &large);
    try graphics.text.measure(&pack, 1, "cat", &small);
    try std.testing.expect(small > 0 and @abs(large - 2 * small) <= 6 << 16);
}

test "a stem is as wide as the weight, with round ends" {
    const bytes = try build(std.testing.allocator, &.{.{ .height = 30, .weight = 4 }});
    defer std.testing.allocator.free(bytes);
    const pack = try graphics.resources.Pack.open(bytes);
    // The stem of l runs from 30 pixels above the baseline to the baseline. Its axis is the edge between columns 2 and 3 of the cell.
    for ([_]i32{ -30, -15, -1 }) |y| {
        const expected = [_]u8{ 0, 255, 255, 255, 255, 0 };
        for (expected, 0..) |value, x| try std.testing.expectEqual(value, sample(&pack, 0, 'l', @intCast(x), y));
    }
    // The pixel center at (1.5, 1.5) from the end is sqrt(4.5) away, and 0.5 + 2 - 2.1213 = 0.3787 of the pixel is covered.
    try std.testing.expectEqual(97, sample(&pack, 0, 'l', 4, 1));
    try std.testing.expectEqual(97, sample(&pack, 0, 'l', 1, -32));
    // Here the center at (0.5, 1.5) is 1.5811 away, which leaves 0.9189.
    try std.testing.expectEqual(234, sample(&pack, 0, 'l', 3, 1));
    try std.testing.expectEqual(0, sample(&pack, 0, 'l', 3, 2));
}

test "round letters are open inside and touch the baseline" {
    const bytes = try build(std.testing.allocator, &.{.{ .height = 60, .weight = 6 }});
    defer std.testing.allocator.free(bytes);
    const pack = try graphics.resources.Pack.open(bytes);
    const view = pack.font(0);
    const middle: i32 = @intCast((view.advance(view.find('o').?) >> 16) / 2 - 1);
    try std.testing.expectEqual(0, sample(&pack, 0, 'o', middle, -20));
    try std.testing.expectEqual(255, sample(&pack, 0, 'o', middle, -1));
    try std.testing.expectEqual(255, sample(&pack, 0, 'o', middle, -40));
    try std.testing.expectEqual(0, sample(&pack, 0, 'o', middle, -50));
}
