const std = @import("std");
const typing = @import("typing.zig");

pub const count = blk: {
    @setEvalBranchQuota(10000);
    break :blk std.mem.count(u8, typing.syllables, "\n");
};
pub fn syllable(index: usize) ?[]const u8 {
    var words = std.mem.tokenizeScalar(u8, typing.syllables, '\n');
    var i: usize = 0;
    while (words.next()) |word| : (i += 1) if (i == index) return word;
    return null;
}
pub fn digit(ch: u8) u8 {
    return if (ch >= 'a' and ch <= 'z') "22233344455566677778889999"[ch - 'a'] else 0;
}

/// Returns an owned, validated replacement of the first unresolved digit run.
/// Already chosen syllables and the remaining digits survive. No host text is
/// inspected. Reject stale/nonmatching choices before clearing any composition.
pub fn refine(a: std.mem.Allocator, input: []const u8, index: usize) ![]u8 {
    const selected = syllable(index) orelse return error.InvalidArgument;
    if (input.len == 0 or input.len > 128) return error.InvalidArgument;
    var start: usize = 0;
    while (start < input.len and (std.ascii.isLower(input[start]) or input[start] == '\'')) : (start += 1) {}
    var end = start;
    while (end < input.len and input[end] >= '2' and input[end] <= '9') : (end += 1) {}
    if (end - start < selected.len) return error.InvalidArgument;
    for (selected, 0..) |ch, i| if (digit(ch) != input[start + i]) return error.InvalidArgument;
    for (input[end..]) |ch| if ((ch < '2' or ch > '9') and ch != '\'') return error.InvalidArgument;
    const rest = input[start + selected.len ..];
    return std.mem.concat(a, u8, &.{ input[0..start], selected, if (rest.len > 0 and rest[0] != '\'') "'" else "", rest });
}

test "nine-key disambiguation preserves unresolved suffix and rejects stale choices" {
    const t = std.testing;
    var ni: usize = 0;
    while (ni < count) : (ni += 1) if (std.mem.eql(u8, syllable(ni).?, "ni")) break;
    const selected = try refine(t.allocator, "64426", ni);
    defer t.allocator.free(selected);
    try t.expectEqualStrings("ni'426", selected);
    try t.expectError(error.InvalidArgument, refine(t.allocator, "946", ni));
    try t.expectError(error.InvalidArgument, refine(t.allocator, "", ni));
    try t.expectError(error.InvalidArgument, refine(t.allocator, "64", count));
}
