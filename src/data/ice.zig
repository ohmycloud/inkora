const std = @import("std");

pub const revision = "927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6";
pub const profile_version: u32 = 4;
pub const cache_path = ".zig-cache/inkora-ice-927e1cf1d3eeb9b-v4";
pub const files = @import("ice_manifest.zig").files;
pub const required_modules: []const [:0]const u8 = &.{"lua"};
pub const provenance = "Inkora local development data v4\nhttps://github.com/iDvel/rime-ice\n" ++ revision ++ "\nOriginal files unchanged; separate OpenCC, Lua math and Unicode scalar adapters.\nIncluded in the local developer application by explicit user request. Redistribution review remains Pending. See docs/dictionaries.md.\n";
const legacy_provenance = "Inkora local development data v3\nhttps://github.com/iDvel/rime-ice\n" ++ revision ++ "\nOriginal files unchanged; separate OpenCC, Lua math and Unicode scalar adapters.\nNot included in the default application bundle. See docs/phase4-data.md.\n";
pub const custom_default = "# Inkora development profile; upstream files remain unchanged.\npatch:\n  schema_list:\n    - schema: rime_ice\n    - schema: double_pinyin_flypy\n";
pub const custom_double = "# Add private double-pinyin phrases in the Inkora user directory.\n";
const schema_compat = "# Inkora compatibility; original schema remains unchanged.\npatch:\n  emoji/opencc_config: inkora_emoji.json\n  engine/translators/@9: lua_translator@*inkora_unicode\n  engine/translators/@11: lua_translator@*inkora_calc\n";
const emoji_compat =
    \\{
    \\  "name": "Inkora Emoji compatibility",
    \\  "segmentation": {"type": "mmseg", "dict": {"type": "text", "file": "emoji.txt"}},
    \\  "conversion_chain": [{"dict": {
    \\    "type": "group", "match_policy": "short_circuit",
    \\    "dicts": [{"type": "text", "file": "emoji.txt"}, {"type": "text", "file": "others.txt"}]
    \\  }}]
    \\}
    \\
;
pub const generated = [_]struct { path: []const u8, data: []const u8 }{
    .{ .path = "INKORA_DATA", .data = provenance },
    .{ .path = "default.custom.yaml", .data = custom_default },
    .{ .path = "custom_phrase_double.txt", .data = custom_double },
    .{ .path = "rime_ice.custom.yaml", .data = schema_compat },
    .{ .path = "double_pinyin_flypy.custom.yaml", .data = schema_compat },
    .{ .path = "opencc/inkora_emoji.json", .data = emoji_compat },
    .{ .path = "lua/inkora_calc.lua", .data = @embedFile("ice/inkora_calc.lua") },
    .{ .path = "lua/inkora_unicode.lua", .data = @embedFile("ice/inkora_unicode.lua") },
};

/// Reads one bounded file at a time; all temporary buffers belong to allocator.
/// A partial or modified cache is never accepted as the pinned data profile.
pub fn verify(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) !void {
    var iterable = try dir.openDir(io, ".", .{ .iterate = true });
    defer iterable.close(io);
    var walk = try iterable.walk(allocator);
    defer walk.deinit();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .directory and entry.kind != .file) return error.IceDataMismatch;
        if (!knownPath(entry.path, entry.kind == .directory)) return error.IceDataMismatch;
    }
    for (files) |file| {
        const bytes = try dir.readFileAlloc(io, file.path, allocator, .limited(64 * 1024 * 1024));
        defer allocator.free(bytes);
        try verifyBytes(file.sha256, bytes);
    }
    for (generated) |file| {
        const bytes = try dir.readFileAlloc(io, file.path, allocator, .limited(4096));
        defer allocator.free(bytes);
        if (!std.mem.eql(u8, file.data, bytes) and !(std.mem.eql(u8, file.path, "INKORA_DATA") and std.mem.eql(u8, legacy_provenance, bytes))) return error.IceDataMismatch;
    }
}

fn knownPath(path: []const u8, directory: bool) bool {
    for (files) |file| if (matchesPath(file.path, path, directory)) return true;
    for (generated) |file| if (matchesPath(file.path, path, directory)) return true;
    return false;
}

fn matchesPath(expected: []const u8, path: []const u8, directory: bool) bool {
    return if (directory)
        expected.len > path.len and std.mem.startsWith(u8, expected, path) and expected[path.len] == '/'
    else
        std.mem.eql(u8, expected, path);
}

pub fn verifyBytes(expected: []const u8, bytes: []const u8) error{IceDataMismatch}!void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    if (!std.mem.eql(u8, expected, &hex)) return error.IceDataMismatch;
}
