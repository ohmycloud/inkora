//! Pure translation, checked against NSEvent.h, HIToolbox Events.h,
//! IOKit IOLLEvent.h and librime 1.18.0 rime/key_table.h.
const std = @import("std");

pub const Flags = struct {
    pub const caps: u64 = 1 << 16;
    pub const shift: u64 = 1 << 17;
    pub const control: u64 = 1 << 18;
    pub const option: u64 = 1 << 19;
    pub const command: u64 = 1 << 20;
};
pub const release_mask: c_int = 1 << 30;
pub const Kind = enum { down, up, flags };
pub const Event = struct { kind: Kind, code: u16, flags: u64, text: []const u8 = "" };
pub const Key = struct { code: c_int, modifiers: c_int };

/// Per-client physical Shift gesture, with no native objects or input text.
/// Defer the backend press until a standalone release: pinned Rime expires a
/// modifier tap after 500 ms. Chords retain their normal modifier masks and
/// never receive this pair. Rime still applies the schema's own Shift binding.
pub const ShiftGesture = struct {
    held: u2 = 0,
    pending: ?c_int = null,

    pub fn cancel(self: *ShiftGesture) void {
        self.* = .{};
    }

    pub fn observe(self: *ShiftGesture, event: Event) ?Key {
        if (event.kind != .flags or (event.code != 0x38 and event.code != 0x3c)) {
            self.pending = null;
            return null;
        }
        const translated = translate(event).?;
        const side: u2 = if (event.code == 0x38) 1 else 2;
        const standalone = event.flags & (Flags.control | Flags.option | Flags.command) == 0;
        if (translated.modifiers & release_mask == 0) {
            // Preserve an existing tap across duplicate notifications, but never
            // rearm a gesture cancelled by a chord or another held Shift.
            const duplicate = self.held == side and self.pending == translated.code and standalone;
            if (!duplicate) self.pending = if (self.held == 0 and standalone) translated.code else null;
            self.held |= side;
            return null;
        }
        const paired = self.held == side and self.pending == translated.code and standalone;
        self.held &= ~side;
        self.pending = null;
        return if (paired) .{ .code = translated.code, .modifiers = (translated.modifiers & ~release_mask) | 1 } else null;
    }
};

pub fn modifiers(flags: u64) c_int {
    var result: c_int = 0;
    if (flags & Flags.shift != 0) result |= 1;
    if (flags & Flags.caps != 0) result |= 2;
    if (flags & Flags.control != 0) result |= 4;
    if (flags & Flags.option != 0) result |= 8;
    if (flags & Flags.command != 0) result |= 1 << 26;
    return result;
}

pub fn translate(event: Event) ?Key {
    var mods = modifiers(event.flags);
    if (event.kind == .up) mods |= release_mask;
    if (event.kind == .flags) {
        const spec: struct { symbol: c_int, aggregate: u64, device: u64, pair: u64 } = switch (event.code) {
            0x38 => .{ .symbol = 0xffe1, .aggregate = Flags.shift, .device = 2, .pair = 6 },
            0x3c => .{ .symbol = 0xffe2, .aggregate = Flags.shift, .device = 4, .pair = 6 },
            0x3b => .{ .symbol = 0xffe3, .aggregate = Flags.control, .device = 1, .pair = 0x2001 },
            0x3e => .{ .symbol = 0xffe4, .aggregate = Flags.control, .device = 0x2000, .pair = 0x2001 },
            0x3a => .{ .symbol = 0xffe9, .aggregate = Flags.option, .device = 0x20, .pair = 0x60 },
            0x3d => .{ .symbol = 0xffea, .aggregate = Flags.option, .device = 0x40, .pair = 0x60 },
            0x37 => .{ .symbol = 0xffeb, .aggregate = Flags.command, .device = 8, .pair = 0x18 },
            0x36 => .{ .symbol = 0xffec, .aggregate = Flags.command, .device = 0x10, .pair = 0x18 },
            0x39 => .{ .symbol = 0xffe5, .aggregate = Flags.caps, .device = 0, .pair = 0 },
            else => return null,
        };
        // Device bits distinguish one released Shift while its partner is held.
        // Synthetic events with aggregate flags only retain a documented fallback.
        const pressed = if (event.flags & spec.pair != 0) event.flags & spec.device != 0 else event.flags & spec.aggregate != 0;
        if (!pressed) mods |= release_mask;
        return .{ .code = spec.symbol, .modifiers = mods };
    }
    const symbol: c_int = switch (event.code) {
        0x24, 0x4c => 0xff0d,
        0x30 => 0xff09,
        0x31 => 0x20,
        0x33 => 0xff08,
        0x35 => 0xff1b,
        0x73 => 0xff50,
        0x74 => 0xff55,
        0x75 => 0xffff,
        0x77 => 0xff57,
        0x79 => 0xff56,
        0x76 => 0xffc1, // F4 opens the configured Rime schema switcher.
        0x7b => 0xff51,
        0x7c => 0xff53,
        0x7d => 0xff54,
        0x7e => 0xff52,
        else => blk: {
            // Preserve native dead keys, multi-scalar input and non-ASCII layouts.
            if (event.text.len != 1 or event.text[0] < 0x20 or event.text[0] > 0x7e) return null;
            break :blk event.text[0];
        },
    };
    return .{ .code = symbol, .modifiers = mods };
}

test "special keys use X11 symbols, not macOS virtual key codes" {
    const pairs = [_][2]u16{ .{ 0x24, 0xff0d }, .{ 0x33, 0xff08 }, .{ 0x35, 0xff1b }, .{ 0x31, 0x20 }, .{ 0x74, 0xff55 }, .{ 0x79, 0xff56 }, .{ 0x7b, 0xff51 }, .{ 0x7c, 0xff53 }, .{ 0x7d, 0xff54 }, .{ 0x7e, 0xff52 }, .{ 0x75, 0xffff } };
    for (pairs) |pair| try std.testing.expectEqual(@as(c_int, pair[1]), translate(.{ .kind = .down, .code = pair[0], .flags = 0 }).?.code);
}

test "printable text and modifiers are translated without accepting partial Unicode" {
    const key = translate(.{ .kind = .down, .code = 0, .flags = Flags.control | Flags.shift, .text = "A" }).?;
    try std.testing.expectEqual(@as(c_int, 'A'), key.code);
    try std.testing.expectEqual(@as(c_int, 5), key.modifiers);
    try std.testing.expectEqual(@as(c_int, 8 | (1 << 26) | 2), modifiers(Flags.option | Flags.command | Flags.caps));
    try std.testing.expect(translate(.{ .kind = .down, .code = 0, .flags = 0, .text = "好" }) == null);
    try std.testing.expect(translate(.{ .kind = .down, .code = 0, .flags = 0, .text = "ab" }) == null);
    try std.testing.expectEqual(@as(c_int, '1'), translate(.{ .kind = .down, .code = 0x12, .flags = 0, .text = "1" }).?.code);
}

test "left and right Shift releases and key-up carry Rime release masks" {
    try std.testing.expectEqual(@as(c_int, 1), translate(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | 2 }).?.modifiers);
    try std.testing.expectEqual(release_mask | 1, translate(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | 4 }).?.modifiers);
    try std.testing.expectEqual(release_mask, translate(.{ .kind = .flags, .code = 0x3c, .flags = 0 }).?.modifiers);
    try std.testing.expectEqual(release_mask, translate(.{ .kind = .up, .code = 0, .flags = 0, .text = "a" }).?.modifiers);
}

test "F4 private-use native text reaches the Rime switcher as a function key" {
    const down = translate(.{ .kind = .down, .code = 0x76, .flags = 0, .text = "\u{f707}" });
    try std.testing.expect(down != null);
    try std.testing.expectEqual(@as(c_int, 0xffc1), down.?.code);
    try std.testing.expectEqual(@as(c_int, 0), down.?.modifiers);
    const up = translate(.{ .kind = .up, .code = 0x76, .flags = Flags.shift, .text = "\u{f707}" }).?;
    try std.testing.expectEqual(@as(c_int, 0xffc1), up.code);
    try std.testing.expectEqual(release_mask | 1, up.modifiers);
}

test "standalone Shift defers one balanced backend pair until either side releases" {
    for ([_]u16{ 0x38, 0x3c }) |code| {
        var gesture: ShiftGesture = .{};
        const device: u64 = if (code == 0x38) 2 else 4;
        try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = code, .flags = Flags.shift | device }) == null);
        // There is no clock/deadline: a held key retains the same gesture.
        const press = gesture.observe(.{ .kind = .flags, .code = code, .flags = 0 }).?;
        try std.testing.expectEqual(@as(c_int, if (code == 0x38) 0xffe1 else 0xffe2), press.code);
        try std.testing.expectEqual(@as(c_int, 1), press.modifiers);
        try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = code, .flags = 0 }) == null);
    }
}

test "duplicate Shift press notifications preserve a tap without rearming an interrupted chord" {
    for ([_]u16{ 0x38, 0x3c }) |code| {
        var gesture: ShiftGesture = .{};
        const device: u64 = if (code == 0x38) 2 else 4;
        const press: Event = .{ .kind = .flags, .code = code, .flags = Flags.shift | device };
        _ = gesture.observe(press);
        _ = gesture.observe(press);
        _ = gesture.observe(press);
        try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = code, .flags = 0 }) != null);
        try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = code, .flags = 0 }) == null);
        _ = gesture.observe(press);
        _ = gesture.observe(.{ .kind = .down, .code = 0, .flags = Flags.shift, .text = "A" });
        _ = gesture.observe(press);
        try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = code, .flags = 0 }) == null);
        _ = gesture.observe(press);
        gesture.cancel();
        try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = code, .flags = 0 }) == null);
    }
}

test "typing, other modifiers and interruption disarm standalone Shift" {
    const interruptions = [_]Event{
        .{ .kind = .down, .code = 0, .flags = Flags.shift, .text = "A" },
        .{ .kind = .down, .code = 0x7a, .flags = Flags.shift },
        .{ .kind = .flags, .code = 0x37, .flags = Flags.shift | Flags.command },
        .{ .kind = .flags, .code = 0x3b, .flags = Flags.shift | Flags.control },
        .{ .kind = .flags, .code = 0x3a, .flags = Flags.shift | Flags.option },
    };
    for (interruptions) |event| {
        var gesture: ShiftGesture = .{};
        _ = gesture.observe(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | 2 });
        try std.testing.expect(gesture.observe(event) == null);
        try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = 0x38, .flags = 0 }) == null);
    }
    var gesture: ShiftGesture = .{};
    _ = gesture.observe(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | 2 });
    gesture.cancel(); // Focus loss, protected input, UI action or palette hiding.
    try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = 0x38, .flags = 0 }) == null);
    _ = gesture.observe(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | Flags.control | 2 });
    try std.testing.expect(gesture.observe(.{ .kind = .flags, .code = 0x38, .flags = 0 }) == null);
}

test "overlapping Shift keys never toggle and clients retain independent gestures" {
    var first: ShiftGesture = .{};
    var second: ShiftGesture = .{};
    _ = first.observe(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | 2 });
    _ = first.observe(.{ .kind = .flags, .code = 0x3c, .flags = Flags.shift | 6 });
    try std.testing.expect(first.observe(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | 4 }) == null);
    _ = second.observe(.{ .kind = .flags, .code = 0x38, .flags = Flags.shift | 2 });
    try std.testing.expect(second.observe(.{ .kind = .flags, .code = 0x38, .flags = 0 }) != null);
    try std.testing.expect(first.observe(.{ .kind = .flags, .code = 0x3c, .flags = 0 }) == null);
    _ = first.observe(.{ .kind = .flags, .code = 0x3c, .flags = Flags.shift | 4 });
    try std.testing.expect(first.observe(.{ .kind = .flags, .code = 0x3c, .flags = 0 }) != null);
}
