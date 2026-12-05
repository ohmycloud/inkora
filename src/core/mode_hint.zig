const std = @import("std");

pub const Mode = enum {
    chinese,
    english,

    pub fn fromAscii(ascii: bool) Mode {
        return if (ascii) .english else .chinese;
    }
    pub fn label(self: Mode) []const u8 {
        return if (self == .chinese) "中文" else "English";
    }
};

/// Pure per-client presentation state. The engine remains responsible for
/// switching modes; timestamps are supplied by the host's monotonic clock.
pub const Hint = struct {
    pub const duration_ns = 800 * std.time.ns_per_ms;
    pub const Side = enum { left, right };
    mode: Mode = .chinese,
    visible: bool = false,
    held: u2 = 0,
    expires_at: ?i96 = null,

    pub fn press(self: *Hint, side: Side, mode: Mode) void {
        self.held |= bit(side);
        self.mode = mode;
        self.visible = true;
        self.expires_at = null;
    }
    pub fn release(self: *Hint, side: Side, mode: Mode, now: i96) void {
        if (self.held & bit(side) == 0) return;
        self.held &= ~bit(side);
        self.mode = mode;
        self.expires_at = if (self.held == 0) now + duration_ns else null;
    }
    pub fn cancel(self: *Hint) void {
        self.visible = false;
        self.held = 0;
        self.expires_at = null;
    }
    pub fn expire(self: *Hint, now: i96) bool {
        const deadline = self.expires_at orelse return false;
        if (now < deadline) return false;
        self.cancel();
        return true;
    }
    pub fn remaining(self: *const Hint, now: i96) ?u64 {
        const deadline = self.expires_at orelse return null;
        return @intCast(@max(0, deadline - now));
    }
    fn bit(side: Side) u2 {
        return if (side == .left) 1 else 2;
    }
};

test "mode hint follows engine state, both Shift keys and renewed deadlines" {
    var hint: Hint = .{};
    hint.release(.left, .english, 0);
    try std.testing.expect(!hint.visible);
    hint.press(.left, .chinese);
    hint.press(.right, .chinese);
    hint.release(.left, .english, 100);
    try std.testing.expect(hint.visible and hint.mode == .english and hint.expires_at == null);
    hint.release(.right, .english, 200);
    try std.testing.expect(!hint.expire(200 + Hint.duration_ns - 1));
    hint.press(.left, .english);
    try std.testing.expect(hint.remaining(200 + Hint.duration_ns) == null);
    hint.release(.left, .chinese, 300);
    try std.testing.expect(!hint.expire(200 + Hint.duration_ns));
    try std.testing.expect(hint.expire(300 + Hint.duration_ns));
    try std.testing.expect(!hint.visible and hint.held == 0 and hint.expires_at == null);
    hint.press(.left, .english);
    hint.cancel(); // Typing, shortcuts, secure fields and focus changes dismiss it.
    hint.release(.left, .chinese, 400);
    try std.testing.expect(!hint.visible);
}
