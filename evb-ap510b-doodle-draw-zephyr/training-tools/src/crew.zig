const std = @import("std");
const doodle = @import("doodle");
const tours = @import("tour.zig");
const picture = doodle.picture;
const sources = @import("data.zig");
const Data = sources.Data;
const Item = sources.Item;
const stream = @import("stream.zig");

pub const Net = doodle.model.Net;
const labels = doodle.model.labels;
pub const classes = labels.len;

const Worker = struct {
    maker: sources.Maker = .{},
    buffers: Net.Buffers = undefined,
    first: usize = 0,
    third: usize = 0,
    confused: [classes][classes]u32 = undefined,
};

pub const Job = union(enum) {
    /// `margins` has one place for each item, or none when nobody asks for them.
    judge: struct { weights: *const Net.Weights, items: []const Item, margins: []i32 = &.{} },
    draw: struct { items: []const Item, places: []const u32, twist: sources.Twist, seed: ?u64, pass: u64, parts: usize, out: []u8 },
};

pub const Part = enum { learn, check, @"test" };
const draw_chunk = 64;
const block_records = 8192;

pub const Crew = struct {
    data: *const Data,
    workers: []*Worker,
    next: std.atomic.Value(usize) = .init(0),

    /// `threads` 0 gives one worker for each processor.
    pub fn init(arena: std.mem.Allocator, data: *const Data, threads: usize) !Crew {
        const workers = try arena.alloc(*Worker, @min(if (threads == 0) try std.Thread.getCpuCount() else threads, 64));
        for (workers) |*worker| {
            worker.* = try arena.create(Worker);
            worker.*.* = .{};
        }
        return .{ .data = data, .workers = workers };
    }

    pub fn run(self: *Crew, job: *const Job) !void {
        self.next.store(0, .monotonic);
        var threads: [64]std.Thread = undefined;
        const extra = self.workers.len - 1;
        for (threads[0..extra], self.workers[1..]) |*thread, worker| thread.* = try std.Thread.spawn(.{}, labour, .{ self, worker, job });
        labour(self, self.workers[0], job);
        for (threads[0..extra]) |thread| thread.join();
    }

    fn labour(self: *Crew, worker: *Worker, job: *const Job) void {
        switch (job.*) {
            .judge => |task| {
                worker.first = 0;
                worker.third = 0;
                for (&worker.confused) |*row| @memset(row, 0);
                while (true) {
                    const place = self.next.fetchAdd(1, .monotonic);
                    if (place >= task.items.len) break;
                    const item = task.items[place];
                    var drawn: picture.Picture = undefined;
                    worker.maker.make(self.data, item, .{}, null, &drawn);
                    var scores: [classes]i32 = undefined;
                    Net.infer(task.weights, &drawn, &worker.buffers, &scores);
                    if (task.margins.len != 0) task.margins[place] = tours.margin(&scores, item.class);
                    const guesses = doodle.scores.rank(&scores);
                    worker.confused[item.class][guesses[0].class] += 1;
                    worker.first += @intFromBool(guesses[0].class == item.class);
                    for (guesses) |guess| worker.third += @intFromBool(guess.class == item.class);
                }
            },
            .draw => |task| while (true) {
                const start = self.next.fetchAdd(1, .monotonic) * draw_chunk;
                if (start >= task.places.len) break;
                const end = @min(task.places.len, start + draw_chunk);
                for (task.places[start..end], start..) |place, index| {
                    const seed: ?u64 = if (task.seed) |seed| stream.seed_of(seed, task.pass, place) else null;
                    const bytes = stream.record_bytes(task.parts);
                    stream.record(&worker.maker, self.data, task.items[place], task.twist, seed, task.out[index * bytes ..][0..bytes]);
                }
            },
        }
    }

    pub fn right(self: *const Crew) struct { usize, usize } {
        var first: usize = 0;
        var third: usize = 0;
        for (self.workers) |worker| {
            first += worker.first;
            third += worker.third;
        }
        return .{ first, third };
    }
};

/// Writes the header and the records of one part. The learning drawings come once in each pass, turned and stretched, in an order
/// of that pass. The other parts come once, as the files have them. `pieces` is 1 for whole pictures and 3 for pictures in three
/// parts by the order of drawing.
pub fn pour(crew: *Crew, arena: std.mem.Allocator, out: *std.Io.Writer, part: Part, passes: usize, seed: u64, twist: sources.Twist, pieces: usize) !void {
    const items = switch (part) {
        .learn => crew.data.learn,
        .check => crew.data.check,
        .@"test" => crew.data.final,
    };
    const rounds = if (part == .learn) passes else 1;
    try out.writeAll(&stream.header(@as(u64, items.len) * rounds, @intCast(pieces)));
    const order = try arena.alloc(u32, items.len);
    const bytes = stream.record_bytes(pieces);
    const block = try arena.alloc(u8, @as(usize, @min(items.len, block_records)) * bytes);
    for (0..rounds) |pass| {
        if (part == .learn) stream.shuffle(order, seed, pass) else for (order, 0..) |*place, index| {
            place.* = @intCast(index);
        }
        var first: usize = 0;
        while (first < items.len) : (first += block_records) {
            const places = order[first..@min(items.len, first + block_records)];
            try crew.run(&.{ .draw = .{ .items = items, .places = places, .twist = twist, .seed = if (part == .learn) seed else null, .pass = pass, .parts = pieces, .out = block } });
            try out.writeAll(block[0 .. places.len * bytes]);
        }
    }
    try out.flush();
}

pub fn percent(part: usize, whole: usize) f64 {
    return 100 * @as(f64, @floatFromInt(part)) / @as(f64, @floatFromInt(whole));
}

/// The right first guesses and the right top threes of the 8-bit network.
pub fn count(crew: *Crew, weights: *const Net.Weights, items: []const Item) !struct { usize, usize } {
    try crew.run(&.{ .judge = .{ .weights = weights, .items = items } });
    return crew.right();
}

/// Prints the right guesses of the 8-bit network.
pub fn judge(crew: *Crew, weights: *const Net.Weights, items: []const Item, name: []const u8, detail: bool) !void {
    const right = try count(crew, weights, items);
    std.debug.print("8 bit, {d} {s} drawings: first guess right {d} ({d:.2}%), top three right {d} ({d:.2}%)\n", .{ items.len, name, right[0], percent(right[0], items.len), right[1], percent(right[1], items.len) });
    if (!detail) return;
    var confused: [classes][classes]u32 = undefined;
    for (&confused, 0..) |*row, class| {
        for (row, 0..) |*cell, guess| {
            cell.* = 0;
            for (crew.workers) |worker| cell.* += worker.confused[class][guess];
        }
    }
    var order: [classes]usize = undefined;
    for (&order, 0..) |*class, index| class.* = index;
    const Sorter = struct {
        table: *const [classes][classes]u32,
        fn less(self: @This(), a: usize, b: usize) bool {
            return self.table[a][a] < self.table[b][b];
        }
    };
    std.mem.sort(usize, &order, Sorter{ .table = &confused }, Sorter.less);
    std.debug.print("objects from the hardest, with the wrong guess that each gets most:\n", .{});
    for (order) |class| {
        var all: u32 = 0;
        var worst: usize = if (class == 0) 1 else 0;
        for (confused[class], 0..) |cell, guess| {
            all += cell;
            if (guess != class and cell > confused[class][worst]) worst = guess;
        }
        std.debug.print("  {s}: {d:.1}% right, {d:.1}% {s}\n", .{ labels[class], percent(confused[class][class], all), percent(confused[class][worst], all), labels[worst] });
    }
}

const drawn_once = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 'B', 'R', 1, 9, 9, 9, 9, 2, 0 } ++ [_]u8{ 3, 0, 10, 200, 90, 20, 40, 220 } ++ [_]u8{ 1, 0, 70, 80 };

const record_bytes = stream.record_bytes(1);

fn poured(arena: std.mem.Allocator, data: *const Data, threads: usize, part: Part, passes: usize) ![]const u8 {
    var crew = try Crew.init(arena, data, threads);
    var out: std.Io.Writer.Allocating = .init(arena);
    try pour(&crew, arena, &out.writer, part, passes, 9, .{ .turn = 0.3, .stretch = 0.2 }, 1);
    return out.written();
}

test "the learning drawings pour out once in each pass, in an order of its own, whatever the count of workers" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var data: Data = undefined;
    for (&data.files) |*file| file.* = &drawn_once;
    var learn: [150]Item = undefined;
    for (&learn, 0..) |*item, index| item.* = .{ .class = @intCast(index), .offset = 0 };
    var check: [3]Item = .{ .{ .class = 4, .offset = 0 }, .{ .class = 5, .offset = 0 }, .{ .class = 6, .offset = 0 } };
    data.learn = &learn;
    data.check = &check;
    data.final = check[0..1];

    const alone = try poured(arena, &data, 1, .learn, 2);
    const together = try poured(arena, &data, 3, .learn, 2);
    try std.testing.expectEqualSlices(u8, alone, together);
    try std.testing.expectEqual(stream.header_bytes + 300 * record_bytes, alone.len);
    try std.testing.expectEqualSlices(u8, &stream.header(300, 1), alone[0..stream.header_bytes]);
    var orders: [2][150]u16 = undefined;
    for (&orders, 0..) |*order, pass| {
        var seen: [150]bool = @splat(false);
        for (order, 0..) |*class, index| {
            class.* = std.mem.readInt(u16, alone[stream.header_bytes + (pass * 150 + index) * record_bytes ..][0..2], .little);
            try std.testing.expect(!seen[class.*]);
            seen[class.*] = true;
        }
    }
    try std.testing.expect(!std.mem.eql(u16, &orders[0], &orders[1]));

    const checked = try poured(arena, &data, 2, .check, 2);
    try std.testing.expectEqual(stream.header_bytes + 3 * record_bytes, checked.len);
    const maker = try arena.create(sources.Maker);
    maker.* = .{};
    var plain: [record_bytes]u8 = undefined;
    stream.record(maker, &data, check[1], .{}, null, &plain);
    try std.testing.expectEqualSlices(u8, &plain, checked[stream.header_bytes + record_bytes ..][0..record_bytes]);
    try std.testing.expectEqual(stream.header_bytes + record_bytes, (try poured(arena, &data, 2, .@"test", 1)).len);

    var crew = try Crew.init(arena, &data, 2);
    var out: std.Io.Writer.Allocating = .init(arena);
    try pour(&crew, arena, &out.writer, .check, 1, 9, .{}, 3);
    try std.testing.expectEqual(stream.header_bytes + 3 * stream.record_bytes(3), out.written().len);
    try std.testing.expectEqualSlices(u8, &stream.header(3, 3), out.written()[0..stream.header_bytes]);
}
