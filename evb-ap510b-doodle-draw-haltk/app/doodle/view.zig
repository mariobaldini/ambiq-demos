const std = @import("std");
const htk = @import("haltk");
const game = @import("game.zig");
const model = @import("model.zig");
const painter = @import("painter.zig");
const scores = @import("scores.zig");

pub const side = 468;
// The corners of the canvas are as round as the glass needs, so the canvas is as wide as the glass allows.
pub const layout: game.Layout = .{
    .x = 38,
    .y = 88,
    .look = .{ .width = 392, .height = 242, .brush = 4, .corner = 48, .around = background, .paper = 0x17212e, .ink = bright },
    .clear = .{ .x = button.x - 20, .y = button.y - 6, .width = button.width + 40, .height = side - button.y + 6 },
};
const button: htk.graphics.v3.Rect = .{ .x = side / 2 - 69, .y = 408, .width = 138, .height = 42 };
pub const Playing = game.Game(model.Net, layout);

/// The order of the fonts in `letters.bin`.
pub const Font = enum(u32) { large, medium, small, compact };

const background = 0x0a0f16;
const bright = 0xf6f2e6;
const quiet = 0x8294a6;
const track = 0x1f2b39;
const accent = 0xffb347;

/// A picture of the guess, painted by a network of its own: a small one in a corner of the canvas, or one over all of it.
pub const Picture = enum { none, small, whole };

pub const State = struct {
    guesses: ?[3]scores.Guess = null,
    milliseconds: u32 = 0,
    inked: bool = false,
    picture: Picture = .none,
    /// The place of the small picture in `corners`.
    corner: u2 = 0,

    /// Follows a change of the drawing and returns the areas to paint for it. New ink takes the picture away.
    pub fn follow(self: *State, change: game.Change, areas: *[3]htk.graphics.v3.Rect) []const htk.graphics.v3.Rect {
        switch (change) {
            .none => return areas[0..0],
            .cleared => {
                self.* = .{};
                areas[0] = full;
                return areas[0..1];
            },
            .ink => |area| {
                var count: usize = 1;
                areas[0] = if (self.picture == .whole) canvas else .{ .x = @intCast(area.x), .y = @intCast(area.y), .width = area.width, .height = area.height };
                if (!self.inked) {
                    areas[count] = answers[0];
                    count += 1;
                }
                if (self.picture == .small) {
                    areas[count] = corners[self.corner];
                    count += 1;
                }
                self.inked = true;
                self.picture = .none;
                return areas[0..count];
            },
        }
    }

    /// Shows the small picture in a corner, where it has new rows, and returns the area to paint for them.
    pub fn show_small(self: *State, corner: u2, rows: painter.Rows) htk.graphics.v3.Rect {
        self.picture = .small;
        self.corner = corner;
        const place = corners[corner];
        return .{ .x = place.x, .y = place.y + @as(i32, @intCast(rows.first)), .width = place.width, .height = @intCast(rows.count) };
    }

    /// Shows the picture over the canvas, which has new rows, and returns the area to paint for them.
    pub fn show_rows(self: *State, rows: painter.Rows) htk.graphics.v3.Rect {
        self.picture = .whole;
        return .{ .x = canvas.x, .y = canvas.y + @as(i32, @intCast(rows.first)), .width = canvas.width, .height = @intCast(rows.count) };
    }
};

pub const full: htk.graphics.v3.Rect = .{ .x = 0, .y = 0, .width = side, .height = side };
pub const canvas: htk.graphics.v3.Rect = .{ .x = layout.x, .y = layout.y, .width = layout.look.width, .height = layout.look.height };
pub const small_side = 96;
/// The places of the small picture, inside the round corners of the canvas: upper right, upper left, lower right, lower left.
pub const corners = blk: {
    const left = canvas.x + 20;
    const right = canvas.x + @as(i32, canvas.width) - 20 - small_side;
    const top = canvas.y + 14;
    const bottom = canvas.y + @as(i32, canvas.height) - 14 - small_side;
    var places: [4]htk.graphics.v3.Rect = undefined;
    for (&places, [4][2]i32{ .{ right, top }, .{ left, top }, .{ right, bottom }, .{ left, bottom } }) |*place, at| {
        place.* = .{ .x = at[0], .y = at[1], .width = small_side, .height = small_side };
    }
    break :blk places;
};
pub const whole_bytes = @as(usize, canvas.width) * canvas.height * 2;
pub const small_bytes = small_side * small_side * 2;

/// The RGB565 pixels of the canvas, low byte first: the ink, the picture over it and the small picture.
pub const Layers = struct { ink: []const u8, whole: []const u8, small: []const u8 };
/// Everything that a new guess changes.
pub const answers = [_]htk.graphics.v3.Rect{
    .{ .x = 84, .y = 8, .width = 300, .height = canvas.y - 8 },
    // The round ends of the letters reach a little above and below their rows.
    .{ .x = 84, .y = rows_top - 4, .width = 300, .height = 3 * row_height + 8 },
};
const rows_top = canvas.y + @as(i32, canvas.height) + 6;
const row_height = 22;
const title_width = 280;
/// The round glass is narrower at the top of taller letters, so a long name takes a smaller font.
const title_fonts = [_]struct { Font, i32 }{ .{ .large, 214 }, .{ .medium, 262 }, .{ .compact, title_width } };
/// Letters such as g reach 15 pixels below the line in the large font, and the canvas starts below them.
const title_baseline = canvas.y - 15;
const note_baseline = 29;
const note_width = 150;
const name_left = 92;
const name_width = 188;
const bar_left = name_left + name_width + 8;
const bar_width = 88;

const List = struct {
    operations: [15]htk.graphics.v3.frame.Operation = undefined,
    count: usize = 0,

    fn add(self: *List, operation: htk.graphics.v3.frame.Operation) void {
        self.operations[self.count] = operation;
        self.count += 1;
    }
};

fn title_font(pack: *const htk.graphics.v3.resources.Pack, value: []const u8) !Font {
    for (title_fonts) |choice| {
        var width: i32 = 0;
        try htk.graphics.v3.text.measure(pack, @backingInt(choice[0]), value, &width);
        if (width <= choice[1] << 16) return choice[0];
    }
    return .compact;
}

fn label(pack: *const htk.graphics.v3.resources.Pack, font: Font, color: u32, left: i32, width: u32, alignment: htk.graphics.v3.frame.Align, baseline: i32, value: u32) !htk.graphics.v3.frame.Operation {
    return htk.graphics.v3.frame.text(pack, .{
        .clip = full,
        .font = @backingInt(font),
        .color = color,
        .left = left << 16,
        .width = width,
        .alignment = alignment,
        .baseline = baseline,
        .value = value,
    });
}

/// The note is as narrow as the top of the round glass, so a long time counts in seconds, with five digits at most.
fn note(buffer: []u8, milliseconds: u32) ![]const u8 {
    if (milliseconds < 10_000) return std.fmt.bufPrint(buffer, "took {d} ms", .{milliseconds});
    return std.fmt.bufPrint(buffer, "took {d} s", .{@min(milliseconds / 1000, 99_999)});
}

/// Paints the parts of the screen inside `areas`.
pub fn paint(target: *htk.graphics.v3.Target, pack: *const htk.graphics.v3.resources.Pack, state: *const State, layers: Layers, areas: []const htk.graphics.v3.Rect) !void {
    var time: [24]u8 = undefined;
    var values: [6][]const u8 = @splat("");
    var list: List = .{};
    values[0] = if (state.guesses) |guesses| model.names[guesses[0].class] else if (state.inked) "..." else "draw something";
    values[5] = "clear";
    list.add(htk.graphics.v3.frame.pixels(.{ .rect = canvas, .slot = if (state.picture == .whole) 1 else 0 }));
    if (state.picture == .small) list.add(htk.graphics.v3.frame.pixels(.{ .rect = corners[state.corner], .slot = 2 }));
    list.add(try label(pack, try title_font(pack, values[0]), if (state.guesses == null) quiet else bright, (side - title_width) / 2, title_width, .center, title_baseline, 0));
    if (state.guesses) |guesses| {
        // The time from the lift of the finger to the guess: the picture, then the whole network.
        values[1] = try note(&time, state.milliseconds);
        list.add(try label(pack, .small, accent, (side - note_width) / 2, note_width, .center, note_baseline, 1));
        for (guesses, 0..) |guess, index| {
            const top = rows_top + @as(i32, @intCast(index)) * row_height;
            values[2 + index] = model.names[guess.class];
            list.add(try label(pack, .small, if (index == 0) bright else quiet, name_left, name_width, .right, top + 16, @intCast(2 + index)));
            list.add(try htk.graphics.v3.frame.shape(.{ .rect = .{ .x = bar_left, .y = top + 5, .width = bar_width, .height = 12 }, .corner = 12, .color = track }));
            const length = @max(12, @as(u32, guess.per_mille) * bar_width / 1000);
            list.add(try htk.graphics.v3.frame.shape(.{ .rect = .{ .x = bar_left, .y = top + 5, .width = length, .height = 12 }, .corner = 12, .color = if (index == 0) accent else quiet }));
        }
    }
    list.add(try htk.graphics.v3.frame.shape(.{ .rect = button, .corner = button.height, .color = track }));
    list.add(try label(pack, .small, bright, button.x, button.width, .center, button.y + 27, 5));
    const sheet: htk.graphics.v3.Pixels = .{ .format = .rgb565, .width = canvas.width, .height = canvas.height, .stride = canvas.width, .data = layers.ink };
    var over = sheet;
    over.data = layers.whole;
    const corner: htk.graphics.v3.Pixels = .{ .format = .rgb565, .width = small_side, .height = small_side, .stride = small_side, .data = layers.small };
    const scene: htk.graphics.v3.frame.Scene = .{
        .background = background,
        .layers = &.{.{ .operations = list.operations[0..list.count], .clip = full }},
        .values = &values,
        .pictures = &.{ sheet, over, corner },
    };
    for (areas) |area| try htk.graphics.v3.frame.draw(target, &scene, area);
}

test "the note gives the time in milliseconds, and in seconds from ten seconds on" {
    var buffer: [24]u8 = undefined;
    try std.testing.expectEqualStrings("took 0 ms", try note(&buffer, 0));
    try std.testing.expectEqualStrings("took 440 ms", try note(&buffer, 440));
    try std.testing.expectEqualStrings("took 9999 ms", try note(&buffer, 9999));
    try std.testing.expectEqualStrings("took 10 s", try note(&buffer, 10_000));
    try std.testing.expectEqualStrings("took 99 s", try note(&buffer, 99_999));
    try std.testing.expectEqualStrings("took 99999 s", try note(&buffer, 99_999_999));
    try std.testing.expectEqualStrings("took 99999 s", try note(&buffer, std.math.maxInt(u32)));
}
