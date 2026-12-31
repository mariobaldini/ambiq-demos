const std = @import("std");

/// The network gives its scores in steps of 1/256 of a natural logarithm.
pub const unit = 256;

pub const Guess = struct { class: u16, per_mille: u16 };

/// The three highest scores, highest first, each with its share of the whole in thousandths.
pub fn rank(scores: []const i32) [3]Guess {
    std.debug.assert(scores.len >= 3);
    var best: i32 = std.math.minInt(i32);
    for (scores) |score| best = @max(best, score);
    var total: u64 = 0;
    var order: [3]usize = undefined;
    var held: usize = 0;
    for (scores, 0..) |score, class| {
        total += weight(best, score);
        var place = held;
        while (place > 0 and scores[order[place - 1]] < score) place -= 1;
        if (place == order.len) continue;
        held = @min(held + 1, order.len);
        var slot = held - 1;
        while (slot > place) : (slot -= 1) order[slot] = order[slot - 1];
        order[place] = class;
    }
    var result: [3]Guess = undefined;
    for (&result, order) |*guess, class| {
        guess.* = .{ .class = @intCast(class), .per_mille = @intCast((weight(best, scores[class]) * 1000 + total / 2) / total) };
    }
    return result;
}

const fraction = 24;
const whole_steps = table(18, 1.0);
const fine_steps = table(unit, 1.0 / @as(comptime_float, unit));

fn table(comptime count: usize, comptime step: comptime_float) [count]u32 {
    var values: [count]u32 = undefined;
    for (&values, 0..) |*value, index| value.* = @intFromFloat(@round(@exp(-step * @as(comptime_float, @floatFromInt(index))) * (1 << fraction)));
    return values;
}

/// e to the power of the gap below the best score, where 1.0 is 1 << fraction.
fn weight(best: i32, score: i32) u64 {
    const gap: u64 = @intCast(@as(i64, best) - score);
    if (gap >= whole_steps.len * unit) return 0;
    return (@as(u64, whole_steps[@intCast(gap / unit)]) * fine_steps[@intCast(gap % unit)] + (1 << (fraction - 1))) >> fraction;
}

fn expect_rank(expected: [3]Guess, scores: []const i32) !void {
    const actual = rank(scores);
    for (expected, actual) |want, got| {
        try std.testing.expectEqual(want.class, got.class);
        try std.testing.expectEqual(want.per_mille, got.per_mille);
    }
}

test "equal scores share the whole equally" {
    try expect_rank(.{ .{ .class = 0, .per_mille = 333 }, .{ .class = 1, .per_mille = 333 }, .{ .class = 2, .per_mille = 333 } }, &.{ 40, 40, 40 });
}

test "one and two natural steps below the best give the shares of e" {
    // 1, 1/e and 1/e² add up to 1.503215, so the shares are 0.665241, 0.244728 and 0.090031.
    try expect_rank(.{ .{ .class = 2, .per_mille = 665 }, .{ .class = 0, .per_mille = 245 }, .{ .class = 1, .per_mille = 90 } }, &.{ -256, -512, 0 });
}

test "half a natural step uses the fine table" {
    // 1 and 0.606531 add up to 1.606531, so the shares are 0.622459 and 0.377541. The third class is too far below to count.
    try expect_rank(.{ .{ .class = 1, .per_mille = 622 }, .{ .class = 3, .per_mille = 378 }, .{ .class = 0, .per_mille = 0 } }, &.{ -90_000, 1000, -2_000_000_000, 872 });
}

test "equal scores keep the order of their classes" {
    const actual = rank(&.{ 5, 9, 9, 9, 9 });
    try std.testing.expectEqual(@as(u16, 1), actual[0].class);
    try std.testing.expectEqual(@as(u16, 2), actual[1].class);
    try std.testing.expectEqual(@as(u16, 3), actual[2].class);
    // The fifth class is 4/256 of a step lower and weighs 0.984496, so each of the four gets 1/4.984496 = 0.200622.
    try std.testing.expectEqual(@as(u16, 201), actual[0].per_mille);
}

test "the widest gap between two scores does not overflow" {
    try expect_rank(.{ .{ .class = 1, .per_mille = 1000 }, .{ .class = 0, .per_mille = 0 }, .{ .class = 2, .per_mille = 0 } }, &.{ std.math.minInt(i32), std.math.maxInt(i32), std.math.minInt(i32) });
}
