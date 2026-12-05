const std = @import("std");

pub const Rect = struct { x: f64, y: f64, width: f64, height: f64 };

/// Top-left screen coordinates. Prefer below the caret, then above; clamp to
/// the chosen display's visible bounds, including negative monitor origins.
pub fn place(caret: Rect, desired: Rect, screen: Rect) Rect {
    const width = @min(@max(1, desired.width), screen.width);
    const height = @min(@max(1, desired.height), screen.height);
    const below = caret.y + caret.height + 6;
    const y = if (below + height <= screen.y + screen.height) below else caret.y - height - 6;
    return .{
        .x = std.math.clamp(caret.x, screen.x, screen.x + screen.width - width),
        .y = std.math.clamp(y, screen.y, screen.y + screen.height - height),
        .width = width,
        .height = height,
    };
}

pub fn screenIndex(caret: Rect, screens: []const Rect) ?usize {
    if (screens.len == 0) return null;
    const x = caret.x + caret.width / 2;
    const y = caret.y + caret.height / 2;
    var best: usize = 0;
    var distance = std.math.inf(f64);
    for (screens, 0..) |screen, index| {
        const dx = x - std.math.clamp(x, screen.x, screen.x + screen.width);
        const dy = y - std.math.clamp(y, screen.y, screen.y + screen.height);
        const next = dx * dx + dy * dy;
        if (next < distance) {
            best = index;
            distance = next;
        }
    }
    return best;
}

test "placement flips above and respects a negative-origin display" {
    const rect = place(.{ .x = -30, .y = 880, .width = 2, .height = 20 }, .{ .x = 0, .y = 0, .width = 300, .height = 180 }, .{ .x = -1440, .y = 0, .width = 1440, .height = 900 });
    try std.testing.expectEqual(@as(f64, -300), rect.x);
    try std.testing.expectEqual(@as(f64, 694), rect.y);
}

test "oversized panels fit and display gaps select the nearest screen" {
    const screens = [_]Rect{ .{ .x = 0, .y = 0, .width = 800, .height = 600 }, .{ .x = -1200, .y = -200, .width = 1000, .height = 900 } };
    try std.testing.expectEqual(@as(?usize, 1), screenIndex(.{ .x = -220, .y = 10, .width = 1, .height = 1 }, &screens));
    const rect = place(.{ .x = 900, .y = -40, .width = 1, .height = 20 }, .{ .x = 0, .y = 0, .width = 2000, .height = 1000 }, screens[0]);
    try std.testing.expectEqual(@as(f64, 800), rect.width);
    try std.testing.expectEqual(@as(f64, 600), rect.height);
    try std.testing.expectEqual(@as(f64, 0), rect.x);
    try std.testing.expectEqual(@as(f64, 0), rect.y);
    try std.testing.expectEqual(@as(?usize, null), screenIndex(rect, &.{}));
}
