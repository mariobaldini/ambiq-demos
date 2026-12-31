//! Characters that people wrote with a pen on a tablet, and the characters of stroke fonts. Their strokes are those of a
//! hand: sharp corners, a 1 with a flag and a foot, a 7 with a bar. The thinned scans of EMNIST lack these, and a network
//! that learns only from the scans takes the digits and letters of a finger for objects.
const std = @import("std");
const picture = @import("doodle").picture;
const quickdraw = @import("quickdraw.zig");

pub const Dot = struct { x: f32, y: f32 };

pub const Sample = struct {
    /// The class of EMNIST: the digits, then the capital letters, then the small letters.
    class: u8,
    /// True for a writer that the learning never sees.
    held: bool,
    /// True for a character of a font: a few points on straight lines.
    font: bool,
    dots: []const Dot,
    ends: []const u16,
};

pub fn class_of(character: u8) ?u8 {
    return switch (character) {
        '0'...'9' => character - '0',
        'A'...'Z' => 10 + character - 'A',
        'a'...'z' => 36 + character - 'a',
        else => null,
    };
}

const Builder = struct {
    dots: std.ArrayList(Dot) = .empty,
    ends: std.ArrayList(u16) = .empty,

    fn lift(self: *Builder, arena: std.mem.Allocator) !void {
        const first = if (self.ends.items.len == 0) 0 else self.ends.items[self.ends.items.len - 1];
        if (self.dots.items.len > first) try self.ends.append(arena, @intCast(self.dots.items.len));
    }

    fn finish(self: *Builder, arena: std.mem.Allocator, class: ?u8, held: bool, font: bool, out: *std.ArrayList(Sample)) !void {
        try self.lift(arena);
        const fits = self.ends.items.len != 0 and self.ends.items.len <= quickdraw.max_strokes and self.dots.items.len <= quickdraw.max_points;
        if (class) |known| {
            if (fits) try out.append(arena, .{ .class = known, .held = held, .font = font, .dots = try arena.dupe(Dot, self.dots.items), .ends = try arena.dupe(u16, self.ends.items) });
        }
        self.dots.clearRetainingCapacity();
        self.ends.clearRetainingCapacity();
    }

    fn add(self: *Builder, arena: std.mem.Allocator, x: f32, y: f32) !void {
        if (self.dots.items.len > quickdraw.max_points) return;
        try self.dots.append(arena, .{ .x = x, .y = y });
    }
};

fn number(word: ?[]const u8) !f32 {
    return @floatFromInt(std.fmt.parseInt(i32, word orelse return error.NotAPenFile, 10) catch return error.NotAPenFile);
}

/// The characters of `ujipenchars2.txt`. The file names its writers `trn` and `tst`, and the second kind is held back.
pub fn uji(arena: std.mem.Allocator, text: []const u8, out: *std.ArrayList(Sample)) !void {
    var builder: Builder = .{};
    var class: ?u8 = null;
    var held = false;
    var started = false;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "//")) continue;
        var words = std.mem.tokenizeAny(u8, line, " \t");
        const first = words.next() orelse continue;
        if (std.mem.eql(u8, first, "WORD")) {
            if (started) try builder.finish(arena, class, held, false, out);
            started = true;
            const character = words.next() orelse return error.NotAPenFile;
            const writer = words.next() orelse return error.NotAPenFile;
            class = if (character.len == 1) class_of(character[0]) else null;
            held = std.mem.startsWith(u8, writer, "tst");
        } else if (std.mem.eql(u8, first, "POINTS")) {
            if (!started) return error.NotAPenFile;
            const count = std.fmt.parseInt(usize, words.next() orelse return error.NotAPenFile, 10) catch return error.NotAPenFile;
            if (!std.mem.eql(u8, words.next() orelse return error.NotAPenFile, "#")) return error.NotAPenFile;
            for (0..count) |_| {
                const x = try number(words.next());
                try builder.add(arena, x, try number(words.next()));
            }
            try builder.lift(arena);
        }
    }
    if (!started) return error.NotAPenFile;
    try builder.finish(arena, class, held, false, out);
}

/// The digits of `pendigits-orig.tra` or `pendigits-orig.tes`. The tablet counted y upward. The writers of the two files
/// differ, so `held` is true for the second file.
pub fn pendigits(arena: std.mem.Allocator, text: []const u8, held: bool, out: *std.ArrayList(Sample)) !void {
    var builder: Builder = .{};
    var class: ?u8 = null;
    var started = false;
    var down = false;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (std.mem.startsWith(u8, line, ".SEGMENT")) {
            if (started) try builder.finish(arena, class, held, false, out);
            started = true;
            down = false;
            const quote = std.mem.indexOfScalar(u8, line, '"') orelse return error.NotAPenFile;
            if (quote + 2 >= line.len or line[quote + 2] != '"') return error.NotAPenFile;
            class = class_of(line[quote + 1]);
        } else if (std.mem.eql(u8, line, ".PEN_DOWN")) {
            if (!started) return error.NotAPenFile;
            down = true;
        } else if (std.mem.eql(u8, line, ".PEN_UP")) {
            down = false;
            try builder.lift(arena);
        } else if (down and line.len != 0 and line[0] != '.') {
            var words = std.mem.tokenizeAny(u8, line, " \t");
            const x = try number(words.next());
            try builder.add(arena, x, -try number(words.next()));
        }
    }
    if (!started) return error.NotAPenFile;
    try builder.finish(arena, class, held, false, out);
}

/// The characters of a Hershey font file of one line for each character, which start at the space. A line has a number
/// of five columns, the count of its pairs in three, then pairs of letters: the first pair is the left and the right
/// edge, each other pair is a point as steps from the letter R, and a space with an R lifts the pen.
pub fn hershey(arena: std.mem.Allocator, text: []const u8, out: *std.ArrayList(Sample)) !void {
    var builder: Builder = .{};
    var character: usize = ' ';
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| : (character += 1) {
        if (line.len < 10) return error.NotAFontFile;
        const count = std.fmt.parseInt(usize, std.mem.trim(u8, line[5..8], " "), 10) catch return error.NotAFontFile;
        if (count == 0 or line.len < 8 + 2 * count) return error.NotAFontFile;
        for (1..count) |index| {
            const across = line[8 + 2 * index];
            const below = line[9 + 2 * index];
            if (across == ' ' and below == 'R') {
                try builder.lift(arena);
            } else {
                try builder.add(arena, @floatFromInt(@as(i32, across) - 'R'), @floatFromInt(@as(i32, below) - 'R'));
            }
        }
        try builder.finish(arena, if (character < 128) class_of(@intCast(character)) else null, false, true, out);
    }
    if (character == ' ') return error.NotAFontFile;
}

const Input = struct {
    name: []const u8,
    sum: []const u8,
    kind: enum { characters, digits, held_digits, font, font_without_capitals },
    fix: []const u8,
};

const uji_fix = "Unpack https://archive.ics.uci.edu/static/public/177/uji+pen+characters+version+2.zip into this folder";
const pendigits_fix = "Unpack https://archive.ics.uci.edu/static/public/81/pen+based+recognition+of+handwritten+digits.zip into this folder and run uncompress on its two .Z files";
const hershey_fix = "Download it from the folder hershey-fonts of https://github.com/kamalmostafa/hershey-fonts into this folder";

// The capitals of the cursive font have loops that nobody draws on a screen, so only its digits and small letters count.
const inputs = [_]Input{
    .{ .name = "ujipenchars2.txt", .sum = "cc56f72f8477e763dd06a44746ba05a679e9232468aac93b3a7aad46a0300d61", .kind = .characters, .fix = uji_fix },
    .{ .name = "pendigits-orig.tra", .sum = "a66225d68d7d68591e62944df1ad33b3f5aa608e2df2505844b41f5568a80da4", .kind = .digits, .fix = pendigits_fix },
    .{ .name = "pendigits-orig.tes", .sum = "ddb1c19e277a56c7ffe682cc024d6ab73696f9adcc1643ef9ed5aa753007e081", .kind = .held_digits, .fix = pendigits_fix },
    .{ .name = "futural.jhf", .sum = "4958a1d06ea04709feb530deaab53d1efa1285d0d3e92a4a3edd74d279871ced", .kind = .font, .fix = hershey_fix },
    .{ .name = "cursive.jhf", .sum = "9667a2c6424bc89f992738ff97de204a8580d92ef353e32b8014d9d7b106cd0b", .kind = .font_without_capitals, .fix = hershey_fix },
};

/// The memory of `init` keeps the characters.
pub fn load(init: std.process.Init, folder: []const u8) ![]const Sample {
    const arena = init.arena.allocator();
    const directory = std.Io.Dir.cwd().openDir(init.io, folder, .{}) catch |err| {
        std.debug.print("{s}: {s}. Make this folder and put the pen characters into it: {s}\n", .{ folder, @errorName(err), uji_fix });
        return err;
    };
    var samples: std.ArrayList(Sample) = .empty;
    for (inputs) |input| {
        const text = directory.readFileAlloc(init.io, input.name, arena, .limited(64 * 1024 * 1024)) catch |err| {
            std.debug.print("{s}/{s}: {s}. {s}\n", .{ folder, input.name, @errorName(err), input.fix });
            return err;
        };
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), input.sum)) {
            std.debug.print("{s}/{s}: the SHA-256 differs from src/pens.zig. {s}\n", .{ folder, input.name, input.fix });
            return error.WrongDownload;
        }
        const before = samples.items.len;
        const read = switch (input.kind) {
            .characters => uji(arena, text, &samples),
            .digits => pendigits(arena, text, false, &samples),
            .held_digits => pendigits(arena, text, true, &samples),
            .font, .font_without_capitals => hershey(arena, text, &samples),
        };
        read catch |err| {
            std.debug.print("{s}/{s}: {s}. {s}\n", .{ folder, input.name, @errorName(err), input.fix });
            return err;
        };
        if (input.kind == .font_without_capitals) {
            var kept = before;
            for (samples.items[before..]) |sample| {
                if (sample.class >= class_of('A').? and sample.class <= class_of('Z').?) continue;
                samples.items[kept] = sample;
                kept += 1;
            }
            samples.shrinkRetainingCapacity(kept);
        }
    }
    return samples.items;
}

/// How far a varied character may differ from its sample. Lengths are shares of the size of the character.
const slant_most = 0.22;
const widen_most = 0.18;
const turn_most = 0.1;
const wave_most = 0.03;
const shift_most = 0.03;
/// A longer line gets points between its ends, so that it can bend.
const piece = 0.07;

const Wave = struct { across: f32, down: f32, phase: f32, x: f32, y: f32 };

const Change = struct {
    slant: f32,
    wide: f32,
    cos: f32,
    sin: f32,
    waves: [3]Wave,

    fn init(random: std.Random) Change {
        const turn = between(random, -turn_most, turn_most);
        var change: Change = .{
            .slant = between(random, -slant_most, slant_most),
            .wide = @exp(between(random, -widen_most, widen_most)),
            .cos = @cos(turn),
            .sin = @sin(turn),
            .waves = undefined,
        };
        for (&change.waves) |*wave| {
            const heading = between(random, 0, 2 * std.math.pi);
            const rate = 2 * std.math.pi / between(random, 0.6, 1.6);
            wave.* = .{
                .across = rate * @cos(heading),
                .down = rate * @sin(heading),
                .phase = between(random, 0, 2 * std.math.pi),
                .x = between(random, -wave_most, wave_most),
                .y = between(random, -wave_most, wave_most),
            };
        }
        return change;
    }

    fn move(self: *const Change, at: Dot) Dot {
        const leaned = at.x * self.wide - self.slant * at.y;
        var moved: Dot = .{ .x = leaned * self.cos - at.y * self.sin, .y = leaned * self.sin + at.y * self.cos };
        for (self.waves) |wave| {
            const swing = @sin(wave.across * at.x + wave.down * at.y + wave.phase);
            moved.x += wave.x * swing;
            moved.y += wave.y * swing;
        }
        return moved;
    }
};

fn between(random: std.Random, low: f32, high: f32) f32 {
    return low + (high - low) * random.float(f32);
}

/// The sample as it was written, in the square from 0 to 255. Null when it has more strokes or points than a drawing.
pub fn plain(sample: *const Sample, storage: *quickdraw.Storage) ?picture.Drawing {
    return place(null, sample, storage);
}

/// The sample as another hand could have written it: leaned, widened, turned, bent, and each stroke a little off its place.
pub fn vary(random: std.Random, sample: *const Sample, storage: *quickdraw.Storage) ?picture.Drawing {
    return place(random, sample, storage);
}

fn place(random: ?std.Random, sample: *const Sample, storage: *quickdraw.Storage) ?picture.Drawing {
    if (sample.dots.len == 0 or sample.ends.len > quickdraw.max_strokes) return null;
    var low = sample.dots[0];
    var high = low;
    for (sample.dots) |dot| {
        low = .{ .x = @min(low.x, dot.x), .y = @min(low.y, dot.y) };
        high = .{ .x = @max(high.x, dot.x), .y = @max(high.y, dot.y) };
    }
    const size = @max(high.x - low.x, high.y - low.y, 1);
    const middle: Dot = .{ .x = (low.x + high.x) / 2, .y = (low.y + high.y) / 2 };
    const change: ?Change = if (random) |source| .init(source) else null;

    var dots: [quickdraw.max_points]Dot = undefined;
    var count: usize = 0;
    var first: usize = 0;
    for (sample.ends, storage.ends[0..sample.ends.len]) |end, *out| {
        const shift: Dot = if (random) |source| .{ .x = between(source, -shift_most, shift_most), .y = between(source, -shift_most, shift_most) } else .{ .x = 0, .y = 0 };
        var last: ?Dot = null;
        for (sample.dots[first..end]) |dot| {
            const at: Dot = .{ .x = (dot.x - middle.x) / size, .y = (dot.y - middle.y) / size };
            const from = last orelse at;
            const pieces: usize = if (change == null) 1 else @max(1, @as(usize, @intFromFloat(@ceil(@sqrt((at.x - from.x) * (at.x - from.x) + (at.y - from.y) * (at.y - from.y)) / piece))));
            for (1..pieces + 1) |step| {
                const share = @as(f32, @floatFromInt(step)) / @as(f32, @floatFromInt(pieces));
                const between_ends: Dot = .{ .x = from.x + (at.x - from.x) * share, .y = from.y + (at.y - from.y) * share };
                const moved = if (change) |known| known.move(between_ends) else between_ends;
                if (count == dots.len) return null;
                dots[count] = .{ .x = moved.x + shift.x, .y = moved.y + shift.y };
                count += 1;
            }
            last = at;
        }
        first = end;
        out.* = @intCast(count);
    }

    low = dots[0];
    high = low;
    for (dots[0..count]) |dot| {
        low = .{ .x = @min(low.x, dot.x), .y = @min(low.y, dot.y) };
        high = .{ .x = @max(high.x, dot.x), .y = @max(high.y, dot.y) };
    }
    const span = @max(high.x - low.x, high.y - low.y, 1e-6);
    for (dots[0..count], storage.points[0..count]) |dot, *point| point.* = .{
        .x = @intFromFloat(@round((dot.x - low.x) * 255 / span)),
        .y = @intFromFloat(@round((dot.y - low.y) * 255 / span)),
    };
    return .{ .points = storage.points[0..count], .ends = storage.ends[0..sample.ends.len] };
}

fn sample_of(arena: std.mem.Allocator, class: u8, strokes: []const []const Dot) !Sample {
    var dots: std.ArrayList(Dot) = .empty;
    var ends: std.ArrayList(u16) = .empty;
    for (strokes) |stroke| {
        try dots.appendSlice(arena, stroke);
        try ends.append(arena, @intCast(dots.items.len));
    }
    return .{ .class = class, .held = false, .font = false, .dots = dots.items, .ends = ends.items };
}

test "the digits, the capital letters and the small letters have the classes of EMNIST" {
    try std.testing.expectEqual(7, class_of('7').?);
    try std.testing.expectEqual(10, class_of('A').?);
    try std.testing.expectEqual(35, class_of('Z').?);
    try std.testing.expectEqual(36, class_of('a').?);
    try std.testing.expectEqual(61, class_of('z').?);
    try std.testing.expectEqual(null, class_of('?'));
    try std.testing.expectEqual(null, class_of(0xf1));
}

test "a UJI file gives the strokes of its digits and letters, and holds back the writers of its test part" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const text = "// a note\nWORD a trn_UJI_W01-01\n  NUMSTROKES 2\n  POINTS 2 # 10 20 30 40\n  POINTS 1 # 50 60\n" ++
        "WORD \xf1 trn_UJI_W01-01\n  NUMSTROKES 1\n  POINTS 1 # 1 2\n" ++
        "WORD 7 tst_UPV_W05-02\n  NUMSTROKES 1\n  POINTS 2 # 5 6 7 8\n";
    var samples: std.ArrayList(Sample) = .empty;
    try uji(arena, text, &samples);
    try std.testing.expectEqual(2, samples.items.len);
    const letter = samples.items[0];
    try std.testing.expectEqual(36, letter.class);
    try std.testing.expect(!letter.held and !letter.font);
    try std.testing.expectEqualSlices(u16, &.{ 2, 3 }, letter.ends);
    try std.testing.expectEqual(Dot{ .x = 30, .y = 40 }, letter.dots[1]);
    try std.testing.expectEqual(Dot{ .x = 50, .y = 60 }, letter.dots[2]);
    const digit = samples.items[1];
    try std.testing.expectEqual(7, digit.class);
    try std.testing.expect(digit.held);
    try std.testing.expectEqualSlices(u16, &.{2}, digit.ends);

    try std.testing.expectError(error.NotAPenFile, uji(arena, "WORD a trn_UJI_W01-01\n  POINTS 2 # 10 20 30\n", &samples));
    try std.testing.expectError(error.NotAPenFile, uji(arena, "  POINTS 1 # 10 20\n", &samples));
    try std.testing.expectError(error.NotAPenFile, uji(arena, "// nothing\n", &samples));
}

test "a pendigits file gives its digits upright, each pen stroke as one stroke" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const text = ".LEXICON \"0\" \"1\"\n.HIERARCHY      DIGIT\n\n.SEGMENT DIGIT    0 ? \"8\"\n.COMMENT 8 12  224\n.PEN_DOWN\n 267  333\n 260  300\n.PEN_UP\n.DT 100\n.PEN_DOWN\n 10 20\n.PEN_UP\n" ++
        ".SEGMENT DIGIT    1 ? \"3\"\n.PEN_DOWN\n 1 2\n.PEN_UP\n";
    var samples: std.ArrayList(Sample) = .empty;
    try pendigits(arena, text, true, &samples);
    try std.testing.expectEqual(2, samples.items.len);
    const eight = samples.items[0];
    try std.testing.expectEqual(8, eight.class);
    try std.testing.expect(eight.held and !eight.font);
    try std.testing.expectEqualSlices(u16, &.{ 2, 3 }, eight.ends);
    try std.testing.expectEqual(Dot{ .x = 267, .y = -333 }, eight.dots[0]);
    try std.testing.expectEqual(Dot{ .x = 10, .y = -20 }, eight.dots[2]);
    try std.testing.expectEqual(3, samples.items[1].class);

    try std.testing.expectError(error.NotAPenFile, pendigits(arena, ".PEN_DOWN\n 1 2\n.PEN_UP\n", false, &samples));
    try std.testing.expectError(error.NotAPenFile, pendigits(arena, ".SEGMENT DIGIT 0 ? \"8\"\n.PEN_DOWN\n 1 x\n.PEN_UP\n", false, &samples));
}

test "a Hershey font file gives the lines of its digits and letters, from the space on" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    // 17 characters from the space to the zero, then the 1: a stem, the pen up, a dot below.
    var text: std.ArrayList(u8) = .empty;
    for (0..17) |_| try text.appendSlice(arena, "12345  1JZ\n");
    try text.appendSlice(arena, "12345  5JZRFRT RRY\n");
    var samples: std.ArrayList(Sample) = .empty;
    try hershey(arena, text.items, &samples);
    try std.testing.expectEqual(1, samples.items.len);
    const one = samples.items[0];
    try std.testing.expectEqual(1, one.class);
    try std.testing.expect(one.font and !one.held);
    try std.testing.expectEqualSlices(u16, &.{ 2, 3 }, one.ends);
    try std.testing.expectEqual(Dot{ .x = 0, .y = -12 }, one.dots[0]);
    try std.testing.expectEqual(Dot{ .x = 0, .y = 2 }, one.dots[1]);
    try std.testing.expectEqual(Dot{ .x = 0, .y = 7 }, one.dots[2]);

    try std.testing.expectError(error.NotAFontFile, hershey(arena, "12345  5JZRF\n", &samples));
    try std.testing.expectError(error.NotAFontFile, hershey(arena, "\n", &samples));
}

test "a plain character fills the square from 0 to 255 with its points as they were written" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const sample = try sample_of(memory.allocator(), 1, &.{&.{ .{ .x = 100, .y = 200 }, .{ .x = 300, .y = 200 }, .{ .x = 300, .y = 1000 } }});
    var storage: quickdraw.Storage = .{};
    const drawing = plain(&sample, &storage).?;
    try std.testing.expectEqualSlices(u16, &.{3}, drawing.ends);
    try std.testing.expectEqualSlices(picture.Point, &.{ .{ .x = 0, .y = 0 }, .{ .x = 64, .y = 0 }, .{ .x = 64, .y = 255 } }, drawing.points);
}

test "a varied character keeps its strokes and its form, and each seed bends it in its own way" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    // An L: a stem of 800 and a foot of 500.
    const sample = try sample_of(memory.allocator(), 21, &.{ &.{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 800 } }, &.{ .{ .x = 0, .y = 800 }, .{ .x = 500, .y = 800 } } });
    var storages: [3]quickdraw.Storage = undefined;
    var drawings: [3]picture.Drawing = undefined;
    for ([_]u64{ 1, 1, 2 }, &storages, &drawings) |seed, *storage, *drawing| {
        var prng = std.Random.DefaultPrng.init(seed);
        drawing.* = vary(prng.random(), &sample, storage).?;
    }
    try std.testing.expectEqualSlices(picture.Point, drawings[0].points, drawings[1].points);
    try std.testing.expect(!std.mem.eql(u8, std.mem.sliceAsBytes(drawings[0].points), std.mem.sliceAsBytes(drawings[2].points)));
    for (drawings) |drawing| {
        try std.testing.expectEqual(2, drawing.ends.len);
        try std.testing.expect(drawing.points.len > 12);
        var low: [2]i16 = .{ 255, 255 };
        var high: [2]i16 = .{ 0, 0 };
        for (drawing.points) |at| {
            try std.testing.expect(at.x >= 0 and at.x <= 255 and at.y >= 0 and at.y <= 255);
            low = .{ @min(low[0], at.x), @min(low[1], at.y) };
            high = .{ @max(high[0], at.x), @max(high[1], at.y) };
        }
        try std.testing.expectEqual(0, low[1]);
        try std.testing.expectEqual(255, high[1]);
        const stem = drawing.points[0..drawing.ends[0]];
        const foot = drawing.points[drawing.ends[0]..];
        try std.testing.expect(@abs(stem[stem.len - 1].y - stem[0].y) > 3 * @abs(stem[stem.len - 1].x - stem[0].x));
        try std.testing.expect(@abs(foot[foot.len - 1].x - foot[0].x) > 2 * @abs(foot[foot.len - 1].y - foot[0].y));
        // The foot still starts near the lower end of the stem.
        try std.testing.expect(@abs(foot[0].x - stem[stem.len - 1].x) < 30 and @abs(foot[0].y - stem[stem.len - 1].y) < 30);
    }
}
