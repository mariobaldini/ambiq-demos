const std = @import("std");
const doodle = @import("doodle");
const check = doodle.check;
const quickdraw = @import("quickdraw.zig");
const Data = @import("data.zig").Data;
const Item = @import("data.zig").Item;

const labels = doodle.model.labels;

/// How far the score of `class` is above every other one. It is negative for a wrong first guess.
pub fn margin(scores: []const i32, class: usize) i32 {
    var best: i32 = std.math.minInt(i32);
    for (scores, 0..) |score, other| {
        if (other != class) best = @max(best, score);
    }
    return scores[class] -| best;
}

/// Stores the test drawing of each name that the network recognizes most clearly, in a mixed order that is always the same.
pub fn store(arena: std.mem.Allocator, data: *const Data, margins: []const i32) ![]const u8 {
    const storage = try arena.create(quickdraw.Storage);
    var clearest: [labels.len]i32 = @splat(0);
    var chosen: [labels.len][]const u8 = undefined;
    for (data.final, margins) |item, value| {
        if (value <= clearest[item.class]) continue;
        const drawing = quickdraw.drawing(quickdraw.first(data.files[item.class][item.offset..]).?, storage) orelse continue;
        var record: [4096]u8 = undefined;
        const size = check.store(&record, item.class, drawing) orelse continue;
        chosen[item.class] = try arena.dupe(u8, record[0..size]);
        clearest[item.class] = value;
    }
    for (clearest, labels) |value, label| if (value == 0) {
        std.debug.print("{s}: the network recognizes no test drawing of it. Train again before you store a tour\n", .{label});
        return error.NothingRecognized;
    };
    var random: std.Random.DefaultPrng = .init(1);
    random.random().shuffle([]const u8, &chosen);
    return std.mem.concat(arena, u8, &chosen);
}

test "the margin of a class is its distance to the best of the others" {
    try std.testing.expectEqual(@as(i32, 6), margin(&.{ 3, 9, -4 }, 1));
    try std.testing.expectEqual(@as(i32, -6), margin(&.{ 3, 9, -4 }, 0));
    try std.testing.expectEqual(@as(i32, 0), margin(&.{ 9, 9, -4 }, 1));
}

/// One record of the drawing files with one stroke of two points, from 0,0 to `end`,0.
fn line(comptime end: u8) [23]u8 {
    var bytes: [23]u8 = @splat(0);
    bytes[10] = 1;
    bytes[15] = 1;
    bytes[17] = 2;
    bytes[20] = end;
    return bytes;
}

const faint = line(10);
const clear = line(20);
const each_file = faint ++ clear;

fn both(data: *Data, items: *[2 * labels.len]Item) void {
    for (&data.files) |*file| file.* = &each_file;
    for (items, 0..) |*item, index| item.* = .{ .class = @intCast(index / 2), .offset = @intCast((index % 2) * faint.len) };
    data.final = items;
}

test "each name gets its clearest drawing once, in a mixed order" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var data: Data = undefined;
    var items: [2 * labels.len]Item = undefined;
    both(&data, &items);
    var margins: [2 * labels.len]i32 = undefined;
    for (&margins, 0..) |*value, index| value.* = if (index % 2 == 0) 5 else 9;

    const bytes = try store(memory.allocator(), &data, &margins);
    const size = 3 + 1 + 2 * 2;
    try std.testing.expectEqual(labels.len * size, bytes.len);
    var seen: [labels.len]bool = @splat(false);
    var moved: usize = 0;
    for (0..labels.len) |place| {
        const record = bytes[place * size ..][0..size];
        const class = std.mem.readInt(u16, record[0..2], .little);
        try std.testing.expect(!seen[class]);
        seen[class] = true;
        moved += @intFromBool(class != place);
        try std.testing.expectEqualSlices(u8, &.{ 1, 2, 0, 20, 0, 0 }, record[2..]);
    }
    try std.testing.expect(moved > labels.len / 2);
    try std.testing.expectEqualSlices(u8, bytes, try store(memory.allocator(), &data, &margins));
}

test "a name without a recognized drawing is refused" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var data: Data = undefined;
    var items: [2 * labels.len]Item = undefined;
    both(&data, &items);
    var margins: [2 * labels.len]i32 = @splat(3);
    margins[8] = 0;
    margins[9] = -4;
    try std.testing.expectError(error.NothingRecognized, store(memory.allocator(), &data, &margins));
}
