//! Pure Cocoa text/coordinate conversions; no platform calls or allocations.
const std = @import("std");
pub const Range = extern struct { location: usize, length: usize };
pub const not_found: usize = @intCast(std.math.maxInt(isize));
pub const replacement: Range = .{ .location = not_found, .length = not_found };

pub fn utf16Offset(utf8: []const u8, offset: usize) error{InvalidTextOffset}!usize {
    if (offset > utf8.len or !std.unicode.utf8ValidateSlice(utf8)) return error.InvalidTextOffset;
    var bytes: usize = 0;
    var units: usize = 0;
    while (bytes < offset) {
        const size = std.unicode.utf8ByteSequenceLength(utf8[bytes]) catch return error.InvalidTextOffset;
        if (bytes + size > offset) return error.InvalidTextOffset;
        units += if (size == 4) @as(usize, 2) else 1;
        bytes += size;
    }
    return units;
}

pub fn range(utf8: []const u8, start: usize, end: usize) error{InvalidTextOffset}!Range {
    if (end < start) return error.InvalidTextOffset;
    const location = try utf16Offset(utf8, start);
    return .{ .location = location, .length = try utf16Offset(utf8, end) - location };
}

test "Cocoa ranges count UTF-16 units, including non-BMP scalars" {
    try std.testing.expectEqual(@as(usize, 4), try utf16Offset("你a👋好", 8));
    try std.testing.expectEqual(Range{ .location = 1, .length = 3 }, try range("你a👋好", 3, 8));
    try std.testing.expectEqual(@as(usize, 0), try utf16Offset("", 0));
    try std.testing.expectEqual(@as(usize, 5), try utf16Offset("你a👋好", 11));
    try std.testing.expectEqual(@as(usize, 0x7fffffffffffffff), not_found);
}

test "split scalars, invalid UTF-8 and reversed ranges fail explicitly" {
    try std.testing.expectError(error.InvalidTextOffset, utf16Offset("你", 1));
    try std.testing.expectError(error.InvalidTextOffset, utf16Offset("👋", 3));
    try std.testing.expectError(error.InvalidTextOffset, utf16Offset("a", 2));
    try std.testing.expectError(error.InvalidTextOffset, utf16Offset("\xff", 0));
    try std.testing.expectError(error.InvalidTextOffset, range("abc", 2, 1));
}
