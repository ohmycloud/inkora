const std = @import("std");
const Context = @import("inkora").engine.Context;

pub const max_frame_size = 1024 * 1024;
pub const max_candidates = 100;

/// Borrows the context/commit while encoding. The caller owns the returned bytes.
pub fn encode(allocator: std.mem.Allocator, context: *const Context, commit: []const u8, handled: bool, ascii: bool) ![]u8 {
    if (context.candidates.len > max_candidates or context.page > std.math.maxInt(u32) or context.highlighted > std.math.maxInt(u32)) return error.InvalidFrame;
    var size: usize = 32;
    try countString(&size, context.preedit);
    try countString(&size, commit);
    for (context.candidates) |candidate| {
        try countString(&size, candidate.text);
        try countString(&size, candidate.comment);
    }
    const bytes = try allocator.alloc(u8, size);
    errdefer allocator.free(bytes);
    var writer: std.Io.Writer = .fixed(bytes);
    for ([_]u32{ 0x314b4e49, 1, @intFromBool(handled), @intFromBool(ascii), @intCast(context.page), @intFromBool(context.is_last_page), @intCast(context.highlighted), @intCast(context.candidates.len) }) |value| try writer.writeInt(u32, value, .little);
    try writeString(&writer, context.preedit);
    try writeString(&writer, commit);
    for (context.candidates) |candidate| {
        try writeString(&writer, candidate.text);
        try writeString(&writer, candidate.comment);
    }
    std.debug.assert(writer.end == bytes.len);
    return bytes;
}

fn countString(size: *usize, text: []const u8) !void {
    if (!std.unicode.utf8ValidateSlice(text) or text.len > max_frame_size - 4 or size.* > max_frame_size - 4 - text.len) return error.InvalidFrame;
    size.* += 4 + text.len;
}

fn writeString(writer: *std.Io.Writer, text: []const u8) !void {
    try writer.writeInt(u32, @intCast(text.len), .little);
    try writer.writeAll(text);
}

test "mobile wire rejects malformed foreign strings before allocation" {
    var context: Context = .{ .allocator = std.testing.allocator, .preedit = "\xed\xa0\x80", .cursor = 0, .selection_start = 0, .selection_end = 0, .candidates = &.{}, .page = 0, .page_size = 5, .is_last_page = true, .highlighted = 0 };
    try std.testing.expectError(error.InvalidFrame, encode(std.testing.allocator, &context, "", true, false));
    context.preedit = "ni hao";
    const bytes = try encode(std.testing.allocator, &context, "你好😀", true, false);
    defer std.testing.allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, "INK1", bytes[0..4]);
    try std.testing.expectEqual(@as(u32, 1), std.mem.readInt(u32, bytes[4..8], .little));
    try std.testing.expectEqual(@as(usize, 32 + 4 + 6 + 4 + "你好😀".len), bytes.len);
}
