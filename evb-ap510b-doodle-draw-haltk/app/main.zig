const std = @import("std");
const htk = @import("haltk");
const settings = @import("settings");
const check = @import("doodle/check.zig");
const Finger = @import("doodle/finger.zig").Finger;
const Gallery = @import("doodle/gallery.zig").Gallery;
const gallery_report = @import("doodle/gallery.zig").report_text;
const model = @import("doodle/model.zig");
const painter = @import("doodle/painter.zig");
const view = @import("doodle/view.zig");

comptime {
    // The network takes the flash that a Debug program would need: Debug is about 580 KB larger than ReleaseSafe.
    if (@import("builtin").mode == .debug) @compileError("app/main.zig: a Debug program does not fit beside the network. Build the release profile: make build PROFILE=release");
}

pub const task: htk.Task = .{ .stack = .kib(16) };

const weights: *const model.Net.Weights = @embedFile("doodle/weights.bin");
/// New ink waits for one slice of the work on a guess, and for the step that crosses its end.
const slice: htk.time.Duration = .ms(8);
/// Each piece of a picture costs one update of the screen, so a picture is painted in longer pieces than a guess is worked
/// on. The finger that draws over a picture waits for one of them.
const picture_slice: htk.time.Duration = .ms(40);

/// The ink and the pictures are large and seldom read, so they live in the shared RAM, in the bank that the two frames of the
/// screen leave free. The networks work in the fast RAM next to the processor.
var canvas: view.Playing.Canvas linksection(".shared_bank1.doodle") = undefined;
var whole: [view.whole_bytes]u8 linksection(".shared_bank1.doodle") = undefined;
var small: [view.small_bytes]u8 linksection(".shared_bank1.doodle") = undefined;
var buffers: model.Net.Buffers = undefined;
var playing: view.Playing = .{ .canvas = &canvas, .buffers = &buffers };
/// Its fields are set one by one in `main`: a value of this size must not pass through the stack.
var gallery: Gallery = undefined;
var state: view.State = .{};
var finger: Finger = .{};
var paused = false;
var lifted: htk.time.Instant = undefined;
/// The points of the drawing that the console has, while it gets the drawing of the last guess.
var told: ?u16 = null;

pub fn main() !void {
    const pack = try htk.graphics.v3.resources.Pack.open(@embedFile("doodle/letters.bin"));
    // haltk calls main again after an error, and the screen starts empty then.
    _ = playing.touch(null);
    playing.reset();
    state = .{};
    finger = .{};
    gallery.pack = try painter.Pack.open(@embedFile("doodle/pictures.bin"));
    gallery.whole = &whole;
    gallery.small = &small;
    gallery.over = false;
    gallery.corner = 0;
    gallery.brush.row = 0;
    gallery.brush.rows = 0;
    try show(&pack, &.{view.full});
    if (settings.self_check) {
        check_samples();
        check_pictures();
        const use = htk.task.statistics(0).?;
        htk.log.info("doodle: main used {d} of {d} bytes of stack", .{ use.stack_used_bytes, use.stack_size_bytes });
    }
    htk.log.info("doodle: ready, {d} objects, {d} pictures", .{ model.names.len, gallery.pack.count });
    lifted = htk.time.uptime();
    while (true) {
        const was_guessing = playing.guessing();
        const change = switch (read_finger()) {
            .none => .none,
            .at => |point| playing.touch(point),
            .lifted => playing.touch(null),
        };
        var areas: [3]htk.graphics.v3.Rect = undefined;
        const damage = state.follow(change, &areas);
        if (change != .none) {
            gallery.stop();
            told = null;
        }
        if (damage.len != 0) try show(&pack, damage);
        if (change == .cleared) htk.log.info("doodle: cleared", .{});
        if (!playing.guessing()) {
            // A line of the drawing and a slice of the picture share each turn, so the printing does not delay the picture.
            const printed = tell();
            const painted = try grow(&pack);
            if (!printed and !painted) htk.time.sleep(.ms(2));
            continue;
        }
        if (!was_guessing) lifted = htk.time.uptime();
        if (!guess()) continue;
        state.guesses = playing.guesses;
        state.milliseconds = elapsed(lifted);
        try show(&pack, &view.answers);
        const best = playing.guesses.?;
        htk.log.info("doodle: {s}, {s}, {s} in {d} ms, on the screen after {d} ms", .{ model.names[best[0].class], model.names[best[1].class], model.names[best[2].class], state.milliseconds, elapsed(lifted) });
        gallery.start(best[0], &canvas.pixels);
        if (settings.print_ink) told = 0;
    }
}

/// Prints one line of the drawing of the last guess, so a capture of the console keeps what a person drew.
fn tell() bool {
    const sketch = &playing.sketch;
    var buffer: [@TypeOf(sketch.*).line_bytes]u8 = undefined;
    if (sketch.line(&(told orelse return false), &buffer)) |text| {
        htk.log.info("doodle: ink {s}", .{text});
    } else {
        htk.log.info("doodle: ink end", .{});
        told = null;
    }
    return true;
}

/// Paints the picture of the guess for one slice of time. It returns false when no picture is in work.
fn grow(pack: *const htk.graphics.v3.resources.Pack) !bool {
    const end = htk.time.uptime().add(picture_slice);
    var area = gallery.more(&state) orelse return false;
    while (htk.time.uptime().ticks < end.ticks) {
        const next = gallery.more(&state) orelse break;
        area.height += next.height;
    }
    try show(pack, &.{area});
    if (!gallery.brush.painting()) htk.log.info("doodle: its picture is complete after {d} ms", .{elapsed(lifted)});
    return true;
}

fn elapsed(from: htk.time.Instant) u32 {
    return @intCast(htk.time.uptime().milliseconds() - from.milliseconds());
}

fn read_finger() Finger.News {
    const news = htk.input.read(.touch) catch |err| {
        if (!paused) htk.log.warn("doodle: touch paused with {s}", .{@errorName(err)});
        paused = true;
        return finger.lost();
    };
    paused = false;
    const sample = news orelse return .none;
    return finger.take(sample.points[0..sample.count]);
}

/// Works on the guess for one slice of time. It returns true when the guess is complete.
fn guess() bool {
    const end = htk.time.uptime().add(slice);
    while (htk.time.uptime().ticks < end.ticks) {
        if (playing.step(weights)) return true;
    }
    return false;
}

fn show(pack: *const htk.graphics.v3.resources.Pack, areas: []const htk.graphics.v3.Rect) !void {
    var target = try htk.display.v3.begin(.display);
    errdefer htk.display.v3.discard(.display, &target);
    try view.paint(&target, pack, &state, .{ .ink = &canvas.pixels, .whole = &whole, .small = &small }, areas);
    try htk.display.v3.present(.display, &target);
}

var checker: if (settings.self_check) check.Check(model.Net) else void = undefined;

fn check_samples() void {
    checker = .{ .rest = @embedFile("doodle/samples.bin") };
    var busy: u64 = 0;
    while (true) {
        const start = htk.time.uptime();
        if (!checker.step(weights, &buffers)) break;
        busy += elapsed(start);
        // The other tasks and the watchdog need a turn between two drawings.
        htk.time.sleep(.ms(1));
    }
    const report = checker.report;
    htk.log.info("doodle: check " ++ check.report_text, .{ report.drawings, report.first, report.third, report.digest });
    htk.log.info("doodle: {d} us for each drawing", .{busy * 1000 / report.drawings});
}

/// Paints every picture and compares it with the sum that the trainer measured on the PC.
fn check_pictures() void {
    var equal: usize = 0;
    var slowest: u32 = 0;
    const start = htk.time.uptime();
    for (0..gallery.pack.count) |index| {
        const picture = gallery.pack.picture(index) catch continue;
        if (picture.width * picture.height * 2 > whole.len) continue;
        const began = htk.time.uptime();
        var sum: std.hash.Crc32 = .init();
        gallery.brush.begin(picture);
        var steps: usize = 0;
        while (gallery.brush.step(&whole, picture.width, &sum)) |_| {
            steps += 1;
            // The other tasks and the watchdog need a turn while a large picture grows.
            if (steps % 16 == 0) htk.time.sleep(.ms(1));
        }
        equal += @intFromBool(sum.final() == picture.crc);
        slowest = @max(slowest, elapsed(began));
        htk.time.sleep(.ms(1));
    }
    htk.log.info("doodle: " ++ gallery_report ++ ", {d} ms for all, {d} ms for the slowest", .{ equal, gallery.pack.count, elapsed(start), slowest });
}
