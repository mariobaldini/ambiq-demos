const std = @import("std");
const picture = @import("picture.zig");

/// Follows the finger that touched first and ignores all others.
pub const Finger = struct {
    /// `resting` holds while other fingers are still down after the followed one was lifted.
    state: union(enum) { up, down: u8, resting } = .up,

    pub const News = union(enum) { none, at: picture.Point, lifted };

    /// Takes all contacts of one report.
    pub fn take(self: *Finger, contacts: anytype) News {
        if (contacts.len == 0) {
            self.state = .up;
            return .lifted;
        }
        if (self.state == .up) self.state = .{ .down = contacts[0].id };
        if (self.state == .resting) return .none;
        for (contacts) |contact| {
            if (contact.id == self.state.down) return .{ .at = .{ .x = @intCast(contact.x), .y = @intCast(contact.y) } };
        }
        self.state = .resting;
        return .lifted;
    }

    /// A report that got lost may have held the lift, so the stroke ends here.
    pub fn lost(self: *Finger) News {
        self.state = .up;
        return .lifted;
    }
};

const Contact = struct { id: u8, x: u16, y: u16 };

test "the first finger draws and its lift ends the stroke" {
    var finger: Finger = .{};
    try std.testing.expectEqual(Finger.News{ .at = .{ .x = 10, .y = 20 } }, finger.take(&[_]Contact{.{ .id = 3, .x = 10, .y = 20 }}));
    try std.testing.expectEqual(Finger.News{ .at = .{ .x = 11, .y = 21 } }, finger.take(&[_]Contact{ .{ .id = 1, .x = 90, .y = 90 }, .{ .id = 3, .x = 11, .y = 21 } }));
    try std.testing.expectEqual(Finger.News.lifted, finger.take(&[_]Contact{}));
    try std.testing.expectEqual(Finger.News{ .at = .{ .x = 5, .y = 6 } }, finger.take(&[_]Contact{.{ .id = 0, .x = 5, .y = 6 }}));
}

test "a second finger that stays down does not take over" {
    var finger: Finger = .{};
    _ = finger.take(&[_]Contact{.{ .id = 0, .x = 10, .y = 20 }});
    try std.testing.expectEqual(Finger.News.lifted, finger.take(&[_]Contact{.{ .id = 1, .x = 200, .y = 440 }}));
    try std.testing.expectEqual(Finger.News.none, finger.take(&[_]Contact{.{ .id = 1, .x = 201, .y = 440 }}));
    try std.testing.expectEqual(Finger.News.none, finger.take(&[_]Contact{ .{ .id = 0, .x = 9, .y = 9 }, .{ .id = 1, .x = 201, .y = 440 } }));
    _ = finger.take(&[_]Contact{});
    try std.testing.expectEqual(Finger.News{ .at = .{ .x = 7, .y = 8 } }, finger.take(&[_]Contact{.{ .id = 1, .x = 7, .y = 8 }}));
}

test "a lost report ends the stroke, and the next touch starts a new one" {
    var finger: Finger = .{};
    _ = finger.take(&[_]Contact{.{ .id = 0, .x = 10, .y = 20 }});
    try std.testing.expectEqual(Finger.News.lifted, finger.lost());
    try std.testing.expectEqual(Finger.News{ .at = .{ .x = 30, .y = 40 } }, finger.take(&[_]Contact{.{ .id = 1, .x = 30, .y = 40 }}));
}
