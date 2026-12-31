const std = @import("std");
const doodle = @import("doodle");
const graphics = @import("graphics");
const model = doodle.model;
const check = doodle.check;
const letters = @import("letters.zig");
const preview = @import("preview.zig");
const strokes = @import("strokes.zig");

const usage =
    \\usage: doodle <command> [options]
    \\
    \\  check    --samples <samples.bin> --weights <weights.bin>   print the report that the board prints
    \\  guess    --strokes <strokes.txt> --weights <weights.bin>   guess a drawing of one stroke on each line, as x,y points
    \\  guess    --console <capture> --weights <weights.bin>       guess again each drawing that the board printed on its console
    \\  letters  --out <letters.bin>                               build the fonts of the screen
    \\  preview  --samples <samples.bin> --weights <weights.bin> --object <name> --out <image.ppm>
    \\                                                             paint the screen after the guess of a stored drawing
    \\
    \\option of check and preview:
    \\  --pack <file>     the pictures: check paints them and compares them with the sums of the trainer, preview shows the one of
    \\                    the guess
    \\
;

const Command = enum { check, guess, letters, preview };

const Options = struct {
    samples: []const u8 = "",
    weights: []const u8 = "",
    strokes: []const u8 = "",
    console: []const u8 = "",
    object: []const u8 = "",
    out: []const u8 = "",
    pack: []const u8 = "",

    fn parse(args: []const []const u8) !Options {
        var options: Options = .{};
        var at: usize = 0;
        while (at < args.len) : (at += 2) {
            if (!std.mem.startsWith(u8, args[at], "--")) return error.UnknownOption;
            inline for (comptime std.meta.fieldNames(Options)) |name| {
                if (std.mem.eql(u8, args[at][2..], name)) {
                    if (at + 1 == args.len) return error.MissingValue;
                    @field(options, name) = args[at + 1];
                    break;
                }
            } else return error.UnknownOption;
        }
        return options;
    }

    fn missing(self: *const Options, command: Command) ?[]const u8 {
        const needed: []const []const u8 = switch (command) {
            .check => &.{ "samples", "weights" },
            .guess => if (self.console.len != 0) &.{"weights"} else &.{ "strokes", "weights" },
            .letters => &.{"out"},
            .preview => &.{ "samples", "weights", "object", "out" },
        };
        for (needed) |name| {
            inline for (comptime std.meta.fieldNames(Options)) |known| {
                if (std.mem.eql(u8, name, known) and @field(self, known).len == 0) return known;
            }
        }
        return null;
    }
};

fn refuse(comptime format: []const u8, args: anytype) noreturn {
    std.debug.print("doodle: " ++ format ++ "\n\n" ++ usage, args);
    std.process.exit(2);
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) refuse("no command. Give one of these", .{});
    const command = std.meta.stringToEnum(Command, args[1]) orelse refuse("unknown command {s}. Give one of these", .{args[1]});
    const options = Options.parse(args[2..]) catch |err| refuse("{s}. Correct the options", .{@errorName(err)});
    if (options.missing(command)) |name| refuse("{s} needs --{s}", .{ args[1], name });
    switch (command) {
        .check => try check_all(init, &options),
        .guess => try guess_strokes(init, &options),
        .letters => try write(init, options.out, try letters.build(init.arena.allocator(), &letters.screen)),
        .preview => try show(init, &options),
    }
}

fn check_all(init: std.process.Init, options: *const Options) !void {
    const arena = init.arena.allocator();
    const bytes = try read(init, options.samples, "Give app/doodle/samples.bin of this folder");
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
        const pixels = try arena.alloc(u8, doodle.view.whole_bytes);
        var equal: usize = 0;
        for (0..pictures.count) |index| {
            const picture = try pictures.picture(index);
            if (picture.width * picture.height * 2 > pixels.len) continue;
            var sum: std.hash.Crc32 = .init();
            brush.begin(picture);
            while (brush.step(pixels, picture.width, &sum)) |_| {}
            equal += @intFromBool(sum.final() == picture.crc);
        }
        try output.interface.print(doodle.gallery.report_text ++ "\n", .{ equal, pictures.count });
    }
    try output.interface.flush();
}

/// The first drawing of an object in the file that the board checks itself with.
fn stored(bytes: []const u8, class: usize, points: *[check.point_limit]doodle.picture.Point, ends: *[check.stroke_limit]u16) ?doodle.picture.Drawing {
    var rest = bytes;
    while (check.load(rest, points, ends)) |sample| : (rest = rest[sample.size..]) {
        if (sample.class == class) return .{ .points = sample.points, .ends = sample.ends };
    }
    return null;
}

/// Draws a stored drawing with a finger, as a player does, and writes the screen after the guess.
fn show(init: std.process.Init, options: *const Options) !void {
    const arena = init.arena.allocator();
    const weights = try load_weights(init, options.weights);
    const class = for (model.labels, 0..) |label, index| {
        if (std.mem.eql(u8, label, options.object)) break index;
    } else refuse("the network does not know {s}. Name one of its objects", .{options.object});
    const points = try arena.create([check.point_limit]doodle.picture.Point);
    const ends = try arena.create([check.stroke_limit]u16);
    const drawing = stored(try read(init, options.samples, "Copy app/doodle/samples.bin of this folder"), class, points, ends) orelse refuse("{s} has no drawing of {s}. Give app/doodle/samples.bin of this folder", .{ options.samples, options.object });

    const playing = try preview.game(arena);
    const canvas = preview.canvas;
    const left = canvas.x + @as(i32, canvas.width / 2) - 107;
    const top = canvas.y + @as(i32, canvas.height / 2) - 107;
    var first: usize = 0;
    for (drawing.ends) |end| {
        for (drawing.points[first..end]) |point| {
            _ = playing.touch(.{ .x = @intCast(left + @divFloor(@as(i32, point.x) * 215, 256)), .y = @intCast(top + @divFloor(@as(i32, point.y) * 215, 256)) });
        }
        first = end;
        _ = playing.touch(null);
    }
    while (playing.guessing()) _ = playing.step(weights);

    const pack = try graphics.resources.Pack.open(try letters.build(arena, &letters.screen));
    const screen = try arena.create(preview.Screen);
    const pictures = try arena.create(preview.Pictures);
    pictures.* = .{};
    var state: doodle.view.State = .{ .guesses = playing.guesses, .milliseconds = 120, .inked = true };
    if (options.pack.len != 0) {
        const gallery = try arena.create(doodle.gallery.Gallery);
        gallery.pack = try load_pictures(init, options.pack);
        gallery.whole = &pictures.whole;
        gallery.small = &pictures.small;
        gallery.over = false;
        gallery.corner = 0;
        gallery.brush.row = 0;
        gallery.brush.rows = 0;
        gallery.start(playing.guesses.?[0], &playing.canvas.pixels);
        while (gallery.more(&state)) |_| {}
    }
    try preview.paint(screen, &pack, &state, pictures.layers(playing), &.{preview.full});
    try write(init, options.out, try preview.image(arena, screen));
    for (playing.guesses.?) |guess| std.debug.print("  {s} {d}.{d}%\n", .{ model.names[guess.class], guess.per_mille / 10, guess.per_mille % 10 });
}

fn guess_strokes(init: std.process.Init, options: *const Options) !void {
    const arena = init.arena.allocator();
    const weights = try load_weights(init, options.weights);
    const playing = try preview.game(arena);
    var buffer: [256]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &buffer);
    if (options.console.len != 0) {
        const fix = "Build the app with -Dprint-ink=true, draw on the board and capture its console";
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

fn guessed(playing: *doodle.view.Playing, weights: *const model.Net.Weights, drawing: doodle.picture.Drawing, path: []const u8) [3]doodle.scores.Guess {
    const canvas = preview.canvas;
    for (drawing.points) |point| {
        if (point.x >= canvas.width or point.y >= canvas.height) refuse("{s}: the point {d},{d} is off the drawing area. Keep x below {d} and y below {d}", .{ path, point.x, point.y, canvas.width, canvas.height });
    }
    const sketch = &playing.sketch;
    if (!strokes.fits(drawing, sketch.points.len, sketch.ends.len)) refuse("{s}: {d} points in {d} strokes. The board keeps {d} points in {d} strokes of a drawing, so write a shorter one", .{ path, drawing.points.len, drawing.ends.len, sketch.points.len, sketch.ends.len });
    playing.reset();
    var first: usize = 0;
    for (drawing.ends) |end| {
        for (drawing.points[first..end]) |point| _ = playing.touch(.{ .x = @intCast(canvas.x + point.x), .y = @intCast(canvas.y + point.y) });
        first = end;
        _ = playing.touch(null);
    }
    while (playing.guessing()) _ = playing.step(weights);
    return playing.guesses.?;
}

fn load_weights(init: std.process.Init, path: []const u8) !*const model.Net.Weights {
    const bytes = try read(init, path, "Give app/doodle/weights.bin of this folder");
    if (bytes.len != model.Net.weight_bytes) {
        std.debug.print("{s}: {d} bytes, and this network has {d}. Give weights of the layers in app/doodle/model.zig\n", .{ path, bytes.len, model.Net.weight_bytes });
        return error.WrongWeights;
    }
    return bytes[0..model.Net.weight_bytes];
}

fn load_pictures(init: std.process.Init, path: []const u8) !doodle.painter.Pack {
    return doodle.painter.Pack.open(try read(init, path, "Give app/doodle/pictures.bin of this folder")) catch |err| {
        std.debug.print("{s}: not a pack of pictures. Give app/doodle/pictures.bin of this folder\n", .{path});
        return err;
    };
}

fn read(init: std.process.Init, path: []const u8, fix: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(init.io, path, init.arena.allocator(), .limited(64 * 1024 * 1024)) catch |err| {
        std.debug.print("{s}: {s}. {s}\n", .{ path, @errorName(err), fix });
        return err;
    };
}

fn write(init: std.process.Init, path: []const u8, bytes: []const u8) !void {
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = bytes });
    std.debug.print("{s}: {d} bytes\n", .{ path, bytes.len });
}

test {
    _ = letters;
    _ = preview;
    _ = strokes;
}

test "options take the values that follow their names" {
    const options = try Options.parse(&.{ "--weights", "weights.bin", "--strokes", "seven.txt" });
    try std.testing.expectEqualStrings("weights.bin", options.weights);
    try std.testing.expectEqualStrings("seven.txt", options.strokes);
    try std.testing.expectError(error.MissingValue, Options.parse(&.{"--weights"}));
    try std.testing.expectError(error.UnknownOption, Options.parse(&.{ "--speed", "3" }));
    try std.testing.expectError(error.UnknownOption, Options.parse(&.{"weights"}));
    try std.testing.expectEqual(null, options.missing(.guess));
    try std.testing.expectEqualStrings("samples", options.missing(.check).?);
}

test "a stored drawing is found by its object" {
    var bytes: [64]u8 = undefined;
    const line = [_]doodle.picture.Point{ .{ .x = 1, .y = 2 }, .{ .x = 3, .y = 4 } };
    const dot = [_]doodle.picture.Point{.{ .x = 9, .y = 8 }};
    const first = check.store(&bytes, 5, .{ .points = &line, .ends = &.{2} }).?;
    const both = first + check.store(bytes[first..], 7, .{ .points = &dot, .ends = &.{1} }).?;
    var points: [check.point_limit]doodle.picture.Point = undefined;
    var ends: [check.stroke_limit]u16 = undefined;
    const found = stored(bytes[0..both], 7, &points, &ends) orelse return error.NotFound;
    try std.testing.expectEqualSlices(doodle.picture.Point, &dot, found.points);
    try std.testing.expectEqualSlices(u16, &.{1}, found.ends);
    try std.testing.expectEqual(null, stored(bytes[0..both], 6, &points, &ends));
}
