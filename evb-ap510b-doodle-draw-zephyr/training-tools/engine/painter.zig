//! Paints a picture from a small network of its own. The network gives each place of a coarse grid one score for each colour of
//! a small palette. Between the places the scores are blended, and a pixel is the palette mixed by the softmax of its scores.
//! `paint.py` trains the networks, packs them and paints the same bytes on the PC.
const std = @import("std");
const kernels = @import("kernels");

/// Places in one row of the grid.
pub const most_nodes = 200;
pub const most_units = 64;
pub const most_colours = 8;
pub const most_layers = 4;
pub const most_waves = 8;
/// A sum is its bias and at most 64 weights times values of 8 bits each, so it stays far inside 32 bits.
pub const most_bias = 1 << 30;
/// Gaps below the best score that still have a share of the color, for the largest factor.
pub const most_shares = 144 * 4 * 4;

pub const Error = error{NotAPicturePack};

/// What the board and the PC print after they painted every picture and compared it with the sum of the trainer.
pub const report_text = "pictures {d} of {d} as on the PC";

const Layer = struct {
    inputs: usize = 0,
    outputs: usize = 0,
    /// 32 bits for each output, low byte first.
    bias: []const u8 = &.{},
    multiplier: []const u8 = &.{},
    shift: []const u8 = &.{},
    /// One row of `inputs` signed bytes for each output.
    weights: []const u8 = &.{},
};

pub const Picture = struct {
    width: usize,
    height: usize,
    /// Pixels from one place of the grid to the next.
    factor: usize,
    waves: usize,
    colours: usize,
    count: usize,
    layers: [most_layers]Layer,
    /// Across, then down: one period of the slowest wave, a byte for each half step of the grid.
    sines: [2][]const u8,
    cosines: [2][]const u8,
    /// 16 bits for each gap below the best score, low byte first.
    softmax: []const u8,
    palette: []const u8,
    /// The CRC-32 of the painted picture as three bytes for each pixel, which the trainer measured.
    crc: u32,

    fn nodes(self: *const Picture, length: usize) usize {
        return (length - 1 + self.factor - 1) / self.factor + 1;
    }
};

const Reader = struct {
    bytes: []const u8,
    at: usize = 0,

    fn take(self: *Reader, count: usize) Error![]const u8 {
        if (self.at > self.bytes.len or count > self.bytes.len - self.at) return error.NotAPicturePack;
        defer self.at += count;
        return self.bytes[self.at..][0..count];
    }

    /// The pack pads each list to four bytes.
    fn padded(self: *Reader, count: usize) Error![]const u8 {
        const list = try self.take(count);
        _ = try self.take((4 - count % 4) % 4);
        return list;
    }

    fn int(self: *Reader, comptime T: type) Error!T {
        return std.mem.readInt(T, (try self.take(@sizeOf(T)))[0..@sizeOf(T)], .little);
    }
};

const head_bytes = 16;
const entry_bytes = 40;
const name_bytes = 24;

pub const Pack = struct {
    bytes: []const u8,
    count: usize,
    tables: usize,
    softmaxes: usize,

    /// Checks every picture, so `picture` cannot meet a broken one later.
    pub fn open(bytes: []const u8) Error!Pack {
        var reader: Reader = .{ .bytes = bytes };
        if (!std.mem.eql(u8, try reader.take(8), "DOODLEP1")) return error.NotAPicturePack;
        const pack: Pack = .{ .bytes = bytes, .count = try reader.int(u16), .tables = try reader.int(u16), .softmaxes = try reader.int(u16) };
        for (0..pack.count) |index| _ = try pack.picture(index);
        return pack;
    }

    pub fn label(self: *const Pack, index: usize) []const u8 {
        const name = self.bytes[head_bytes + index * entry_bytes ..][0..name_bytes];
        return name[0 .. std.mem.indexOfScalar(u8, name, 0) orelse name_bytes];
    }

    pub fn find(self: *const Pack, name: []const u8) ?usize {
        for (0..self.count) |index| if (std.mem.eql(u8, self.label(index), name)) return index;
        return null;
    }

    fn table(self: *const Pack, index: usize, steps: usize) Error!struct { []const u8, []const u8 } {
        if (index >= self.tables) return error.NotAPicturePack;
        var entry: Reader = .{ .bytes = self.bytes, .at = head_bytes + self.count * entry_bytes + index * 8 };
        const period = 2 * @as(usize, try entry.int(u16));
        _ = try entry.int(u16);
        var values: Reader = .{ .bytes = self.bytes, .at = try entry.int(u32) };
        if (period != 2 * steps) return error.NotAPicturePack;
        return .{ try values.take(period), try values.take(period) };
    }

    pub fn picture(self: *const Pack, index: usize) Error!Picture {
        if (index >= self.count) return error.NotAPicturePack;
        var entry: Reader = .{ .bytes = self.bytes, .at = head_bytes + index * entry_bytes + name_bytes };
        var record: Reader = .{ .bytes = self.bytes, .at = try entry.int(u32) };
        record.bytes = try record.take(try entry.int(u32));
        record.at = 0;
        var result: Picture = undefined;
        result.crc = try entry.int(u32);
        result.width = try record.int(u16);
        result.height = try record.int(u16);
        result.factor = try record.int(u8);
        result.waves = try record.int(u8);
        result.colours = try record.int(u8);
        result.count = try record.int(u8);
        const across = try record.int(u16);
        const down = try record.int(u16);
        const softmax = try record.int(u16);
        _ = try record.int(u16);
        if (result.width < 2 or result.height < 2 or (result.factor != 1 and result.factor != 2 and result.factor != 4)) return error.NotAPicturePack;
        if (result.waves == 0 or result.waves > most_waves or result.colours < 2 or result.colours > most_colours) return error.NotAPicturePack;
        if (result.count < 2 or result.count > most_layers) return error.NotAPicturePack;
        if (result.nodes(result.width) > most_nodes or result.nodes(result.height) > most_nodes) return error.NotAPicturePack;
        result.palette = try record.padded(3 * result.colours);
        result.layers = @splat(.{});
        var inputs = 4 * result.waves;
        for (result.layers[0..result.count], 0..) |*layer, place| {
            layer.inputs = try record.int(u16);
            layer.outputs = try record.int(u16);
            const last = place + 1 == result.count;
            const wanted: usize = if (last) result.colours else most_units;
            if (layer.inputs != inputs or layer.outputs == 0 or layer.outputs > wanted or (last and layer.outputs != wanted)) return error.NotAPicturePack;
            layer.bias = try record.take(4 * layer.outputs);
            for (0..layer.outputs) |unit| if (@abs(signed(layer.bias, unit)) > most_bias) return error.NotAPicturePack;
            layer.multiplier = try record.take(4 * layer.outputs);
            layer.shift = try record.padded(layer.outputs);
            for (layer.shift) |shift| if (shift > 62) return error.NotAPicturePack;
            layer.weights = try record.padded(layer.outputs * layer.inputs);
            inputs = layer.outputs;
        }
        result.sines[0], result.cosines[0] = try self.table(across, result.nodes(result.width) - 1);
        result.sines[1], result.cosines[1] = try self.table(down, result.nodes(result.height) - 1);
        if (softmax >= self.softmaxes) return error.NotAPicturePack;
        var list: Reader = .{ .bytes = self.bytes, .at = head_bytes + self.count * entry_bytes + self.tables * 8 + @as(usize, softmax) * 8 };
        const factor = try list.int(u16);
        const gaps = try list.int(u16);
        var values: Reader = .{ .bytes = self.bytes, .at = try list.int(u32) };
        if (factor != result.factor or gaps == 0 or gaps > most_shares) return error.NotAPicturePack;
        result.softmax = try values.take(2 * @as(usize, gaps));
        return result;
    }
};

/// The value of a sum in the next layer: the sum times `multiplier`, rounded, without its lowest `shift` bits.
fn scaled(sum: i32, multiplier: i32, shift: u8) i64 {
    const half: i64 = if (shift == 0) 0 else @as(i64, 1) << @intCast(shift - 1);
    // Two values of 32 bits stay inside 64 bits. The wrapping operators spare the slow checked product of the safe build modes.
    return (@as(i64, sum) *% multiplier +% half) >> @intCast(shift);
}

fn signed(bytes: []const u8, index: usize) i32 {
    return std.mem.readInt(i32, bytes[4 * index ..][0..4], .little);
}

pub const Rows = struct { first: usize, count: usize };

/// Paints one picture at a time, a few rows in each step, so the screen can show the picture while it grows.
pub const Painter = struct {
    picture: Picture = undefined,
    /// The network in the fast memory: every place of the grid and every pixel read it, and the memory of the pack is slow to
    /// read. The first layer, then the later ones.
    first: [most_units][4 * most_waves]i8 = undefined,
    weights: [(most_layers - 1) * most_units * most_units]i8 = undefined,
    /// The first layer starts at its bias. A later layer reads each value minus 128, so its sums start at the bias plus 128
    /// times the weights.
    starts: [most_layers][most_units]i32 = undefined,
    multipliers: [most_layers][most_units]i32 = undefined,
    shifts: [most_layers][most_units]u8 = undefined,
    shares: [most_shares]u16 = undefined,
    palette: [most_colours][3]u8 = undefined,
    /// The waves down the picture, each minus 128 as the network takes it: the sines, then the cosines.
    down: [2][2 * most_nodes]i8 = undefined,
    /// What the column gives to each sum of the first layer, for each place of a row.
    columns: [most_nodes][most_units]i32 = undefined,
    scores: [2][most_nodes][most_colours]i16 = undefined,
    /// The next row of the grid, and the count of its rows. Both are 0 when no picture is in work.
    row: usize = 0,
    rows: usize = 0,

    pub fn begin(self: *Painter, picture: Picture) void {
        self.picture = picture;
        self.row = 0;
        self.rows = picture.nodes(picture.height);
        const waves = picture.waves;
        var used: usize = 0;
        for (picture.layers[0..picture.count], 0..) |layer, index| {
            for (0..layer.outputs) |unit| {
                const row = layer.weights[unit * layer.inputs ..][0..layer.inputs];
                self.multipliers[index][unit] = signed(layer.multiplier, unit);
                self.shifts[index][unit] = layer.shift[unit];
                var start = signed(layer.bias, unit);
                if (index == 0) {
                    for (row, self.first[unit][0..row.len]) |from, *to| to.* = @bitCast(from);
                } else {
                    for (row, self.weights[used + unit * layer.inputs ..][0..row.len]) |from, *to| {
                        to.* = @bitCast(from);
                        start += 128 * @as(i32, to.*);
                    }
                }
                self.starts[index][unit] = start;
            }
            if (index != 0) used += layer.weights.len;
        }
        for (self.shares[0 .. picture.softmax.len / 2], 0..) |*share, gap| share.* = std.mem.readInt(u16, picture.softmax[2 * gap ..][0..2], .little);
        for (self.palette[0..picture.colours], 0..) |*colour, index| colour.* = picture.palette[3 * index ..][0..3].*;
        for (&self.down, [2][]const u8{ picture.sines[1], picture.cosines[1] }) |*own, table| {
            for (own[0..table.len], table) |*to, from| to.* = @bitCast(from ^ 0x80);
        }
        const units = picture.layers[0].outputs;
        for (self.columns[0..picture.nodes(picture.width)], 0..) |*column, place| {
            var here: [2 * most_waves]i32 = undefined;
            for (0..waves) |wave| {
                const at = (place << @intCast(wave)) % picture.sines[0].len;
                here[wave] = @as(i32, picture.sines[0][at]) - 128;
                here[waves + wave] = @as(i32, picture.cosines[0][at]) - 128;
            }
            for (column[0..units], self.first[0..units]) |*sum, *row| {
                sum.* = 0;
                for (row[0 .. 2 * waves], here[0 .. 2 * waves]) |weight, wave| sum.* += @as(i32, weight) * wave;
            }
        }
    }

    pub fn painting(self: *const Painter) bool {
        return self.row < self.rows;
    }

    pub fn stop(self: *Painter) void {
        self.row = self.rows;
    }

    /// Works out one more row of the grid and paints the rows of the picture that it completes: RGB565 pixels, low byte
    /// first, `stride` pixels from one row to the next. It returns the painted rows, or null when the picture was complete.
    /// `crc` takes the three bytes of each pixel in the order of the picture.
    pub fn step(self: *Painter, out: []u8, stride: usize, crc: ?*std.hash.Crc32) ?Rows {
        if (!self.painting()) return null;
        const row = self.row;
        const factor = self.picture.factor;
        self.work(row);
        self.row += 1;
        var painted: Rows = .{ .first = (row -| 1) * factor, .count = 0 };
        if (row != 0) {
            for (painted.first..@min(row * factor, self.picture.height)) |y| {
                self.paint(y, (row - 1) % 2, row % 2, y - painted.first, out, stride, crc);
                painted.count += 1;
            }
        }
        // The last row of the grid is a row of the picture when the height leaves no rest.
        if (row + 1 == self.rows and row * factor < self.picture.height) {
            if (row == 0) painted.first = 0;
            self.paint(row * factor, row % 2, row % 2, 0, out, stride, crc);
            painted.count += 1;
        }
        return painted;
    }

    /// The scores of one row of the grid.
    fn work(self: *Painter, row: usize) void {
        const picture = &self.picture;
        const waves = picture.waves;
        const units = picture.layers[0].outputs;
        var here: [2 * most_waves]i32 = undefined;
        for (0..waves) |wave| {
            const at = (row << @intCast(wave)) % picture.sines[1].len;
            here[wave] = self.down[0][at];
            here[waves + wave] = self.down[1][at];
        }
        var downs: [most_units]i32 = undefined;
        for (downs[0..units], self.first[0..units], self.starts[0][0..units]) |*sum, *weights, start| {
            sum.* = start;
            for (weights[2 * waves .. 4 * waves], here[0 .. 2 * waves]) |weight, wave| sum.* += @as(i32, weight) * wave;
        }
        var values: [2][most_units]i8 = undefined;
        var sums: [most_units]i32 = undefined;
        for (self.scores[row % 2][0..picture.nodes(picture.width)], 0..) |*scores, place| {
            for (values[0][0..units], 0..) |*value, unit| {
                const sum = downs[unit] + self.columns[place][unit];
                value.* = @intCast(std.math.clamp(scaled(sum, self.multipliers[0][unit], self.shifts[0][unit]), 0, 255) - 128);
            }
            var used: usize = 0;
            for (picture.layers[1..picture.count], 1..) |layer, index| {
                kernels.dense(&.{
                    .weights = self.weights[used..].ptr,
                    .values = &values[(index - 1) % 2],
                    .starts = &self.starts[index],
                    .sums = &sums,
                    .inputs = @intCast(layer.inputs),
                    .outputs = @intCast(layer.outputs),
                });
                used += layer.inputs * layer.outputs;
                for (sums[0..layer.outputs], 0..) |sum, unit| {
                    const value = scaled(sum, self.multipliers[index][unit], self.shifts[index][unit]);
                    if (index + 1 == picture.count) {
                        scores[unit] = @intCast(std.math.clamp(value, std.math.minInt(i16), std.math.maxInt(i16)));
                    } else {
                        values[index % 2][unit] = @intCast(std.math.clamp(value, 0, 255) - 128);
                    }
                }
            }
        }
    }

    /// One row of the picture, `rest` pixels below the row `upper` of the grid.
    fn paint(self: *Painter, y: usize, upper: usize, lower: usize, rest: usize, out: []u8, stride: usize, crc: ?*std.hash.Crc32) void {
        const picture = &self.picture;
        const factor = picture.factor;
        const colours = picture.colours;
        const gaps = picture.softmax.len / 2;
        const above = &self.scores[upper];
        const below = &self.scores[lower];
        const pixels = out[y * stride * 2 ..][0 .. picture.width * 2];
        for (0..picture.width) |x| {
            const place = x / factor;
            const over = x % factor;
            const next = place + @intFromBool(over != 0);
            const parts = [4]i32{
                @intCast((factor - rest) * (factor - over)), @intCast((factor - rest) * over),
                @intCast(rest * (factor - over)),            @intCast(rest * over),
            };
            var blended: [most_colours]i32 = undefined;
            var best: i32 = std.math.minInt(i32);
            for (blended[0..colours], 0..) |*score, colour| {
                score.* = parts[0] * above[place][colour] + parts[1] * above[next][colour] + parts[2] * below[place][colour] + parts[3] * below[next][colour];
                best = @max(best, score.*);
            }
            var total: u32 = 0;
            var mixed: [3]u32 = @splat(0);
            for (blended[0..colours], self.palette[0..colours]) |score, colour| {
                const gap: usize = @intCast(best - score);
                if (gap >= gaps) continue;
                const share: u32 = self.shares[gap];
                total += share;
                for (&mixed, colour) |*sum, channel| sum.* += share * channel;
            }
            var channels: [3]u8 = undefined;
            for (&channels, mixed) |*channel, sum| channel.* = @intCast((sum + total / 2) / @max(total, 1));
            if (crc) |sum| sum.update(&channels);
            // The nearest of the 32 or 64 steps of each channel, as the paper of the canvas takes its color: a background in
            // the color of the paper then is the paper.
            var color: u16 = 0;
            for (channels, [3]u32{ 31, 63, 31 }, [3]u4{ 11, 5, 0 }) |channel, top, shift| color |= @as(u16, @intCast((channel * top * 2 + 255) / 510)) << shift;
            std.mem.writeInt(u16, pixels[2 * x ..][0..2], color, .little);
        }
    }
};

pub const Shape = struct {
    width: u16,
    height: u16,
    factor: u8,
    waves: u8,
    colours: u8,
    units: []const u16,
    name: []const u8 = "picture",
    /// Small scores, so that neighbouring colours mix.
    soft: bool = false,
};

fn put(arena: std.mem.Allocator, bytes: *std.ArrayList(u8), comptime T: type, value: T) !void {
    var buffer: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buffer, value, .little);
    try bytes.appendSlice(arena, &buffer);
}

fn pad(arena: std.mem.Allocator, bytes: *std.ArrayList(u8)) !void {
    while (bytes.items.len % 4 != 0) try bytes.append(arena, 0);
}

fn nodes_of(length: usize, factor: usize) usize {
    return (length - 1 + factor - 1) / factor + 1;
}

/// A pack of networks with random weights, in the format of `paint.py`. The CRC of each picture is left 0.
pub fn random_pack(arena: std.mem.Allocator, random: std.Random, shapes: []const Shape) ![]u8 {
    var steps: std.ArrayList(u16) = .empty;
    var factors: std.ArrayList(u16) = .empty;
    var records: std.ArrayList(u8) = .empty;
    var entries: std.ArrayList([2]u32) = .empty;
    for (shapes) |shape| {
        var places: [3]u16 = undefined;
        const wanted = [3]u16{ @intCast(nodes_of(shape.width, shape.factor) - 1), @intCast(nodes_of(shape.height, shape.factor) - 1), shape.factor };
        for (&places, wanted, [3]*std.ArrayList(u16){ &steps, &steps, &factors }) |*place, value, list| {
            place.* = @intCast(std.mem.indexOfScalar(u16, list.items, value) orelse list.items.len);
            if (place.* == list.items.len) try list.append(arena, value);
        }
        const start = records.items.len;
        try put(arena, &records, u16, shape.width);
        try put(arena, &records, u16, shape.height);
        try records.appendSlice(arena, &.{ shape.factor, shape.waves, shape.colours, @intCast(shape.units.len + 1) });
        for (places) |place| try put(arena, &records, u16, place);
        try put(arena, &records, u16, 0);
        for (0..@as(usize, shape.colours) * 3) |_| try records.append(arena, random.int(u8));
        try pad(arena, &records);
        var inputs: u16 = 4 * @as(u16, shape.waves);
        for (0..shape.units.len + 1) |layer| {
            const outputs = if (layer == shape.units.len) shape.colours else shape.units[layer];
            try put(arena, &records, u16, inputs);
            try put(arena, &records, u16, outputs);
            for (0..outputs) |_| try put(arena, &records, i32, random.intRangeAtMost(i32, -40_000, 40_000));
            const low: i32 = if (shape.soft and layer == shape.units.len) 1 << 11 else 1 << 19;
            for (0..outputs) |_| try put(arena, &records, i32, random.intRangeAtMost(i32, low, 8 * low));
            for (0..outputs) |_| try records.append(arena, random.intRangeAtMost(u8, 26, 30));
            try pad(arena, &records);
            for (0..@as(usize, outputs) * inputs) |_| try records.append(arena, random.int(u8));
            try pad(arena, &records);
            inputs = outputs;
        }
        try entries.append(arena, .{ @intCast(start), @intCast(records.items.len - start) });
    }

    var bytes: std.ArrayList(u8) = .empty;
    try bytes.appendSlice(arena, "DOODLEP1");
    for ([_]usize{ shapes.len, steps.items.len, factors.items.len, 0 }) |count| try put(arena, &bytes, u16, @intCast(count));
    var data: u32 = @intCast(head_bytes + shapes.len * entry_bytes + (steps.items.len + factors.items.len) * 8);
    for (steps.items) |count| data += 4 * @as(u32, count);
    for (factors.items) |factor| data += 2 * 144 * @as(u32, factor) * factor;
    for (shapes, entries.items) |shape, entry| {
        var name: [name_bytes]u8 = @splat(0);
        @memcpy(name[0..shape.name.len], shape.name);
        try bytes.appendSlice(arena, &name);
        for ([_]u32{ data + entry[0], entry[1], 0, 0 }) |value| try put(arena, &bytes, u32, value);
    }
    var at: u32 = @intCast(head_bytes + shapes.len * entry_bytes + (steps.items.len + factors.items.len) * 8);
    for (steps.items) |count| {
        try put(arena, &bytes, u16, count);
        try put(arena, &bytes, u16, 0);
        try put(arena, &bytes, u32, at);
        at += 4 * @as(u32, count);
    }
    for (factors.items) |factor| {
        try put(arena, &bytes, u16, factor);
        try put(arena, &bytes, u16, 144 * factor * factor);
        try put(arena, &bytes, u32, at);
        at += 2 * 144 * @as(u32, factor) * factor;
    }
    for (steps.items) |count| {
        inline for (.{ false, true }) |cosine| for (0..2 * @as(usize, count)) |place| {
            const angle = std.math.pi * @as(f64, @floatFromInt(place)) / @as(f64, @floatFromInt(count));
            try bytes.append(arena, @intFromFloat(std.math.clamp(@floor(128.5 + 127 * (if (cosine) @cos(angle) else @sin(angle))), 1, 255)));
        };
    }
    for (factors.items) |factor| {
        const unit: f64 = @floatFromInt(16 * factor * factor);
        for (0..144 * @as(usize, factor) * factor) |gap| try put(arena, &bytes, u16, @intFromFloat(@floor(4096 * @exp(-@as(f64, @floatFromInt(gap)) / unit) + 0.5)));
    }
    try bytes.appendSlice(arena, records.items);
    return bytes.items;
}

/// The picture by the plain formulas of the trainer, three bytes for each pixel.
fn plain(arena: std.mem.Allocator, picture: Picture) ![]u8 {
    const across = nodes_of(picture.width, picture.factor);
    const down = nodes_of(picture.height, picture.factor);
    const scores = try arena.alloc(i64, across * down * picture.colours);
    for (0..down) |row| for (0..across) |column| {
        var values: [most_units]i64 = undefined;
        var count = 4 * picture.waves;
        for (0..picture.waves) |wave| {
            values[wave] = picture.sines[0][(column << @intCast(wave)) % picture.sines[0].len];
            values[picture.waves + wave] = picture.cosines[0][(column << @intCast(wave)) % picture.cosines[0].len];
            values[2 * picture.waves + wave] = picture.sines[1][(row << @intCast(wave)) % picture.sines[1].len];
            values[3 * picture.waves + wave] = picture.cosines[1][(row << @intCast(wave)) % picture.cosines[1].len];
        }
        for (picture.layers[0..picture.count], 0..) |layer, index| {
            var next: [most_units]i64 = undefined;
            for (0..layer.outputs) |unit| {
                var sum: i64 = std.mem.readInt(i32, layer.bias[4 * unit ..][0..4], .little);
                for (values[0..count], 0..) |value, input| {
                    sum += @as(i64, @as(i8, @bitCast(layer.weights[unit * layer.inputs + input]))) * (value - @as(i64, if (index == 0) 128 else 0));
                }
                const shift: u6 = @intCast(layer.shift[unit]);
                const moved = (sum * std.mem.readInt(i32, layer.multiplier[4 * unit ..][0..4], .little) + (@as(i64, 1) << (shift - 1))) >> shift;
                next[unit] = if (index + 1 == picture.count) std.math.clamp(moved, -32768, 32767) else std.math.clamp(moved, 0, 255);
            }
            values = next;
            count = layer.outputs;
        }
        @memcpy(scores[(row * across + column) * picture.colours ..][0..picture.colours], values[0..picture.colours]);
    };
    const out = try arena.alloc(u8, picture.width * picture.height * 3);
    const f: i64 = @intCast(picture.factor);
    for (0..picture.height) |y| for (0..picture.width) |x| {
        const row = y / picture.factor;
        const column = x / picture.factor;
        const ry: i64 = @intCast(y % picture.factor);
        const rx: i64 = @intCast(x % picture.factor);
        var blended: [most_colours]i64 = undefined;
        var best: i64 = std.math.minInt(i64);
        for (blended[0..picture.colours], 0..) |*score, colour| {
            score.* = (f - ry) * (f - rx) * scores[(row * across + column) * picture.colours + colour];
            if (rx != 0) score.* += (f - ry) * rx * scores[(row * across + column + 1) * picture.colours + colour];
            if (ry != 0) score.* += ry * (f - rx) * scores[((row + 1) * across + column) * picture.colours + colour];
            if (rx != 0 and ry != 0) score.* += ry * rx * scores[((row + 1) * across + column + 1) * picture.colours + colour];
            best = @max(best, score.*);
        }
        var total: i64 = 0;
        var mixed: [3]i64 = @splat(0);
        for (blended[0..picture.colours], 0..) |score, colour| {
            const gap: usize = @intCast(best - score);
            if (gap >= picture.softmax.len / 2) continue;
            const share: i64 = std.mem.readInt(u16, picture.softmax[2 * gap ..][0..2], .little);
            total += share;
            for (&mixed, 0..) |*sum, channel| sum.* += share * picture.palette[3 * colour + channel];
        }
        for (mixed, 0..) |sum, channel| out[(y * picture.width + x) * 3 + channel] = @intCast(@divFloor(sum + @divFloor(total, 2), total));
    };
    return out;
}

fn expect_painted(expected: []const u8, pixels: []const u8, width: usize, stride: usize) !void {
    for (0..expected.len / 3) |index| {
        const color = expected[3 * index ..][0..3];
        // The nearest of the 32 or 64 steps of a channel, as the paper of the canvas takes its color.
        const steps = [3]u32{ 31, 63, 31 };
        var wanted: u16 = 0;
        for (color, steps, [3]u4{ 11, 5, 0 }) |channel, top, shift| wanted |= @as(u16, @intCast((@as(u32, channel) * top * 2 + 255) / 510)) << shift;
        const at = (index / width) * stride + index % width;
        try std.testing.expectEqual(wanted, std.mem.readInt(u16, pixels[2 * at ..][0..2], .little));
    }
}

test "a pack names its pictures, and other bytes are refused" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    var prng = std.Random.DefaultPrng.init(1);
    const bytes = try random_pack(memory.allocator(), prng.random(), &.{
        .{ .width = 9, .height = 7, .factor = 2, .waves = 3, .colours = 4, .units = &.{ 5, 6 }, .name = "cat" },
        .{ .width = 30, .height = 8, .factor = 1, .waves = 2, .colours = 2, .units = &.{4}, .name = "The Great Wall of China" },
    });
    const pack = try Pack.open(bytes);
    try std.testing.expectEqual(2, pack.count);
    try std.testing.expectEqualStrings("cat", pack.label(0));
    try std.testing.expectEqualStrings("The Great Wall of China", pack.label(1));
    try std.testing.expectEqual(1, pack.find("The Great Wall of China"));
    try std.testing.expectEqual(null, pack.find("dog"));
    const picture = try pack.picture(0);
    try std.testing.expectEqual(9, picture.width);
    try std.testing.expectEqual(3, picture.count);
    try std.testing.expectEqual(12, picture.layers[0].inputs);
    try std.testing.expectEqual(4, picture.layers[2].outputs);
    try std.testing.expectEqual(8, picture.sines[0].len);
    try std.testing.expectEqual(6, picture.cosines[1].len);
    try std.testing.expectEqual(2 * 144 * 4, picture.softmax.len);

    try std.testing.expectError(error.NotAPicturePack, Pack.open(bytes[0 .. bytes.len - 1]));
    try std.testing.expectError(error.NotAPicturePack, Pack.open(bytes[0..20]));
    const broken = try memory.allocator().dupe(u8, bytes);
    broken[7] = '2';
    try std.testing.expectError(error.NotAPicturePack, Pack.open(broken));
    broken[7] = '1';
    // A picture that is one pixel wider has one more place in its grid than its table of waves.
    const record = std.mem.readInt(u32, broken[head_bytes + name_bytes ..][0..4], .little);
    broken[record] = 10;
    try std.testing.expectError(error.NotAPicturePack, Pack.open(broken));
    broken[record] = 9;
    _ = try Pack.open(broken);
    // The first bias of the first layer follows 16 bytes of sizes, 4 colours and the two counts of the layer.
    std.mem.writeInt(i32, broken[record + 16 + 12 + 4 ..][0..4], most_bias + 1, .little);
    try std.testing.expectError(error.NotAPicturePack, Pack.open(broken));
    std.mem.writeInt(i32, broken[record + 16 + 12 + 4 ..][0..4], -most_bias, .little);
    _ = try Pack.open(broken);
}

test "the painter gives the picture of the plain formulas for every size, factor and depth" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var prng = std.Random.DefaultPrng.init(2);
    const random = prng.random();
    const painter = try arena.create(Painter);
    painter.* = .{};
    var mixed: usize = 0;
    var flat: usize = 0;
    for (0..40) |round| {
        var units: [3]u16 = undefined;
        const depth = 1 + random.uintLessThan(usize, 3);
        for (units[0..depth]) |*count| count.* = 1 + random.uintLessThan(u16, if (round == 0) most_units else 20);
        if (round == 0) units[0] = most_units;
        const shape: Shape = .{
            .width = 2 + random.uintLessThan(u16, 60),
            .height = 2 + random.uintLessThan(u16, 40),
            .factor = ([_]u8{ 1, 2, 4 })[random.uintLessThan(usize, 3)],
            .waves = 1 + random.uintLessThan(u8, most_waves),
            .colours = 2 + random.uintLessThan(u8, most_colours - 1),
            .units = units[0..depth],
            .soft = round % 2 == 1,
        };
        const pack = try Pack.open(try random_pack(arena, random, &.{shape}));
        const picture = try pack.picture(0);
        const expected = try plain(arena, picture);
        const pixels = try arena.alloc(u8, expected.len / 3 * 2);
        var crc: std.hash.Crc32 = .init();
        painter.begin(picture);
        while (painter.step(pixels, shape.width, &crc)) |_| {}
        try expect_painted(expected, pixels, shape.width, shape.width);
        try std.testing.expectEqual(std.hash.Crc32.hash(expected), crc.final());
        var pure: usize = 0;
        for (0..expected.len / 3) |index| {
            const colour = expected[3 * index ..][0..3];
            for (0..shape.colours) |entry| {
                if (!std.mem.eql(u8, colour, picture.palette[3 * entry ..][0..3])) continue;
                pure += 1;
                break;
            }
        }
        mixed += expected.len / 3 - pure;
        var same = true;
        for (0..expected.len / 3) |index| same = same and std.mem.eql(u8, expected[0..3], expected[3 * index ..][0..3]);
        flat += @intFromBool(same);
    }
    // The random networks paint pictures with areas of one colour and with mixed edges.
    try std.testing.expect(mixed > 2000);
    try std.testing.expect(flat < 8);
}

test "each step paints the rows that one more row of the grid completes, at their place in a wider buffer" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var prng = std.Random.DefaultPrng.init(3);
    const painter = try arena.create(Painter);
    painter.* = .{};
    inline for (.{ .{ 9, 4, 3 }, .{ 10, 4, 4 }, .{ 7, 2, 4 }, .{ 5, 1, 5 } }) |case| {
        const pack = try Pack.open(try random_pack(arena, prng.random(), &.{.{ .width = 6, .height = case[0], .factor = case[1], .waves = 2, .colours = 3, .units = &.{7} }}));
        const picture = try pack.picture(0);
        const stride = 11;
        const pixels = try arena.alloc(u8, case[0] * stride * 2);
        @memset(pixels, 0xa5);
        try std.testing.expect(!painter.painting());
        painter.begin(picture);
        var steps: usize = 0;
        var next: usize = 0;
        while (painter.step(pixels, stride, null)) |rows| {
            try std.testing.expectEqual(next, rows.first);
            next += rows.count;
            steps += 1;
            try std.testing.expectEqual(next != case[0], painter.painting());
            // The rows below the painted ones still hold what the buffer held.
            if (next != case[0]) try std.testing.expectEqual(0xa5, pixels[next * stride * 2]);
        }
        try std.testing.expectEqual(case[0], next);
        try std.testing.expectEqual(case[2], steps);
        try std.testing.expectEqual(null, painter.step(pixels, stride, null));
        try expect_painted(try plain(arena, picture), pixels, 6, stride);
        for (0..case[0]) |row| for (6..stride) |column| try std.testing.expectEqual(0xa5, pixels[(row * stride + column) * 2]);
    }
}

test "a stopped painter paints nothing more" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var prng = std.Random.DefaultPrng.init(4);
    const pack = try Pack.open(try random_pack(arena, prng.random(), &.{.{ .width = 6, .height = 9, .factor = 2, .waves = 2, .colours = 3, .units = &.{7} }}));
    const painter = try arena.create(Painter);
    painter.* = .{};
    var pixels: [6 * 9 * 2]u8 = @splat(0xa5);
    painter.begin(try pack.picture(0));
    _ = painter.step(&pixels, 6, null);
    _ = painter.step(&pixels, 6, null);
    painter.stop();
    try std.testing.expect(!painter.painting());
    try std.testing.expectEqual(null, painter.step(&pixels, 6, null));
    try std.testing.expectEqual(0xa5, pixels[2 * 6 * 2]);
}

test "the painter works from its own copy of the network, since the memory of the pack is slow to read" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var prng = std.Random.DefaultPrng.init(6);
    const shape: Shape = .{ .width = 31, .height = 22, .factor = 2, .waves = 4, .colours = 6, .units = &.{ 9, 8 }, .soft = true };
    const bytes = try random_pack(arena, prng.random(), &.{shape});
    const pack = try Pack.open(bytes);
    const picture = try pack.picture(0);
    const expected = try plain(arena, picture);
    const painter = try arena.create(Painter);
    painter.* = .{};
    painter.begin(picture);
    @memset(bytes, 0x55);
    const pixels = try arena.alloc(u8, 31 * 22 * 2);
    while (painter.step(pixels, 31, null)) |_| {}
    try expect_painted(expected, pixels, 31, 31);
}

test "a pack with a picture too high for the painter, or with too long a table of shares, is refused" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var prng = std.Random.DefaultPrng.init(7);
    const high: Shape = .{ .width = 8, .height = most_nodes + 1, .factor = 1, .waves = 2, .colours = 3, .units = &.{4} };
    try std.testing.expectError(error.NotAPicturePack, Pack.open(try random_pack(arena, prng.random(), &.{high})));
    const fits: Shape = .{ .width = 8, .height = most_nodes, .factor = 1, .waves = 2, .colours = 3, .units = &.{4} };
    const bytes = try random_pack(arena, prng.random(), &.{fits});
    _ = try Pack.open(bytes);
    // The count of shares follows the factor in the entry of the table, after the head, one picture and two tables of waves.
    std.mem.writeInt(u16, bytes[head_bytes + entry_bytes + 2 * 8 + 2 ..][0..2], most_shares + 1, .little);
    try std.testing.expectError(error.NotAPicturePack, Pack.open(bytes));
}
