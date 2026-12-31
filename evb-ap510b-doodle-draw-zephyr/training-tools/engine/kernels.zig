const std = @import("std");
const builtin = @import("builtin");

// The board links this file as a library of its own, see `linked.zig`. A failed check of the safe build mode stops the processor
// there with an undefined instruction, because the library cannot reach the messages of the product.
pub const panic = if (builtin.output_mode == .Lib) std.debug.no_panic else std.debug.FullPanic(std.debug.defaultPanic);

comptime {
    if (builtin.output_mode == .Lib) {
        @export(&convolve, .{ .name = "doodle_convolve" });
        @export(&dense, .{ .name = "doodle_dense" });
    }
}

/// One output channel of a 3 × 3 convolution. A cell holds its value minus 128, so the ring of zeros around the input holds -128,
/// and `start` already carries 128 times the sum of the weights. The cells of a tensor follow each other row by row, with the
/// channels of one place side by side.
pub const Plane = extern struct {
    /// The upper left cell of the ring, channel 0.
    input: [*]const i8,
    /// Three rows of three places with `channels` weights each.
    kernel: [*]const i8,
    /// The first cell of this channel in the tensor that the layer adds, or null.
    kept: ?[*]const i8,
    /// The first cell of this channel inside the ring of the output.
    output: [*]i8,
    channels: u32,
    /// Cells from one row of the input to the next.
    in_stride: u32,
    /// Places of the input from one output place to the next: 1 or 2.
    step: u32,
    /// Places in one row and one column of the output.
    side: u32,
    /// Cells from one output place to the next.
    out_step: u32,
    /// Cells from one row of the output to the next.
    out_stride: u32,
    start: i32,
    multiplier: i32,
    shift: u32,
    kept_multiplier: i64,
};

/// Four neighbours share each load of the weights. The plain loops below are what the compiler turns into vector instructions:
/// 16 products for each instruction, and a count that is no multiple of 16 costs nothing extra.
pub fn convolve(plane: *const Plane) callconv(.c) void {
    const row: usize = 3 * plane.channels;
    const advance: usize = plane.step * plane.channels;
    const down: usize = plane.in_stride;
    const across: usize = plane.out_step;
    var source = plane.input;
    var at: usize = 0;
    for (0..plane.side) |_| {
        var window = source;
        var cell = at;
        for (0..plane.side / 4) |_| {
            var sums: [4]i32 = @splat(plane.start);
            inline for (0..3) |line| {
                const first = window + line * down;
                four(&sums, plane.kernel + line * row, first, first + advance, first + 2 * advance, first + 3 * advance, row);
            }
            inline for (0..4) |place| finish(plane, sums[place], cell + place * across);
            window += 4 * advance;
            cell += 4 * across;
        }
        for (0..plane.side % 4) |_| {
            var sum = plane.start;
            inline for (0..3) |line| sum = one(sum, plane.kernel + line * row, window + line * down, row);
            finish(plane, sum, cell);
            window += advance;
            cell += across;
        }
        source += plane.step * down;
        at += plane.out_stride;
    }
}

// A sum stays far inside 32 bits: at most 9 * 256 products of two bytes, about 38 million, next to its start. The wrapping
// operators only spare the overflow checks of the safe build modes in the innermost loops.
inline fn four(sums: *[4]i32, weights: [*]const i8, a: [*]const i8, b: [*]const i8, c: [*]const i8, d: [*]const i8, count: usize) void {
    var first = sums[0];
    var second = sums[1];
    var third = sums[2];
    var fourth = sums[3];
    for (weights[0..count], a[0..count], b[0..count], c[0..count], d[0..count]) |weight, w, x, y, z| {
        first +%= @as(i32, weight) * w;
        second +%= @as(i32, weight) * x;
        third +%= @as(i32, weight) * y;
        fourth +%= @as(i32, weight) * z;
    }
    sums.* = .{ first, second, third, fourth };
}

inline fn one(start: i32, weights: [*]const i8, values: [*]const i8, count: usize) i32 {
    var sum = start;
    for (weights[0..count], values[0..count]) |weight, value| sum +%= @as(i32, weight) * value;
    return sum;
}

inline fn finish(plane: *const Plane, sum: i32, at: usize) void {
    const shift: u6 = @intCast(plane.shift);
    var value = @as(i64, sum) * plane.multiplier + ((@as(i64, 1) << shift) >> 1);
    if (plane.kept) |kept| value += (@as(i64, kept[at]) + 128) * plane.kept_multiplier;
    plane.output[at] = @intCast(std.math.clamp(value >> shift, 0, 255) - 128);
}

/// The sums of one dense layer. A cell holds its value minus 128.
pub const Dense = extern struct {
    /// One row of `inputs` weights for each output.
    weights: [*]const i8,
    values: [*]const i8,
    /// Where each sum starts.
    starts: [*]const i32,
    sums: [*]i32,
    inputs: u32,
    outputs: u32,
};

pub fn dense(layer: *const Dense) callconv(.c) void {
    var row = layer.weights;
    for (layer.sums[0..layer.outputs], layer.starts[0..layer.outputs]) |*sum, start| {
        sum.* = one(start, row, layer.values, layer.inputs);
        row += layer.inputs;
    }
}

fn reference(plane: *const Plane) void {
    for (0..plane.side) |y| for (0..plane.side) |x| {
        var sum: i64 = plane.start;
        for (0..3) |row| for (0..3 * plane.channels) |tap| {
            const cell = plane.input[(y * plane.step + row) * plane.in_stride + x * plane.step * plane.channels + tap];
            sum += @as(i64, cell) * plane.kernel[row * 3 * plane.channels + tap];
        };
        var value = sum * plane.multiplier + ((@as(i64, 1) << @intCast(plane.shift)) >> 1);
        const at = y * plane.out_stride + x * plane.out_step;
        if (plane.kept) |kept| value += (@as(i64, kept[at]) + 128) * plane.kept_multiplier;
        plane.output[at] = @intCast(std.math.clamp(value >> @intCast(plane.shift), 0, 255) - 128);
    };
}

test "a plane gives the values of the plain sum for every side, step and channel count" {
    var prng = std.Random.DefaultPrng.init(5);
    const random = prng.random();
    var input: [23 * 23 * 20]i8 = undefined;
    var kernel: [9 * 20]i8 = undefined;
    var kept: [12 * 12 * 3]i8 = undefined;
    var expected: [12 * 12 * 3]i8 = undefined;
    var actual: [12 * 12 * 3]i8 = undefined;
    var clamped: [3]usize = @splat(0);
    for (0..400) |round| {
        const side = 1 + random.uintLessThan(u32, 10);
        const step = 1 + random.uintLessThan(u32, 2);
        const channels = 1 + random.uintLessThan(u32, 20);
        const outputs = 1 + random.uintLessThan(u32, 3);
        const channel = random.uintLessThan(u32, outputs);
        random.bytes(std.mem.asBytes(&input));
        random.bytes(std.mem.asBytes(&kernel));
        random.bytes(std.mem.asBytes(&kept));
        @memset(&expected, 77);
        @memset(&actual, 77);
        var plane: Plane = .{
            .input = &input,
            .kernel = &kernel,
            .kept = if (round % 3 == 0) kept[channel..].ptr else null,
            .output = expected[channel..].ptr,
            .channels = channels,
            .in_stride = (side * step + 2) * channels,
            .step = step,
            .side = side,
            .out_step = outputs,
            .out_stride = (side + 2) * outputs,
            .start = random.intRangeAtMost(i32, -200_000, 200_000),
            .multiplier = random.intRangeAtMost(i32, 1 << 20, 1 << 23),
            .shift = 31,
            .kept_multiplier = random.intRangeAtMost(i64, 1 << 29, 1 << 31),
        };
        reference(&plane);
        plane.output = actual[channel..].ptr;
        convolve(&plane);
        try std.testing.expectEqualSlices(i8, &expected, &actual);
        for (0..side) |y| for (0..side) |x| {
            const value = expected[channel + y * plane.out_stride + x * plane.out_step];
            clamped[if (value == -128) 0 else if (value == 127) 2 else 1] += 1;
        };
    }
    // The test means little unless its values reach both limits and the range between them.
    for (clamped) |count| try std.testing.expect(count > 500);
}

test "a dense layer adds each row of weights times the values to its sum, for every count" {
    var prng = std.Random.DefaultPrng.init(8);
    const random = prng.random();
    var weights: [40 * 70]i8 = undefined;
    var values: [70]i8 = undefined;
    for (0..200) |_| {
        const inputs = 1 + random.uintLessThan(u32, 70);
        const outputs = 1 + random.uintLessThan(u32, 40);
        random.bytes(std.mem.asBytes(&weights));
        random.bytes(std.mem.asBytes(&values));
        var expected: [40]i32 = undefined;
        var starts: [40]i32 = undefined;
        var actual: [40]i32 = @splat(77);
        for (expected[0..outputs], starts[0..outputs], 0..) |*sum, *start, output| {
            start.* = random.intRangeAtMost(i32, -1_000_000, 1_000_000);
            sum.* = start.*;
            for (weights[output * inputs ..][0..inputs], values[0..inputs]) |weight, value| sum.* += @as(i32, weight) * value;
        }
        dense(&.{ .weights = &weights, .values = &values, .starts = &starts, .sums = &actual, .inputs = inputs, .outputs = outputs });
        try std.testing.expectEqualSlices(i32, expected[0..outputs], actual[0..outputs]);
        if (outputs != 40) try std.testing.expectEqual(77, actual[outputs]);
    }
}
