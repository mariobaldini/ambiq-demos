const std = @import("std");
const doodle = @import("doodle");
const picture = doodle.picture;
const quickdraw = @import("quickdraw.zig");
const sources = @import("data.zig");

pub const header_bytes = 28;

/// A record holds one picture, or three parts of it in the order of drawing.
pub fn record_bytes(parts: usize) usize {
    return 4 + parts * picture.side * picture.side;
}

pub fn header(records: u64, parts: u32) [header_bytes]u8 {
    var bytes: [header_bytes]u8 = undefined;
    bytes[0..8].* = "DOODLE02".*;
    std.mem.writeInt(u32, bytes[8..12], picture.side, .little);
    std.mem.writeInt(u32, bytes[12..16], parts, .little);
    std.mem.writeInt(u32, bytes[16..20], doodle.model.labels.len, .little);
    std.mem.writeInt(u64, bytes[20..28], records, .little);
    return bytes;
}

/// The class in two bytes, the flag of the game, the stroke count up to 255, then the picture or its parts.
pub fn record(maker: *sources.Maker, data: *const sources.Data, item: sources.Item, twist: sources.Twist, seed: ?u64, out: []u8) void {
    const drawn = quickdraw.first(data.files[item.class][item.offset..]).?;
    std.mem.writeInt(u16, out[0..2], item.class, .little);
    out[2] = @intFromBool(drawn.recognized);
    out[3] = @intCast(@min(drawn.strokes, 255));
    maker.make(data, item, twist, seed, out[4..]);
}

pub fn shuffle(order: []u32, seed: u64, pass: u64) void {
    for (order, 0..) |*place, index| place.* = @intCast(index);
    var prng = std.Random.DefaultPrng.init(seed_of(seed, pass, order.len));
    prng.random().shuffle(u32, order);
}

pub fn seed_of(seed: u64, pass: u64, place: u64) u64 {
    return std.hash.int(seed) ^ std.hash.int((pass << 40) | place);
}

test "the header names the format, the side, the parts of a picture, the count of objects and the count of records" {
    const bytes = header(70_000, 3);
    try std.testing.expectEqualStrings("DOODLE02", bytes[0..8]);
    try std.testing.expectEqual(@as(u32, picture.side), std.mem.readInt(u32, bytes[8..12], .little));
    try std.testing.expectEqual(@as(u32, 3), std.mem.readInt(u32, bytes[12..16], .little));
    try std.testing.expectEqual(@as(u32, doodle.model.labels.len), std.mem.readInt(u32, bytes[16..20], .little));
    try std.testing.expectEqual(@as(u64, 70_000), std.mem.readInt(u64, bytes[20..28], .little));
}

test "a record of three parts holds the drawing in the order of its strokes" {
    const data = one_file();
    const item: sources.Item = .{ .class = 150, .offset = 0 };
    const maker = try std.testing.allocator.create(sources.Maker);
    defer std.testing.allocator.destroy(maker);
    maker.* = .{};
    var whole: [record_bytes(1)]u8 = undefined;
    var parts: [record_bytes(3)]u8 = undefined;
    record(maker, &data, item, .{}, null, &whole);
    record(maker, &data, item, .{}, null, &parts);
    try std.testing.expectEqualSlices(u8, whole[0..4], parts[0..4]);
    const pixels = picture.side * picture.side;
    var expected: [3]picture.Picture = undefined;
    var scratch: picture.Scratch = undefined;
    // The file gives x from 10 to 200 and y from 20 to 220 for the first stroke, then one point.
    const points = [_]picture.Point{ .{ .x = 10, .y = 20 }, .{ .x = 200, .y = 40 }, .{ .x = 90, .y = 220 }, .{ .x = 70, .y = 80 } };
    picture.render_parts(3, .{ .points = &points, .ends = &.{ 3, 4 } }, &scratch, &expected);
    for (&expected, 0..) |*part, index| try std.testing.expectEqualSlices(u8, part, parts[4 + index * pixels ..][0..pixels]);
    try std.testing.expect(!std.mem.eql(u8, &expected[0], &expected[2]));
}

const two_strokes = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 'B', 'R', 1, 9, 9, 9, 9, 2, 0 } ++ [_]u8{ 3, 0, 10, 200, 90, 20, 40, 220 } ++ [_]u8{ 1, 0, 70, 80 };

fn one_file() sources.Data {
    var data: sources.Data = undefined;
    for (&data.files) |*file| file.* = &two_strokes;
    return data;
}

test "a record holds the class, the flag, the stroke count and the picture of the drawing" {
    const data = one_file();
    const item: sources.Item = .{ .class = 150, .offset = 0 };
    const maker = try std.testing.allocator.create(sources.Maker);
    defer std.testing.allocator.destroy(maker);
    maker.* = .{};
    var expected: picture.Picture = undefined;
    maker.make(&data, item, .{}, null, &expected);
    var bytes: [record_bytes(1)]u8 = undefined;
    record(maker, &data, item, .{}, null, &bytes);
    try std.testing.expectEqual(@as(u16, 150), std.mem.readInt(u16, bytes[0..2], .little));
    try std.testing.expectEqual(@as(u8, 1), bytes[2]);
    try std.testing.expectEqual(@as(u8, 2), bytes[3]);
    try std.testing.expectEqualSlices(u8, &expected, bytes[4..]);
    var inked: usize = 0;
    for (expected) |value| inked += @intFromBool(value != 0);
    try std.testing.expect(inked > 60);
}

test "a seed turns the drawing of a record, and the same seed gives the same record" {
    const data = one_file();
    const item: sources.Item = .{ .class = 7, .offset = 0 };
    const maker = try std.testing.allocator.create(sources.Maker);
    defer std.testing.allocator.destroy(maker);
    maker.* = .{};
    var plain: [record_bytes(1)]u8 = undefined;
    var turned: [record_bytes(1)]u8 = undefined;
    var again: [record_bytes(1)]u8 = undefined;
    record(maker, &data, item, .{ .turn = 0.3, .stretch = 0.2 }, null, &plain);
    record(maker, &data, item, .{ .turn = 0.3, .stretch = 0.2 }, 5, &turned);
    record(maker, &data, item, .{ .turn = 0.3, .stretch = 0.2 }, 5, &again);
    try std.testing.expectEqualSlices(u8, &turned, &again);
    try std.testing.expect(!std.mem.eql(u8, &plain, &turned));
}

test "an order holds every place once, and each pass has its own order" {
    var first: [1000]u32 = undefined;
    var second: [1000]u32 = undefined;
    var repeat: [1000]u32 = undefined;
    shuffle(&first, 3, 0);
    shuffle(&second, 3, 1);
    shuffle(&repeat, 3, 0);
    try std.testing.expectEqualSlices(u32, &first, &repeat);
    try std.testing.expect(!std.mem.eql(u32, &first, &second));
    var seen: [1000]bool = @splat(false);
    for (first) |place| {
        try std.testing.expect(!seen[place]);
        seen[place] = true;
    }
}

test "the seed of a record differs for each place and each pass" {
    try std.testing.expect(seed_of(1, 0, 5) != seed_of(1, 0, 6));
    try std.testing.expect(seed_of(1, 0, 5) != seed_of(1, 1, 5));
    try std.testing.expect(seed_of(1, 0, 5) != seed_of(2, 0, 5));
}
