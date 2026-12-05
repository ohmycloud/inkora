const std = @import("std");
const data = @import("rime_palette_data.zig");

pub const Scheme = enum { inkora, aqua, azure, luna, ink, apathy, mojave_dark, solarized_light, solarized_dark };
pub const Color = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,

    pub fn rgba(value: u32) Color {
        return .{ .r = @as(f32, @floatFromInt(value >> 24)) / 255, .g = @as(f32, @floatFromInt((value >> 16) & 255)) / 255, .b = @as(f32, @floatFromInt((value >> 8) & 255)) / 255, .a = @as(f32, @floatFromInt(value & 255)) / 255 };
    }
};
pub const Palette = struct {
    background: Color,
    preedit: Color,
    text: Color,
    comment: Color,
    label: Color,
    selected_background: Color,
    selected_text: Color,
    selected_comment: Color,
    selected_label: Color,
    border: Color,
};
pub const Metadata = struct { label: []const u8, name: []const u8, dark: bool };

pub fn metadata(scheme: Scheme) Metadata {
    return switch (scheme) {
        .inkora => .{ .label = "持光", .name = "Inkora", .dark = false },
        .aqua => .{ .label = "碧水", .name = "Aqua", .dark = false },
        .azure => .{ .label = "青天", .name = "Azure", .dark = true },
        .luna => .{ .label = "明月", .name = "Luna", .dark = true },
        .ink => .{ .label = "墨池", .name = "Ink", .dark = false },
        .apathy => .{ .label = "冷漠", .name = "Apathy", .dark = false },
        .mojave_dark => .{ .label = "沙漠夜", .name = "Mojave Dark", .dark = true },
        .solarized_light => .{ .label = "晒经·日", .name = "Solarized Light", .dark = false },
        .solarized_dark => .{ .label = "晒经·月", .name = "Solarized Dark", .dark = true },
    };
}

/// Value-owned, allocation-free palette. Only Inkora follows appearance; Rime
/// presets have fixed colors, including meaningful transparent highlights.
pub fn resolve(scheme: Scheme, dark: bool) Palette {
    if (scheme == .inkora) {
        const muted = Color.rgba(if (dark) 0x9ca4afff else 0x7a8492ff);
        const accent = Color.rgba(if (dark) 0xd6e5ffff else 0x255ca6ff);
        return .{
            .background = Color.rgba(if (dark) 0x202329ff else 0xfcfcfdff),
            .preedit = muted,
            .text = Color.rgba(if (dark) 0xeceef2ff else 0x22262dff),
            .comment = muted,
            .label = muted,
            .selected_background = Color.rgba(if (dark) 0x293e59ff else 0xeaf2ffff),
            .selected_text = accent,
            .selected_comment = muted,
            .selected_label = accent,
            .border = Color.rgba(if (dark) 0xa9b4c62e else 0x65738a2e),
        };
    }
    const raw = data.rows[@backingInt(scheme) - 1];
    var palette: Palette = undefined;
    inline for (@typeInfo(Palette).@"struct".field_names) |name| @field(palette, name) = Color.rgba(@field(raw, name));
    return palette;
}

test "Rime palettes retain channel order, alpha and independent highlight roles" {
    const t = std.testing;
    const aqua = resolve(.aqua, false);
    try t.expectEqual(Color.rgba(0x0a3afaee), aqua.selected_background);
    try t.expectEqual(Color.rgba(0x9dacfcff), aqua.selected_comment);
    try t.expectEqual(@as(f32, 0), resolve(.azure, true).selected_background.a);
    try t.expectApproxEqAbs(@as(f32, 64.0 / 255.0), resolve(.luna, true).selected_background.a, 0.0001);
    try t.expectEqual(Color.rgba(0x005dcbff), resolve(.mojave_dark, true).selected_background);
    for (std.enums.values(Scheme)) |scheme| {
        const palette = resolve(scheme, false);
        inline for (@typeInfo(Palette).@"struct".field_names) |name| {
            const color = @field(palette, name);
            inline for (.{ "r", "g", "b", "a" }) |channel| try t.expect(@field(color, channel) >= 0 and @field(color, channel) <= 1);
        }
        if (scheme != .inkora) try t.expectEqual(palette, resolve(scheme, true));
    }
    try t.expect(!std.meta.eql(resolve(.inkora, false), resolve(.inkora, true)));
}
