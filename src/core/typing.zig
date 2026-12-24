const std = @import("std");

pub const English = struct { words: bool = true, completion: bool = true, mixed: bool = true };
pub const Typos = struct {
    transposition: bool = false,
    neighbor: bool = false,
    missing: bool = false,
    extra: bool = false,
    pub fn enabled(self: Typos) bool {
        return self.transposition or self.neighbor or self.missing or self.extra;
    }
};
pub const AppMode = struct { identifier: []const u8, ascii: bool = false };
pub const AppModes = [8]?AppMode;
pub const no_apps: AppModes = @splat(null);

pub fn validateApps(apps: AppModes) !void {
    for (apps, 0..) |maybe, i| if (maybe) |rule| {
        if (rule.identifier.len == 0 or rule.identifier.len > 192 or std.mem.indexOfScalar(u8, rule.identifier, '.') == null) return error.InvalidApplicationIdentifier;
        for (rule.identifier) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '.' and ch != '-' and ch != '_') return error.InvalidApplicationIdentifier;
        for (apps[0..i]) |other| if (other) |r| if (std.mem.eql(u8, r.identifier, rule.identifier)) return error.DuplicateApplicationRule;
    };
}

pub fn asciiFor(apps: AppModes, identifier: []const u8) ?bool {
    for (apps) |maybe| if (maybe) |rule| if (std.mem.eql(u8, rule.identifier, identifier)) return rule.ascii;
    return null;
}

// Derived solely from Inkora's Apache-2.0 bootstrap dictionary's public codes.
pub const syllables = @embedFile("../data/typing_syllables.txt");
// Additional public pinyin codes observed in the pinned Ice dictionaries.
// They participate in validity checks only; mobile keeps bootstrap's 415 codes.
const valid_codes = syllables ++ "biang\ncei\nhng\nlve\nnia\nnun\nnve\nrua\n";

/// Complete-syllable segmentation, with a strict bound. Valid spelling is never
/// added as an alternative, including valid multi-syllable concatenations.
pub fn valid(text: []const u8) bool {
    if (text.len == 0 or text.len > 128) return false;
    var reachable: [129]bool = @splat(false);
    reachable[0] = true;
    for (0..text.len) |i| if (reachable[i]) {
        var words = std.mem.tokenizeScalar(u8, valid_codes, '\n');
        while (words.next()) |word| if (std.mem.startsWith(u8, text[i..], word)) {
            reachable[i + word.len] = true;
        };
    };
    return reachable[text.len];
}

// QWERTY adjacency, bounded to the eight nearest physical keys.
fn neighbors(ch: u8) []const u8 {
    return switch (ch) {
        'q' => "wa",
        'w' => "qeas",
        'e' => "wrsd",
        'r' => "etdf",
        't' => "ryfg",
        'y' => "tugh",
        'u' => "yihj",
        'i' => "uojk",
        'o' => "ipkl",
        'p' => "ol",
        'a' => "qwsz",
        's' => "awedxz",
        'd' => "serfcx",
        'f' => "drtgvc",
        'g' => "ftyhbv",
        'h' => "gyujnb",
        'j' => "huikmn",
        'k' => "jiolm",
        'l' => "kop",
        'z' => "asx",
        'x' => "zsdc",
        'c' => "xdfv",
        'v' => "cfgb",
        'b' => "vghn",
        'n' => "bhjm",
        'm' => "njk",
        else => "",
    };
}

/// Startup-only Rime spelling algebra. Exact, anchored one-edit alternatives;
/// no recursive search, key rewriting, network or private candidate metadata.
/// Caller owns the fragment. Rime's public `fuzz` operation penalizes alternatives.
pub fn patch(allocator: std.mem.Allocator, settings: Typos) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    if (!settings.enabled()) return out.toOwnedSlice();
    try out.writer.writeAll("  speller/algebra/+:\n");
    var words = std.mem.tokenizeScalar(u8, syllables, '\n');
    while (words.next()) |word| {
        if (word.len < 3 or word.len > 6) continue;
        var seen: std.StringHashMap(void) = .init(allocator);
        defer {
            var keys = seen.keyIterator();
            while (keys.next()) |key| allocator.free(key.*);
            seen.deinit();
        }
        for (0..word.len) |i| {
            var buffer: [8]u8 = undefined;
            if (settings.transposition and i + 1 < word.len) {
                @memcpy(buffer[0..word.len], word);
                std.mem.swap(u8, &buffer[i], &buffer[i + 1]);
                try append(allocator, &out.writer, &seen, word, buffer[0..word.len]);
            }
            if (settings.neighbor) for (neighbors(word[i])) |ch| {
                @memcpy(buffer[0..word.len], word);
                buffer[i] = ch;
                try append(allocator, &out.writer, &seen, word, buffer[0..word.len]);
            };
            if (settings.missing) {
                @memcpy(buffer[0..i], word[0..i]);
                @memcpy(buffer[i .. word.len - 1], word[i + 1 ..]);
                try append(allocator, &out.writer, &seen, word, buffer[0 .. word.len - 1]);
            }
            if (settings.extra) {
                for (neighbors(word[i])) |ch| {
                    @memcpy(buffer[0..i], word[0..i]);
                    buffer[i] = ch;
                    @memcpy(buffer[i + 1 .. word.len + 1], word[i..]);
                    try append(allocator, &out.writer, &seen, word, buffer[0 .. word.len + 1]);
                }
                @memcpy(buffer[0..word.len], word);
                buffer[word.len] = word[word.len - 1];
                try append(allocator, &out.writer, &seen, word, buffer[0 .. word.len + 1]);
            }
        }
    }
    // Canonical spelling is a visible hint; the candidate's commit stays intact.
    try out.writer.writeAll("  translator/spelling_hints: 8\n  translator/always_show_comments: true\n");
    return out.toOwnedSlice();
}

fn append(a: std.mem.Allocator, writer: *std.Io.Writer, seen: *std.StringHashMap(void), word: []const u8, alternative: []const u8) !void {
    if (valid(alternative) or seen.contains(alternative)) return;
    const owned = try a.dupe(u8, alternative);
    seen.put(owned, {}) catch |err| {
        a.free(owned);
        return err;
    };
    try writer.print("    - 'fuzz/^{s}$/{s}/'\n", .{ word, alternative });
}

test "typos are opt-in and never derive complete valid spellings; app rules stay explicit" {
    const t = std.testing;
    try t.expect(valid("shang"));
    try t.expect(valid("nihao"));
    try t.expect(valid("sahng")); // sa + the rare valid hng syllable
    try t.expect(valid("nve"));
    try t.expect(!valid("shagn"));
    const off = try patch(t.allocator, .{});
    defer t.allocator.free(off);
    try t.expectEqualStrings("", off);
    const on = try patch(t.allocator, .{ .transposition = true, .neighbor = true, .missing = true, .extra = true });
    defer t.allocator.free(on);
    for ([_][]const u8{ "fuzz/^shang$/shagn/", "fuzz/^shang$/shabg/", "fuzz/^shang$/shng/", "fuzz/^shang$/sjhang/" }) |rule| try t.expect(std.mem.indexOf(u8, on, rule) != null);
    try t.expect(std.mem.indexOf(u8, on, "/shang/'") == null);
    var apps = no_apps;
    apps[0] = .{ .identifier = "com.example.editor", .ascii = true };
    try validateApps(apps);
    try t.expectEqual(@as(?bool, true), asciiFor(apps, "com.example.editor"));
    try t.expect(asciiFor(apps, "com.other.editor") == null);
    apps[1] = apps[0];
    try t.expectError(error.DuplicateApplicationRule, validateApps(apps));
}
