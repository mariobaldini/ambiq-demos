const std = @import("std");
const kernels = @import("kernels");

pub const Conv = struct {
    channels: u16,
    /// Places of the input from one output place to the next. 2 halves the side.
    step: u8 = 1,
    /// The input of this layer stays whole until a later layer adds it.
    keep: bool = false,
    /// The kept values join the sums of this layer before the cut at zero.
    add: bool = false,
};

pub const Layer = union(enum) {
    /// A 3 × 3 kernel over a border of zeros.
    conv: Conv,
    /// The mean of each channel over all places. The engine keeps the whole sum, so the scores lose nothing to rounding.
    mean,
    /// The scores. The number is the count of outputs, and the layer must be the last one.
    dense: u16,
};

pub const Spec = struct { side: u16, layers: []const Layer };

pub fn conv(channels: u16) [1]Layer {
    return .{.{ .conv = .{ .channels = channels } }};
}

pub fn down(channels: u16) [1]Layer {
    return .{.{ .conv = .{ .channels = channels, .step = 2 } }};
}

/// Each block is two layers, and the second adds the input of the first.
pub fn blocks(channels: u16, comptime count: usize) [2 * count]Layer {
    var layers: [2 * count]Layer = undefined;
    for (0..count) |index| {
        layers[2 * index] = .{ .conv = .{ .channels = channels, .keep = true } };
        layers[2 * index + 1] = .{ .conv = .{ .channels = channels, .add = true } };
    }
    return layers;
}

/// A value of a tensor is stored as the value minus 128, so that the weights and the values multiply as signed bytes.
pub const zero = -128;

pub const Stage = struct {
    layer: Layer,
    side: usize,
    channels: usize,
    out_side: usize,
    out_channels: usize,
    offset: usize,
    steps: usize,
    source: usize,
    target: usize,
    kept: usize,
    /// The input has a ring of one place around it.
    ringed: bool,

    pub fn fan(self: Stage) usize {
        return switch (self.layer) {
            .conv => 9 * self.channels,
            .mean => 0,
            .dense => self.side * self.side * self.channels,
        };
    }

    pub fn terms(self: Stage) usize {
        return self.out_channels * @as(usize, if (self.layer == .conv and self.layer.conv.add) 17 else 9);
    }

    pub fn bytes(self: Stage) usize {
        return if (self.layer == .mean) 0 else self.terms() + self.out_channels * self.fan();
    }

    /// The cells of the output in its buffer.
    pub fn held(self: Stage) usize {
        return if (self.layer == .conv) (self.out_side + 2) * (self.out_side + 2) * self.out_channels else 0;
    }

    /// What each stored input of this layer lacks of its value: 128 in a tensor, nothing in the sums of the mean.
    pub fn lacking(self: Stage) i32 {
        return if (self.ringed) -zero else 0;
    }
};

pub const WriteError = error{ScaleOutOfRange};

/// One weighted layer in the order of the file: each sum starts at its bias, and the sum times `multiplier` loses `shift` bits.
/// A layer that adds has a multiplier for the kept value of each output. The start in the file also holds `lacking` times the
/// weights of its output, which makes up for what every stored input lacks.
pub fn write_layer(out: []u8, lacking: i32, bias: []const i32, multiplier: []const i32, shift: []const u8, kept: ?[]const i64, kernel: []const i8) WriteError!usize {
    const count = bias.len;
    const fan = kernel.len / count;
    for (bias, 0..) |value, output| {
        var start: i64 = value;
        for (kernel[output * fan ..][0..fan]) |weight| start += @as(i64, lacking) * weight;
        if (start < std.math.minInt(i32) or start > std.math.maxInt(i32) or shift[output] > 62) return error.ScaleOutOfRange;
        std.mem.writeInt(i32, out[output * 4 ..][0..4], @intCast(start), .little);
    }
    for (multiplier, 0..) |value, index| std.mem.writeInt(i32, out[(count + index) * 4 ..][0..4], value, .little);
    @memcpy(out[count * 8 ..][0..count], shift);
    var used = count * 9;
    if (kept) |values| {
        for (values, 0..) |value, index| {
            // 255 times the multiplier must stay far inside 64 bits, next to a sum times its multiplier.
            if (value < 0 or value >= 1 << 52) return error.ScaleOutOfRange;
            std.mem.writeInt(i64, out[used + index * 8 ..][0..8], value, .little);
        }
        used += count * 8;
    }
    for (kernel, out[used..][0..kernel.len]) |value, *byte| byte.* = @bitCast(value);
    return used + kernel.len;
}

pub fn Network(comptime spec: Spec) type {
    const stages = comptime plan(spec);
    const last = stages[stages.len - 1];
    return struct {
        pub const inputs = @as(usize, spec.side) * spec.side;
        pub const outputs = last.out_channels;
        pub const weight_bytes = last.offset + last.bytes();
        pub const steps = total: {
            var count: usize = 0;
            for (stages) |stage| count += stage.steps;
            break :total count;
        };
        /// The multiplications of one run.
        pub const products = total: {
            var count: usize = 0;
            for (stages) |stage| count += stage.out_side * stage.out_side * stage.out_channels * stage.fan();
            break :total count;
        };
        pub const buffer_count = most: {
            var count: usize = 1;
            for (stages) |stage| count = @max(count, stage.source + 1, stage.target + 1, stage.kept + 1);
            break :most count;
        };
        pub const widest = most: {
            var count: usize = (@as(usize, spec.side) + 2) * (spec.side + 2);
            for (stages) |stage| count = @max(count, stage.held());
            break :most count;
        };
        const largest_kernel = most: {
            var count: usize = 1;
            for (stages) |stage| {
                if (stage.layer == .conv) count = @max(count, stage.fan());
            }
            break :most count;
        };
        const pooled = for (stages) |stage| {
            if (stage.layer == .mean) break stage.channels;
        } else 0;
        pub const Weights = [weight_bytes]u8;
        pub const Buffers = struct {
            values: [buffer_count][widest]i8 align(16),
            sums: [pooled]u32,
            /// A convolution reads each weight at every place, and program memory is slow to read. It works from this copy of the
            /// weights of one output.
            kernel: [largest_kernel]i8 align(16),
        };
        pub const Run = struct { stage: usize = 0, part: usize = 0 };

        /// Does one bounded piece of the work. It returns true when the scores are complete.
        pub fn step(run: *Run, weights: *const Weights, input: *const [inputs]u8, buffers: *Buffers, scores: *[outputs]i32) bool {
            if (run.stage == 0 and run.part == 0) load(input, &buffers.values[0]);
            inline for (stages, 0..) |stage, index| {
                if (run.stage == index) {
                    const layer = weights[stage.offset..][0..comptime stage.bytes()];
                    const source = &buffers.values[stage.source];
                    switch (stage.layer) {
                        .conv => convolve(stage, layer, buffers, run.part),
                        .mean => pool(stage, source, &buffers.sums),
                        .dense => {
                            for (scores, 0..) |*score, output| {
                                const value = if (stage.ringed) dense(stage, layer, source, output) else pooled_dense(stage, layer, &buffers.sums, output);
                                score.* = @intCast(std.math.clamp(value, std.math.minInt(i32), std.math.maxInt(i32)));
                            }
                            return true;
                        },
                    }
                    run.part += 1;
                    if (run.part == stage.steps) run.* = .{ .stage = index + 1 };
                    return false;
                }
            }
            return true;
        }

        pub fn infer(weights: *const Weights, input: *const [inputs]u8, buffers: *Buffers, scores: *[outputs]i32) void {
            var run: Run = .{};
            while (!step(&run, weights, input, buffers, scores)) {}
        }

        fn load(input: *const [inputs]u8, cells: *[widest]i8) void {
            const side: usize = spec.side;
            @memset(cells[0 .. (side + 2) * (side + 2)], zero);
            for (0..side) |y| {
                for (input[y * side ..][0..side], cells[(y + 1) * (side + 2) + 1 ..][0..side]) |byte, *cell| cell.* = @bitCast(byte ^ 0x80);
            }
        }

        /// Makes one channel of the output.
        fn convolve(comptime stage: Stage, layer: *const [stage.bytes()]u8, buffers: *Buffers, output: usize) void {
            const settings = stage.layer.conv;
            const count = stage.out_channels;
            const fan = comptime stage.fan();
            const terms = comptime stage.terms();
            const target = &buffers.values[stage.target];
            // The ring of this tensor holds what an earlier layer left in the buffer.
            if (output == 0) @memset(target[0..comptime stage.held()], zero);
            for (buffers.kernel[0..fan], layer[terms + output * fan ..][0..fan]) |*weight, byte| weight.* = @bitCast(byte);
            const row = (stage.out_side + 2) * count;
            const first = row + count + output;
            kernels.convolve(&.{
                .input = &buffers.values[stage.source],
                .kernel = &buffers.kernel,
                .kept = if (settings.add) buffers.values[stage.kept][first..].ptr else null,
                .output = target[first..].ptr,
                .channels = @intCast(stage.channels),
                .in_stride = @intCast((stage.side + 2) * stage.channels),
                .step = settings.step,
                .side = @intCast(stage.out_side),
                .out_step = @intCast(count),
                .out_stride = @intCast(row),
                .start = std.mem.readInt(i32, layer[output * 4 ..][0..4], .little),
                .multiplier = std.mem.readInt(i32, layer[(count + output) * 4 ..][0..4], .little),
                .shift = layer[count * 8 + output],
                .kept_multiplier = if (settings.add) std.mem.readInt(i64, layer[count * 9 + output * 8 ..][0..8], .little) else 0,
            });
        }
    };
}

fn pool(comptime stage: Stage, source: [*]const i8, sums: *[stage.channels]u32) void {
    const depth = stage.channels;
    const row = (stage.side + 2) * depth;
    @memset(sums, 0);
    for (0..stage.side) |y| for (0..stage.side) |x| {
        for (sums, source[(y + 1) * row + (x + 1) * depth ..][0..depth]) |*total, cell| total.* += @intCast(@as(i32, cell) - zero);
    };
}

fn dense(comptime stage: Stage, layer: *const [stage.bytes()]u8, source: [*]const i8, output: usize) i64 {
    const fan = comptime stage.fan();
    const weights = layer[stage.out_channels * 9 + output * fan ..][0..fan];
    const line = stage.side * stage.channels;
    const row = (stage.side + 2) * stage.channels;
    var total = std.mem.readInt(i32, layer[output * 4 ..][0..4], .little);
    for (0..stage.side) |y| total = dot(total, source[(y + 1) * row + stage.channels ..][0..line], weights[y * line ..][0..line]);
    return scaled(layer, stage.out_channels, output, total);
}

fn pooled_dense(comptime stage: Stage, layer: *const [stage.bytes()]u8, sums: *const [stage.channels]u32, output: usize) i64 {
    const weights = layer[stage.out_channels * 9 + output * stage.channels ..][0..stage.channels];
    var total = std.mem.readInt(i32, layer[output * 4 ..][0..4], .little);
    // The plan lets the mean take only as many values as these sums hold.
    for (sums, weights) |value, weight| total += @as(i32, @intCast(value)) * @as(i8, @bitCast(weight));
    return scaled(layer, stage.out_channels, output, total);
}

fn scaled(layer: []const u8, count: usize, output: usize, total: i32) i64 {
    const multiplier = std.mem.readInt(i32, layer[(count + output) * 4 ..][0..4], .little);
    const shift: u6 = @intCast(layer[count * 8 + output]);
    return (@as(i64, total) * multiplier + ((@as(i64, 1) << shift) >> 1)) >> shift;
}

// A sum stays far inside 32 bits. The wrapping operator only spares the overflow check of the safe build modes.
fn dot(start: i32, values: []const i8, weights: []const u8) i32 {
    var sum = start;
    for (values, weights) |value, weight| sum +%= @as(i32, value) * @as(i8, @bitCast(weight));
    return sum;
}

pub fn plan(comptime spec: Spec) [spec.layers.len]Stage {
    const file = "app/doodle/network.zig: ";
    var stages: [spec.layers.len]Stage = undefined;
    var side: usize = spec.side;
    var channels: usize = 1;
    var offset: usize = 0;
    var current: usize = 0;
    var kept: ?struct { buffer: usize, side: usize, channels: usize } = null;
    var ringed = true;
    for (spec.layers, &stages, 0..) |layer, *stage, index| {
        if (layer == .conv and layer.conv.keep) {
            if (kept != null) @compileError(file ++ "one input is kept already. Add it before the next layer keeps its input");
            kept = .{ .buffer = current, .side = side, .channels = channels };
        }
        // The buffer of a kept input stays whole until its layer has added it.
        const target = for (0..3) |buffer| {
            if (buffer != current and (kept == null or buffer != kept.?.buffer)) break buffer;
        } else unreachable;
        stage.* = .{ .layer = layer, .side = side, .channels = channels, .out_side = side, .out_channels = channels, .offset = offset, .steps = 1, .source = current, .target = target, .kept = 0, .ringed = ringed };
        switch (layer) {
            .conv => |settings| {
                if (!ringed) @compileError(file ++ "a convolution reads places, and the mean leaves none. Put the mean after the last convolution");
                if (settings.step != 1 and settings.step != 2) @compileError(file ++ "a convolution moves by 1 or 2 places. Set step to 1 or 2");
                if (side % settings.step != 0) @compileError(file ++ "a step of 2 needs an even side. Halve the side fewer times");
                stage.out_side = side / settings.step;
                stage.out_channels = settings.channels;
                stage.steps = settings.channels;
                if (settings.add) {
                    const from = kept orelse @compileError(file ++ "nothing is kept for this layer to add. Set keep in the layer whose input it adds");
                    if (settings.step != 1 or from.side != side or from.channels != settings.channels)
                        @compileError(file ++ "a layer adds values of its own side and channel count. Keep an input of that shape");
                    stage.kept = from.buffer;
                    kept = null;
                }
            },
            .mean => {
                if (!ringed) @compileError(file ++ "the mean is taken once. Remove the second mean");
                // The scores add up one product for each channel, next to a start of up to 2^30.
                if (side * side * 255 * 127 * channels >= 1 << 30) @compileError(file ++ "the mean takes more values than the sums of the scores hold. Halve the side more times before the mean");
                stage.out_side = 1;
                ringed = false;
            },
            .dense => |count| {
                if (index != spec.layers.len - 1) @compileError(file ++ "the dense layer gives the scores. Make it the last layer");
                stage.out_side = 1;
                stage.out_channels = count;
            },
        }
        side = stage.out_side;
        channels = stage.out_channels;
        offset += stage.bytes();
        if (layer != .dense) current = stage.target;
    }
    if (spec.layers.len == 0 or spec.layers[spec.layers.len - 1] != .dense)
        @compileError(file ++ "the last layer gives the scores. End the list of layers with a dense layer");
    if (kept != null) @compileError(file ++ "a kept input is never added. Set add in a later layer or remove keep");
    return stages;
}

/// The layers in the words of the training program: `c16` a convolution, `d32` one that halves the side, `r2` two blocks,
/// `f345` the scores.
pub fn words(comptime spec: Spec) []const u8 {
    const text = comptime text: {
        var result: []const u8 = "";
        var index: usize = 0;
        while (index < spec.layers.len) {
            var word: []const u8 = "";
            switch (spec.layers[index]) {
                .conv => |settings| if (settings.keep) {
                    var count: usize = 0;
                    while (index < spec.layers.len and spec.layers[index] == .conv and spec.layers[index].conv.keep) : (index += 2) count += 1;
                    word = std.fmt.comptimePrint("r{d}", .{count});
                    index -= 1;
                } else {
                    word = std.fmt.comptimePrint("{s}{d}", .{ if (settings.step == 2) "d" else "c", settings.channels });
                },
                .mean => {},
                .dense => |count| word = std.fmt.comptimePrint("f{d}", .{count}),
            }
            index += 1;
            if (word.len != 0) result = result ++ (if (result.len == 0) "" else " ") ++ word;
        }
        break :text result;
    };
    return text;
}

const Blob = struct {
    bytes: [4096]u8 = undefined,
    used: usize = 0,

    fn add(self: *Blob, bias: []const i32, multiplier: []const i32, shift: []const u8, kernel: []const i8) !void {
        self.used += try write_layer(self.bytes[self.used..], -zero, bias, multiplier, shift, null, kernel);
    }

    fn add_kept(self: *Blob, bias: []const i32, multiplier: []const i32, shift: []const u8, kept: []const i64, kernel: []const i8) !void {
        self.used += try write_layer(self.bytes[self.used..], -zero, bias, multiplier, shift, kept, kernel);
    }

    /// A dense layer that hands each of its inputs on unchanged, so a test can read the layer before it.
    fn pass(self: *Blob, comptime count: usize) !void {
        var kernel: [count * count]i8 = @splat(0);
        for (0..count) |index| kernel[index * count + index] = 1;
        const ones: [count]i32 = @splat(1);
        const zeros: [count]i32 = @splat(0);
        const none: [count]u8 = @splat(0);
        try self.add(&zeros, &ones, &none, &kernel);
    }

    /// A layer of chance whose values spread over the whole range, so a wrong cell anywhere changes the scores.
    fn chance(self: *Blob, random: std.Random, comptime stage: Stage) !void {
        const count = stage.out_channels;
        var kernel: [count * stage.fan()]i8 = undefined;
        random.bytes(std.mem.asBytes(&kernel));
        var bias: [count]i32 = undefined;
        var multiplier: [count]i32 = undefined;
        var kept: [count]i64 = undefined;
        for (&bias, &multiplier, &kept) |*start, *scale, *share| {
            start.* = random.intRangeAtMost(i32, -20_000, 60_000);
            // Sums over many places of chance differ little from picture to picture, and fine scores still tell them apart.
            scale.* = random.intRangeAtMost(i32, 1 << 21, 1 << 23) << if (stage.layer == .dense) 5 else 0;
            share.* = random.intRangeAtMost(i64, 1 << 29, 1 << 31);
        }
        const shift: [count]u8 = @splat(31);
        const adds = stage.layer == .conv and stage.layer.conv.add;
        self.used += try write_layer(self.bytes[self.used..], stage.lacking(), &bias, &multiplier, &shift, if (adds) &kept else null, &kernel);
    }

    fn scores(self: *const Blob, comptime Net: type, input: *const [Net.inputs]u8) [Net.outputs]i32 {
        var buffers: Net.Buffers = undefined;
        var result: [Net.outputs]i32 = undefined;
        Net.infer(self.bytes[0..Net.weight_bytes], input, &buffers, &result);
        return result;
    }
};

test "the plan of a small network has the sizes worked out by hand" {
    const Net = Network(.{ .side = 8, .layers = &(conv(4) ++ down(6) ++ blocks(6, 2) ++ [_]Layer{ .mean, .{ .dense = 5 } }) });
    try std.testing.expectEqual(@as(usize, 64), Net.inputs);
    try std.testing.expectEqual(@as(usize, 5), Net.outputs);
    // 4 * (9 + 9), 6 * (9 + 36), two layers of 6 * (9 + 54), two of 6 * (17 + 54), and 5 * (9 + 6).
    try std.testing.expectEqual(@as(usize, 72 + 270 + 2 * 378 + 2 * 426 + 75), Net.weight_bytes);
    try std.testing.expectEqual(@as(usize, 4 + 6 + 4 * 6 + 1 + 1), Net.steps);
    try std.testing.expectEqual(@as(usize, 64 * 36 + 16 * 216 + 4 * 16 * 324 + 30), Net.products);
    try std.testing.expectEqual(@as(usize, 3), Net.buffer_count);
    try std.testing.expectEqual(@as(usize, 10 * 10 * 4), Net.widest);
    try std.testing.expectEqual(@as(usize, 2), Network(.{ .side = 8, .layers = &(conv(4) ++ [_]Layer{ .mean, .{ .dense = 5 } }) }).buffer_count);
}

test "the layers have the words of the training program" {
    try std.testing.expectEqualStrings("c4 d6 r2 d9 r1 f5", words(.{ .side = 8, .layers = &(conv(4) ++ down(6) ++ blocks(6, 2) ++ down(9) ++ blocks(9, 1) ++ [_]Layer{ .mean, .{ .dense = 5 } }) }));
}

test "the dense layer sums, scales and rounds half up" {
    const Net = Network(.{ .side = 2, .layers = &.{.{ .dense = 3 }} });
    var blob: Blob = .{};
    try blob.add(&.{ 10, 0, 1 }, &.{ 1, 5, 3 }, &.{ 0, 1, 1 }, &.{ 1, 2, 3, 4, -1, 0, 2, -3, 0, 0, 0, 1 });
    try std.testing.expectEqual(@as(usize, Net.weight_bytes), blob.used);
    // 10 + 1 + 4 + 9 + 16 = 40; (-1 + 6 - 12) * 5 = -35, and -17.5 rounds to -17; (1 + 4) * 3 = 15, and 7.5 rounds to 8.
    try std.testing.expectEqualSlices(i32, &.{ 40, -17, 8 }, &blob.scores(Net, &.{ 1, 2, 3, 4 }));
}

test "a large multiplier with a large shift keeps its precision" {
    const Net = Network(.{ .side = 1, .layers = &.{.{ .dense = 2 }} });
    var blob: Blob = .{};
    try blob.add(&.{ 0, -3000 }, &.{ 0x4000_0000, 0x7fff_ffff }, &.{ 31, 31 }, &.{ 100, 0 });
    // 1000 / 2 = 500; -3000 * (2^31 - 1) / 2^31 = -2999.9999986, which rounds to -3000.
    try std.testing.expectEqualSlices(i32, &.{ 500, -3000 }, &blob.scores(Net, &.{10}));
}

test "a convolution reads zeros outside the picture" {
    const Net = Network(.{ .side = 3, .layers = &(conv(1) ++ [_]Layer{.{ .dense = 9 }}) });
    var blob: Blob = .{};
    try blob.add(&.{30}, &.{1}, &.{0}, &.{ 1, 0, -1, 2, 0, -2, 1, 0, -1 });
    try blob.pass(9);
    // Each value is 30 plus the left neighbours minus the right neighbours, with the middle row counted twice.
    try std.testing.expectEqualSlices(i32, &.{ 21, 24, 39, 10, 22, 50, 9, 24, 51 }, &blob.scores(Net, &.{ 1, 2, 3, 4, 5, 6, 7, 8, 9 }));
}

test "a convolution cuts below zero and above 255, and takes its channels in kernel order" {
    const Net = Network(.{ .side = 2, .layers = &(conv(2) ++ conv(2) ++ [_]Layer{.{ .dense = 8 }}) });
    var blob: Blob = .{};
    // Channel 0 copies the picture and channel 1 doubles it.
    try blob.add(&.{ 0, 0 }, &.{ 1, 1 }, &.{ 0, 0 }, &.{ 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0 });
    // Channel 0 reads channel 1 of the left neighbour. Channel 1 is 5 minus twice channel 0 of the same place.
    var kernel: [2 * 9 * 2]i8 = @splat(0);
    kernel[(0 * 9 + 1 * 3 + 0) * 2 + 1] = 1;
    kernel[(1 * 9 + 1 * 3 + 1) * 2 + 0] = -2;
    try blob.add(&.{ 0, 5 }, &.{ 1, 1 }, &.{ 0, 0 }, &kernel);
    try blob.pass(8);
    try std.testing.expectEqualSlices(i32, &.{ 0, 3, 2, 1, 0, 0, 6, 0 }, &blob.scores(Net, &.{ 1, 2, 3, 4 }));
    // 200 doubled is cut to 255 in channel 1 of the first layer, and its right neighbour reads it.
    try std.testing.expectEqualSlices(i32, &.{ 0, 0, 255, 3, 0, 0, 6, 0 }, &blob.scores(Net, &.{ 200, 1, 3, 4 }));
}

test "a step of two reads every second place, with the ring above and to the left" {
    const Net = Network(.{ .side = 4, .layers = &(down(1) ++ [_]Layer{.{ .dense = 4 }}) });
    var blob: Blob = .{};
    try blob.add(&.{0}, &.{1}, &.{0}, &.{ 1, 1, 1, 1, 1, 1, 1, 1, 1 });
    try blob.pass(4);
    const input = [16]u8{
        1,  2,  3,  4,
        5,  6,  7,  8,
        9,  10, 11, 12,
        13, 14, 15, 16,
    };
    // The sums of the 3 × 3 places around the places (0, 0), (0, 2), (2, 0) and (2, 2).
    try std.testing.expectEqualSlices(i32, &.{ 1 + 2 + 5 + 6, 2 + 3 + 4 + 6 + 7 + 8, 5 + 6 + 9 + 10 + 13 + 14, 6 + 7 + 8 + 10 + 11 + 12 + 14 + 15 + 16 }, &blob.scores(Net, &input));
}

test "a layer adds the kept input with its own multiplier before the cut" {
    const Net = Network(.{ .side = 2, .layers = &(conv(1) ++ blocks(1, 1) ++ [_]Layer{.{ .dense = 4 }}) });
    var blob: Blob = .{};
    const middle = [9]i8{ 0, 0, 0, 0, 1, 0, 0, 0, 0 };
    // The first layer copies the picture, and its output v is kept. The second triples it.
    try blob.add(&.{0}, &.{1}, &.{0}, &middle);
    try blob.add(&.{0}, &.{3}, &.{0}, &middle);
    // (4 * 3 v - 98 + 6 v) / 4 = 4.5 v - 24.5, rounded half up and cut at 0 and 255.
    try blob.add_kept(&.{-98}, &.{1}, &.{2}, &.{6}, &.{ 0, 0, 0, 0, 4, 0, 0, 0, 0 });
    try blob.pass(4);
    try std.testing.expectEqual(@as(usize, Net.weight_bytes), blob.used);
    try std.testing.expectEqualSlices(i32, &.{ 0, 21, 66, 255 }, &blob.scores(Net, &.{ 5, 10, 20, 70 }));
}

test "the mean hands the whole sum of each channel to the scores" {
    const Net = Network(.{ .side = 2, .layers = &(conv(2) ++ [_]Layer{ .mean, .{ .dense = 2 } }) });
    var blob: Blob = .{};
    try blob.add(&.{ 0, 0 }, &.{ 1, 1 }, &.{ 0, 0 }, &.{ 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0 });
    // Three times the first sum plus the second, and the second sum alone with 7 added.
    blob.used += try write_layer(blob.bytes[blob.used..], 0, &.{ 0, 7 }, &.{ 1, 1 }, &.{ 0, 0 }, null, &.{ 3, 1, 0, 1 });
    try std.testing.expectEqual(@as(usize, Net.weight_bytes), blob.used);
    // 7 + 2 + 3 + 6 = 18, and the doubled values give 36: 3 * 18 + 36 = 90 and 36 + 7 = 43.
    try std.testing.expectEqualSlices(i32, &.{ 90, 43 }, &blob.scores(Net, &.{ 7, 2, 3, 6 }));
    // 250 + 251 + 252 + 253 = 1006, and each doubled value is cut to 255.
    try std.testing.expectEqualSlices(i32, &.{ 3 * 1006 + 1020, 1027 }, &blob.scores(Net, &.{ 250, 251, 252, 253 }));
}

test "the steps add up to the same scores as one call" {
    const Net = Network(.{ .side = 2, .layers = &(conv(2) ++ conv(2) ++ [_]Layer{.{ .dense = 8 }}) });
    var blob: Blob = .{};
    try blob.add(&.{ 0, 0 }, &.{ 1, 1 }, &.{ 0, 0 }, &.{ 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0 });
    var kernel: [2 * 9 * 2]i8 = @splat(0);
    kernel[(0 * 9 + 1 * 3 + 0) * 2 + 1] = 1;
    kernel[(1 * 9 + 1 * 3 + 1) * 2 + 0] = -2;
    try blob.add(&.{ 0, 5 }, &.{ 1, 1 }, &.{ 0, 0 }, &kernel);
    try blob.pass(8);
    var buffers: Net.Buffers = undefined;
    var result: [8]i32 = undefined;
    var run: Net.Run = .{};
    var count: usize = 1;
    while (!Net.step(&run, blob.bytes[0..Net.weight_bytes], &.{ 1, 2, 3, 4 }, &buffers, &result)) count += 1;
    try std.testing.expectEqual(@as(usize, 5), Net.steps);
    try std.testing.expectEqual(Net.steps, count);
    try std.testing.expectEqualSlices(i32, &.{ 0, 3, 2, 1, 0, 0, 6, 0 }, &result);
}

test "a run does not read what an earlier run or another network left in the buffers" {
    const spec: Spec = comptime .{ .side = 8, .layers = &(conv(3) ++ down(4) ++ blocks(4, 2) ++ down(5) ++ [_]Layer{ .mean, .{ .dense = 6 } }) };
    const Net = Network(spec);
    var prng = std.Random.DefaultPrng.init(3);
    const random = prng.random();
    var blob: Blob = .{};
    inline for (comptime plan(spec)) |stage| {
        if (stage.layer != .mean) try blob.chance(random, stage);
    }
    try std.testing.expectEqual(@as(usize, Net.weight_bytes), blob.used);
    var first: Net.Buffers = undefined;
    var second: Net.Buffers = undefined;
    @memset(std.mem.asBytes(&first), 0x11);
    @memset(std.mem.asBytes(&second), 0xee);
    var picture: [64]u8 = undefined;
    var a: [6]i32 = undefined;
    var b: [6]i32 = undefined;
    var least: [6]i32 = @splat(std.math.maxInt(i32));
    var most: [6]i32 = @splat(std.math.minInt(i32));
    for (0..40) |_| {
        random.bytes(&picture);
        Net.infer(blob.bytes[0..Net.weight_bytes], &picture, &first, &a);
        Net.infer(blob.bytes[0..Net.weight_bytes], &picture, &second, &b);
        try std.testing.expectEqualSlices(i32, &a, &b);
        for (a, &least, &most) |score, *low, *high| {
            low.* = @min(low.*, score);
            high.* = @max(high.*, score);
        }
    }
    // Scores that hardly change would hide a wrong cell.
    for (least, most) |low, high| try std.testing.expect(high - low > 100);
}

test "a layer that cannot hold a start or a kept multiplier is refused" {
    var out: [64]u8 = undefined;
    const kernel = [9]i8{ 1, 0, 0, 0, 0, 0, 0, 0, 0 };
    try std.testing.expectError(error.ScaleOutOfRange, write_layer(&out, 128, &.{std.math.maxInt(i32)}, &.{1}, &.{0}, null, &kernel));
    try std.testing.expectEqual(@as(usize, 18), try write_layer(&out, 0, &.{std.math.maxInt(i32)}, &.{1}, &.{0}, null, &kernel));
    try std.testing.expectError(error.ScaleOutOfRange, write_layer(&out, 128, &.{0}, &.{1}, &.{63}, null, &kernel));
    try std.testing.expectError(error.ScaleOutOfRange, write_layer(&out, 128, &.{0}, &.{1}, &.{0}, &.{1 << 52}, &kernel));
    try std.testing.expectEqual(@as(usize, 26), try write_layer(&out, 128, &.{0}, &.{1}, &.{0}, &.{1 << 51}, &kernel));
}
