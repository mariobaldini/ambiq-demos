const std = @import("std");
const picture = @import("doodle").picture;

/// One drawing of a Quick, Draw! simplified binary file: 8 bytes of key, 2 of country, 1 of recognized, 4 of time and 2 of
/// stroke count, then for each stroke a 16-bit point count, all x bytes and all y bytes.
pub const Record = struct {
    recognized: bool,
    strokes: u16,
    /// The stroke data after the header.
    body: []const u8,
    /// The length of the whole record.
    size: usize,
};

const header = 17;

/// The record at the start of `bytes`, or null where the bytes end before the record does.
pub fn first(bytes: []const u8) ?Record {
    if (bytes.len < header) return null;
    const strokes = std.mem.readInt(u16, bytes[15..17], .little);
    var size: usize = header;
    for (0..strokes) |_| {
        if (bytes.len < size + 2) return null;
        size += 2 + 2 * @as(usize, std.mem.readInt(u16, bytes[size..][0..2], .little));
    }
    if (bytes.len < size) return null;
    return .{ .recognized = bytes[10] != 0, .strokes = strokes, .body = bytes[header..size], .size = size };
}

pub const max_points = 4096;
pub const max_strokes = 256;

pub const Storage = struct {
    points: [max_points]picture.Point = undefined,
    ends: [max_strokes]u16 = undefined,
};

/// The strokes of a record as a drawing in `storage`. A record with more points or strokes than the storage holds gives null.
pub fn drawing(record: Record, storage: *Storage) ?picture.Drawing {
    if (record.strokes > max_strokes) return null;
    var used: usize = 0;
    var at: usize = 0;
    for (storage.ends[0..record.strokes]) |*end| {
        const count: usize = std.mem.readInt(u16, record.body[at..][0..2], .little);
        if (used + count > max_points) return null;
        const across = record.body[at + 2 ..][0..count];
        const down = record.body[at + 2 + count ..][0..count];
        for (storage.points[used..][0..count], across, down) |*point, x, y| point.* = .{ .x = x, .y = y };
        used += count;
        at += 2 + 2 * count;
        end.* = @intCast(used);
    }
    return .{ .points = storage.points[0..used], .ends = storage.ends[0..record.strokes] };
}

const sample = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 'B', 'R', 1, 9, 9, 9, 9, 2, 0 } ++ [_]u8{ 3, 0, 1, 3, 5, 2, 4, 6 } ++ [_]u8{ 1, 0, 7, 8 };

test "a record gives its flag, its stroke count and its length" {
    const record = first(&(sample ++ [_]u8{ 0xaa, 0xbb })).?;
    try std.testing.expect(record.recognized);
    try std.testing.expectEqual(@as(u16, 2), record.strokes);
    try std.testing.expectEqual(sample.len, record.size);
    try std.testing.expectEqual(@as(usize, 12), record.body.len);
}

test "a record that the bytes cut short gives null" {
    for (0..sample.len) |length| try std.testing.expect(first(sample[0..length]) == null);
    try std.testing.expect(first(&sample) != null);
}

test "the strokes of a record become the points of a drawing" {
    var storage: Storage = .{};
    const result = drawing(first(&sample).?, &storage).?;
    try std.testing.expectEqualSlices(u16, &.{ 3, 4 }, result.ends);
    try std.testing.expectEqual(@as(usize, 4), result.points.len);
    try std.testing.expectEqual(picture.Point{ .x = 1, .y = 2 }, result.points[0]);
    try std.testing.expectEqual(picture.Point{ .x = 5, .y = 6 }, result.points[2]);
    try std.testing.expectEqual(picture.Point{ .x = 7, .y = 8 }, result.points[3]);
}

test "a record with more strokes than the storage holds gives null" {
    var bytes: [header + (max_strokes + 1) * 4]u8 = @splat(0);
    std.mem.writeInt(u16, bytes[15..17], max_strokes + 1, .little);
    for (0..max_strokes + 1) |stroke| bytes[header + stroke * 4] = 1;
    var storage: Storage = .{};
    try std.testing.expect(drawing(first(&bytes).?, &storage) == null);
}
