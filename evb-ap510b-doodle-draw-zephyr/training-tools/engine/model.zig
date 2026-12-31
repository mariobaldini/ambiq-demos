const std = @import("std");
const network = @import("network.zig");
const picture = @import("picture.zig");

/// The names are those of the drawing files, and the place of a name is its class. The digits, the letters, "writing" (any
/// written word) and the two words "ambiq" and "ces" come from EMNIST and from characters written with a pen, all others
/// from Quick, Draw!. The list holds things that people draw often and no two that look alike, so each is guessed well.
/// The letter o and a zero without a line through it are a "circle", and "number 0" is the zero with that line. Each name
/// but "writing" has a picture.
pub const labels = [_][]const u8{
    "airplane",   "ambiq",      "apple",      "axe",         "backpack",     "banana",     "basketball",    "bat",        "bathtub",     "bed",
    "bee",        "bicycle",    "bird",       "book",        "bread",        "bridge",     "broom",         "bucket",     "bus",         "butterfly",
    "cactus",     "cake",       "camera",     "campfire",    "candle",       "car",        "carrot",        "castle",     "cat",         "cell phone",
    "ces",        "chair",      "church",     "circle",      "clock",        "cloud",      "cookie",        "couch",      "cow",         "crab",
    "crown",      "cup",        "diamond",    "dog",         "donut",        "door",       "drums",         "duck",       "ear",         "elephant",
    "envelope",   "eye",        "eyeglasses", "fish",        "flashlight",   "flower",     "flying saucer", "foot",       "fork",        "frog",
    "giraffe",    "grapes",     "guitar",     "hamburger",   "hammer",       "hand",       "hat",           "headphones", "heart",       "helicopter",
    "horse",      "hot dog",    "hourglass",  "house",       "ice cream",    "key",        "knife",         "ladder",     "laptop",      "leaf",
    "letter a",   "letter b",   "letter c",   "letter d",    "letter e",     "letter f",   "letter g",      "letter h",   "letter i",    "letter j",
    "letter k",   "letter l",   "letter m",   "letter n",    "letter p",     "letter q",   "letter r",      "letter s",   "letter t",    "letter u",
    "letter v",   "letter w",   "letter x",   "letter y",    "letter z",     "light bulb", "lightning",     "lion",       "lollipop",    "microphone",
    "monkey",     "moon",       "mountain",   "mouse",       "mouth",        "mushroom",   "nose",          "number 0",   "number 1",    "number 2",
    "number 3",   "number 4",   "number 5",   "number 6",    "number 7",     "number 8",   "number 9",      "octopus",    "owl",         "palm tree",
    "pants",      "paper clip", "parachute",  "pear",        "pencil",       "penguin",    "piano",         "pig",        "pineapple",   "pizza",
    "rabbit",     "rain",       "rainbow",    "sailboat",    "saw",          "scissors",   "sea turtle",    "shark",      "sheep",       "shoe",
    "skateboard", "skull",      "skyscraper", "smiley face", "snail",        "snake",      "snowflake",     "snowman",    "soccer ball", "sock",
    "spider",     "spoon",      "square",     "star",        "stick figure", "stop sign",  "strawberry",    "sun",        "sword",       "t-shirt",
    "table",      "teapot",     "teddy-bear", "television",  "tent",         "toilet",     "tooth",         "toothbrush", "tornado",     "traffic light",
    "train",      "tree",       "triangle",   "truck",       "trumpet",      "umbrella",   "watermelon",    "whale",      "wheel",       "wine glass",
    "writing",
};

/// The labels as the screen shows them: in small letters and without an article.
pub const names = table: {
    @setEvalBranchQuota(20_000);
    var list: [labels.len][]const u8 = undefined;
    for (&list, labels) |*name, label| {
        const shown = if (std.mem.startsWith(u8, label, "The ")) label[4..] else label;
        var small: [shown.len]u8 = undefined;
        for (&small, shown) |*to, from| to.* = std.ascii.toLower(from);
        const fixed = small;
        name.* = &fixed;
    }
    break :table list;
};

/// The drawing area of the board in pixels. A stored drawing gives its points on it, and a picture that covers the drawing is
/// trained at this size.
pub const area = .{ .width = 392, .height = 242 };

pub const spec: network.Spec = .{
    .side = picture.side,
    .layers = &(network.conv(16) ++ network.down(48) ++ network.blocks(48, 2) ++ network.down(96) ++ network.blocks(96, 2) ++
        network.down(192) ++ network.blocks(192, 3) ++ network.down(256) ++ [_]network.Layer{ .mean, .{ .dense = labels.len } }),
};

pub const Net = network.Network(spec);

test "the screen names each of the 191 things: 153 objects, the digits, 25 letters and three kinds of words" {
    try std.testing.expectEqual(191, names.len);
    try std.testing.expectEqualStrings("airplane", names[0]);
    try std.testing.expectEqualStrings("writing", names[190]);
    var characters: usize = 0;
    for (labels, names) |label, name| {
        if (std.mem.eql(u8, label, "t-shirt")) try std.testing.expectEqualStrings("t-shirt", name);
        characters += @intFromBool(std.mem.startsWith(u8, label, "letter ") or std.mem.startsWith(u8, label, "number "));
        for (name) |character| try std.testing.expect(!std.ascii.isUpper(character));
    }
    try std.testing.expectEqual(35, characters);
}

test "the letter o has no name of its own, because it is the picture of a circle" {
    var circles: usize = 0;
    for (labels) |label| {
        try std.testing.expect(!std.mem.eql(u8, label, "letter o"));
        circles += @intFromBool(std.mem.eql(u8, label, "circle"));
    }
    try std.testing.expectEqual(1, circles);
}

test "an object has no look-alike with a name of its own" {
    for ([_][]const u8{ "mug", "coffee cup", "birthday cake", "van", "pickup truck", "school bus", "violin", "hexagon", "hurricane", "floor lamp", "animal migration" }) |gone| {
        for (labels) |label| try std.testing.expect(!std.mem.eql(u8, label, gone));
    }
}

test "the labels stand in the order of the alphabet, whatever their case" {
    for (labels[0 .. labels.len - 1], labels[1..]) |earlier, later| try std.testing.expect(std.ascii.lessThanIgnoreCase(earlier, later));
}
