//! Makes stroke files of handwritten digits, letters and words, so the network learns them from the pictures that the
//! board draws. The characters come from the pictures of EMNIST ByClass and, for the learning, as many again from
//! `pens.zig`: characters that people wrote with a pen, and stroke fonts.
const std = @import("std");
const figures = @import("figures.zig");
const pens = @import("pens.zig");
const quickdraw = @import("quickdraw.zig");

pub const digits = 10;
pub const letters = 26;
/// The classes of EMNIST ByClass: the digits, the capital letters and the small letters.
pub const emnist_classes = digits + 2 * letters;

/// The name of the stroke file for an EMNIST class. A capital letter and its small letter share one file.
pub fn label(class: usize) []const u8 {
    const names = comptime table: {
        var list: [digits + letters][]const u8 = undefined;
        for (0..digits) |digit| list[digit] = std.fmt.comptimePrint("number {d}", .{digit});
        for (0..letters) |letter| list[digits + letter] = std.fmt.comptimePrint("letter {c}", .{'a' + letter});
        break :table list;
    };
    return names[if (class < digits + letters) class else class - letters];
}

pub const writing = "writing";
/// Written words with a file of their own, so the network knows them at a glance. All other words are `writing`.
pub const words = [_][]const u8{ "ambiq", "ces" };

/// True for the files that this tool makes. `fetch` cannot download them.
pub fn made(name: []const u8) bool {
    for (words ++ [_][]const u8{ figures.heart, figures.person }) |word| if (std.mem.eql(u8, name, word)) return true;
    return std.mem.startsWith(u8, name, "number ") or std.mem.startsWith(u8, name, "letter ") or std.mem.eql(u8, name, writing);
}

/// A zero without a line through it and the letter o, capital or small, are the same picture as a circle. The network has
/// one name for all of them, so these characters are learning drawings of the circle, in a file beside the circles of the game.
pub const circle = "circle";
pub const circle_file = "circle written";
const circle_classes = [_]usize{ 0, capital + ('o' - 'a'), small + ('o' - 'a') };

/// The letters i and l are often one bare bar, as the number 1 is. The network calls each such bar "number 1", so the files of
/// these letters hold only those that show more: a dot, serifs, a foot or a bend.
const bar_letters = [_]usize{ 'i' - 'a', 'l' - 'a' };

/// True for one stroke that goes nearly straight down.
pub fn bare(shape: *const Shape) bool {
    if (shape.strokes != 1) return false;
    const line = shape.stroke(0);
    const first = line[0];
    const last = line[line.len - 1];
    const long = apart(first, last);
    if (long < 100 or @abs(last.x - first.x) > @abs(last.y - first.y)) return false;
    const across: f32 = @floatFromInt(last.x - first.x);
    const down: f32 = @floatFromInt(last.y - first.y);
    for (line) |at| {
        const x: f32 = @floatFromInt(at.x - first.x);
        const y: f32 = @floatFromInt(at.y - first.y);
        if (@abs(across * y - down * x) > 0.08 * long * long) return false;
    }
    return true;
}

/// The letters of `pool` that are no bare bar.
fn without_bars(arena: std.mem.Allocator, pool: *const Pool) !Pool {
    const storage = try arena.create(quickdraw.Storage);
    const shape = try arena.create(Shape);
    var result: Pool = .{};
    for (pool.order.items, 0..) |place, index| {
        const record = pool.record(index);
        const drawing = quickdraw.drawing(quickdraw.first(record) orelse continue, storage) orelse continue;
        if (!shape_of(drawing, shape) or bare(shape)) continue;
        try result.add(arena, place, record);
        result.head += @intFromBool(index < pool.head);
    }
    return result;
}

/// The name of a character that a person wrote with a pen.
pub fn name_of_drawing(class: usize, drawing: @import("doodle").picture.Drawing) []const u8 {
    var shape: Shape = .{};
    if (class >= digits and std.mem.indexOfScalar(usize, &bar_letters, (class - digits) % letters) != null and shape_of(drawing, &shape) and bare(&shape)) return label(1);
    return name_of(class);
}

/// The name that the network gives to a character of an EMNIST class as people write it.
pub fn name_of(class: usize) []const u8 {
    return if (std.mem.indexOfScalar(usize, &circle_classes, class) != null) circle else label(class);
}

fn shape_with(strokes: []const []const Point) Shape {
    var shape: Shape = .{};
    for (strokes) |points| _ = shape.add(points);
    return shape;
}

test "one nearly straight stroke down is a bare bar, and a letter with a dot, a foot or a bend is not" {
    try std.testing.expect(bare(&shape_with(&.{&.{ .{ .x = 0, .y = 0 }, .{ .x = 9, .y = 120 }, .{ .x = 4, .y = 255 } }})));
    try std.testing.expect(bare(&shape_with(&.{&.{ .{ .x = 0, .y = 255 }, .{ .x = 120, .y = 0 } }})));
    try std.testing.expect(!bare(&shape_with(&.{&.{ .{ .x = 0, .y = 0 }, .{ .x = 255, .y = 90 } }})));
    try std.testing.expect(!bare(&shape_with(&.{ &.{ .{ .x = 0, .y = 60 }, .{ .x = 0, .y = 255 } }, &.{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 } } })));
    try std.testing.expect(!bare(&shape_with(&.{&.{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 255 }, .{ .x = 90, .y = 255 } }})));
    try std.testing.expect(!bare(&shape_with(&.{&.{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 200 }, .{ .x = 50, .y = 255 } }})));
    try std.testing.expect(!bare(&.{}));
}

test "a letter that is a bare bar leaves its file and gets the name of the number 1" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const bar = shape_with(&.{&.{ .{ .x = 0, .y = 0 }, .{ .x = 9, .y = 255 } }});
    const foot = shape_with(&.{&.{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 255 }, .{ .x = 90, .y = 255 } }});
    var pool: Pool = .{};
    for ([_]*const Shape{ &bar, &foot, &bar, &foot }, 0..) |shape, key| {
        var bytes: std.ArrayList(u8) = .empty;
        try store(arena, &bytes, key, shape);
        try pool.add(arena, @intCast(key), bytes.items);
    }
    pool.head = 2;
    const kept = try without_bars(arena, &pool);
    try std.testing.expectEqualSlices(u32, &.{ 1, 3 }, kept.order.items);
    try std.testing.expectEqual(1, kept.head);
    var storage: quickdraw.Storage = .{};
    const drawn = quickdraw.drawing(quickdraw.first(pool.record(0)).?, &storage).?;
    for ([_]usize{ capital + 8, small + 8, capital + 11, small + 11, 1 }) |class| try std.testing.expectEqualStrings("number 1", name_of_drawing(class, drawn));
    try std.testing.expectEqualStrings("letter j", name_of_drawing(small + 9, drawn));
    try std.testing.expectEqualStrings("letter l", name_of_drawing(small + 11, quickdraw.drawing(quickdraw.first(pool.record(1)).?, &storage).?));
}

test "the digits, the capital letters and the small letters get the names of 36 files" {
    try std.testing.expectEqualStrings("number 0", label(0));
    try std.testing.expectEqualStrings("number 9", label(9));
    try std.testing.expectEqualStrings("letter a", label(10));
    try std.testing.expectEqualStrings("letter z", label(35));
    try std.testing.expectEqualStrings("letter a", label(36));
    try std.testing.expectEqualStrings("letter z", label(61));
    try std.testing.expect(made("number 7"));
    try std.testing.expect(made("letter q"));
    try std.testing.expect(made("writing"));
    try std.testing.expect(made("ambiq"));
    try std.testing.expect(made("ces"));
    try std.testing.expect(!made("lettuce"));
    try std.testing.expect(!made("cat"));
}

const Point = @import("doodle").picture.Point;
const side = 28;
/// The pictures are enlarged before thinning, so the strokes come out smooth.
const factor = 4;
const margin = 2;
const grid = side * factor + 2 * margin;
const Bitmap = [grid * grid]bool;

pub const Images = struct {
    pixels: []const u8,
    count: usize,

    pub fn open(bytes: []const u8) !Images {
        if (bytes.len < 16 or std.mem.readInt(u32, bytes[0..4], .big) != 0x803) return error.NotAnImageFile;
        const count = std.mem.readInt(u32, bytes[4..8], .big);
        if (std.mem.readInt(u32, bytes[8..12], .big) != side or std.mem.readInt(u32, bytes[12..16], .big) != side) return error.NotAnImageFile;
        if (bytes.len != 16 + @as(usize, count) * side * side) return error.NotAnImageFile;
        return .{ .pixels = bytes[16..], .count = count };
    }

    pub fn picture(self: Images, index: usize) *const [side * side]u8 {
        return self.pixels[index * side * side ..][0 .. side * side];
    }
};

pub fn classes(bytes: []const u8) ![]const u8 {
    if (bytes.len < 8 or std.mem.readInt(u32, bytes[0..4], .big) != 0x801) return error.NotALabelFile;
    if (bytes.len != 8 + @as(usize, std.mem.readInt(u32, bytes[4..8], .big))) return error.NotALabelFile;
    for (bytes[8..]) |class| if (class >= emnist_classes) return error.NotALabelFile;
    return bytes[8..];
}

/// The strokes of one character or word, as chains of points.
pub const Shape = struct {
    points: [quickdraw.max_points]Point = undefined,
    ends: [quickdraw.max_strokes]u16 = undefined,
    strokes: usize = 0,

    fn used(self: *const Shape) usize {
        return if (self.strokes == 0) 0 else self.ends[self.strokes - 1];
    }

    pub fn stroke(self: *const Shape, index: usize) []const Point {
        return self.points[if (index == 0) 0 else self.ends[index - 1]..self.ends[index]];
    }

    fn add(self: *Shape, points: []const Point) bool {
        const first = self.used();
        if (self.strokes == self.ends.len or first + points.len > self.points.len) return false;
        @memcpy(self.points[first..][0..points.len], points);
        self.ends[self.strokes] = @intCast(first + points.len);
        self.strokes += 1;
        return true;
    }
};

pub const Work = struct {
    bitmap: Bitmap = undefined,
    marks: Bitmap = undefined,
    walked: [grid * grid]u8 = undefined,
    chain: [grid * grid + 1]Point = undefined,
    keep: [grid * grid + 1]bool = undefined,
    spans: [grid * grid + 1][2]u16 = undefined,
};

const steps = [8]isize{ -grid, -grid + 1, 1, grid + 1, grid, grid - 1, -1, -grid - 1 };

fn beside(place: usize, direction: usize) usize {
    return @intCast(@as(isize, @intCast(place)) + steps[direction]);
}

fn around(bitmap: *const Bitmap, place: usize) [8]bool {
    var result: [8]bool = undefined;
    for (&result, 0..) |*cell, direction| cell.* = bitmap[beside(place, direction)];
    return result;
}

fn degree(bitmap: *const Bitmap, place: usize) usize {
    var count: usize = 0;
    for (around(bitmap, place)) |cell| count += @intFromBool(cell);
    return count;
}

/// The upright picture, enlarged with soft edges and cut at half of the brightest value.
fn ink(raw: *const [side * side]u8, out: *Bitmap) void {
    @memset(out, false);
    for (0..side * factor) |row| {
        const down = 2 * @as(i32, @intCast(row)) + 1 - factor;
        const top = @divFloor(down, 2 * factor);
        const low: u32 = @intCast(down - top * 2 * factor);
        for (0..side * factor) |column| {
            const across = 2 * @as(i32, @intCast(column)) + 1 - factor;
            const left = @divFloor(across, 2 * factor);
            const right: u32 = @intCast(across - left * 2 * factor);
            var sum: u32 = 0;
            inline for (.{ 0, 1 }) |y| inline for (.{ 0, 1 }) |x| {
                const from_row: usize = @intCast(std.math.clamp(top + y, 0, side - 1));
                const from_column: usize = @intCast(std.math.clamp(left + x, 0, side - 1));
                const share = (if (y == 0) 2 * factor - low else low) * (if (x == 0) 2 * factor - right else right);
                // The file holds each picture turned: its rows are the columns of the character.
                sum += share * raw[from_column * side + from_row];
            };
            out[(row + margin) * grid + column + margin] = sum >= 128 * 4 * factor * factor;
        }
    }
}

/// Peels the ink to lines of one pixel (Zhang and Suen), then takes the corner pixels of stairs away, so each pixel of a
/// line has two neighbours.
fn thin(bitmap: *Bitmap, marks: *Bitmap) void {
    var changed = true;
    while (changed) {
        changed = false;
        inline for (.{ 0, 1 }) |pass| {
            @memset(marks, false);
            var any = false;
            for (1..grid - 1) |row| for (1..grid - 1) |column| {
                const place = row * grid + column;
                if (!bitmap[place]) continue;
                const near = around(bitmap, place);
                var count: usize = 0;
                var turns: usize = 0;
                for (near, 0..) |cell, direction| {
                    count += @intFromBool(cell);
                    turns += @intFromBool(!cell and near[(direction + 1) % 8]);
                }
                if (count < 2 or count > 6 or turns != 1) continue;
                const north = near[0];
                const east = near[2];
                const south = near[4];
                const west = near[6];
                const gone = if (pass == 0) !(north and east and south) and !(east and south and west) else !(north and east and west) and !(north and south and west);
                if (gone) {
                    marks[place] = true;
                    any = true;
                }
            };
            if (any) {
                for (bitmap, marks) |*cell, mark| cell.* = cell.* and !mark;
                changed = true;
            }
        }
    }
    for (1..grid - 1) |row| for (1..grid - 1) |column| {
        const place = row * grid + column;
        if (!bitmap[place]) continue;
        const near = around(bitmap, place);
        if ((near[0] and near[2] and !near[5]) or (near[2] and near[4] and !near[7]) or (near[4] and near[6] and !near[1]) or (near[6] and near[0] and !near[3])) bitmap[place] = false;
    };
}

/// A side branch shorter than this is an effect of the thinning, not a stroke of the writer.
const spur = 6;

fn point(place: usize) Point {
    return .{ .x = @intCast(place % grid), .y = @intCast(place / grid) };
}

/// Takes the short side branches of a thinned bitmap away, up to the line that they leave.
fn prune(bitmap: *Bitmap) void {
    for (1..grid - 1) |row| for (1..grid - 1) |column| {
        const start = row * grid + column;
        if (!bitmap[start] or degree(bitmap, start) != 1) continue;
        var path: [spur]usize = undefined;
        var length: usize = 0;
        var place = start;
        var from = start;
        const branch = while (length < spur) {
            path[length] = place;
            length += 1;
            const next = for (0..8) |way| {
                const to = beside(place, way);
                if (bitmap[to] and to != from) break to;
            } else break false;
            from = place;
            place = next;
            const ways = degree(bitmap, place);
            if (ways >= 3) break true;
            if (ways == 1) break false;
        } else false;
        if (branch) for (path[0..length]) |cell| {
            bitmap[cell] = false;
        };
    };
}

fn bend(from: ?usize, to: usize) usize {
    const heading = from orelse return 0;
    return @min((to + 8 - heading) % 8, (heading + 8 - to) % 8);
}

/// Follows the lines of a thinned bitmap as a pen would: from each loose end, straight on at a crossing, and then the lines
/// that are left. A line that ends beside an earlier one joins it. False when the shape is too large.
fn trace(work: *Work, shape: *Shape) bool {
    const bitmap = &work.bitmap;
    const seen = &work.walked;
    shape.strokes = 0;
    @memset(seen, 0);
    inline for (.{ true, false }) |ends| {
        for (1..grid - 1) |row| for (1..grid - 1) |column| {
            const start = row * grid + column;
            if (!bitmap[start] or seen[start] != 0) continue;
            const ways = degree(bitmap, start);
            if (ends and ways != 1) continue;
            if (ways == 0) {
                seen[start] = 1;
                if (!shape.add(&.{ point(start), point(start) })) return false;
                continue;
            }
            var length: usize = 0;
            for (0..8) |way| {
                const to = beside(start, way);
                if (!bitmap[to] or seen[to] == 0) continue;
                work.chain[0] = point(to);
                length = 1;
                break;
            }
            const joined = length;
            var place = start;
            var heading: ?usize = null;
            while (true) {
                seen[place] = 1;
                work.chain[length] = point(place);
                length += 1;
                var best: ?usize = null;
                for (0..8) |way| {
                    const to = beside(place, way);
                    if (!bitmap[to] or seen[to] != 0) continue;
                    if (best == null or bend(heading, way) < bend(heading, best.?)) best = way;
                }
                heading = best orelse break;
                place = beside(place, heading.?);
            }
            // One pixel between lines that are drawn already adds nothing.
            if (length - joined == 1) continue;
            var link: ?usize = null;
            for (0..8) |way| {
                const to = beside(place, way);
                if (!bitmap[to]) continue;
                const recent = for (work.chain[length -| 4 .. length - 1]) |near| {
                    if (std.meta.eql(near, point(to))) break true;
                } else false;
                if (recent) continue;
                if (link == null or bend(heading, way) < bend(heading, link.?)) link = way;
            }
            if (link) |way| {
                work.chain[length] = point(beside(place, way));
                length += 1;
            }
            if (!shape.add(work.chain[0..length])) return false;
        };
    }
    return true;
}

/// Keeps the points of a chain that the straight lines between the kept points would miss by more than a pixel
/// (Ramer, Douglas and Peucker).
fn simplify(work: *Work, chain: []const Point, out: []Point) usize {
    const keep = work.keep[0..chain.len];
    @memset(keep, false);
    keep[0] = true;
    keep[chain.len - 1] = true;
    var waiting: usize = 1;
    work.spans[0] = .{ 0, @intCast(chain.len - 1) };
    while (waiting != 0) {
        waiting -= 1;
        const first = work.spans[waiting][0];
        const last = work.spans[waiting][1];
        if (last - first < 2) continue;
        const from = chain[first];
        const to = chain[last];
        const along_x = @as(i64, to.x) - from.x;
        const along_y = @as(i64, to.y) - from.y;
        const length = along_x * along_x + along_y * along_y;
        var farthest: i64 = 0;
        var chosen: u16 = first;
        for (chain[first + 1 .. last], first + 1..) |at, index| {
            const off_x = @as(i64, at.x) - from.x;
            const off_y = @as(i64, at.y) - from.y;
            const cross = along_x * off_y - along_y * off_x;
            const far = if (length == 0) off_x * off_x + off_y * off_y else cross * cross;
            if (far > farthest) {
                farthest = far;
                chosen = @intCast(index);
            }
        }
        if (farthest <= 2 * @max(length, 1)) continue;
        keep[chosen] = true;
        work.spans[waiting] = .{ first, chosen };
        work.spans[waiting + 1] = .{ chosen, last };
        waiting += 2;
    }
    var count: usize = 0;
    for (chain, keep) |at, kept| {
        if (!kept) continue;
        out[count] = at;
        count += 1;
    }
    return count;
}

/// Moves the shape to the corner and scales it, so its longer side spans 0 to 255 as in the files of Quick, Draw!.
pub fn fit(shape: *Shape) void {
    const points = shape.points[0..shape.used()];
    if (points.len == 0) return;
    var low_x: i32 = points[0].x;
    var low_y: i32 = points[0].y;
    var high_x = low_x;
    var high_y = low_y;
    for (points) |at| {
        low_x = @min(low_x, at.x);
        low_y = @min(low_y, at.y);
        high_x = @max(high_x, at.x);
        high_y = @max(high_y, at.y);
    }
    const span = @max(@max(high_x - low_x, high_y - low_y), 1);
    for (points) |*at| at.* = .{
        .x = @intCast(@divFloor((at.x - low_x) * 255 + @divFloor(span, 2), span)),
        .y = @intCast(@divFloor((at.y - low_y) * 255 + @divFloor(span, 2), span)),
    };
}

/// The strokes of one EMNIST picture. False for a picture without ink or with more lines than a drawing holds.
pub fn convert(raw: *const [side * side]u8, work: *Work, shape: *Shape) bool {
    ink(raw, &work.bitmap);
    thin(&work.bitmap, &work.marks);
    prune(&work.bitmap);
    var lines: Shape = .{};
    if (!trace(work, &lines) or lines.strokes == 0) return false;
    shape.strokes = 0;
    for (0..lines.strokes) |index| {
        var short: [grid * grid + 1]Point = undefined;
        const count = simplify(work, lines.stroke(index), &short);
        if (!shape.add(short[0..count])) return false;
    }
    fit(shape);
    return true;
}

/// Appends the shape as a record of a Quick, Draw! file.
pub fn store(arena: std.mem.Allocator, bytes: *std.ArrayList(u8), key: u64, shape: *const Shape) !void {
    var header: [17]u8 = @splat(0);
    std.mem.writeInt(u64, header[0..8], key, .little);
    header[8..10].* = "ZZ".*;
    header[10] = 1;
    std.mem.writeInt(u16, header[15..17], @intCast(shape.strokes), .little);
    try bytes.appendSlice(arena, &header);
    for (0..shape.strokes) |index| {
        const points = shape.stroke(index);
        var count: [2]u8 = undefined;
        std.mem.writeInt(u16, &count, @intCast(points.len), .little);
        try bytes.appendSlice(arena, &count);
        for (points) |at| try bytes.append(arena, @intCast(at.x));
        for (points) |at| try bytes.append(arena, @intCast(at.y));
    }
}

fn blank() Bitmap {
    return @splat(false);
}

test "an image file gives its pictures, and other bytes are refused" {
    var bytes: [16 + 2 * side * side]u8 = @splat(0);
    std.mem.writeInt(u32, bytes[0..4], 0x803, .big);
    std.mem.writeInt(u32, bytes[4..8], 2, .big);
    std.mem.writeInt(u32, bytes[8..12], side, .big);
    std.mem.writeInt(u32, bytes[12..16], side, .big);
    bytes[16 + side * side + 5] = 77;
    const images = try Images.open(&bytes);
    try std.testing.expectEqual(2, images.count);
    try std.testing.expectEqual(77, images.picture(1)[5]);
    try std.testing.expectError(error.NotAnImageFile, Images.open(bytes[0 .. bytes.len - 1]));
    bytes[3] = 1;
    try std.testing.expectError(error.NotAnImageFile, Images.open(&bytes));
}

test "a label file gives its classes, and other bytes are refused" {
    var bytes = [_]u8{ 0, 0, 8, 1, 0, 0, 0, 3, 0, 35, 61 };
    try std.testing.expectEqualSlices(u8, &.{ 0, 35, 61 }, try classes(&bytes));
    bytes[10] = 62;
    try std.testing.expectError(error.NotALabelFile, classes(&bytes));
    bytes[10] = 61;
    try std.testing.expectError(error.NotALabelFile, classes(bytes[0..10]));
}

test "the ink of a picture stands upright and four times as large" {
    var raw: [side * side]u8 = @splat(0);
    // In the file this is a level bar. On paper the writer drew an upright one.
    for (4..24) |along| for (13..15) |across| {
        raw[across * side + along] = 255;
    };
    var bitmap: Bitmap = undefined;
    ink(&raw, &bitmap);
    var low: [2]usize = .{ grid, grid };
    var high: [2]usize = .{ 0, 0 };
    for (bitmap, 0..) |cell, place| {
        if (!cell) continue;
        inline for (.{ place % grid, place / grid }, 0..) |value, axis| {
            low[axis] = @min(low[axis], value);
            high[axis] = @max(high[axis], value);
        }
    }
    try std.testing.expectEqual(margin + 13 * factor, low[0]);
    try std.testing.expectEqual(margin + 15 * factor - 1, high[0]);
    try std.testing.expectEqual(margin + 4 * factor, low[1]);
    try std.testing.expectEqual(margin + 24 * factor - 1, high[1]);
}

test "a thick bar thins to one line and a thick ring to one loop" {
    var marks: Bitmap = undefined;
    var bar = blank();
    for (30..40) |row| for (20..90) |column| {
        bar[row * grid + column] = true;
    };
    thin(&bar, &marks);
    var ends: usize = 0;
    var pixels: usize = 0;
    for (bar, 0..) |cell, place| {
        if (!cell) continue;
        pixels += 1;
        const ways = degree(&bar, place);
        try std.testing.expect(ways == 1 or ways == 2);
        ends += @intFromBool(ways == 1);
    }
    try std.testing.expectEqual(2, ends);
    try std.testing.expect(pixels >= 55 and pixels <= 70);

    var ring = blank();
    for (0..grid) |row| for (0..grid) |column| {
        const x = @as(i32, @intCast(column)) - 58;
        const y = @as(i32, @intCast(row)) - 58;
        const far = x * x + y * y;
        ring[row * grid + column] = far <= 40 * 40 and far >= 28 * 28;
    };
    thin(&ring, &marks);
    pixels = 0;
    for (ring, 0..) |cell, place| {
        if (!cell) continue;
        pixels += 1;
        try std.testing.expectEqual(2, degree(&ring, place));
    }
    try std.testing.expect(pixels > 150);
}

test "a cross gives one stroke straight through and two that join it, a square one closed stroke and a lone pixel a dot" {
    const work = try std.testing.allocator.create(Work);
    defer std.testing.allocator.destroy(work);
    var shape: Shape = .{};

    work.bitmap = blank();
    for (20..61) |along| {
        work.bitmap[40 * grid + along] = true;
        work.bitmap[along * grid + 40] = true;
    }
    try std.testing.expect(trace(work, &shape));
    try std.testing.expectEqual(3, shape.strokes);
    try std.testing.expectEqual(41, shape.stroke(0).len);
    try std.testing.expectEqual(Point{ .x = 40, .y = 20 }, shape.stroke(0)[0]);
    try std.testing.expectEqual(Point{ .x = 40, .y = 60 }, shape.stroke(0)[40]);
    for (1..3) |index| {
        try std.testing.expectEqual(21, shape.stroke(index).len);
        try std.testing.expectEqual(Point{ .x = 40, .y = 40 }, shape.stroke(index)[20]);
    }

    work.bitmap = blank();
    for (20..41) |along| {
        work.bitmap[20 * grid + along] = true;
        work.bitmap[40 * grid + along] = true;
        work.bitmap[along * grid + 20] = true;
        work.bitmap[along * grid + 40] = true;
    }
    try std.testing.expect(trace(work, &shape));
    try std.testing.expectEqual(1, shape.strokes);
    try std.testing.expectEqual(81, shape.stroke(0).len);
    try std.testing.expectEqual(shape.stroke(0)[0], shape.stroke(0)[80]);

    work.bitmap = blank();
    work.bitmap[50 * grid + 50] = true;
    try std.testing.expect(trace(work, &shape));
    try std.testing.expectEqual(1, shape.strokes);
    try std.testing.expectEqualSlices(Point, &.{ .{ .x = 50, .y = 50 }, .{ .x = 50, .y = 50 } }, shape.stroke(0));
}

test "a short side branch is taken away and a long one stays" {
    const work = try std.testing.allocator.create(Work);
    defer std.testing.allocator.destroy(work);
    var shape: Shape = .{};
    work.bitmap = blank();
    for (20..81) |column| work.bitmap[40 * grid + column] = true;
    for (41..45) |row| work.bitmap[row * grid + 50] = true;
    prune(&work.bitmap);
    try std.testing.expect(!work.bitmap[42 * grid + 50]);
    try std.testing.expect(work.bitmap[40 * grid + 20] and work.bitmap[40 * grid + 80]);
    try std.testing.expect(trace(work, &shape));
    try std.testing.expectEqual(1, shape.strokes);
    try std.testing.expectEqual(61, shape.stroke(0).len);

    for (41..60) |row| work.bitmap[row * grid + 50] = true;
    prune(&work.bitmap);
    try std.testing.expect(work.bitmap[59 * grid + 50]);
    try std.testing.expect(trace(work, &shape));
    try std.testing.expectEqual(2, shape.strokes);
    try std.testing.expectEqual(Point{ .x = 50, .y = 40 }, shape.stroke(1)[shape.stroke(1).len - 1]);
}

test "a straight chain keeps its two ends, and a corner stays" {
    const work = try std.testing.allocator.create(Work);
    defer std.testing.allocator.destroy(work);
    var chain: [40]Point = undefined;
    var out: [40]Point = undefined;
    for (chain[0..30], 0..) |*at, index| at.* = .{ .x = @intCast(index), .y = @intCast(index / 3) };
    try std.testing.expectEqual(2, simplify(work, chain[0..30], &out));
    try std.testing.expectEqual(Point{ .x = 29, .y = 9 }, out[1]);

    for (chain[0..10], 0..) |*at, index| at.* = .{ .x = @intCast(index), .y = 0 };
    for (chain[10..20], 0..) |*at, index| at.* = .{ .x = 10, .y = @intCast(index) };
    try std.testing.expectEqual(3, simplify(work, chain[0..20], &out));
    try std.testing.expectEqual(Point{ .x = 10, .y = 0 }, out[1]);

    for (chain[0..10], 0..) |*at, index| at.* = .{ .x = @intCast(index), .y = 0 };
    for (chain[10..20], 0..) |*at, index| at.* = .{ .x = 10, .y = @intCast(index) };
    for (chain[20..30], 0..) |*at, index| at.* = .{ .x = @intCast(10 - index), .y = 10 };
    for (chain[30..40], 0..) |*at, index| at.* = .{ .x = 0, .y = @intCast(10 - index) };
    chain[39] = chain[0];
    try std.testing.expectEqual(5, simplify(work, &chain, &out));
    try std.testing.expectEqual(out[0], out[4]);
}

test "a stored shape spans 0 to 255 and reads back as a drawing" {
    var shape: Shape = .{};
    try std.testing.expect(shape.add(&.{ .{ .x = 10, .y = 20 }, .{ .x = 50, .y = 100 } }));
    try std.testing.expect(shape.add(&.{ .{ .x = 30, .y = 60 }, .{ .x = 30, .y = 60 } }));
    fit(&shape);
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var bytes: std.ArrayList(u8) = .empty;
    try store(memory.allocator(), &bytes, 7, &shape);
    const record = quickdraw.first(bytes.items).?;
    try std.testing.expectEqual(bytes.items.len, record.size);
    try std.testing.expect(record.recognized);
    var storage: quickdraw.Storage = .{};
    const drawing = quickdraw.drawing(record, &storage).?;
    try std.testing.expectEqualSlices(u16, &.{ 2, 4 }, drawing.ends);
    try std.testing.expectEqualSlices(Point, &.{ .{ .x = 0, .y = 0 }, .{ .x = 128, .y = 255 }, .{ .x = 64, .y = 128 }, .{ .x = 64, .y = 128 } }, drawing.points);
}

test "a picture of a seven becomes a few strokes over the whole square" {
    var raw: [side * side]u8 = @splat(0);
    for (5..23) |column| for (5..8) |row| {
        raw[column * side + row] = 255;
    };
    for (8..24) |row| {
        const column = 21 - (row - 8) / 2;
        for (column - 1..column + 2) |across| raw[across * side + row] = 255;
    }
    const work = try std.testing.allocator.create(Work);
    defer std.testing.allocator.destroy(work);
    var shape: Shape = .{};
    try std.testing.expect(convert(&raw, work, &shape));
    try std.testing.expect(shape.strokes >= 1 and shape.strokes <= 3);
    var high: i16 = 0;
    for (shape.points[0..shape.used()]) |at| {
        try std.testing.expect(at.x >= 0 and at.x <= 255 and at.y >= 0 and at.y <= 255);
        high = @max(high, @max(at.x, at.y));
    }
    try std.testing.expectEqual(255, high);
    const empty: [side * side]u8 = @splat(0);
    try std.testing.expect(!convert(&empty, work, &shape));
}

/// The converted characters of one EMNIST class, as records in the order of the pictures.
const Pool = struct {
    bytes: std.ArrayList(u8) = .empty,
    starts: std.ArrayList(u32) = .empty,
    /// The place of each picture, counted through the test file and then the training file.
    order: std.ArrayList(u32) = .empty,
    /// How many of the records come from the test file. The writers of the two files differ.
    head: usize = 0,

    fn record(self: *const Pool, index: usize) []const u8 {
        const last = if (index + 1 == self.starts.items.len) self.bytes.items.len else self.starts.items[index + 1];
        return self.bytes.items[self.starts.items[index]..last];
    }

    fn add(self: *Pool, arena: std.mem.Allocator, place: u32, bytes: []const u8) !void {
        try self.starts.append(arena, @intCast(self.bytes.items.len));
        try self.order.append(arena, place);
        try self.bytes.appendSlice(arena, bytes);
    }
};

/// Records of one place keep the order in which they were added.
fn ordered(arena: std.mem.Allocator, pools: []const *const Pool) ![]const u8 {
    const Entry = struct {
        place: u32,
        pool: u32,
        index: u32,

        fn earlier(_: void, a: @This(), b: @This()) bool {
            if (a.place != b.place) return a.place < b.place;
            return if (a.pool != b.pool) a.pool < b.pool else a.index < b.index;
        }
    };
    var entries: std.ArrayList(Entry) = .empty;
    var size: usize = 0;
    for (pools, 0..) |pool, number| {
        size += pool.bytes.items.len;
        for (pool.order.items, 0..) |place, index| try entries.append(arena, .{ .place = place, .pool = @intCast(number), .index = @intCast(index) });
    }
    std.mem.sort(Entry, entries.items, {}, Entry.earlier);
    var bytes: std.ArrayList(u8) = .empty;
    try bytes.ensureTotalCapacity(arena, size);
    for (entries.items) |entry| bytes.appendSliceAssumeCapacity(pools[entry.pool].record(entry.index));
    return bytes.items;
}

/// Each class gets as many pen characters as it has learning characters of EMNIST, and at least this many.
const pen_least = 12_000;
/// The share of font characters among the pen characters of a class, in hundredths. A font has one form of each
/// character, and the people who wrote with a pen have many.
const font_share = 25;
/// The keys of pen characters have this bit, and the keys of EMNIST are the places of its pictures.
const pen_key: u64 = 1 << 40;

pub fn shape_of(drawing: @import("doodle").picture.Drawing, shape: *Shape) bool {
    shape.strokes = 0;
    var first: usize = 0;
    for (drawing.ends) |end| {
        if (!shape.add(drawing.points[first..end])) return false;
        first = end;
    }
    return shape.strokes != 0;
}

/// Adds varied pen characters to the pools of their classes. Their places spread them evenly among the learning characters
/// of EMNIST, after the characters of its test file: `tested` and `learned` are the counts of the pictures of the two files.
fn add_pens(arena: std.mem.Allocator, pools: *[emnist_classes]Pool, samples: []const pens.Sample, least: usize, tested: u32, learned: u32) !void {
    const storage = try arena.create(quickdraw.Storage);
    const shape = try arena.create(Shape);
    var bytes: std.ArrayList(u8) = .empty;
    for (pools, 0..) |*pool, class| {
        var by_hand: std.ArrayList(u32) = .empty;
        var by_font: std.ArrayList(u32) = .empty;
        for (samples, 0..) |sample, index| {
            if (sample.class != class or sample.held) continue;
            try (if (sample.font) &by_font else &by_hand).append(arena, @intCast(index));
        }
        if (by_hand.items.len + by_font.items.len == 0) continue;
        var prng = std.Random.DefaultPrng.init(0x70656e73 + class);
        const random = prng.random();
        const count = @max(least, pool.starts.items.len - pool.head);
        var ready: usize = 0;
        var tries: usize = 0;
        while (ready < count) : (tries += 1) {
            if (tries > 20 * count) return error.PenCharactersDoNotFit;
            const from_font = by_hand.items.len == 0 or (by_font.items.len != 0 and random.uintLessThan(u32, 100) < font_share);
            const list = if (from_font) by_font.items else by_hand.items;
            const drawing = pens.vary(random, &samples[list[random.uintLessThan(usize, list.len)]], storage) orelse continue;
            if (!shape_of(drawing, shape)) continue;
            bytes.clearRetainingCapacity();
            try store(arena, &bytes, pen_key | (@as(u64, class) << 24) | ready, shape);
            try pool.add(arena, tested + @as(u32, @intCast((2 * @as(u64, ready) + 1) * learned / (2 * count))), bytes.items);
            ready += 1;
        }
    }
}

fn key_of(record: []const u8) u64 {
    return std.mem.readInt(u64, record[0..8], .little);
}

fn corners(points: []const Point) [2]Point {
    var low = points[0];
    var high = points[0];
    for (points) |at| {
        low = .{ .x = @min(low.x, at.x), .y = @min(low.y, at.y) };
        high = .{ .x = @max(high.x, at.x), .y = @max(high.y, at.y) };
    }
    return .{ low, high };
}

fn apart(from: Point, to: Point) f32 {
    return std.math.hypot(@as(f32, @floatFromInt(to.x - from.x)), @as(f32, @floatFromInt(to.y - from.y)));
}

/// True when the writer drew a line through the character: a long stroke that is nearly straight, beside another stroke.
/// Some people write each zero so.
fn struck(shape: *const Shape) bool {
    return strikes(shape) != 0;
}

/// How many long strokes of a character with two strokes or more are nearly straight.
fn strikes(shape: *const Shape) usize {
    if (shape.strokes < 2) return 0;
    var count: usize = 0;
    const low, const high = corners(shape.points[0..shape.used()]);
    const across = apart(low, high);
    for (0..shape.strokes) |index| {
        const line = shape.stroke(index);
        if (line.len < 2) continue;
        var length: f32 = 0;
        for (line[0 .. line.len - 1], line[1..]) |from, to| length += apart(from, to);
        const chord = apart(line[0], line[line.len - 1]);
        if (chord >= 0.45 * across and chord >= 0.85 * length) count += 1;
    }
    return count;
}

/// Draws the line that tells the number 0 from a circle: through the loop from the upper right to the lower left, or from
/// the upper left in one of eight zeros. False when the shape holds no more strokes.
fn strike(random: std.Random, shape: *Shape) bool {
    if (shape.strokes == 0) return false;
    const low, const high = corners(shape.points[0..shape.used()]);
    const wide: i32 = @max(@as(i32, high.x) - low.x, 1);
    const tall: i32 = @max(@as(i32, high.y) - low.y, 1);
    var ends = [2][2]i32{
        .{ @divTrunc(wide * random.intRangeAtMost(i32, 70, 115), 100), @divTrunc(tall * random.intRangeAtMost(i32, -8, 25), 100) },
        .{ @divTrunc(wide * random.intRangeAtMost(i32, -15, 30), 100), @divTrunc(tall * random.intRangeAtMost(i32, 75, 108), 100) },
    };
    if (random.uintLessThan(u32, 8) == 0) {
        for (&ends) |*end| end[0] = wide - end[0];
    }
    const sway = @divTrunc(@max(wide, tall) * 4, 100);
    const middle = [2]i32{
        @divTrunc(ends[0][0] + ends[1][0], 2) + random.intRangeAtMost(i32, -sway, sway),
        @divTrunc(ends[0][1] + ends[1][1], 2) + random.intRangeAtMost(i32, -sway, sway),
    };
    const from = random.uintLessThan(usize, 2);
    var line: [3]Point = undefined;
    for (&line, [3][2]i32{ ends[from], middle, ends[1 - from] }) |*at, place| at.* = .{ .x = @intCast(low.x + place[0]), .y = @intCast(low.y + place[1]) };
    if (!shape.add(&line)) return false;
    fit(shape);
    return true;
}

/// The zeros of `pool`, each with a line through it: its writer's own line, or a drawn one. A zero that cannot take one
/// more stroke is left out.
fn crossed(arena: std.mem.Allocator, pool: *const Pool, seed: u64) !Pool {
    const storage = try arena.create(quickdraw.Storage);
    const shape = try arena.create(Shape);
    var prng = std.Random.DefaultPrng.init(seed);
    var bytes: std.ArrayList(u8) = .empty;
    var result: Pool = .{};
    for (pool.order.items, 0..) |place, index| {
        const record = pool.record(index);
        const drawing = quickdraw.drawing(quickdraw.first(record) orelse continue, storage) orelse continue;
        if (!shape_of(drawing, shape) or strikes(shape) > 1) continue;
        if (struck(shape)) {
            try result.add(arena, place, record);
        } else {
            if (!strike(prng.random(), shape)) continue;
            bytes.clearRetainingCapacity();
            try store(arena, &bytes, key_of(record), shape);
            try result.add(arena, place, bytes.items);
        }
        result.head += @intFromBool(index < pool.head);
    }
    return result;
}

/// The learning characters of the classes that look like a circle, in the order of their places. The characters of the
/// test file stay out: its zeros test the number 0, each with a line through it. A zero that its writer crossed is no circle.
fn circle_records(arena: std.mem.Allocator, pools: *const [emnist_classes]Pool) ![]const u8 {
    const storage = try arena.create(quickdraw.Storage);
    const shape = try arena.create(Shape);
    var parts: [circle_classes.len]Pool = @splat(.{});
    var list: [circle_classes.len]*const Pool = undefined;
    for (&parts, &list, circle_classes) |*part, *entry, class| {
        const pool = &pools[class];
        for (pool.head..pool.starts.items.len) |index| {
            const record = pool.record(index);
            if (class == 0) {
                const drawing = quickdraw.drawing(quickdraw.first(record) orelse continue, storage) orelse continue;
                if (!shape_of(drawing, shape) or struck(shape)) continue;
            }
            try part.add(arena, pool.order.items[index], record);
        }
        entry.* = part;
    }
    return ordered(arena, &list);
}

/// The first `count` loops of `circles`, each with two or three lines through its middle.
fn wheel_records(arena: std.mem.Allocator, circles: []const u8, count: usize) ![]const u8 {
    const storage = try arena.create(quickdraw.Storage);
    const shape = try arena.create(Shape);
    var prng = std.Random.DefaultPrng.init(0x776865656c);
    const random = prng.random();
    var bytes: std.ArrayList(u8) = .empty;
    var ready: usize = 0;
    var rest = circles;
    while (quickdraw.first(rest)) |record| : (rest = rest[record.size..]) {
        if (ready == count) break;
        const drawing = quickdraw.drawing(record, storage) orelse continue;
        if (!shape_of(drawing, shape) or struck(shape)) continue;
        const spokes: usize = if (random.uintLessThan(u32, 4) == 0) 3 else 2;
        const start = std.math.pi * random.float(f32);
        const fits = for (0..spokes) |index| {
            const turn = std.math.pi * (@as(f32, @floatFromInt(index)) + 0.4 * random.float(f32) - 0.2) / @as(f32, @floatFromInt(spokes));
            if (!spoke(random, shape, start + turn)) break false;
        } else true;
        if (!fits or strikes(shape) != spokes) continue;
        fit(shape);
        try store(arena, &bytes, key_of(rest), shape);
        ready += 1;
    }
    return bytes.items;
}

/// A line through the middle of the first stroke's box, from edge to edge or a little short or long.
fn spoke(random: std.Random, shape: *Shape, angle: f32) bool {
    const low, const high = corners(shape.stroke(0));
    const wide: f32 = @floatFromInt(high.x - low.x);
    const tall: f32 = @floatFromInt(high.y - low.y);
    const x = @as(f32, @floatFromInt(low.x)) + wide * (0.45 + 0.1 * random.float(f32));
    const y = @as(f32, @floatFromInt(low.y)) + tall * (0.45 + 0.1 * random.float(f32));
    var line: [2]Point = undefined;
    for (&line, [2]f32{ -0.5, 0.5 }) |*at, edge| {
        const reach = edge * (0.85 + 0.3 * random.float(f32));
        at.* = .{ .x = @intFromFloat(@round(x + reach * wide * @cos(angle))), .y = @intFromFloat(@round(y + reach * tall * @sin(angle))) };
    }
    if (random.boolean()) std.mem.swap(Point, &line[0], &line[1]);
    return shape.add(&line);
}

/// A loop with a cross is no zero. The network learns it as a wheel, from the file of this name beside the drawn wheels.
pub const wheel = "wheel";
pub const wheel_file = "wheel crossed";
const wheels = 25_000;

const capital = digits;
const small = digits + letters;

/// The top and the bottom of a character against the line of writing, where a capital letter is 100 high.
fn height(class: usize) [2]i32 {
    if (class < small) return .{ -100, 0 };
    return switch (@as(u8, @intCast('a' + class - small))) {
        'b', 'd', 'f', 'h', 'k', 'l' => .{ -100, 0 },
        't' => .{ -85, 0 },
        'i' => .{ -88, 0 },
        'j' => .{ -88, 36 },
        'g', 'p', 'q', 'y' => .{ -62, 38 },
        else => .{ -62, 0 },
    };
}

const longest = 7;

/// The EMNIST class of a letter in a word of one kind: small letters, capitals, or a capital first.
fn cased(kind: enum { small, capital, first }, letter: u8, index: usize) u8 {
    return if (kind == .small or (kind == .first and index != 0)) small + letter else capital + letter;
}

/// The EMNIST classes of a random word: small letters, capitals, a capital first, or digits. It is never one of `words`.
fn choose(random: std.Random, buffer: *[longest]u8) []const u8 {
    while (true) {
        const kind = random.uintLessThan(u32, 100);
        const length = 2 + random.uintLessThan(usize, longest - 1);
        var text: [longest]u8 = undefined;
        for (buffer[0..length], text[0..length], 0..) |*class, *character, index| {
            const letter = random.uintLessThan(u8, letters);
            character.* = 'a' + letter;
            class.* = if (kind < 55) cased(.small, letter, index) else if (kind < 80) cased(.capital, letter, index) else if (kind < 90) cased(.first, letter, index) else letter % digits;
        }
        const taken = kind < 90 and for (words) |word| {
            if (std.mem.eql(u8, word, text[0..length])) break true;
        } else false;
        if (!taken) return buffer[0..length];
    }
}

/// The EMNIST classes of `word`, in small letters, in capitals or with a capital first.
fn spell(random: std.Random, word: []const u8, buffer: *[longest]u8) []const u8 {
    const kind = random.uintLessThan(u32, 100);
    for (buffer[0..word.len], word, 0..) |*class, character, index| {
        class.* = cased(if (kind < 50) .small else if (kind < 80) .capital else .first, character - 'a', index);
    }
    return buffer[0..word.len];
}

/// Writes the characters of `text` side by side, each a random one of its pool. `tested` takes characters of the test
/// file only, and the other words never take those. False when a pool is empty or the word has too many points.
fn compose(random: std.Random, pools: *const [emnist_classes]Pool, text: []const u8, tested: bool, storage: *quickdraw.Storage, shape: *Shape) bool {
    shape.strokes = 0;
    var cursor: i32 = 0;
    // A finger on a round screen writes large, and its line climbs, falls and wanders. The words of the test keep the calm
    // line that they had before the learning got this, so their drawings stay the same.
    const lean: i32 = if (tested) 0 else @as(i32, random.uintLessThan(u8, 51)) - 25;
    var wander: i32 = 0;
    for (text) |class| {
        const pool = &pools[class];
        const count = if (tested) pool.head else pool.starts.items.len - pool.head;
        if (count == 0) return false;
        const drawing = quickdraw.drawing(quickdraw.first(pool.record((if (tested) 0 else pool.head) + random.uintLessThan(usize, count))).?, storage) orelse return false;
        var wide: i32 = 0;
        var tall: i32 = 0;
        for (drawing.points) |at| {
            wide = @max(wide, at.x);
            tall = @max(tall, at.y);
        }
        const lines = height(class);
        const size: i32 = if (tested) 88 + @as(i32, random.uintLessThan(u8, 25)) else 75 + @as(i32, random.uintLessThan(u8, 51));
        if (!tested) wander = std.math.clamp(wander + @as(i32, random.uintLessThan(u8, 41)) - 20, -60, 60);
        const shift = if (tested) @as(i32, random.uintLessThan(u8, 11)) - 5 else wander + @divFloor(lean * cursor, 100);
        const span = @divFloor((lines[1] - lines[0]) * size, 100);
        const unit = @max(@max(tall, @divFloor(wide, 3)), 1);
        var first: usize = 0;
        for (drawing.ends) |end| {
            var moved: [quickdraw.max_points]Point = undefined;
            for (drawing.points[first..end], moved[0 .. end - first]) |from, *to| to.* = .{
                .x = @intCast(cursor + @divFloor(@as(i32, from.x) * span, unit)),
                .y = @intCast(@divFloor(lines[0] * size, 100) + shift + @divFloor(@as(i32, from.y) * span, unit)),
            };
            if (!shape.add(moved[0 .. end - first])) return false;
            first = end;
        }
        cursor += @divFloor(wide * span, unit) + if (tested) 12 + @as(i32, random.uintLessThan(u8, 22)) else 6 + @as(i32, random.uintLessThan(u8, 55));
    }
    fit(shape);
    return true;
}

/// How many written words the file holds: more than the learning takes of any object.
const written = 120_000;
/// How often each of `words` is written.
const spelled_each = 40_000;
const head_words = 400;

const sums = [4][]const u8{
    "385559d7d5c96f49cd6b55b3e9e76d7ecbf568897b6067e8cac8f1ffc2f50f81",
    "842d01413932b3ce7afbc9990376a16f8880a212bb42d66fa2922b4218cf300a",
    "1088bfb5b0dcfc5ad650255c52f5ba6b85e1c228826628d4a1a81685ceba93bd",
    "2c05edd703ce311a0961a63e90b718c5fd02456ae81706f1753817eee522efb6",
};
const inputs = [4][]const u8{
    "emnist-byclass-test-images-idx3-ubyte",
    "emnist-byclass-test-labels-idx1-ubyte",
    "emnist-byclass-train-images-idx3-ubyte",
    "emnist-byclass-train-labels-idx1-ubyte",
};
pub const source = "https://biometrics.nist.gov/cs_links/EMNIST/gzip.zip";

const Batch = struct {
    images: Images,
    classes: []const u8,
    first: usize,
    last: usize,
    /// The place of the first picture of this file among all pictures.
    base: u32,
    memory: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    bytes: std.ArrayList(u8) = .empty,
    /// The class, the place and the first byte of each record.
    records: std.ArrayList([3]u32) = .empty,
    failed: bool = false,

    fn labour(self: *Batch) void {
        self.run() catch {
            self.failed = true;
        };
    }

    fn run(self: *Batch) !void {
        const arena = self.memory.allocator();
        const work = try arena.create(Work);
        const shape = try arena.create(Shape);
        for (self.first..self.last) |index| {
            if (!convert(self.images.picture(index), work, shape)) continue;
            try self.records.append(arena, .{ self.classes[index], self.base + @as(u32, @intCast(index)), @intCast(self.bytes.items.len) });
            try store(arena, &self.bytes, self.base + index, shape);
        }
    }
};

/// The records of `count` words: `word` in its spellings, or random words. The first `head` are the words of the test.
/// Only they take numbers from `calm`, so a change of the learning words leaves the test of every file as it is.
fn words_file(arena: std.mem.Allocator, pools: *const [emnist_classes]Pool, word: ?[]const u8, count: usize, head: usize, calm: std.Random, free: std.Random) ![]const u8 {
    const storage = try arena.create(quickdraw.Storage);
    const shape = try arena.create(Shape);
    var bytes: std.ArrayList(u8) = .empty;
    var done: u32 = 0;
    while (done < count) {
        const random = if (done < head) calm else free;
        var buffer: [longest]u8 = undefined;
        const text = if (word) |fixed| spell(random, fixed, &buffer) else choose(random, &buffer);
        if (!compose(random, pools, text, done < head, storage, shape)) continue;
        try store(arena, &bytes, done, shape);
        done += 1;
    }
    return bytes.items;
}

/// Makes the files of the digits, the letters and the written words in `folder` from the four ByClass files in `emnist`
/// and the pen characters in `pen_folder`.
pub fn make(init: std.process.Init, emnist: []const u8, pen_folder: []const u8, folder: []const u8, threads: usize) !void {
    const arena = init.arena.allocator();
    const directory = std.Io.Dir.cwd().openDir(init.io, emnist, .{}) catch |err| {
        std.debug.print("{s}: {s}. Unpack the ByClass files of {s} into this folder\n", .{ emnist, @errorName(err), source });
        return err;
    };
    var files: [4][]const u8 = undefined;
    for (&files, inputs, sums) |*file, name, sum| {
        file.* = directory.readFileAlloc(init.io, name, arena, .limited(1 << 30)) catch |err| {
            std.debug.print("{s}/{s}: {s}. Unpack the ByClass files of {s} into this folder and run gunzip on them\n", .{ emnist, name, @errorName(err), source });
            return err;
        };
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(file.*, &digest, .{});
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), sum)) {
            std.debug.print("{s}/{s}: the SHA-256 differs from src/characters.zig. Download {s} again\n", .{ emnist, name, source });
            return error.WrongDownload;
        }
    }
    const tested: Images = try .open(files[0]);
    const learned: Images = try .open(files[2]);
    const workers = @min(if (threads == 0) try std.Thread.getCpuCount() else threads, 64);
    var batches: std.ArrayList(Batch) = .empty;
    for ([_]Images{ tested, learned }, [_][]const u8{ try classes(files[1]), try classes(files[3]) }, [_]u32{ 0, @intCast(tested.count) }) |images, list, base| {
        if (list.len != images.count) return error.NotALabelFile;
        for (0..workers) |worker| try batches.append(arena, .{
            .images = images,
            .classes = list,
            .first = images.count * worker / workers,
            .last = images.count * (worker + 1) / workers,
            .base = base,
        });
    }
    for ([_][]Batch{ batches.items[0..workers], batches.items[workers..] }) |part| {
        var running: [64]std.Thread = undefined;
        for (running[0 .. workers - 1], part[1..]) |*thread, *batch| thread.* = try std.Thread.spawn(.{}, Batch.labour, .{batch});
        part[0].labour();
        for (running[0 .. workers - 1]) |thread| thread.join();
    }

    const pools = try arena.create([emnist_classes]Pool);
    pools.* = @splat(.{});
    var pictures: usize = 0;
    for (batches.items) |*batch| {
        if (batch.failed) return error.OutOfMemory;
        pictures += batch.last - batch.first;
        for (batch.records.items, 0..) |entry, index| {
            const last = if (index + 1 == batch.records.items.len) batch.bytes.items.len else batch.records.items[index + 1][2];
            const pool = &pools[entry[0]];
            try pool.add(arena, entry[1], batch.bytes.items[entry[2]..last]);
            if (entry[1] < tested.count) pool.head += 1;
        }
    }
    var kept: usize = 0;
    for (pools) |*pool| kept += pool.starts.items.len;
    try add_pens(arena, pools, try pens.load(init, pen_folder), pen_least, @intCast(tested.count), @intCast(learned.count));
    var all: usize = 0;
    for (pools) |*pool| all += pool.starts.items.len;

    try std.Io.Dir.cwd().createDirPath(init.io, folder);
    const out = try std.Io.Dir.cwd().openDir(init.io, folder, .{});
    const zeros = try crossed(arena, &pools[0], 0x7a65726f);
    try out.writeFile(init.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.bin", .{label(0)}), .data = try ordered(arena, &.{&zeros}) });
    const circles = try circle_records(arena, pools);
    try out.writeFile(init.io, .{ .sub_path = circle_file ++ ".bin", .data = circles });
    try out.writeFile(init.io, .{ .sub_path = wheel_file ++ ".bin", .data = try wheel_records(arena, circles, wheels) });
    for (1..digits + letters) |class| {
        if (std.mem.indexOfScalar(usize, &circle_classes, class) != null) continue;
        const barred = class >= digits and std.mem.indexOfScalar(usize, &bar_letters, class - digits) != null;
        const bytes = try ordered(arena, if (class < digits)
            &.{&pools[class]}
        else if (barred)
            &.{ &try without_bars(arena, &pools[class]), &try without_bars(arena, &pools[class + letters]) }
        else
            &.{ &pools[class], &pools[class + letters] });
        try out.writeFile(init.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.bin", .{label(class)}), .data = bytes });
    }

    var calm = std.Random.DefaultPrng.init(0x646f6f646c65);
    for (0..words.len + 1) |file| {
        const word: ?[]const u8 = if (file == 0) null else words[file - 1];
        var free = std.Random.DefaultPrng.init(0x66696e676572 + file);
        const bytes = try words_file(arena, pools, word, if (file == 0) written else spelled_each, head_words, calm.random(), free.random());
        try out.writeFile(init.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.bin", .{word orelse writing}), .data = bytes });
    }
    std.debug.print("{s}: {d} of {d} pictures became strokes in {d} files, beside {d} pen characters, with {d} written words and {d} of each of {d} known words. Run record to list them\n", .{ folder, kept, pictures, digits + letters, all - kept, written, spelled_each, words.len });
}

fn sample_pools(arena: std.mem.Allocator) !*[emnist_classes]Pool {
    const pools = try arena.create([emnist_classes]Pool);
    pools.* = @splat(.{});
    var shape: Shape = .{};
    for (pools, 0..) |*pool, class| {
        for (0..4) |index| {
            shape.strokes = 0;
            _ = shape.add(&.{ .{ .x = 0, .y = 0 }, .{ .x = if (index < 2) 40 else 200, .y = 255 } });
            var bytes: std.ArrayList(u8) = .empty;
            try store(arena, &bytes, class * 10 + index, &shape);
            try pool.add(arena, @intCast(class * 10 + index), bytes.items);
        }
        pool.head = 2;
    }
    return pools;
}

test "the capital and the small letters of a file stand in the order of their pictures" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var shape: Shape = .{};
    _ = shape.add(&.{ .{ .x = 0, .y = 0 }, .{ .x = 255, .y = 255 } });
    var pools: [2]Pool = .{ .{}, .{} };
    for ([_]u32{ 0, 5, 9, 2, 3, 20 }, 0..) |place, index| {
        var bytes: std.ArrayList(u8) = .empty;
        try store(arena, &bytes, place, &shape);
        try pools[index / 3].add(arena, place, bytes.items);
    }
    var rest = try ordered(arena, &.{ &pools[0], &pools[1] });
    for ([_]u64{ 0, 2, 3, 5, 9, 20 }) |expected| {
        try std.testing.expectEqual(expected, key_of(rest));
        rest = rest[quickdraw.first(rest).?.size..];
    }
    try std.testing.expectEqual(0, rest.len);
}

test "a zero gets a line through its loop, from an upper corner to the opposite lower corner, mostly from the right" {
    var loop: Shape = .{};
    try std.testing.expect(loop.add(&.{ .{ .x = 50, .y = 0 }, .{ .x = 100, .y = 128 }, .{ .x = 50, .y = 255 }, .{ .x = 0, .y = 128 }, .{ .x = 50, .y = 0 } }));
    var prng = std.Random.DefaultPrng.init(1);
    var from_left: usize = 0;
    for (0..200) |_| {
        var shape = loop;
        try std.testing.expect(strike(prng.random(), &shape));
        try std.testing.expectEqual(2, shape.strokes);
        try std.testing.expectEqual(5, shape.stroke(0).len);
        var high: i16 = 0;
        for (shape.points[0..shape.used()]) |at| {
            try std.testing.expect(at.x >= 0 and at.x <= 255 and at.y >= 0 and at.y <= 255);
            high = @max(high, @max(at.x, at.y));
        }
        try std.testing.expectEqual(255, high);
        const top = shape.stroke(0)[0];
        const bottom = shape.stroke(0)[2];
        const line = shape.stroke(1);
        const down = line[0].y < line[line.len - 1].y;
        const upper = if (down) line[0] else line[line.len - 1];
        const lower = if (down) line[line.len - 1] else line[0];
        try std.testing.expect(lower.y - upper.y > @divTrunc(bottom.y - top.y, 3));
        try std.testing.expect((upper.x > top.x) != (lower.x > top.x));
        from_left += @intFromBool(upper.x < top.x);
    }
    try std.testing.expect(from_left > 5 and from_left < 60);
}

test "the file of the number 0 holds each zero with a line through it, in the order of the zeros" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const pools = try sample_pools(arena);
    const zeros = try crossed(arena, &pools[0], 7);
    try std.testing.expectEqual(pools[0].starts.items.len, zeros.starts.items.len);
    try std.testing.expectEqual(pools[0].head, zeros.head);
    for (0..zeros.starts.items.len) |index| {
        try std.testing.expectEqual(key_of(pools[0].record(index)), key_of(zeros.record(index)));
        try std.testing.expectEqual(pools[0].order.items[index], zeros.order.items[index]);
        try std.testing.expectEqual(quickdraw.first(pools[0].record(index)).?.strokes + 1, quickdraw.first(zeros.record(index)).?.strokes);
    }
}

test "a zero without a line and the letter o are learning drawings of the circle, without the characters of the test file" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const pools = try sample_pools(arena);
    const large = capital + ('o' - 'a');
    const little = small + ('o' - 'a');
    var rest = try circle_records(arena, pools);
    for ([_]u64{ 2, 3, large * 10 + 2, large * 10 + 3, little * 10 + 2, little * 10 + 3 }) |expected| {
        try std.testing.expectEqual(expected, key_of(rest));
        rest = rest[quickdraw.first(rest).?.size..];
    }
    try std.testing.expectEqual(0, rest.len);
    for ([_]usize{ 0, large, little }) |class| try std.testing.expectEqualStrings("circle", name_of(class));
    try std.testing.expectEqualStrings("number 1", name_of(1));
    try std.testing.expectEqualStrings("letter p", name_of(large + 1));
    try std.testing.expectEqualStrings("letter n", name_of(little - 1));
}

const round_loop = [_]Point{ .{ .x = 100, .y = 0 }, .{ .x = 200, .y = 128 }, .{ .x = 100, .y = 255 }, .{ .x = 0, .y = 128 }, .{ .x = 100, .y = 0 } };
const slash = [_]Point{ .{ .x = 160, .y = 50 }, .{ .x = 100, .y = 128 }, .{ .x = 40, .y = 205 } };

test "a zero that its writer crossed has a long straight stroke beside its loop" {
    var plain: Shape = .{};
    _ = plain.add(&round_loop);
    try std.testing.expect(!struck(&plain));
    var slashed = plain;
    _ = slashed.add(&slash);
    try std.testing.expect(struck(&slashed));
    var tailed = plain;
    _ = tailed.add(&.{ .{ .x = 100, .y = 0 }, .{ .x = 130, .y = 25 } });
    try std.testing.expect(!struck(&tailed));
    // The tracing of a picture may give a loop as two halves: each is long, but bent.
    var halves: Shape = .{};
    _ = halves.add(round_loop[0..3]);
    _ = halves.add(round_loop[2..5]);
    try std.testing.expect(!struck(&halves));
}

test "a loop with two lines or more is no zero, and a loop that gets a cross is a wheel" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const pools = try sample_pools(arena);
    const before = (try crossed(arena, &pools[0], 7)).starts.items.len;
    var shape: Shape = .{};
    _ = shape.add(&round_loop);
    _ = shape.add(&slash);
    _ = shape.add(&.{ .{ .x = 40, .y = 50 }, .{ .x = 160, .y = 205 } });
    try std.testing.expectEqual(2, strikes(&shape));
    var bytes: std.ArrayList(u8) = .empty;
    try store(arena, &bytes, 9, &shape);
    try pools[0].add(arena, 9, bytes.items);
    try std.testing.expectEqual(before, (try crossed(arena, &pools[0], 7)).starts.items.len);

    var loop: Shape = .{};
    _ = loop.add(&round_loop);
    bytes.clearRetainingCapacity();
    for (0..50) |key| try store(arena, &bytes, key, &loop);
    var rest = try wheel_records(arena, bytes.items, 40);
    var storage: quickdraw.Storage = .{};
    var most: usize = 0;
    var count: usize = 0;
    while (quickdraw.first(rest)) |record| : (rest = rest[record.size..]) {
        try std.testing.expect(shape_of(quickdraw.drawing(record, &storage).?, &shape));
        try std.testing.expect(shape.strokes == 3 or shape.strokes == 4);
        try std.testing.expectEqual(shape.strokes - 1, strikes(&shape));
        most = @max(most, shape.strokes);
        count += 1;
    }
    try std.testing.expectEqual(40, count);
    try std.testing.expectEqual(4, most);
}

test "a zero that its writer crossed stays as written and is no drawing of the circle" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const pools = try sample_pools(arena);
    var shape: Shape = .{};
    _ = shape.add(&round_loop);
    _ = shape.add(&slash);
    var bytes: std.ArrayList(u8) = .empty;
    try store(arena, &bytes, 9, &shape);
    try pools[0].add(arena, 9, bytes.items);
    const zeros = try crossed(arena, &pools[0], 7);
    try std.testing.expectEqual(5, zeros.starts.items.len);
    try std.testing.expectEqualSlices(u8, bytes.items, zeros.record(4));
    var rest = try circle_records(arena, pools);
    var records: usize = 0;
    while (quickdraw.first(rest)) |record| : (rest = rest[record.size..]) {
        try std.testing.expect(key_of(rest) != 9);
        records += 1;
    }
    try std.testing.expectEqual(6, records);
}

test "a small g hangs below the line and a capital stands on it" {
    try std.testing.expectEqual([2]i32{ -100, 0 }, height(capital + 6));
    try std.testing.expectEqual([2]i32{ -100, 0 }, height(7));
    try std.testing.expect(height(small + 6)[1] > 0);
    try std.testing.expect(height(small)[0] > -100);
    try std.testing.expectEqual([2]i32{ -100, 0 }, height(small + 'h' - 'a'));
}

fn spelled(text: []const u8, buffer: *[longest]u8) []const u8 {
    for (text, buffer[0..text.len]) |class, *letter| letter.* = if (class < capital) '0' + class else if (class < small) 'a' + class - capital else 'a' + class - small;
    return buffer[0..text.len];
}

test "random words have two to seven characters of one kind and are never a word with a file of its own" {
    var prng = std.Random.DefaultPrng.init(3);
    const random = prng.random();
    var kinds: [4]usize = @splat(0);
    var short: usize = 0;
    for (0..40_000) |_| {
        var buffer: [longest]u8 = undefined;
        const text = choose(random, &buffer);
        try std.testing.expect(text.len >= 2 and text.len <= longest);
        for (text, 0..) |class, index| {
            try std.testing.expect(class < emnist_classes);
            if (index > 1) try std.testing.expectEqual(text[1] < capital, class < capital);
            if (index > 1) try std.testing.expectEqual(text[1] < small, class < small);
        }
        var letters_of: [longest]u8 = undefined;
        for (words) |word| try std.testing.expect(!std.mem.eql(u8, word, spelled(text, &letters_of)));
        short += @intFromBool(text.len == 3);
        kinds[if (text[1] < capital) 3 else if (text[1] < small) 1 else if (text[0] < small) 2 else 0] += 1;
    }
    // Without the rule about one in 17576 words of three letters would be "ces".
    try std.testing.expect(short > 5000);
    for (kinds) |count| try std.testing.expect(count > 2000);
}

test "a word with a file of its own comes in small letters, in capitals and with a capital first" {
    var prng = std.Random.DefaultPrng.init(9);
    const random = prng.random();
    var kinds: [3]usize = @splat(0);
    for (0..300) |_| {
        var buffer: [longest]u8 = undefined;
        const text = spell(random, "ambiq", &buffer);
        var letters_of: [longest]u8 = undefined;
        try std.testing.expectEqualStrings("ambiq", spelled(text, &letters_of));
        const kind: usize = if (text[1] < small) 1 else if (text[0] < small) 2 else 0;
        for (text[1..]) |class| try std.testing.expectEqual(text[1] < small, class < small);
        if (kind == 1) try std.testing.expect(text[0] < small);
        kinds[kind] += 1;
    }
    for (kinds) |count| try std.testing.expect(count > 40);
    try std.testing.expect(kinds[0] > kinds[1] and kinds[1] > kinds[2]);
}

test "the characters of a word stand side by side from left to right, and the same seed writes the same word" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const pools = try sample_pools(memory.allocator());
    const storage = try memory.allocator().create(quickdraw.Storage);
    const text = [_]u8{ capital, small + 6, 3, small + 1 };
    var shapes: [2]Shape = .{ .{}, .{} };
    for (&shapes) |*shape| {
        var prng = std.Random.DefaultPrng.init(11);
        try std.testing.expect(compose(prng.random(), pools, &text, false, storage, shape));
    }
    try std.testing.expectEqual(4, shapes[0].strokes);
    try std.testing.expectEqualSlices(Point, shapes[0].points[0..8], shapes[1].points[0..8]);
    var edge: i16 = -1;
    var widest: i16 = 0;
    for (0..4) |index| {
        const stroke = shapes[0].stroke(index);
        try std.testing.expect(stroke[0].x > edge);
        edge = stroke[1].x;
        widest = @max(widest, edge);
        for (stroke) |at| try std.testing.expect(at.x >= 0 and at.x <= 255 and at.y >= 0 and at.y <= 255);
    }
    try std.testing.expectEqual(255, widest);
}

test "the words for the test take characters of the test file, and the others never do" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const pools = try sample_pools(memory.allocator());
    const storage = try memory.allocator().create(quickdraw.Storage);
    var prng = std.Random.DefaultPrng.init(5);
    var shape: Shape = .{};
    for (0..50) |round| {
        const tested = round % 2 == 0;
        try std.testing.expect(compose(prng.random(), pools, &.{ 4, 4 }, tested, storage, &shape));
        // The sample characters of the test file are narrower than the others.
        const stroke = shape.stroke(0);
        const lean = @as(i32, stroke[1].x - stroke[0].x) * 5 < @as(i32, stroke[1].y - stroke[0].y) * 2;
        try std.testing.expectEqual(tested, lean);
    }
    pools[4].head = 0;
    try std.testing.expect(!compose(prng.random(), pools, &.{ 4, 4 }, true, storage, &shape));
}

/// How far the foot of a later letter of `shape` lies from the foot of the first, as a share of the height of the first.
fn drift(shape: *const Shape) f64 {
    const first = shape.stroke(0);
    const tall: f64 = @floatFromInt(first[1].y - first[0].y);
    var most: f64 = 0;
    for (1..shape.strokes) |index| most = @max(most, @abs(@as(f64, @floatFromInt(shape.stroke(index)[1].y - first[1].y))) / tall);
    return most;
}

test "a word of the learning climbs, falls and wanders, and a word of the test keeps its line" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const pools = try sample_pools(memory.allocator());
    const storage = try memory.allocator().create(quickdraw.Storage);
    const text = [_]u8{ capital + 4, capital + 4, capital + 4, capital + 4 };
    var shapes: [2]Shape = .{ .{}, .{} };
    var far: usize = 0;
    for (0..200) |seed| {
        var prng = std.Random.DefaultPrng.init(seed);
        try std.testing.expect(compose(prng.random(), pools, &text, true, storage, &shapes[0]));
        try std.testing.expect(drift(&shapes[0]) < 0.2);
        // On the calm line a small g ends lower than the capital beside it.
        try std.testing.expect(compose(prng.random(), pools, &.{ capital, small + 6 }, true, storage, &shapes[0]));
        try std.testing.expect(shapes[0].stroke(1)[1].y > shapes[0].stroke(0)[1].y);
        for (&shapes) |*shape| {
            prng = std.Random.DefaultPrng.init(seed);
            try std.testing.expect(compose(prng.random(), pools, &text, false, storage, shape));
        }
        try std.testing.expectEqualSlices(Point, shapes[0].points[0..8], shapes[1].points[0..8]);
        far += @intFromBool(drift(&shapes[0]) > 0.3);
    }
    try std.testing.expect(far > 40);
}

test "pen characters join the learning characters of their class, spread among them, and held writers stay out" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const pools = try sample_pools(arena);
    const stem = [_]pens.Dot{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 100 } };
    const samples = [_]pens.Sample{
        .{ .class = 4, .held = false, .font = false, .dots = &stem, .ends = &.{2} },
        .{ .class = 4, .held = false, .font = true, .dots = &stem, .ends = &.{2} },
        .{ .class = 4, .held = true, .font = false, .dots = &(stem ++ stem ++ stem), .ends = &.{ 2, 4, 6 } },
    };
    // The sample pools hold the places 40 and 41 of the test file and 42 and 43 of the learning file.
    try add_pens(arena, pools, &samples, 6, 42, 2);
    try std.testing.expectEqual(10, pools[4].starts.items.len);
    try std.testing.expectEqual(2, pools[4].head);
    try std.testing.expectEqual(4, pools[5].starts.items.len);

    var rest = try ordered(arena, &.{&pools[4]});
    var keys: [10]u64 = undefined;
    for (&keys) |*key| {
        const record = quickdraw.first(rest).?;
        try std.testing.expectEqual(1, record.strokes);
        key.* = key_of(rest);
        rest = rest[record.size..];
    }
    try std.testing.expectEqual(0, rest.len);
    for ([_]usize{ 0, 1, 2, 6 }, [_]u64{ 40, 41, 42, 43 }) |index, key| try std.testing.expectEqual(key, keys[index]);
    for ([_]usize{ 3, 4, 5, 7, 8, 9 }) |index| try std.testing.expect(keys[index] & pen_key != 0);
}

fn head_of(bytes: []const u8, records: usize) []const u8 {
    var rest = bytes;
    for (0..records) |_| rest = rest[quickdraw.first(rest).?.size..];
    return bytes[0 .. bytes.len - rest.len];
}

test "the words of the test stay as they are when the learning gets other characters and more words" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const pools = try sample_pools(arena);
    const hook = [_]pens.Dot{ .{ .x = 0, .y = 0 }, .{ .x = 40, .y = 100 }, .{ .x = 80, .y = 30 } };
    var files: [2][2][]const u8 = undefined;
    for (&files, 0..) |*pair, round| {
        if (round == 1) {
            var samples: [emnist_classes]pens.Sample = undefined;
            for (&samples, 0..) |*sample, class| sample.* = .{ .class = @intCast(class), .held = false, .font = false, .dots = &hook, .ends = &.{3} };
            try add_pens(arena, pools, &samples, 6, 42, 2);
        }
        var calm = std.Random.DefaultPrng.init(5);
        for (pair, [_]?[]const u8{ null, "ces" }, 0..) |*file, word, number| {
            var free = std.Random.DefaultPrng.init(9 + number);
            file.* = try words_file(arena, pools, word, 60 + 25 * round, 20, calm.random(), free.random());
        }
    }
    for (files[0], files[1]) |before, after| {
        try std.testing.expectEqualSlices(u8, head_of(before, 20), head_of(after, 20));
        try std.testing.expect(!std.mem.eql(u8, head_of(before, 60), head_of(after, 60)));
    }
}
