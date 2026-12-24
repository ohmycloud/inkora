const std = @import("std");
const candidate = @import("candidate.zig");
pub const version = "inkora-starter-1";
pub const license = "MIT";
pub const data = @embedFile("../data/gloss.tsv");
pub const sha256 = "85e62d1d85c41b5d99e997d94d8eea79469e0a07f5798cbf843b4bcfc6025d0c";
comptime {
    @setEvalBranchQuota(100000);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), sha256)) @compileError("Gloss package differs from its reviewed catalog hash");
}

/// The embedded package is original Inkora material; no user files or downloads
/// are read in this path. Borrowed static UTF-8 definitions, exact word lookup.
pub fn lookup(text: []const u8) ?[]const u8 {
    if (text.len == 0 or text.len > 64) return null;
    var lines = std.mem.tokenizeScalar(u8, data, '\n');
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
        if (std.ascii.eqlIgnoreCase(line[0..tab], text)) return line[tab + 1 ..];
    }
    return null;
}

/// Own only replacement comments through the snapshot allocator. Candidate text,
/// order, page identity and engine selection indexes remain exactly unchanged.
pub fn decorate(context: *candidate.Context) std.mem.Allocator.Error!void {
    for (context.candidates) |*item| if (lookup(item.text)) |definition| {
        const next = try std.fmt.allocPrint(context.allocator, "{s}{s}{s}", .{ item.comment, if (item.comment.len == 0) "" else " · ", definition });
        context.allocator.free(item.comment);
        item.comment = next;
    };
}

test "gloss package is bounded valid UTF-8 with unique entries and case-preserving lookup" {
    const t = std.testing;
    try t.expect(std.unicode.utf8ValidateSlice(data));
    var keys: std.StringHashMap(void) = .init(t.allocator);
    defer keys.deinit();
    var lines = std.mem.tokenizeScalar(u8, data, '\n');
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return error.InvalidGlossPackage;
        try t.expect(tab > 0 and tab <= 64 and line.len - tab - 1 > 0 and line.len - tab - 1 <= 256);
        try t.expect(!keys.contains(line[0..tab]));
        try keys.put(line[0..tab], {});
    }
    try t.expectEqual(@as(usize, 50), keys.count());
    try t.expectEqualStrings("你好；用于打招呼", lookup("Hello").?);
    try t.expect(lookup("helloworld") == null);
}
