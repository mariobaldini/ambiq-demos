const std = @import("std");
const doodle = @import("doodle");
const model = doodle.model;
const check = doodle.check;
const characters = @import("characters.zig");
const pool = @import("crew.zig");
pub const sources = @import("data.zig");
const downloads = @import("downloads.zig");
pub const quickdraw = @import("quickdraw.zig");
const quantizing = @import("quantize.zig");
const pens = @import("pens.zig");
const strokes = @import("strokes.zig");
const tours = @import("tour.zig");
const figures = @import("figures.zig");

const usage =
    \\usage: doodle <command> [options]
    \\
    \\  fetch    --data <folder>                                   download the drawings
    \\  characters --emnist <folder> --pens <folder> --data <folder>
    \\                                                             make the digit, letter and word files from EMNIST ByClass
    \\                                                             and from characters written with a pen
    \\  record   --data <folder> --out <list.zon>                  write the list that fetch checks
    \\  pictures --data <folder> --part <learn|check|test>         write the pictures of the drawings to the standard output
    \\  quantize --data <folder> --model <model.f32> --out <weights.bin>
    \\                                                             make the 8-bit weights of a model from train.py
    \\  test     --data <folder> --weights <weights.bin>           score the test drawings
    \\  samples  --data <folder> --out <samples.bin>               store test drawings for the board
    \\  tour     --data <folder> --weights <weights.bin> --out <tour.bin>
    \\                                                             store the test drawing of each name that is recognized most clearly
    \\  check    --samples <samples.bin> --weights <weights.bin>   print the report that the board prints
    \\  guess    --strokes <strokes.txt> --weights <weights.bin>   guess a drawing of one stroke on each line, as x,y points
    \\  guess    --console <capture> --weights <weights.bin>       guess again each drawing that the board printed on its console
    \\  pens     --pens <folder> --weights <weights.bin>           score the pen characters of writers that the learning never saw
    \\  names                                                      print the names of the network, one on each line
    \\
    \\options, with their defaults:
    \\  --each 6000       learning drawings of each object, in file order. A file with fewer gives its drawings again
    \\  --epochs 12       passes of pictures over the learning drawings
    \\  --turn 0.17       largest turn of a learning drawing in radians
    \\  --shake 0         how far a finger misses its way in a learning drawing, as a share of its longer side
    \\  --quick 0         most that a quick hand leaves out of a learning drawing, from 0 to 1
    \\  --stretch 0.12    largest stretch of a learning drawing, as a logarithm
    \\  --seed 1          start of every random choice
    \\  --parts 1         3 writes each picture in three parts by the order of drawing
    \\  --unrecognized    also take learning drawings that the game did not recognize
    \\  --checks 100      checking drawings of each object that choose the limits in quantize, up to 300
    \\  --threads 0       worker threads, 0 for one per processor
    \\  --pack <file>     the pictures of paint.py: check paints them and compares them with the sums of the trainer
    \\
;

const Command = enum { fetch, characters, record, pictures, quantize, @"test", samples, tour, check, guess, pens, names };

pub const Options = struct {
    data: []const u8 = "",
    emnist: []const u8 = "",
    pens: []const u8 = "",
    out: []const u8 = "",
    weights: []const u8 = "",
    model: []const u8 = "",
    samples: []const u8 = "",
    strokes: []const u8 = "",
    console: []const u8 = "",
    pack: []const u8 = "",
    part: []const u8 = "learn",
    epochs: usize = 12,
    each: usize = 6000,
    checks: usize = 100,
    turn: f32 = 0.17,
    shake: f32 = 0,
    quick: f32 = 0,
    stretch: f32 = 0.12,
    seed: u64 = 1,
    parts: usize = 1,
    threads: usize = 0,
    unrecognized: bool = false,

    fn parse(args: []const []const u8) !Options {
        const options = try fields(Options, args);
        if (options.epochs == 0 or options.each == 0) return error.NothingToLearn;
        if (options.checks == 0 or options.checks > sources.check_each) return error.ChecksOutOfRange;
        return options;
    }

    fn missing(self: *const Options, command: Command) ?[]const u8 {
        const needed: []const []const u8 = switch (command) {
            .fetch => &.{"data"},
            .characters => &.{ "emnist", "pens", "data" },
            .record, .samples => &.{ "data", "out" },
            .tour => &.{ "data", "weights", "out" },
            .quantize => &.{ "data", "model", "out" },
            .@"test" => &.{ "data", "weights" },
            .check => &.{ "samples", "weights" },
            .pictures => &.{"data"},
            .guess => if (self.console.len != 0) &.{ "console", "weights" } else &.{ "strokes", "weights" },
            .pens => &.{ "pens", "weights" },
            .names => &.{},
        };
        for (needed) |name| {
            inline for (.{ "data", "emnist", "pens", "out", "weights", "model", "samples", "strokes", "console" }) |known| {
                if (std.mem.eql(u8, name, known) and @field(self, known).len == 0) return known;
            }
        }
        return null;
    }
};

/// Gives each field of `T` the value that follows its name on the command line. A field that is true or false takes no value.
pub fn fields(comptime T: type, args: []const []const u8) !T {
    var options: T = .{};
    var at: usize = 0;
    while (at < args.len) : (at += 1) {
        if (!std.mem.startsWith(u8, args[at], "--")) return error.UnknownOption;
        const found = inline for (comptime std.meta.fieldNames(T)) |name| {
            if (std.mem.eql(u8, args[at][2..], name)) {
                const Field = @FieldType(T, name);
                if (Field == bool) {
                    @field(options, name) = true;
                    break true;
                }
                at += 1;
                if (at == args.len) return error.MissingValue;
                @field(options, name) = switch (Field) {
                    []const u8 => args[at],
                    f32 => try std.fmt.parseFloat(f32, args[at]),
                    else => try std.fmt.parseInt(Field, args[at], 10),
                };
                break true;
            }
        } else false;
        if (!found) return error.UnknownOption;
    }
    return options;
}

fn refuse(comptime format: []const u8, args: anytype) noreturn {
    std.debug.print("doodle: " ++ format ++ "\n\n" ++ usage, args);
    std.process.exit(2);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) refuse("no command. Give one of these", .{});
    const command = std.meta.stringToEnum(Command, args[1]) orelse refuse("unknown command {s}. Give one of these", .{args[1]});
    const options = Options.parse(args[2..]) catch |err| refuse("{s}. Correct the options", .{@errorName(err)});
    if (options.missing(command)) |name| refuse("{s} needs --{s}", .{ args[1], name });

    switch (command) {
        .fetch => try downloads.fetch(init, options.data),
        .characters => {
            try characters.make(init, options.emnist, options.pens, options.data, options.threads);
            try figures.make(init, options.data);
        },
        .record => try downloads.record(init, options.data, options.out),
        .quantize => try quantize(init, &options),
        .@"test" => {
            const data = try load_data(init, options.data, options.each, options.unrecognized);
            var crew = try pool.Crew.init(arena, data, options.threads);
            try pool.judge(&crew, try load_weights(init, options.weights), data.final, "test", true);
        },
        .samples => try write(init, options.out, try store_samples(arena, try load_data(init, options.data, options.each, options.unrecognized))),
        .tour => {
            const data = try load_data(init, options.data, options.each, options.unrecognized);
            var crew = try pool.Crew.init(arena, data, options.threads);
            const margins = try arena.alloc(i32, data.final.len);
            try crew.run(&.{ .judge = .{ .weights = try load_weights(init, options.weights), .items = data.final, .margins = margins } });
            try write(init, options.out, try tours.store(arena, data, margins));
        },
        .check => {
            const bytes = try read(init, options.samples, "Store the drawings with samples");
            const checker = try arena.create(check.Check(model.Net));
            checker.* = .{ .rest = bytes };
            const weights = try load_weights(init, options.weights);
            const buffers = try arena.create(model.Net.Buffers);
            while (checker.step(weights, buffers)) {}
            var buffer: [256]u8 = undefined;
            var output = std.Io.File.stdout().writer(init.io, &buffer);
            const report = checker.report;
            try output.interface.print(check.report_text ++ "\n", .{ report.drawings, report.first, report.third, report.digest });
            if (options.pack.len != 0) {
                const pictures = try load_pictures(init, options.pack);
                const brush = try arena.create(doodle.painter.Painter);
                brush.* = .{};
                const pixels = try arena.alloc(u8, model.area.width * model.area.height * 2);
                var equal: usize = 0;
                for (0..pictures.count) |index| {
                    const picture = try pictures.picture(index);
                    if (picture.width * picture.height * 2 > pixels.len) continue;
                    var sum: std.hash.Crc32 = .init();
                    brush.begin(picture);
                    while (brush.step(pixels, picture.width, &sum)) |_| {}
                    equal += @intFromBool(sum.final() == picture.crc);
                }
                try output.interface.print(doodle.painter.report_text ++ "\n", .{ equal, pictures.count });
            }
            try output.interface.flush();
        },
        .guess => try guess_strokes(init, &options),
        .pens => try score_pens(init, &options),
        .names => {
            var buffer: [4096]u8 = undefined;
            var output = std.Io.File.stdout().writer(init.io, &buffer);
            for (model.labels) |label| try output.interface.print("{s}\n", .{label});
            try output.interface.flush();
        },
        .pictures => {
            const part = std.meta.stringToEnum(pool.Part, options.part) orelse refuse("unknown part {s}. Give learn, check or test", .{options.part});
            const data = try load_data(init, options.data, options.each, options.unrecognized);
            var crew = try pool.Crew.init(arena, data, options.threads);
            var buffer: [4096]u8 = undefined;
            var output = std.Io.File.stdout().writer(init.io, &buffer);
            if (options.parts != 1 and options.parts != sources.Maker.most_parts) refuse("--parts {d} is not a way to cut a picture. Give 1 or {d}", .{ options.parts, sources.Maker.most_parts });
            try pool.pour(&crew, arena, &output.interface, part, options.epochs, options.seed, .{ .turn = options.turn, .stretch = options.stretch, .shake = options.shake, .quick = options.quick }, options.parts);
        },
    }
}

pub fn write(init: std.process.Init, path: []const u8, bytes: []const u8) !void {
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = bytes });
    std.debug.print("{s}: {d} bytes\n", .{ path, bytes.len });
}

pub fn read(init: std.process.Init, path: []const u8, fix: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(init.io, path, init.arena.allocator(), .limited(64 * 1024 * 1024)) catch |err| {
        std.debug.print("{s}: {s}. {s}\n", .{ path, @errorName(err), fix });
        return err;
    };
}

pub fn load_data(init: std.process.Init, folder: []const u8, each: usize, unrecognized: bool) !*sources.Data {
    const data = try init.arena.allocator().create(sources.Data);
    data.* = try sources.Data.load(init, folder, each, unrecognized);
    std.debug.print("{d} objects: {d} learning drawings, {d} checking drawings, {d} test drawings\n", .{ model.labels.len, data.learn.len, data.check.len, data.final.len });
    return data;
}

/// Tries the limits of each share on checking drawings and writes the weights that guess best.
fn quantize(init: std.process.Init, options: *const Options) !void {
    const arena = init.arena.allocator();
    const bytes = try read(init, options.model, "Train the model with train.py");
    const trained = quantizing.Model.parse(arena, bytes) catch |err| {
        std.debug.print("{s}: {s}. Train the model again with train.py of this source tree\n", .{ options.model, @errorName(err) });
        return err;
    };
    if (!quantizing.fits(model.spec, &trained)) {
        std.debug.print("{s}: the model has other layers than engine/model.zig. Train it with --layers \"{s}\"\n", .{ options.model, comptime doodle.network.words(model.spec) });
        return error.WrongLayers;
    }
    const data = try load_data(init, options.data, options.each, options.unrecognized);
    var crew = try pool.Crew.init(arena, data, options.threads);
    var items: std.ArrayList(sources.Item) = .empty;
    var taken: [model.labels.len]usize = @splat(0);
    for (data.check) |item| {
        if (taken[item.class] == options.checks) continue;
        taken[item.class] += 1;
        try items.append(arena, item);
    }
    const weights = try arena.create(model.Net.Weights);
    const chosen = try arena.create(model.Net.Weights);
    var best: ?struct { usize, usize } = null;
    for (trained.shares, 0..) |share, index| {
        quantizing.quantize(model.spec, arena, &trained, index, weights) catch |err| {
            std.debug.print("limits at {d:.5} of the values: {s}, not tried\n", .{ share, @errorName(err) });
            continue;
        };
        const right = try pool.count(&crew, weights, items.items);
        std.debug.print("limits at {d:.5} of the values: first guess right {d:.2}%, top three right {d:.2}%\n", .{ share, pool.percent(right[0], items.items.len), pool.percent(right[1], items.items.len) });
        if (best == null or right[0] > best.?[0] or (right[0] == best.?[0] and right[1] > best.?[1])) {
            best = right;
            chosen.* = weights.*;
        }
    }
    if (best == null) {
        std.debug.print("{s}: no limits give weights. Train the model again with train.py\n", .{options.model});
        return error.ScaleOutOfRange;
    }
    try write(init, options.out, chosen);
}

pub fn load_weights(init: std.process.Init, path: []const u8) !*const model.Net.Weights {
    const bytes = try read(init, path, "Write the weights with quantize");
    if (bytes.len != model.Net.weight_bytes) {
        std.debug.print("{s}: {d} bytes, and this network has {d}. Make the weights again for this list of layers with quantize\n", .{ path, bytes.len, model.Net.weight_bytes });
        return error.WrongWeights;
    }
    return bytes[0..model.Net.weight_bytes];
}

pub fn load_pictures(init: std.process.Init, path: []const u8) !doodle.painter.Pack {
    return doodle.painter.Pack.open(try read(init, path, "Pack the pictures with paint.py")) catch |err| {
        std.debug.print("{s}: not a pack of pictures. Pack them again with paint.py\n", .{path});
        return err;
    };
}

const samples_each = 1;

/// Takes the first test drawings of each object that the format of the board can hold.
fn store_samples(arena: std.mem.Allocator, data: *const sources.Data) ![]const u8 {
    var bytes: std.ArrayList(u8) = .empty;
    const storage = try arena.create(quickdraw.Storage);
    var taken: [model.labels.len]usize = @splat(0);
    for (data.final) |item| {
        if (taken[item.class] == samples_each) continue;
        const drawing = quickdraw.drawing(quickdraw.first(data.files[item.class][item.offset..]).?, storage) orelse continue;
        var record: [4096]u8 = undefined;
        const size = check.store(&record, item.class, drawing) orelse continue;
        try bytes.appendSlice(arena, record[0..size]);
        taken[item.class] += 1;
    }
    for (taken, model.labels) |count, label| if (count != samples_each) {
        std.debug.print("{s}: only {d} short test drawings. Raise the limits in engine/check.zig\n", .{ label, count });
        return error.TooFewSamples;
    };
    return bytes.items;
}

/// The game of the board on its drawing area, without the screen around it.
const Playing = doodle.game.Game(model.Net, .{
    .x = 0,
    .y = 0,
    .look = .{ .width = model.area.width, .height = model.area.height, .brush = 4, .corner = 48, .around = 0, .paper = 0, .ink = 0xffffff },
    .clear = .{ .x = 0, .y = model.area.height, .width = 0, .height = 0 },
});

fn game(gpa: std.mem.Allocator) !*Playing {
    const playing = try gpa.create(Playing);
    playing.* = .{ .canvas = try gpa.create(Playing.Canvas), .buffers = try gpa.create(model.Net.Buffers) };
    playing.reset();
    return playing;
}

fn guess_strokes(init: std.process.Init, options: *const Options) !void {
    const arena = init.arena.allocator();
    const weights = try load_weights(init, options.weights);
    const playing = try game(arena);
    var buffer: [256]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &buffer);
    if (options.console.len != 0) {
        const fix = "Build the app with build.sh app ink, draw on the board and capture its console";
        const printed = strokes.console(arena, try read(init, options.console, fix)) catch |err| refuse("{s}: {s}. " ++ fix, .{ options.console, @errorName(err) });
        for (printed, 1..) |one, number| {
            const found = guessed(playing, weights, one.drawing, options.console);
            try output.interface.print("{d}: the board said {s}; now", .{ number, one.said });
            for (found, 0..) |guess, place| try output.interface.print("{s} {s} {d}.{d}%", .{ if (place == 0) "" else ",", model.names[guess.class], guess.per_mille / 10, guess.per_mille % 10 });
            try output.interface.print("\n", .{});
        }
        return output.interface.flush();
    }
    const text = try read(init, options.strokes, "Write one stroke on each line, as x,y points on the drawing area");
    const drawing = strokes.parse(arena, text) catch |err| refuse("{s}: {s}. Write one stroke on each line, as x,y points on the drawing area", .{ options.strokes, @errorName(err) });
    for (guessed(playing, weights, drawing, options.strokes)) |found| try output.interface.print("{s} {d}.{d}%\n", .{ model.names[found.class], found.per_mille / 10, found.per_mille % 10 });
    try output.interface.flush();
}

fn guessed(playing: *Playing, weights: *const model.Net.Weights, drawing: doodle.picture.Drawing, path: []const u8) [3]doodle.scores.Guess {
    for (drawing.points) |point| {
        if (point.x >= model.area.width or point.y >= model.area.height) refuse("{s}: the point {d},{d} is off the drawing area. Keep x below {d} and y below {d}", .{ path, point.x, point.y, model.area.width, model.area.height });
    }
    const sketch = &playing.sketch;
    if (!strokes.fits(drawing, sketch.points.len, sketch.ends.len)) refuse("{s}: {d} points in {d} strokes. The board keeps {d} points in {d} strokes of a drawing, so write a shorter one", .{ path, drawing.points.len, drawing.ends.len, sketch.points.len, sketch.ends.len });
    playing.reset();
    var first: usize = 0;
    for (drawing.ends) |end| {
        for (drawing.points[first..end]) |point| _ = playing.touch(point);
        first = end;
        _ = playing.touch(null);
    }
    while (playing.guessing()) _ = playing.step(weights);
    return playing.guesses.?;
}

fn score_pens(init: std.process.Init, options: *const Options) !void {
    const arena = init.arena.allocator();
    const weights = try load_weights(init, options.weights);
    const samples = try pens.load(init, options.pens);
    const buffers = try arena.create(model.Net.Buffers);
    const storage = try arena.create(quickdraw.Storage);
    const scratch = try arena.create(doodle.picture.Scratch);
    const seen = try arena.create(doodle.picture.Picture);
    const raw = try arena.create([model.Net.outputs]i32);
    var counts: [3][3]usize = @splat(@splat(0));
    for (samples) |*sample| {
        if (!sample.held) continue;
        const drawing = pens.plain(sample, storage) orelse continue;
        const wanted = for (model.labels, 0..) |label, index| {
            if (std.mem.eql(u8, label, characters.name_of_drawing(sample.class, drawing))) break index;
        } else continue;
        doodle.picture.render(drawing, scratch, seen);
        var run: model.Net.Run = .{};
        while (!model.Net.step(&run, weights, seen, buffers, raw)) {}
        const found = doodle.scores.rank(raw);
        const kind = &counts[if (sample.class < characters.digits) 0 else if (sample.class < characters.digits + characters.letters) 1 else 2];
        kind[0] += 1;
        kind[1] += @intFromBool(found[0].class == wanted);
        kind[2] += @intFromBool(found[0].class == wanted or found[1].class == wanted or found[2].class == wanted);
    }
    var buffer: [512]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &buffer);
    try output.interface.print("pen characters of writers that the learning never saw:\n", .{});
    for ([_][]const u8{ "digits", "capital letters", "small letters" }, counts) |name, kind| {
        const all: f64 = @floatFromInt(@max(kind[0], 1));
        try output.interface.print("  {s}: first guess right {d} of {d} ({d:.1}%), top three right {d} ({d:.1}%)\n", .{ name, kind[1], kind[0], 100 * @as(f64, @floatFromInt(kind[1])) / all, kind[2], 100 * @as(f64, @floatFromInt(kind[2])) / all });
    }
    try output.interface.flush();
}

test {
    _ = pens;
    _ = strokes;
    _ = characters;
    _ = downloads;
    _ = pool;
    _ = quickdraw;
    _ = quantizing;
    _ = sources;
    _ = tours;
    _ = figures;
}

test "options take the values that follow their names" {
    const options = try Options.parse(&.{ "--data", "drawings", "--epochs", "3", "--turn", "0.25", "--unrecognized" });
    try std.testing.expectEqualStrings("drawings", options.data);
    try std.testing.expectEqual(3, options.epochs);
    try std.testing.expectEqual(0.25, options.turn);
    try std.testing.expect(options.unrecognized);
    try std.testing.expectError(error.MissingValue, Options.parse(&.{"--data"}));
    try std.testing.expectError(error.UnknownOption, Options.parse(&.{ "--speed", "3" }));
    try std.testing.expectError(error.UnknownOption, Options.parse(&.{"data"}));
    try std.testing.expectError(error.ChecksOutOfRange, Options.parse(&.{ "--checks", "301" }));
    try std.testing.expectEqualStrings("model", options.missing(.quantize).?);
    try std.testing.expectEqual(null, options.missing(.fetch));
}
