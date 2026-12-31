const std = @import("std");
const doodle = @import("doodle");
const picture = doodle.picture;
const labels = doodle.model.labels;
const quickdraw = @import("quickdraw.zig");
const characters = @import("characters.zig");
const figures = @import("figures.zig");

/// The first drawings of each file never take part in learning: the test drawings, then the drawings that choose settings.
pub const test_each = 100;
pub const check_each = 300;

pub const Item = struct { class: u16, offset: u32 };

pub const Data = struct {
    files: [labels.len][]const u8,
    learn: []Item,
    check: []Item,
    final: []Item,

    pub fn load(init: std.process.Init, folder: []const u8, each: usize, unrecognized: bool) !Data {
        const arena = init.arena.allocator();
        var data: Data = undefined;
        var learn: std.ArrayList(Item) = .empty;
        var check: std.ArrayList(Item) = .empty;
        var final: std.ArrayList(Item) = .empty;
        const directory = std.Io.Dir.cwd().openDir(init.io, folder, .{}) catch |err| {
            std.debug.print("{s}: {s}. Run fetch with this folder first\n", .{ folder, @errorName(err) });
            return err;
        };
        for (labels, &data.files, 0..) |label, *file, class| {
            const name = try std.fmt.allocPrint(arena, "{s}.bin", .{label});
            file.* = directory.readFileAlloc(init.io, name, arena, .limited(256 * 1024 * 1024)) catch |err| {
                std.debug.print("{s}/{s}: {s}. Fetch the Quick, Draw! files first\n", .{ folder, name, @errorName(err) });
                return error.MissingData;
            };
            const beside: ?[]const u8 = if (std.mem.eql(u8, label, characters.circle)) characters.circle_file ++ ".bin" else if (std.mem.eql(u8, label, characters.wheel)) characters.wheel_file ++ ".bin" else null;
            if (beside) |extra| {
                const more = directory.readFileAlloc(init.io, extra, arena, .limited(256 * 1024 * 1024)) catch |err| {
                    std.debug.print("{s}/{s}: {s}. Run the characters command with this folder first\n", .{ folder, extra, @errorName(err) });
                    return error.MissingData;
                };
                file.* = try join(arena, file.*, more, test_each + check_each);
            }
            var at: usize = 0;
            var index: usize = 0;
            var learned: usize = 0;
            while (quickdraw.first(file.*[at..])) |record| : ({
                at += record.size;
                index += 1;
            }) {
                const item: Item = .{ .class = @intCast(class), .offset = @intCast(at) };
                if (index < test_each) {
                    try final.append(arena, item);
                } else if (index < test_each + check_each) {
                    try check.append(arena, item);
                } else if (learned < each and (record.recognized or unrecognized)) {
                    try learn.append(arena, item);
                    learned += 1;
                }
            }
            if (index < test_each + check_each or learned == 0) {
                std.debug.print("{s}/{s}: only {d} drawings. Fetch more bytes of this file\n", .{ folder, name, index });
                return error.MissingData;
            }
            try fill(arena, &learn, learn.items.len - learned, each);
        }
        data.learn = learn.items;
        data.check = check.items;
        data.final = final.items;
        return data;
    }
};

fn move(bytes: *std.ArrayList(u8), rest: *[]const u8) bool {
    const record = quickdraw.first(rest.*) orelse return false;
    bytes.appendSliceAssumeCapacity(rest.*[0..record.size]);
    rest.* = rest.*[record.size..];
    return true;
}

/// The records of `own` with those of `more` among its learning drawings: the first `head` records stay first, then the two
/// files take turns, and the longer one ends alone. So a learning that takes the first drawings of a class gets both kinds.
pub fn join(arena: std.mem.Allocator, own: []const u8, more: []const u8, head: usize) ![]const u8 {
    var bytes: std.ArrayList(u8) = .empty;
    try bytes.ensureTotalCapacity(arena, own.len + more.len);
    var rest = [2][]const u8{ own, more };
    for (0..head) |_| {
        if (!move(&bytes, &rest[0])) break;
    }
    while (true) {
        const first = move(&bytes, &rest[0]);
        const second = move(&bytes, &rest[1]);
        if (!first and !second) return bytes.items;
    }
}

/// Gives the learning drawings from `first` again until they are `each`. The learning then sees every object as often, and
/// each repeat is turned and stretched in its own way.
fn fill(arena: std.mem.Allocator, learn: *std.ArrayList(Item), first: usize, each: usize) !void {
    const own = learn.items.len - first;
    for (own..@max(own, each)) |index| try learn.append(arena, learn.items[first + index % own]);
}

/// `shake` is how far a finger misses its way, as a share of the drawing's longer side. `quick` is the most that a quick hand
/// leaves out, from 0 to 1.
pub const Twist = struct { turn: f32 = 0, stretch: f32 = 0, shake: f32 = 0, quick: f32 = 0 };

/// A finger on a small screen: slow waves bend the lines, and each stroke lands a little beside its place.
const Shake = struct {
    waves: [3]Wave = undefined,
    most: f32,

    const Wave = struct { across: f32, down: f32, phase: f32, x: f32, y: f32 };

    fn init(random: std.Random, share: f32) Shake {
        var shake: Shake = .{ .most = 255 * share };
        for (&shake.waves) |*wave| {
            const heading = 2 * std.math.pi * random.float(f32);
            const rate = 2 * std.math.pi / (255 * (0.4 + 0.8 * random.float(f32)));
            wave.* = .{
                .across = rate * @cos(heading),
                .down = rate * @sin(heading),
                .phase = 2 * std.math.pi * random.float(f32),
                .x = shake.either(random) / 2,
                .y = shake.either(random) / 2,
            };
        }
        return shake;
    }

    fn either(self: *const Shake, random: std.Random) f32 {
        return self.most * (2 * random.float(f32) - 1);
    }

    fn at(self: *const Shake, x: f32, y: f32) [2]f32 {
        var off: [2]f32 = .{ 0, 0 };
        for (self.waves) |wave| {
            const swing = @sin(wave.across * x + wave.down * y + wave.phase);
            off[0] += wave.x * swing;
            off[1] += wave.y * swing;
        }
        return off;
    }
};

/// A quick hand on a small screen leaves out small lines and cuts corners. `amount` 0 changes nothing and 1 the most: fewer
/// than half of the lines go, and a corner is cut by a twentieth of the square. The longest line always stays.
fn quick(random: std.Random, drawing: picture.Drawing, amount: f32, drop: bool, moved: *[quickdraw.max_points]picture.Point, ends: *[quickdraw.max_strokes]u16) picture.Drawing {
    const level = amount * random.float(f32);
    var gone: std.StaticBitSet(quickdraw.max_strokes) = .empty;
    if (drop) {
        const count: f32 = @floatFromInt(drawing.ends.len);
        for (0..@intFromFloat(@floor(0.5 * count * level))) |_| {
            var shortest: ?usize = null;
            var least: f32 = std.math.inf(f32);
            for (0..drawing.ends.len) |stroke| {
                const long = length(stroke_of(drawing, stroke));
                if (!gone.isSet(stroke) and long < least) {
                    least = long;
                    shortest = stroke;
                }
            }
            gone.set(shortest.?);
        }
    }
    var count: usize = 0;
    var strokes: usize = 0;
    for (0..drawing.ends.len) |stroke| {
        if (gone.isSet(stroke)) continue;
        const points = stroke_of(drawing, stroke);
        // A small ring stays a ring: the limit of a line follows its own size.
        const limit = @min(255 * 0.05 * level, extent(points) / 8);
        var last: usize = 0;
        for (points, 0..) |at, index| {
            const keep = index == 0 or index + 1 == points.len or limit == 0 or strays(points[last .. index + 2], limit);
            if (!keep) continue;
            moved[count] = at;
            count += 1;
            last = index;
        }
        ends[strokes] = @intCast(count);
        strokes += 1;
    }
    return .{ .points = moved[0..count], .ends = ends[0..strokes] };
}

fn stroke_of(drawing: picture.Drawing, stroke: usize) []const picture.Point {
    return drawing.points[if (stroke == 0) 0 else drawing.ends[stroke - 1]..drawing.ends[stroke]];
}

fn between(a: picture.Point, b: picture.Point) f32 {
    const across: f32 = @floatFromInt(b.x - a.x);
    const down: f32 = @floatFromInt(b.y - a.y);
    return @sqrt(across * across + down * down);
}

fn length(points: []const picture.Point) f32 {
    var sum: f32 = 0;
    for (points[0..points.len -| 1], points[@min(1, points.len)..]) |from, to| sum += between(from, to);
    return sum;
}

fn extent(points: []const picture.Point) f32 {
    var most: f32 = 0;
    for (points) |at| most = @max(most, between(points[0], at));
    return most;
}

/// True when a point of `points` is farther than `limit` from the straight line between the first and the last.
fn strays(points: []const picture.Point, limit: f32) bool {
    const first = points[0];
    const last = points[points.len - 1];
    const long = between(first, last);
    for (points[1 .. points.len - 1]) |at| {
        if (long == 0) {
            if (between(first, at) > limit) return true;
            continue;
        }
        const ax: f32 = @floatFromInt(last.x - first.x);
        const ay: f32 = @floatFromInt(last.y - first.y);
        const bx: f32 = @floatFromInt(at.x - first.x);
        const by: f32 = @floatFromInt(at.y - first.y);
        if (@abs(ax * by - ay * bx) > limit * long) return true;
    }
    return false;
}

/// The strokes of a made file come in the order of the tool that traced them, not in the order of a hand. Learning must not
/// rely on that order: it sees the strokes of a character in any order and from either end, and those of a word from either end.
const Order = enum { hand, any, any_end };
const orders = table: {
    @setEvalBranchQuota(100_000);
    var list: [labels.len]Order = undefined;
    for (&list, labels) |*order, label| {
        order.* = if (!characters.made(label)) .hand else if (std.mem.startsWith(u8, label, "letter ") or std.mem.startsWith(u8, label, "number ")) .any else .any_end;
    }
    break :table list;
};

/// A character that loses a line is another character, so only the drawings of things lose some.
const may_lose = table: {
    @setEvalBranchQuota(100_000);
    var list: [labels.len]bool = undefined;
    for (&list, labels, orders) |*may, label, order| may.* = order == .hand or std.mem.eql(u8, label, figures.person);
    break :table list;
};

pub const Maker = struct {
    storage: quickdraw.Storage = .{},
    moved: [quickdraw.max_points]picture.Point = undefined,
    ends: [quickdraw.max_strokes]u16 = undefined,
    quick_points: [quickdraw.max_points]picture.Point = undefined,
    quick_ends: [quickdraw.max_strokes]u16 = undefined,
    scratch: picture.Scratch = undefined,
    parts: [most_parts]picture.Picture = undefined,

    pub const most_parts = 3;
    const pixels = picture.side * picture.side;

    fn render(self: *Maker, drawing: picture.Drawing, out: []u8) void {
        switch (out.len) {
            pixels => picture.render(drawing, &self.scratch, out[0..pixels]),
            most_parts * pixels => {
                picture.render_parts(most_parts, drawing, &self.scratch, &self.parts);
                for (&self.parts, 0..) |*part, index| @memcpy(out[index * pixels ..][0..pixels], part);
            },
            else => unreachable,
        }
    }

    /// Draws one item as one picture, or as three parts in the order of drawing. A seed turns and stretches the drawing by a
    /// random amount inside `twist`.
    pub fn make(self: *Maker, data: *const Data, item: Item, twist: Twist, seed: ?u64, out: []u8) void {
        const record = quickdraw.first(data.files[item.class][item.offset..]).?;
        const whole = quickdraw.drawing(record, &self.storage) orelse {
            @memset(out, 0);
            return;
        };
        const chosen = seed orelse return self.render(whole, out);
        var prng = std.Random.DefaultPrng.init(chosen);
        const random = prng.random();
        const plain = if (twist.quick > 0)
            quick(random, whole, twist.quick, may_lose[item.class], &self.quick_points, &self.quick_ends)
        else
            whole;
        const angle = twist.turn * (2 * random.float(f32) - 1);
        const wide = @exp(twist.stretch * (2 * random.float(f32) - 1));
        const tall = @exp(twist.stretch * (2 * random.float(f32) - 1));
        // Eight steps for each unit of the file keep the rounding of the moved points below the brush.
        const a = 8 * wide * @cos(angle);
        const b = -8 * tall * @sin(angle);
        const c = 8 * wide * @sin(angle);
        const d = 8 * tall * @cos(angle);
        const shake: ?Shake = if (twist.shake > 0) .init(random, twist.shake) else null;
        var sequence: [quickdraw.max_strokes]u16 = undefined;
        for (sequence[0..plain.ends.len], 0..) |*stroke, index| stroke.* = @intCast(index);
        const order = orders[item.class];
        if (order == .any) random.shuffle(u16, sequence[0..plain.ends.len]);
        var count: usize = 0;
        for (sequence[0..plain.ends.len], self.ends[0..plain.ends.len]) |stroke, *end| {
            const points = plain.points[if (stroke == 0) 0 else plain.ends[stroke - 1]..plain.ends[stroke]];
            const backwards = order != .hand and random.boolean();
            const beside: [2]f32 = if (shake) |known| .{ known.either(random) / 2, known.either(random) / 2 } else .{ 0, 0 };
            for (0..points.len) |index| {
                const from = points[if (backwards) points.len - 1 - index else index];
                var x: f32 = @floatFromInt(from.x - 128);
                var y: f32 = @floatFromInt(from.y - 128);
                if (shake) |known| {
                    const off = known.at(x, y);
                    x += off[0] + beside[0];
                    y += off[1] + beside[1];
                }
                self.moved[count] = .{ .x = @intFromFloat(@round(a * x + b * y)), .y = @intFromFloat(@round(c * x + d * y)) };
                count += 1;
            }
            end.* = @intCast(count);
        }
        self.render(.{ .points = self.moved[0..count], .ends = self.ends[0..plain.ends.len] }, out);
    }
};

test "a quick hand leaves out some small lines, keeps the longest and cuts corners by less than its limit" {
    const wave = comptime points: {
        var list: [60]picture.Point = undefined;
        for (&list, 0..) |*at, index| at.* = .{ .x = 4 * index, .y = 100 + @as(i32, if (index % 2 == 0) 0 else 6) };
        break :points list;
    };
    const dash = [_]picture.Point{ .{ .x = 20, .y = 200 }, .{ .x = 30, .y = 210 } };
    const drawing: picture.Drawing = .{ .points = &(wave ++ dash ++ dash ++ dash ++ dash), .ends = &.{ 60, 62, 64, 66, 68 } };
    var moved: [quickdraw.max_points]picture.Point = undefined;
    var ends: [quickdraw.max_strokes]u16 = undefined;
    var prng = std.Random.DefaultPrng.init(3);
    var fewest: usize = 5;
    var shortest: usize = 60;
    for (0..200) |_| {
        const got = quick(prng.random(), drawing, 1, true, &moved, &ends);
        try std.testing.expect(got.ends.len >= 3 and got.ends.len <= 5);
        try std.testing.expectEqual(got.points.len, got.ends[got.ends.len - 1]);
        try std.testing.expectEqual(wave[0], got.points[0]);
        try std.testing.expectEqual(wave[59], got.points[got.ends[0] - 1]);
        fewest = @min(fewest, got.ends.len);
        shortest = @min(shortest, got.ends[0]);
        const whole = quick(prng.random(), drawing, 1, false, &moved, &ends);
        try std.testing.expectEqual(5, whole.ends.len);
        const same = quick(prng.random(), drawing, 0, true, &moved, &ends);
        try std.testing.expectEqualSlices(picture.Point, drawing.points, same.points);
        try std.testing.expectEqualSlices(u16, drawing.ends, same.ends);
    }
    try std.testing.expectEqual(3, fewest);
    try std.testing.expectEqual(2, shortest);
}

test "a quick hand keeps a corner that is larger than its limit, and the shape of a small ring" {
    const corner = [_]picture.Point{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 120 }, .{ .x = 0, .y = 255 }, .{ .x = 90, .y = 255 } };
    const ring = [_]picture.Point{ .{ .x = 50, .y = 50 }, .{ .x = 60, .y = 50 }, .{ .x = 60, .y = 60 }, .{ .x = 50, .y = 60 }, .{ .x = 50, .y = 50 } };
    var moved: [quickdraw.max_points]picture.Point = undefined;
    var ends: [quickdraw.max_strokes]u16 = undefined;
    var prng = std.Random.DefaultPrng.init(4);
    for (0..100) |_| {
        const got = quick(prng.random(), .{ .points = &(corner ++ ring), .ends = &.{ 4, 9 } }, 1, true, &moved, &ends);
        try std.testing.expectEqual(2, got.ends.len);
        try std.testing.expect(std.mem.indexOfScalar(u8, &.{ 3, 4 }, @intCast(got.ends[0])) != null);
        try std.testing.expectEqual(corner[2], got.points[got.ends[0] - 2]);
        try std.testing.expectEqual(5, got.ends[1] - got.ends[0]);
    }
}

test "a shaking finger bends a drawing by no more than its share, and its waves differ from place to place" {
    var prng = std.Random.DefaultPrng.init(5);
    var farthest: f32 = 0;
    for (0..200) |_| {
        const shake: Shake = .init(prng.random(), 0.04);
        const here = shake.at(20, 30);
        const there = shake.at(200, 220);
        try std.testing.expect(here[0] != there[0] or here[1] != there[1]);
        for (here ++ there) |off| farthest = @max(farthest, @abs(off));
    }
    try std.testing.expect(farthest > 0.02 * 255 and farthest <= 1.5 * 0.04 * 255);
}

test "a file with few drawings gives them again until each object has the same count" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var learn: std.ArrayList(Item) = .empty;
    for ([_]u32{ 10, 20, 30, 40, 50 }, [_]u16{ 0, 0, 0, 1, 1 }) |offset, class| try learn.append(memory.allocator(), .{ .class = class, .offset = offset });
    try fill(memory.allocator(), &learn, 3, 5);
    try std.testing.expectEqual(8, learn.items.len);
    for ([_]u32{ 40, 50, 40, 50, 40 }, learn.items[3..]) |offset, item| {
        try std.testing.expectEqual(1, item.class);
        try std.testing.expectEqual(offset, item.offset);
    }
    try fill(memory.allocator(), &learn, 3, 4);
    try std.testing.expectEqual(8, learn.items.len);
}

fn class_of(name: []const u8) u16 {
    for (labels, 0..) |label, class| if (std.mem.eql(u8, label, name)) return @intCast(class);
    unreachable;
}

test "learning sees the strokes of a made character in any order, and a drawing of the game as it was drawn" {
    // Level strokes from left to right: at the top, in the middle and at the bottom, and only the outer two.
    const start = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 'Z', 'Z', 1, 9, 9, 9, 9 };
    const three = start ++ [_]u8{ 3, 0 } ++ [_]u8{ 2, 0, 0, 255, 0, 0 } ++ [_]u8{ 2, 0, 0, 255, 120, 120 } ++ [_]u8{ 2, 0, 0, 255, 250, 250 };
    const two = start ++ [_]u8{ 2, 0 } ++ [_]u8{ 2, 0, 0, 255, 0, 0 } ++ [_]u8{ 2, 0, 0, 255, 250, 250 };
    var data: Data = undefined;
    for (&data.files) |*file| file.* = &(three ++ two);
    const maker = try std.testing.allocator.create(Maker);
    defer std.testing.allocator.destroy(maker);
    maker.* = .{};
    const pixels = picture.side * picture.side;
    var first: [3 * pixels]u8 = undefined;
    inline for (.{ "cat", "letter a", "writing" }) |name| {
        const class = class_of(name);
        maker.make(&data, .{ .class = class, .offset = 0 }, .{}, null, &first);
        try std.testing.expect(first[2 * picture.side + 32] != 0);
        try std.testing.expect(first[31 * picture.side + 32] == 0);

        // With three strokes the first part is one whole stroke.
        var rows: [3]bool = @splat(false);
        // With two strokes the first part is the start of the first stroke, so it shows where the pen began.
        var ends: [2]bool = @splat(false);
        for (0..60) |seed| {
            maker.make(&data, .{ .class = class, .offset = 0 }, .{}, seed, &first);
            for ([_]usize{ 2, 31, 61 }, &rows) |row, *seen| seen.* = seen.* or first[row * picture.side + 32] != 0;
            maker.make(&data, .{ .class = class, .offset = three.len }, .{}, seed, &first);
            for ([_]usize{ 5, 58 }, &ends) |column, *seen| {
                for ([_]usize{ 2, 61 }) |row| seen.* = seen.* or first[row * picture.side + column] != 0;
            }
        }
        const human = comptime std.mem.eql(u8, name, "cat");
        const character = comptime std.mem.eql(u8, name, "letter a");
        try std.testing.expectEqual([3]bool{ true, character, character }, rows);
        try std.testing.expectEqual([2]bool{ true, !human }, ends);
    }
}

fn keyed(arena: std.mem.Allocator, keys: []const u64) ![]const u8 {
    const bytes = try arena.alloc(u8, keys.len * 17);
    @memset(bytes, 0);
    for (keys, 0..) |key, index| std.mem.writeInt(u64, bytes[index * 17 ..][0..8], key, .little);
    return bytes;
}

fn expect_keys(expected: []const u64, bytes: []const u8) !void {
    try std.testing.expectEqual(expected.len * 17, bytes.len);
    for (expected, 0..) |key, index| try std.testing.expectEqual(key, std.mem.readInt(u64, bytes[index * 17 ..][0..8], .little));
}

test "the extra drawings of a class take turns with its own learning drawings, after the test drawings" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const more = try keyed(arena, &.{ 100, 101, 102, 103 });
    try expect_keys(&.{ 0, 1, 2, 100, 3, 101, 4, 102, 5, 103 }, try join(arena, try keyed(arena, &.{ 0, 1, 2, 3, 4, 5 }), more, 2));
    try expect_keys(&.{ 0, 1, 2, 100, 101, 102, 103 }, try join(arena, try keyed(arena, &.{ 0, 1, 2 }), more, 2));
    try expect_keys(&.{ 0, 1, 2, 100, 3, 101, 4, 5 }, try join(arena, try keyed(arena, &.{ 0, 1, 2, 3, 4, 5 }), more[0 .. 2 * 17], 2));
}
