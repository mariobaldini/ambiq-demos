const std = @import("std");
const doodle = @import("doodle");
const network = doodle.network;

pub const Error = error{ NotAModel, Truncated, WrongLayers, ScaleOutOfRange, OutOfMemory };

const Floats = []align(1) const f32;

pub const Layer = struct {
    dense: bool,
    inputs: usize,
    outputs: usize,
    step: usize,
    add: bool,
    keep: bool,
    /// For each output: three rows of three places with `inputs` weights each, or the `inputs` weights of a dense layer.
    kernel: Floats,
    bias: Floats,
    /// The value that becomes 255, for each share.
    limits: Floats,

    pub fn fan(self: Layer) usize {
        return if (self.dense) self.inputs else 9 * self.inputs;
    }
};

pub const Model = struct {
    /// The shares of the values of a layer that stay below its limit.
    shares: Floats,
    layers: []const Layer,

    /// Reads the file that train.py writes.
    pub fn parse(arena: std.mem.Allocator, bytes: []const u8) Error!Model {
        var rest = bytes;
        const head = try take(&rest, 16);
        if (!std.mem.eql(u8, head[0..8], "DOODLEF1")) return error.NotAModel;
        const count = std.mem.readInt(u32, head[8..12], .little);
        const shares = std.mem.readInt(u32, head[12..16], .little);
        if (count == 0 or count > 1000 or shares == 0 or shares > 64) return error.NotAModel;
        const all = try floats(&rest, shares);
        const layers = try arena.alloc(Layer, count);
        for (layers) |*layer| {
            const fields = try take(&rest, 24);
            var numbers: [6]u32 = undefined;
            for (&numbers, 0..) |*number, index| number.* = std.mem.readInt(u32, fields[index * 4 ..][0..4], .little);
            for (numbers[1..3]) |size| if (size == 0 or size > 1 << 20) return error.NotAModel;
            if (numbers[0] > 1 or numbers[4] > 1 or numbers[5] > 1) return error.NotAModel;
            layer.* = .{ .dense = numbers[0] == 1, .inputs = numbers[1], .outputs = numbers[2], .step = numbers[3], .add = numbers[4] == 1, .keep = numbers[5] == 1, .kernel = undefined, .bias = undefined, .limits = undefined };
            layer.kernel = try floats(&rest, layer.outputs * layer.fan());
            layer.bias = try floats(&rest, layer.outputs);
            layer.limits = try floats(&rest, shares);
        }
        if (rest.len != 0) return error.NotAModel;
        return .{ .shares = all, .layers = layers };
    }
};

fn take(rest: *[]const u8, count: usize) Error![]const u8 {
    if (rest.len < count) return error.Truncated;
    defer rest.* = rest.*[count..];
    return rest.*[0..count];
}

fn floats(rest: *[]const u8, count: usize) Error!Floats {
    return std.mem.bytesAsSlice(f32, try take(rest, count * 4));
}

/// Tells whether the model has the layers of `spec`.
pub fn fits(comptime spec: network.Spec, model: *const Model) bool {
    var at: usize = 0;
    inline for (comptime network.plan(spec)) |stage| {
        if (stage.layer != .mean) {
            if (at == model.layers.len) return false;
            const layer = model.layers[at];
            at += 1;
            const same = switch (stage.layer) {
                .conv => |settings| !layer.dense and layer.inputs == stage.channels and layer.outputs == settings.channels and
                    layer.step == settings.step and layer.add == settings.add and layer.keep == settings.keep,
                .dense => |count| layer.dense and layer.inputs == stage.fan() and layer.outputs == count,
                .mean => unreachable,
            };
            if (!same) return false;
        }
    }
    return at == model.layers.len;
}

/// Writes the 8-bit weights of a model. `share` chooses the limits of the layers. The steps of the picture are 1/255, and the
/// steps of the scores are 1/`doodle.scores.unit`.
pub fn quantize(comptime spec: network.Spec, arena: std.mem.Allocator, model: *const Model, share: usize, out: *network.Network(spec).Weights) Error!void {
    if (!fits(spec, model) or share >= model.shares.len) return error.WrongLayers;
    var step: f64 = 1.0 / 255.0;
    var kept_step: f64 = 0;
    var at: usize = 0;
    inline for (comptime network.plan(spec)) |stage| {
        if (stage.layer == .mean) {
            // The engine hands the sums of the places on, and the model weighs their means.
            step /= @floatFromInt(stage.side * stage.side);
        } else {
            const layer = model.layers[at];
            at += 1;
            const settings: network.Conv = if (stage.layer == .conv) stage.layer.conv else .{ .channels = 0 };
            if (settings.keep) kept_step = step;
            const next: f64 = if (stage.layer == .dense) 1.0 / @as(f64, doodle.scores.unit) else @as(f64, layer.limits[share]) / 255.0;
            const count = stage.out_channels;
            const fan = comptime stage.fan();
            const bias = try arena.alloc(i32, count);
            const multiplier = try arena.alloc(i32, count);
            const shift = try arena.alloc(u8, count);
            const kept = try arena.alloc(i64, count);
            const kernel = try arena.alloc(i8, count * fan);
            // A kept value times its multiplier has to stay inside 64 bits next to the sum of the layer.
            const most_bits: i32 = if (settings.add) 44 else 62;
            for (0..count) |output| {
                const weights = layer.kernel[output * fan ..][0..fan];
                const start: f64 = layer.bias[output];
                var peak: f64 = 0;
                for (weights) |weight| peak = @max(peak, @abs(@as(f64, weight)));
                // A channel whose weights nearly vanish still has to hold its constant part, which must fit the start.
                const smallest = @abs(start) / (step * 0x4000_0000);
                const unit = if (peak == 0) 1 else @max(peak / 127.0, smallest);
                for (kernel[output * fan ..][0..fan], weights) |*to, weight| to.* = @intFromFloat(@round(@as(f64, weight) / unit));
                bias[output] = @intFromFloat(std.math.clamp(@round(start / (unit * step)), -0x4000_0000, 0x4000_0000));
                const ratio = unit * step / next;
                if (!(ratio > 0) or ratio >= 0x7fff_ffff) return error.ScaleOutOfRange;
                const bits = std.math.clamp(30 - @as(i32, @intFromFloat(@floor(@log2(ratio)))), 0, most_bits);
                shift[output] = @intCast(bits);
                multiplier[output] = @intFromFloat(@min(@round(std.math.ldexp(ratio, bits)), 0x7fff_ffff));
                const share_kept = @round(std.math.ldexp(kept_step / next, bits));
                if (settings.add and !(share_kept < 1 << 52)) return error.ScaleOutOfRange;
                kept[output] = if (settings.add) @intFromFloat(share_kept) else 0;
            }
            _ = network.write_layer(out[stage.offset..], stage.lacking(), bias, multiplier, shift, if (settings.add) kept else null, kernel) catch return error.ScaleOutOfRange;
            step = next;
        }
    }
}

const File = struct {
    arena: std.mem.Allocator,
    bytes: std.ArrayList(u8) = .empty,

    fn numbers(self: *File, values: []const u32) !void {
        for (values) |value| try self.bytes.appendSlice(self.arena, std.mem.asBytes(&std.mem.nativeToLittle(u32, value)));
    }

    fn reals(self: *File, values: []const f32) !void {
        for (values) |value| try self.numbers(&.{@bitCast(value)});
    }

    fn head(self: *File, layers: u32, shares: []const f32) !void {
        try self.bytes.appendSlice(self.arena, "DOODLEF1");
        try self.numbers(&.{ layers, @intCast(shares.len) });
        try self.reals(shares);
    }
};

/// A model of chance with the layers of `spec`. `limits` holds the limits of each convolution, one for each share.
fn chance(arena: std.mem.Allocator, comptime spec: network.Spec, seed: u64, shares: []const f32, limits: ?[]const []const f32) ![]const u8 {
    const stages = comptime network.plan(spec);
    var prng = std.Random.DefaultPrng.init(seed);
    const random = prng.random();
    var file: File = .{ .arena = arena };
    comptime var weighted = 0;
    inline for (stages) |stage| weighted += @intFromBool(stage.layer != .mean);
    try file.head(weighted, shares);
    var at: usize = 0;
    inline for (stages) |stage| {
        if (stage.layer != .mean) {
            const dense = stage.layer == .dense;
            const settings: network.Conv = if (dense) .{ .channels = 0 } else stage.layer.conv;
            const fan = stage.fan();
            try file.numbers(&.{ @intFromBool(dense), @intCast(if (dense) fan else stage.channels), @intCast(stage.out_channels), settings.step, @intFromBool(settings.add), @intFromBool(settings.keep) });
            const reach = @sqrt(6.0 / @as(f32, @floatFromInt(fan)));
            for (0..stage.out_channels * fan) |_| try file.reals(&.{(2 * random.float(f32) - 1) * reach});
            for (0..stage.out_channels) |_| try file.reals(&.{0.4 * random.float(f32) - 0.2});
            for (shares, 0..) |_, share| try file.reals(&.{if (dense or limits == null) 0 else limits.?[at][share]});
            at += 1;
        }
    }
    return file.bytes.items;
}

/// The scores of the model in real numbers. `largest` takes the largest value of each convolution.
fn reference(arena: std.mem.Allocator, model: *const Model, side: usize, picture: []const u8, largest: []f64) ![]const f64 {
    var values = try arena.alloc(f64, picture.len);
    for (values, picture) |*value, byte| value.* = @as(f64, @floatFromInt(byte)) / 255;
    var width = side;
    var kept: []const f64 = &.{};
    for (model.layers, 0..) |layer, index| {
        const depth = if (layer.dense) values.len / (width * width) else layer.inputs;
        if (layer.dense) {
            const scores = try arena.alloc(f64, layer.outputs);
            const places = width * width * depth / layer.inputs;
            for (scores, 0..) |*score, output| {
                score.* = layer.bias[output];
                for (values, 0..) |value, place| {
                    const input = if (places == 1) place else place % depth;
                    score.* += value * layer.kernel[output * layer.inputs + input] / @as(f64, @floatFromInt(places));
                }
            }
            return scores;
        }
        if (layer.keep) kept = values;
        const next = width / layer.step;
        const made = try arena.alloc(f64, next * next * layer.outputs);
        for (0..next) |y| for (0..next) |x| for (0..layer.outputs) |output| {
            var sum: f64 = layer.bias[output];
            for (0..3) |row| for (0..3) |column| {
                const from_y = y * layer.step + row;
                const from_x = x * layer.step + column;
                if (from_y < 1 or from_y > width or from_x < 1 or from_x > width) continue;
                for (0..depth) |channel| {
                    sum += values[((from_y - 1) * width + from_x - 1) * depth + channel] * layer.kernel[((output * 3 + row) * 3 + column) * depth + channel];
                }
            };
            const at = (y * next + x) * layer.outputs + output;
            if (layer.add) sum += kept[at];
            made[at] = @max(0, sum);
            largest[index] = @max(largest[index], made[at]);
        };
        values = made;
        width = next;
    }
    unreachable;
}

const small: network.Spec = .{ .side = 8, .layers = &(network.conv(3) ++ network.down(4) ++ network.blocks(4, 1) ++ network.down(6) ++ [_]network.Layer{ .mean, .{ .dense = 5 } }) };

test "the 8-bit network gives nearly the scores of the model it came from" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const Net = network.Network(small);
    var prng = std.Random.DefaultPrng.init(11);
    var pictures: [20][64]u8 = undefined;
    for (&pictures) |*picture| prng.random().bytes(picture);

    const shares = [_]f32{ 0.5, 1 };
    const plain = try Model.parse(arena, try chance(arena, small, 7, &shares, null));
    var largest: [5]f64 = @splat(0);
    var expected: [pictures.len][]const f64 = undefined;
    for (&pictures, &expected) |*picture, *scores| scores.* = try reference(arena, &plain, 8, picture, &largest);
    var limits: [5][]const f32 = undefined;
    for (&limits, largest) |*limit, value| limit.* = try arena.dupe(f32, &.{ @floatCast(value / 2), @floatCast(value) });
    const model = try Model.parse(arena, try chance(arena, small, 7, &shares, &limits));

    var weights: Net.Weights = undefined;
    try quantize(small, arena, &model, 1, &weights);
    var buffers: Net.Buffers = undefined;
    var peak: f64 = 0;
    var furthest: f64 = 0;
    for (&pictures, expected) |*picture, scores| {
        var actual: [5]i32 = undefined;
        Net.infer(&weights, picture, &buffers, &actual);
        for (actual, scores) |got, want| {
            peak = @max(peak, @abs(want));
            furthest = @max(furthest, @abs(@as(f64, @floatFromInt(got)) / doodle.scores.unit - want));
        }
    }
    try std.testing.expect(peak > 0.3);
    try std.testing.expect(furthest < 0.03 * peak);

    // Limits at half of the largest values cut values off, so these weights are others and their scores lie further away.
    var cut: Net.Weights = undefined;
    try quantize(small, arena, &model, 0, &cut);
    var further: f64 = 0;
    for (&pictures, expected) |*picture, scores| {
        var actual: [5]i32 = undefined;
        Net.infer(&cut, picture, &buffers, &actual);
        for (actual, scores) |got, want| further = @max(further, @abs(@as(f64, @floatFromInt(got)) / doodle.scores.unit - want));
    }
    try std.testing.expect(further > 2 * furthest);
}

test "a model with other layers than the board has is refused" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const limits: [5][]const f32 = @splat(&.{1});
    const model = try Model.parse(arena, try chance(arena, small, 7, &.{1}, &limits));
    try std.testing.expect(fits(small, &model));
    const wider: network.Spec = comptime .{ .side = 8, .layers = &(network.conv(3) ++ network.down(4) ++ network.blocks(4, 1) ++ network.down(7) ++ [_]network.Layer{ .mean, .{ .dense = 5 } }) };
    const unkept: network.Spec = comptime .{ .side = 8, .layers = &(network.conv(3) ++ network.down(4) ++ network.conv(4) ++ network.conv(4) ++ network.down(6) ++ [_]network.Layer{ .mean, .{ .dense = 5 } }) };
    const shorter: network.Spec = comptime .{ .side = 8, .layers = &(network.conv(3) ++ network.down(4) ++ network.blocks(4, 1) ++ [_]network.Layer{ .mean, .{ .dense = 5 } }) };
    const longer: network.Spec = comptime .{ .side = 8, .layers = &(network.conv(3) ++ network.down(4) ++ network.blocks(4, 1) ++ network.down(6) ++ network.conv(6) ++ [_]network.Layer{ .mean, .{ .dense = 5 } }) };
    const whole: network.Spec = comptime .{ .side = 8, .layers = &(network.conv(3) ++ network.down(4) ++ network.blocks(4, 1) ++ network.down(6) ++ [_]network.Layer{.{ .dense = 5 }}) };
    inline for (.{ wider, unkept, shorter, longer, whole }) |other| {
        try std.testing.expect(!fits(other, &model));
        var weights: network.Network(other).Weights = undefined;
        try std.testing.expectError(error.WrongLayers, quantize(other, arena, &model, 0, &weights));
    }
    var weights: network.Network(small).Weights = undefined;
    try std.testing.expectError(error.WrongLayers, quantize(small, arena, &model, 1, &weights));
    try quantize(small, arena, &model, 0, &weights);
}

test "a file that is no model, or only a part of one, is refused" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const limits: [5][]const f32 = @splat(&.{1});
    const bytes = try chance(arena, small, 7, &.{1}, &limits);
    const model = try Model.parse(arena, bytes);
    try std.testing.expectEqual(@as(usize, 6), model.layers.len);
    try std.testing.expectEqual(@as(f32, 1), model.shares[0]);
    try std.testing.expect(model.layers[2].keep and !model.layers[2].add and model.layers[3].add and !model.layers[3].keep);
    try std.testing.expectEqual(@as(usize, 2), model.layers[4].step);
    try std.testing.expectEqual(@as(usize, 6 * 9 * 4), model.layers[4].kernel.len);
    try std.testing.expect(model.layers[5].dense);
    try std.testing.expectError(error.Truncated, Model.parse(arena, bytes[0 .. bytes.len - 1]));
    try std.testing.expectError(error.Truncated, Model.parse(arena, bytes[0..10]));
    try std.testing.expectError(error.NotAModel, Model.parse(arena, try std.mem.concat(arena, u8, &.{ bytes, "x" })));
    const other = try arena.dupe(u8, bytes);
    other[7] = '2';
    try std.testing.expectError(error.NotAModel, Model.parse(arena, other));
}

test "a channel whose weights vanish keeps its constant value" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const spec: network.Spec = comptime .{ .side = 2, .layers = &(network.conv(2) ++ [_]network.Layer{.{ .dense = 2 }}) };
    const Net = network.Network(spec);
    var file: File = .{ .arena = arena };
    try file.head(2, &.{1});
    try file.numbers(&.{ 0, 1, 2, 1, 0, 0 });
    // The first channel has no weights at all, and the weights of the second are too small to count.
    try file.reals(&(@as([9]f32, @splat(0)) ++ @as([9]f32, @splat(1e-30))));
    try file.reals(&.{ 1.5, 3 });
    try file.reals(&.{4});
    try file.numbers(&.{ 1, 8, 2, 1, 0, 0 });
    // Each score is one channel of the first place.
    try file.reals(&.{ 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0 });
    try file.reals(&.{ 0, 0 });
    try file.reals(&.{0});
    const model = try Model.parse(arena, file.bytes.items);
    var weights: Net.Weights = undefined;
    try quantize(spec, arena, &model, 0, &weights);
    var buffers: Net.Buffers = undefined;
    var scores: [2]i32 = undefined;
    Net.infer(&weights, &.{ 200, 0, 90, 255 }, &buffers, &scores);
    // 1.5 and 3 of a limit of 4 are 96 and 191 of 255, which stand for 1.506 and 2.996, and a score counts 256 for 1.
    try std.testing.expectEqualSlices(i32, &.{ 386, 767 }, &scores);
}
