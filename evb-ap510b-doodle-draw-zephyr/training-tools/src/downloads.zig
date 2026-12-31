const std = @import("std");
const labels = @import("doodle").model.labels;
const quickdraw = @import("quickdraw.zig");
const characters = @import("characters.zig");
const figures = @import("figures.zig");

const Digest = [32]u8;

/// One file of drawings, and what it held on the day of the training.
pub const Entry = struct { name: []const u8, bytes: u64, drawings: u32, sha256: []const u8 };
pub const entries: []const Entry = @import("drawings.zon");

/// The files that the training reads: one of each name, and the characters that teach the circle.
const recorded = labels ++ [_][]const u8{ characters.circle_file, figures.people_file, characters.wheel_file };

const source = "https://storage.googleapis.com/quickdraw_dataset/full/binary/";
/// The largest file has about 180 MB.
const file_limit = 1 << 30;

fn count_drawings(bytes: []const u8) u32 {
    var at: usize = 0;
    var count: u32 = 0;
    while (quickdraw.first(bytes[at..])) |drawing| {
        at += drawing.size;
        count += 1;
    }
    return count;
}

fn hex_digest(bytes: []const u8) [64]u8 {
    var digest: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

/// An object that the list does not know yet has no size and no hash. `fetch` takes its whole file, and `record` adds it.
fn wanted(list: []const Entry, name: []const u8) Entry {
    for (list) |entry| if (std.mem.eql(u8, entry.name, name)) return entry;
    return .{ .name = name, .bytes = 0, .drawings = 0, .sha256 = "" };
}

/// Null when the bytes are those of the entry, or else what differs.
fn difference(entry: Entry, bytes: []const u8) ?[]const u8 {
    if (entry.sha256.len == 0) return null;
    if (bytes.len != entry.bytes) return "size";
    if (!std.mem.eql(u8, &hex_digest(bytes), entry.sha256)) return "SHA-256";
    return null;
}

const Span = struct {
    buffer: [32]u8 = undefined,
    len: usize = 0,
};

/// The request header for the bytes that the list recorded. The file of the source may have grown since.
fn span(entry: Entry) !?Span {
    if (entry.sha256.len == 0) return null;
    var result: Span = .{};
    result.len = (try std.fmt.bufPrint(&result.buffer, "bytes=0-{d}", .{entry.bytes - 1})).len;
    return result;
}

fn address(arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena, source);
    for (name) |character| {
        if (character == ' ') try text.appendSlice(arena, "%20") else try text.append(arena, character);
    }
    try text.appendSlice(arena, ".bin");
    return text.items;
}

/// Downloads the files of the network's labels that `folder` does not hold yet, and refuses bytes that differ from the list.
pub fn fetch(init: std.process.Init, folder: []const u8) !void {
    try std.Io.Dir.cwd().createDirPath(init.io, folder);
    const directory = try std.Io.Dir.cwd().openDir(init.io, folder, .{});
    var client: std.http.Client = .{ .allocator = init.gpa, .io = init.io };
    defer client.deinit();
    var fetched: usize = 0;
    for (labels ++ [_][]const u8{figures.people_file}) |label| {
        // The files of the digits, the letters and the words come from another source.
        if (characters.made(label)) continue;
        fetched += 1;
        const entry = wanted(entries, label);
        var memory: std.heap.ArenaAllocator = .init(init.gpa);
        defer memory.deinit();
        const arena = memory.allocator();
        const name = try std.fmt.allocPrint(arena, "{s}.bin", .{entry.name});
        if (directory.readFileAlloc(init.io, name, arena, .limited(file_limit))) |bytes| {
            if (difference(entry, bytes) == null) continue;
        } else |_| {}
        const url = try address(arena, entry.name);
        const range = try span(entry);
        var body: std.Io.Writer.Allocating = .init(arena);
        const result = client.fetch(.{
            .location = .{ .url = url },
            .headers = .{ .accept_encoding = .omit },
            .extra_headers = if (range) |*value| &.{.{ .name = "Range", .value = value.buffer[0..value.len] }} else &.{},
            .response_writer = &body.writer,
        }) catch |err| {
            std.debug.print("{s}: {s}. Check the network and run fetch again\n", .{ url, @errorName(err) });
            return err;
        };
        if (result.status != .partial_content and result.status != .ok) {
            std.debug.print("{s}: status {d}. Run fetch again later\n", .{ url, @backingInt(result.status) });
            return error.DownloadRefused;
        }
        const bytes = body.written();
        if (difference(entry, bytes)) |what| {
            std.debug.print("{s}: the {s} differs from src/drawings.zon. The source changed, so train on new files and record them\n", .{ url, what });
            return error.WrongDownload;
        }
        try directory.writeFile(init.io, .{ .sub_path = name, .data = bytes });
        const note = if (entry.sha256.len == 0) ", which src/drawings.zon does not list. Run record after fetch" else "";
        std.debug.print("{d} {s}{s}\n", .{ fetched, name, note });
    }
    std.debug.print("{s}: {d} files of Quick, Draw! are complete. The characters command makes the other {d}\n", .{ folder, fetched, labels.len + 1 - fetched });
}

/// Writes the list of the files that `folder` holds for the labels of the network.
pub fn record(init: std.process.Init, folder: []const u8, out: []const u8) !void {
    const directory = std.Io.Dir.cwd().openDir(init.io, folder, .{}) catch |err| {
        std.debug.print("{s}: {s}. Run fetch with this folder first\n", .{ folder, @errorName(err) });
        return err;
    };
    var list: [recorded.len]Entry = undefined;
    const arena = init.arena.allocator();
    for (recorded, &list) |label, *entry| {
        const name = try std.fmt.allocPrint(arena, "{s}.bin", .{label});
        const bytes = directory.readFileAlloc(init.io, name, init.gpa, .limited(file_limit)) catch |err| {
            std.debug.print("{s}/{s}: {s}. Run fetch with this folder first\n", .{ folder, name, @errorName(err) });
            return err;
        };
        defer init.gpa.free(bytes);
        entry.* = .{ .name = label, .bytes = bytes.len, .drawings = count_drawings(bytes), .sha256 = try arena.dupe(u8, &hex_digest(bytes)) };
    }
    var text: std.Io.Writer.Allocating = .init(arena);
    try std.zon.stringify.serialize(@as([]const Entry, &list), .{}, &text.writer);
    try text.writer.writeByte('\n');
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = out, .data = text.written() });
}

test "the list has each file of the training: one of each name, the written circles, the drawn people and the crossed circles" {
    try std.testing.expectEqual(recorded.len, entries.len);
    for (recorded[0..entries.len], entries) |name, entry| {
        try std.testing.expectEqualStrings(name, entry.name);
        try std.testing.expect(entry.drawings != 0);
    }
    try std.testing.expectEqualStrings("circle written", recorded[labels.len]);
    try std.testing.expectEqualStrings("yoga", recorded[labels.len + 1]);
    try std.testing.expectEqualStrings("wheel crossed", recorded[labels.len + 2]);
}

test "an address keeps the name and escapes its spaces" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    try std.testing.expectEqualStrings(source ++ "ice%20cream.bin", try address(memory.allocator(), "ice cream"));
}

test "bytes that differ from the list are refused" {
    const good = "abc";
    const entry: Entry = .{ .name = "x", .bytes = 3, .drawings = 0, .sha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" };
    try std.testing.expectEqual(null, difference(entry, good));
    try std.testing.expectEqualStrings("SHA-256", difference(entry, "abd").?);
    try std.testing.expectEqualStrings("size", difference(entry, "ab").?);
}

test "an object without an entry in the list gets its whole file, whatever it holds" {
    const known: []const Entry = &.{.{ .name = "cat", .bytes = 3, .drawings = 0, .sha256 = "ab" }};
    try std.testing.expectEqual(3, wanted(known, "cat").bytes);
    const new = wanted(known, "dog");
    try std.testing.expectEqualStrings("dog", new.name);
    try std.testing.expectEqual(null, try span(new));
    try std.testing.expectEqual(null, difference(new, "any bytes"));
    const listed = (try span(known[0])).?;
    try std.testing.expectEqualStrings("bytes=0-2", listed.buffer[0..listed.len]);
}
