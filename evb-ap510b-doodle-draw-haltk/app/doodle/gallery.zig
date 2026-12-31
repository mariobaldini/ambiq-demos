//! The pictures that the game shows for its best guess: a small one in a corner of the canvas, or one as large as the canvas,
//! such as the logo of a written word. Both grow over the ink a few rows at a time, so the game stays ready for the finger.
const std = @import("std");
const model = @import("model.zig");
const painter = @import("painter.zig");
const scores = @import("scores.zig");
const view = @import("view.zig");

const Rect = @TypeOf(view.canvas);

/// What the board and the PC print after they painted every picture and compared it with the sum of the trainer.
pub const report_text = "pictures {d} of {d} as on the PC";

/// A picture over the canvas hides the drawing, so the best guess needs this share of 1000 before it appears.
pub const sure = 500;

pub const Gallery = struct {
    pack: painter.Pack,
    brush: painter.Painter = .{},
    whole: *[view.whole_bytes]u8,
    small: *[view.small_bytes]u8,
    /// The picture in work lies over the whole canvas.
    over: bool = false,
    corner: u2 = 0,

    /// Starts the picture of the best guess, if it has one. The picture starts as the ink below it, and `more` paints it.
    pub fn start(self: *Gallery, best: scores.Guess, ink: *const [view.whole_bytes]u8) void {
        self.brush.stop();
        const picture = self.pack.picture(self.pack.find(model.labels[best.class]) orelse return) catch return;
        if (picture.width == view.canvas.width and picture.height == view.canvas.height) {
            if (best.per_mille < sure) return;
            @memcpy(self.whole, ink);
            self.over = true;
        } else if (picture.width == view.small_side and picture.height == view.small_side) {
            self.corner = free_corner(ink);
            for (0..view.small_side) |row| @memcpy(self.small[row * view.small_side * 2 ..][0 .. view.small_side * 2], below(ink, self.corner, row));
            self.over = false;
        } else return;
        self.brush.begin(picture);
    }

    /// Paints the next rows of the picture and returns the area to paint, or null when no picture is in work.
    pub fn more(self: *Gallery, state: *view.State) ?Rect {
        if (!self.brush.painting()) return null;
        const target: []u8 = if (self.over) self.whole else self.small;
        while (self.brush.step(target, self.brush.picture.width, null)) |rows| {
            // The first row of the grid completes no row of the picture.
            if (rows.count == 0) continue;
            if (!self.over) return state.show_small(self.corner, rows);
            view.Playing.Canvas.round(self.whole, rows.first, rows.count);
            return state.show_rows(rows);
        }
        return null;
    }

    /// One row of the ink below the small picture in a corner.
    fn below(ink: *const [view.whole_bytes]u8, corner: u2, row: usize) *const [view.small_side * 2]u8 {
        const place = view.corners[corner];
        const left: usize = @intCast(place.x - view.canvas.x);
        const top: usize = @intCast(place.y - view.canvas.y);
        return ink[((top + row) * view.canvas.width + left) * 2 ..][0 .. view.small_side * 2];
    }

    /// The corner where the small picture hides the least ink, and the first of them when several hide as little.
    fn free_corner(ink: *const [view.whole_bytes]u8) u2 {
        var best: u2 = 0;
        var least: usize = std.math.maxInt(usize);
        for (0..view.corners.len) |corner| {
            var inked: usize = 0;
            for (0..view.small_side) |row| {
                const pixels = below(ink, @intCast(corner), row);
                for (0..view.small_side) |x| inked += @intFromBool(std.mem.readInt(u16, pixels[2 * x ..][0..2], .little) != view.Playing.Canvas.paper);
            }
            if (inked < least) {
                least = inked;
                best = @intCast(corner);
            }
        }
        return best;
    }

    pub fn stop(self: *Gallery) void {
        self.brush.stop();
    }
};

const Fixture = struct {
    gallery: *Gallery,
    sheet: *view.Playing.Canvas,
    ink: *[view.whole_bytes]u8,
    expected: *painter.Painter,

    fn init(arena: std.mem.Allocator, shapes: []const painter.Shape) !Fixture {
        var prng = std.Random.DefaultPrng.init(5);
        const gallery = try arena.create(Gallery);
        gallery.* = .{
            .pack = try painter.Pack.open(try painter.random_pack(arena, prng.random(), shapes)),
            .whole = try arena.create([view.whole_bytes]u8),
            .small = try arena.create([view.small_bytes]u8),
        };
        @memset(gallery.whole, 0);
        @memset(gallery.small, 0);
        const sheet = try arena.create(view.Playing.Canvas);
        sheet.clear();
        _ = sheet.stroke(.{ .x = 40, .y = 200 }, .{ .x = 300, .y = 220 });
        const expected = try arena.create(painter.Painter);
        expected.* = .{};
        return .{ .gallery = gallery, .sheet = sheet, .ink = &sheet.pixels, .expected = expected };
    }

    fn guess(label: []const u8, per_mille: u16) scores.Guess {
        for (model.labels, 0..) |known, class| if (std.mem.eql(u8, known, label)) return .{ .class = @intCast(class), .per_mille = per_mille };
        unreachable;
    }
};

const word: painter.Shape = .{ .width = view.canvas.width, .height = view.canvas.height, .factor = 2, .waves = 3, .colours = 4, .units = &.{ 6, 5 }, .name = "ambiq" };
const object: painter.Shape = .{ .width = view.small_side, .height = view.small_side, .factor = 2, .waves = 3, .colours = 5, .units = &.{7}, .name = "cat" };

test "the picture of an object grows in the first corner of the canvas that is free of ink" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var fixture = try Fixture.init(memory.allocator(), &.{ word, object });
    const gallery = fixture.gallery;
    var state: view.State = .{ .inked = true };
    gallery.start(Fixture.guess("cat", 150), fixture.ink);
    try std.testing.expectEqual(view.Picture.none, state.picture);
    const place = view.corners[0];
    const first = gallery.more(&state).?;
    try std.testing.expectEqual(view.Picture.small, state.picture);
    try std.testing.expectEqual(0, state.corner);
    try std.testing.expectEqual(place.x, first.x);
    try std.testing.expectEqual(place.y, first.y);
    try std.testing.expectEqual(place.width, first.width);
    try std.testing.expect(first.height >= 1 and first.height < view.small_side / 2);
    var next: usize = first.height;
    while (gallery.more(&state)) |area| {
        try std.testing.expectEqual(place.y + @as(i32, @intCast(next)), area.y);
        next += area.height;
    }
    try std.testing.expectEqual(view.small_side, next);
    const expected = try memory.allocator().create([view.small_bytes]u8);
    fixture.expected.begin(try gallery.pack.picture(1));
    while (fixture.expected.step(expected, view.small_side, null)) |_| {}
    try std.testing.expectEqualSlices(u8, expected, gallery.small);
}

test "the picture of an object takes the corner with the least ink and grows over that ink" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var fixture = try Fixture.init(memory.allocator(), &.{ word, object });
    const gallery = fixture.gallery;
    // The fixture has a line through the lower left corner. Thick ink fills the two upper corners and the lower right one.
    for ([_]usize{ 0, 1, 2 }) |corner| {
        const place = view.corners[corner];
        const x: i16 = @intCast(place.x - view.canvas.x);
        const y: i16 = @intCast(place.y - view.canvas.y);
        for (0..12) |line| _ = fixture.sheet.stroke(.{ .x = x + 4, .y = y + 4 + @as(i16, @intCast(line)) * 8 }, .{ .x = x + 90, .y = y + 4 + @as(i16, @intCast(line)) * 8 });
    }
    var state: view.State = .{ .inked = true };
    gallery.start(Fixture.guess("cat", 150), fixture.ink);
    const first = gallery.more(&state).?;
    try std.testing.expectEqual(3, state.corner);
    try std.testing.expectEqual(view.corners[3].x, first.x);
    try std.testing.expectEqual(view.corners[3].y, first.y);
    // The rows below the new ones show the ink of that corner, with the line of the fixture.
    const left: usize = @intCast(view.corners[3].x - view.canvas.x);
    const top: usize = @intCast(view.corners[3].y - view.canvas.y);
    var inked = false;
    for (first.height..view.small_side) |row| {
        const under = fixture.ink[((top + row) * view.canvas.width + left) * 2 ..][0 .. view.small_side * 2];
        try std.testing.expectEqualSlices(u8, under, gallery.small[row * view.small_side * 2 ..][0 .. view.small_side * 2]);
        inked = inked or !std.mem.allEqual(u8, under[2..], under[0]) or under[0] != under[1];
    }
    try std.testing.expect(inked);
}

test "the picture of a word grows over the ink and ends with the round corners of the paper" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var fixture = try Fixture.init(memory.allocator(), &.{ word, object });
    const gallery = fixture.gallery;
    var state: view.State = .{ .inked = true };
    gallery.start(Fixture.guess("ambiq", 900), fixture.ink);
    try std.testing.expectEqual(view.Picture.none, state.picture);
    try std.testing.expectEqualSlices(u8, fixture.ink, gallery.whole);

    const stride = @as(usize, view.canvas.width) * 2;
    const first = gallery.more(&state).?;
    try std.testing.expectEqual(view.Picture.whole, state.picture);
    try std.testing.expectEqual(view.canvas.x, first.x);
    try std.testing.expectEqual(view.canvas.y, first.y);
    try std.testing.expectEqual(view.canvas.width, first.width);
    try std.testing.expect(first.height >= 1 and first.height < view.canvas.height / 2);
    // The rows below the new ones still show the ink.
    try std.testing.expectEqualSlices(u8, fixture.ink[first.height * stride ..], gallery.whole[first.height * stride ..]);
    try std.testing.expect(!std.mem.eql(u8, fixture.ink[0 .. first.height * stride], gallery.whole[0 .. first.height * stride]));

    var next: usize = first.height;
    while (gallery.more(&state)) |area| {
        try std.testing.expectEqual(view.canvas.y + @as(i32, @intCast(next)), area.y);
        next += area.height;
    }
    try std.testing.expectEqual(view.canvas.height, next);

    const expected = try memory.allocator().create([view.whole_bytes]u8);
    fixture.expected.begin(try gallery.pack.picture(0));
    while (fixture.expected.step(expected, view.canvas.width, null)) |_| {}
    // The middle is the picture, and the first pixel lies outside the round corner, as on the paper.
    const middle = (120 * @as(usize, view.canvas.width) + 200) * 2;
    try std.testing.expectEqualSlices(u8, expected[middle..][0..400], gallery.whole[middle..][0..400]);
    try std.testing.expectEqualSlices(u8, fixture.ink[0..2], gallery.whole[0..2]);
    view.Playing.Canvas.round(expected, 0, view.canvas.height);
    try std.testing.expectEqualSlices(u8, expected, gallery.whole);
}

test "a word that the network is not sure of keeps its ink" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var fixture = try Fixture.init(memory.allocator(), &.{ word, object });
    var state: view.State = .{ .inked = true };
    fixture.gallery.start(Fixture.guess("ambiq", sure - 1), fixture.ink);
    try std.testing.expectEqual(null, fixture.gallery.more(&state));
    try std.testing.expectEqual(view.Picture.none, state.picture);
    fixture.gallery.start(Fixture.guess("ambiq", sure), fixture.ink);
    try std.testing.expect(fixture.gallery.more(&state) != null);
}

test "an object without a picture, or with one of another size, shows none" {
    var odd = object;
    odd.width = 80;
    odd.name = "dog";
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var fixture = try Fixture.init(memory.allocator(), &.{ word, object, odd });
    var state: view.State = .{ .inked = true };
    for ([_][]const u8{ "table", "dog" }) |name| {
        fixture.gallery.start(Fixture.guess(name, 990), fixture.ink);
        try std.testing.expectEqual(null, fixture.gallery.more(&state));
        try std.testing.expectEqual(view.Picture.none, state.picture);
    }
}

test "new ink ends a picture that is still growing" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var fixture = try Fixture.init(memory.allocator(), &.{ word, object });
    var state: view.State = .{ .inked = true };
    for ([_][]const u8{ "ambiq", "cat" }) |name| {
        fixture.gallery.start(Fixture.guess(name, 900), fixture.ink);
        const first = fixture.gallery.more(&state).?;
        fixture.gallery.stop();
        try std.testing.expectEqual(null, fixture.gallery.more(&state));
        // A later guess starts again from the first row.
        fixture.gallery.start(Fixture.guess(name, 900), fixture.ink);
        try std.testing.expectEqual(first.y, fixture.gallery.more(&state).?.y);
    }
}

test "the pack holds pictures of the model's objects, in the two sizes of the screen" {
    const pack = try painter.Pack.open(@embedFile("pictures.bin"));
    try std.testing.expect(pack.count != 0);
    for (0..pack.count) |index| {
        const known = for (model.labels) |label| {
            if (std.mem.eql(u8, label, pack.label(index))) break true;
        } else false;
        try std.testing.expect(known);
        const picture = try pack.picture(index);
        const size = [2]usize{ picture.width, picture.height };
        const over: [2]usize = .{ view.canvas.width, view.canvas.height };
        const corner: [2]usize = .{ view.small_side, view.small_side };
        try std.testing.expect(std.mem.eql(usize, &size, &over) or std.mem.eql(usize, &size, &corner));
    }
}

test "each name of the model has a picture, except the writing that is no known word" {
    const pack = try painter.Pack.open(@embedFile("pictures.bin"));
    for (model.labels) |label| {
        try std.testing.expectEqual(std.mem.eql(u8, label, "writing"), pack.find(label) == null);
    }
}

test "the painter gives the pictures that the trainer measured" {
    const pack = try painter.Pack.open(@embedFile("pictures.bin"));
    const brush = try std.testing.allocator.create(painter.Painter);
    defer std.testing.allocator.destroy(brush);
    brush.* = .{};
    const pixels = try std.testing.allocator.alloc(u8, view.whole_bytes);
    defer std.testing.allocator.free(pixels);
    for (0..pack.count) |index| {
        const picture = try pack.picture(index);
        // Every picture over the canvas and every eighth small one: `doodle check --pack` and the board compare them all.
        if (picture.width != view.canvas.width and index % 8 != 0) continue;
        var sum: std.hash.Crc32 = .init();
        brush.begin(picture);
        while (brush.step(pixels, picture.width, &sum)) |_| {}
        try std.testing.expectEqual(picture.crc, sum.final());
    }
}
