//! Makes the drawings of two names that "Quick, Draw!" does not have: the heart and the stick figure. The drawn people of its
//! name "yoga" that stand upright join the stick figures.
const std = @import("std");
const doodle = @import("doodle");
const picture = doodle.picture;
const characters = @import("characters.zig");
const pens = @import("pens.zig");
const quickdraw = @import("quickdraw.zig");

pub const heart = "heart";
pub const person = "stick figure";
/// The file of the game that holds the drawn people.
pub const people_file = "yoga";

/// One drawing with a height of about 1, before `pens.vary` bends it.
const Figure = struct {
    dots: [quickdraw.max_points]pens.Dot = undefined,
    ends: [quickdraw.max_strokes]u16 = undefined,
    count: usize = 0,
    strokes: usize = 0,

    fn to(self: *Figure, x: f32, y: f32) void {
        self.dots[self.count] = .{ .x = x, .y = y };
        self.count += 1;
    }

    fn lift(self: *Figure) void {
        self.ends[self.strokes] = @intCast(self.count);
        self.strokes += 1;
    }

    fn sample(self: *const Figure) pens.Sample {
        return .{ .class = 0, .held = false, .font = false, .dots = self.dots[0..self.count], .ends = self.ends[0..self.strokes] };
    }
};

fn between(random: std.Random, low: f32, high: f32) f32 {
    return low + (high - low) * random.float(f32);
}

fn chance(random: std.Random, percent: u32) bool {
    return random.uintLessThan(u32, 100) < percent;
}

const half_dots = 17;

/// One side of a heart, from the dip between its arcs to its tip.
fn half(random: std.Random, side: f32, wide: f32, dip: f32, belly: f32) [half_dots]pens.Dot {
    const edge = side * wide / 2;
    const upper = [4]pens.Dot{
        .{ .x = 0, .y = dip },
        .{ .x = edge * between(random, 0.05, 0.45), .y = dip - between(random, 0.18, 0.42) },
        .{ .x = edge * between(random, 0.92, 1.12), .y = belly - between(random, 0.22, 0.5) },
        .{ .x = edge, .y = belly },
    };
    const lower = [4]pens.Dot{
        upper[3],
        .{ .x = edge * between(random, 0.88, 1.04), .y = belly + between(random, 0.05, 0.3) },
        .{ .x = edge * between(random, 0.05, 0.5), .y = 1 - between(random, 0.05, 0.35) },
        .{ .x = 0, .y = 1 },
    };
    var dots: [half_dots]pens.Dot = undefined;
    for (&dots, 0..) |*dot, index| {
        const curve = if (index <= half_dots / 2) &upper else &lower;
        const share = @as(f32, @floatFromInt(if (index <= half_dots / 2) index else index - half_dots / 2)) / (half_dots / 2);
        const rest = 1 - share;
        const parts = [4]f32{ rest * rest * rest, 3 * rest * rest * share, 3 * rest * share * share, share * share * share };
        dot.* = .{ .x = 0, .y = 0 };
        for (parts, curve) |part, at| {
            dot.x += part * at.x;
            dot.y += part * at.y;
        }
    }
    return dots;
}

fn draw_heart(random: std.Random, figure: *Figure) void {
    const wide = between(random, 0.8, 1.35);
    const dip = between(random, 0.12, 0.5);
    const belly = between(random, 0.22, 0.42);
    const first: f32 = if (random.boolean()) 1 else -1;
    const one = half(random, first, wide * between(random, 0.93, 1.07), dip, belly);
    const other = half(random, -first, wide * between(random, 0.93, 1.07), dip, belly + between(random, -0.05, 0.05));
    // The hand seldom ends where it began: it stops early or goes a little too far.
    const short = random.uintLessThan(usize, 2);
    const off: pens.Dot = .{ .x = between(random, -0.05, 0.05), .y = between(random, -0.06, 0.06) };
    const style = random.uintLessThan(u32, 100);
    if (style < 25) {
        for (one) |dot| figure.to(dot.x, dot.y);
        figure.lift();
        for (other[0 .. half_dots - short]) |dot| figure.to(dot.x + off.x, dot.y + off.y);
        figure.lift();
    } else if (style < 40) {
        for (0..half_dots) |index| figure.to(one[half_dots - 1 - index].x, one[half_dots - 1 - index].y);
        for (other[1 .. half_dots - short]) |dot| figure.to(dot.x, dot.y);
        figure.lift();
    } else {
        for (one) |dot| figure.to(dot.x, dot.y);
        for (1..half_dots - short) |index| figure.to(other[half_dots - 1 - index].x, other[half_dots - 1 - index].y);
        if (short == 0) figure.to(off.x, dip + off.y);
        figure.lift();
    }
}

fn loop(random: std.Random, figure: *Figure, x: f32, y: f32, wide: f32, tall: f32) void {
    const start = between(random, 0, 2 * std.math.pi);
    const turn: f32 = if (random.boolean()) 1 else -1;
    const all = between(random, 0.93, 1.12) * 2 * std.math.pi;
    const steps = 14;
    for (0..steps + 1) |step| {
        const angle = start + turn * all * @as(f32, @floatFromInt(step)) / steps;
        figure.to(x + wide * @cos(angle), y + tall * @sin(angle));
    }
    figure.lift();
}

fn line(figure: *Figure, from: pens.Dot, to: pens.Dot) void {
    figure.to(from.x, from.y);
    figure.to(to.x, to.y);
    figure.lift();
}

/// The end of an arm or a leg, seen from its start: `angle` 0 points to the side and a quarter turn points down.
fn limb(from: pens.Dot, side: f32, angle: f32, length: f32) pens.Dot {
    return .{ .x = from.x + side * length * @cos(angle), .y = from.y + length * @sin(angle) };
}

fn draw_person(random: std.Random, figure: *Figure) void {
    const radius = between(random, 0.08, 0.2);
    loop(random, figure, 0, radius, radius * between(random, 0.8, 1.2), radius);
    const neck: pens.Dot = .{ .x = between(random, -0.02, 0.02), .y = 2 * radius + between(random, -0.04, 0.03) };
    const hip: pens.Dot = .{ .x = neck.x + between(random, -0.04, 0.04), .y = neck.y + between(random, 0.24, 0.45) };
    const shoulder: pens.Dot = .{ .x = neck.x, .y = neck.y + between(random, 0.01, 0.16) };

    const dressed = chance(random, 8);
    const whole = !dressed and chance(random, 12);
    if (dressed) {
        const flare = between(random, 0.1, 0.22);
        figure.to(neck.x, neck.y);
        figure.to(hip.x - flare, hip.y);
        figure.to(hip.x + flare, hip.y);
        figure.to(neck.x, neck.y);
        figure.lift();
    } else if (!whole) line(figure, neck, hip);

    const reach = between(random, 0.14, 0.34);
    const raise = between(random, -1.1, 1.1);
    const uneven = chance(random, 25);
    var hands: [2]pens.Dot = undefined;
    for (&hands, [2]f32{ -1, 1 }) |*hand, side| {
        const angle = if (uneven) between(random, -1.2, 1.2) else raise + between(random, -0.2, 0.2);
        hand.* = limb(shoulder, side, angle, reach * between(random, 0.85, 1.15));
    }
    if (chance(random, 35)) {
        figure.to(hands[0].x, hands[0].y);
        if (@abs(raise) > 0.25) figure.to(shoulder.x, shoulder.y);
        figure.to(hands[1].x, hands[1].y);
        figure.lift();
    } else {
        const bent = chance(random, 15);
        for (hands, [2]f32{ -1, 1 }) |hand, side| {
            figure.to(shoulder.x, shoulder.y);
            if (bent) figure.to((shoulder.x + hand.x) / 2 + side * 0.03, (shoulder.y + hand.y) / 2 + between(random, -0.08, 0.1));
            figure.to(hand.x, hand.y);
            figure.lift();
        }
    }

    const long = between(random, 0.2, 0.42);
    const spread = between(random, 0.12, 0.75);
    const shoes = chance(random, 20);
    const tent = !dressed and !whole and chance(random, 30);
    for ([2]f32{ -1, 1 }, 0..) |side, index| {
        const top: pens.Dot = if (dressed) .{ .x = hip.x + side * between(random, 0.03, 0.08), .y = hip.y } else hip;
        const foot = limb(top, side, std.math.pi / 2.0 - spread * between(random, 0.8, 1.2) * @as(f32, if (dressed) 0.3 else 1), long * between(random, 0.93, 1.07));
        const toe: pens.Dot = .{ .x = foot.x + side * between(random, 0.04, 0.09), .y = foot.y + between(random, -0.02, 0.02) };
        if (tent and index == 0) {
            if (shoes) figure.to(toe.x, toe.y);
            figure.to(foot.x, foot.y);
            figure.to(top.x, top.y);
            continue;
        }
        if (whole and index == 0) figure.to(neck.x, neck.y);
        if (!tent) figure.to(top.x, top.y);
        figure.to(foot.x, foot.y);
        if (shoes) figure.to(toe.x, toe.y);
        figure.lift();
    }

    if (chance(random, 30)) {
        for ([2]f32{ -1, 1 }) |side| {
            const eye: pens.Dot = .{ .x = side * radius * between(random, 0.25, 0.45), .y = radius * between(random, 0.65, 0.95) };
            line(figure, eye, .{ .x = eye.x + 0.008, .y = eye.y + 0.012 });
        }
        for (0..5) |step| {
            const angle = std.math.pi * (0.2 + 0.15 * @as(f32, @floatFromInt(step)));
            figure.to(radius * 0.5 * @cos(angle), radius * (1.05 + 0.45 * @sin(angle)));
        }
        figure.lift();
    }
}

const Kind = enum { heart, person };
const figure_key: u64 = 1 << 41;

/// `count` drawings of one kind as the records of a Quick, Draw! file. The same count gives the same records.
fn records(arena: std.mem.Allocator, kind: Kind, count: usize) ![]const u8 {
    const storage = try arena.create(quickdraw.Storage);
    const shape = try arena.create(characters.Shape);
    var prng = std.Random.DefaultPrng.init(0x666967757265 + @as(u64, @backingInt(kind)));
    const random = prng.random();
    var bytes: std.ArrayList(u8) = .empty;
    var ready: usize = 0;
    while (ready < count) {
        var figure: Figure = .{};
        switch (kind) {
            .heart => draw_heart(random, &figure),
            .person => draw_person(random, &figure),
        }
        const drawing = pens.vary(random, &figure.sample(), storage) orelse continue;
        if (!characters.shape_of(drawing, shape)) continue;
        try characters.store(arena, &bytes, figure_key | (@as(u64, @backingInt(kind)) << 32) | ready, shape);
        ready += 1;
    }
    return bytes.items;
}

const Box = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,

    fn of(points: []const picture.Point) Box {
        var box: Box = .{ .left = points[0].x, .top = points[0].y, .right = points[0].x, .bottom = points[0].y };
        for (points) |at| {
            box.left = @min(box.left, at.x);
            box.top = @min(box.top, at.y);
            box.right = @max(box.right, at.x);
            box.bottom = @max(box.bottom, at.y);
        }
        return box;
    }

    fn wide(self: Box) i32 {
        return self.right - self.left;
    }

    fn tall(self: Box) i32 {
        return self.bottom - self.top;
    }
};

fn closed(points: []const picture.Point) bool {
    if (points.len < 5) return false;
    const box: Box = .of(points);
    const gap = @max(@abs(points[0].x - points[points.len - 1].x), @abs(points[0].y - points[points.len - 1].y));
    return 3 * gap <= @max(box.wide(), box.tall()) and 2 * @min(box.wide(), box.tall()) >= @max(box.wide(), box.tall());
}

/// True for a person who stands upright: a round head on top, open lines below it and no mat or crossed legs at the bottom.
pub fn standing(drawing: picture.Drawing) bool {
    if (drawing.ends.len < 3 or drawing.ends.len > 9) return false;
    const all: Box = .of(drawing.points);
    const tall = all.tall();
    if (100 * all.wide() > 95 * tall) return false;
    var head = false;
    var low_lines: usize = 0;
    var first: usize = 0;
    for (drawing.ends) |end| {
        const points = drawing.points[first..end];
        first = end;
        if (points.len == 0) continue;
        const box: Box = .of(points);
        const middle = @divTrunc(box.top + box.bottom, 2) - all.top;
        if (closed(points)) {
            if (100 * box.tall() >= 12 * tall and 100 * box.tall() <= 45 * tall and 100 * middle <= 35 * tall) head = true;
            if (100 * middle > 55 * tall and 100 * box.wide() > 15 * tall) return false;
            continue;
        }
        if (100 * box.tall() < 12 * tall and 100 * middle > 75 * tall and 100 * box.wide() > 30 * tall) return false;
        if (100 * (box.bottom - all.top) > 85 * tall and 100 * box.tall() >= 20 * tall) low_lines += 1;
    }
    return head and low_lines != 0 and low_lines <= 3;
}

/// The drawings of `bytes`, a file of the game, that show a standing person.
fn standing_records(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const storage = try arena.create(quickdraw.Storage);
    var kept: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (quickdraw.first(bytes[at..])) |record| : (at += record.size) {
        if (!record.recognized) continue;
        const drawing = quickdraw.drawing(record, storage) orelse continue;
        if (drawing.points.len != 0 and standing(drawing)) try kept.appendSlice(arena, bytes[at..][0..record.size]);
    }
    return kept.items;
}

const hearts = 60_000;
const people = 60_000;

pub fn make(init: std.process.Init, folder: []const u8) !void {
    const arena = init.arena.allocator();
    const directory = try std.Io.Dir.cwd().openDir(init.io, folder, .{});
    const name = people_file ++ ".bin";
    const game = directory.readFileAlloc(init.io, name, arena, .limited(256 * 1024 * 1024)) catch |err| {
        std.debug.print("{s}/{s}: {s}. Run fetch with this folder first\n", .{ folder, name, @errorName(err) });
        return error.MissingData;
    };
    const upright = try standing_records(arena, game);
    try directory.writeFile(init.io, .{ .sub_path = heart ++ ".bin", .data = try records(arena, .heart, hearts) });
    // The people of the game come first, so the test drawings of the name are those of real hands.
    const data = @import("data.zig");
    try directory.writeFile(init.io, .{ .sub_path = person ++ ".bin", .data = try data.join(arena, upright, try records(arena, .person, people), data.test_each + data.check_each) });
}

fn drawings(bytes: []const u8) usize {
    var count: usize = 0;
    var rest = bytes;
    while (quickdraw.first(rest)) |record| : (rest = rest[record.size..]) count += 1;
    return count;
}

test "the made drawings fill the square, differ from each other and are the same each time" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    for ([_]Kind{ .heart, .person }) |kind| {
        const bytes = try records(arena, kind, 300);
        try std.testing.expectEqual(300, drawings(bytes));
        try std.testing.expectEqualSlices(u8, bytes, try records(arena, kind, 300));
        var storage: quickdraw.Storage = .{};
        var rest = bytes;
        var last: []const u8 = &.{};
        while (quickdraw.first(rest)) |record| : (rest = rest[record.size..]) {
            const drawing = quickdraw.drawing(record, &storage).?;
            const box: Box = .of(drawing.points);
            try std.testing.expectEqual(0, box.left);
            try std.testing.expectEqual(0, box.top);
            try std.testing.expectEqual(255, @max(box.right, box.bottom));
            try std.testing.expect(drawing.ends.len >= 1 and drawing.ends.len <= 10);
            try std.testing.expect(!std.mem.eql(u8, last, record.body));
            last = record.body;
        }
    }
}

test "most made people stand, and no heart does" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    for ([_]Kind{ .heart, .person }, [_]usize{ 0, 500 }, [_]usize{ 0, 1000 }) |kind, least, most| {
        const found = drawings(try standing_records(arena, try records(arena, kind, 1000)));
        try std.testing.expect(found >= least and found <= most);
    }
}

const ring = [_]picture.Point{ .{ .x = 50, .y = 0 }, .{ .x = 75, .y = 25 }, .{ .x = 50, .y = 50 }, .{ .x = 25, .y = 25 }, .{ .x = 50, .y = 1 } };
const trunk = [_]picture.Point{ .{ .x = 50, .y = 50 }, .{ .x = 50, .y = 150 } };
const arms = [_]picture.Point{ .{ .x = 10, .y = 80 }, .{ .x = 90, .y = 80 } };
const legs = [_]picture.Point{ .{ .x = 20, .y = 250 }, .{ .x = 50, .y = 150 }, .{ .x = 80, .y = 250 } };
const mat = [_]picture.Point{ .{ .x = 0, .y = 251 }, .{ .x = 100, .y = 252 } };

test "a person with a head, a body, arms and legs stands, and one on a mat or without a head does not" {
    try std.testing.expect(standing(.{ .points = &(ring ++ trunk ++ arms ++ legs), .ends = &.{ 5, 7, 9, 12 } }));
    try std.testing.expect(!standing(.{ .points = &(ring ++ trunk ++ arms ++ legs ++ mat), .ends = &.{ 5, 7, 9, 12, 14 } }));
    try std.testing.expect(!standing(.{ .points = &(trunk ++ arms ++ legs), .ends = &.{ 2, 4, 7 } }));
}
