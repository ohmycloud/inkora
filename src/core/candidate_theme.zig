const std = @import("std");
const data = @import("rime_palette_data.zig");

// Keep existing IDs in order: the Rime data table uses their stable positions.
pub const Scheme = enum { inkora, aqua, azure, luna, ink, apathy, mojave_dark, solarized_light, solarized_dark, blue_sail, sea_salt_rose, blue_sail_gradient, sea_salt_rose_gradient };
pub const Swatch = enum { first, second, third, fourth };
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
        .blue_sail => .{ .label = "蓝帆入港 · 清爽", .name = "Blue Sail", .dark = false },
        .sea_salt_rose => .{ .label = "海盐玫瑰 · 清爽", .name = "Sea Salt Rose", .dark = false },
        .blue_sail_gradient => .{ .label = "蓝帆入港 · 渐变", .name = "Blue Sail", .dark = false },
        .sea_salt_rose_gradient => .{ .label = "海盐玫瑰 · 渐变", .name = "Sea Salt Rose", .dark = false },
    };
}

/// Original light-only designs. All colors are value-owned; callers borrow no
/// platform resources. Gradients decorate settings surfaces only.
pub const Design = struct {
    swatches: [4]Color,
    sidebar: Color,
    selection: Color,
    backdrop: Color,
    backdrop_end: ?Color = null,
};

pub fn design(scheme: Scheme) ?Design {
    const blue = switch (scheme) {
        .blue_sail, .blue_sail_gradient => true,
        .sea_salt_rose, .sea_salt_rose_gradient => false,
        else => return null,
    };
    const gradient = scheme == .blue_sail_gradient or scheme == .sea_salt_rose_gradient;
    return .{
        .swatches = if (blue) .{ Color.rgba(0x1572a1ff), Color.rgba(0x9ad0ecff), Color.rgba(0xefdad7ff), Color.rgba(0xe3bec6ff) } else .{ Color.rgba(0x3aa6b9ff), Color.rgba(0xffd0d0ff), Color.rgba(0xff9eaaff), Color.rgba(0xc1ece4ff) },
        .sidebar = Color.rgba(if (blue) 0xeaf4f9ff else 0xffeef2ff),
        .selection = Color.rgba(if (blue) 0xc9e6f3ff else 0xd6eeebff),
        .backdrop = Color.rgba(if (gradient) (if (blue) @as(u32, 0xdceff9ff) else @as(u32, 0xffe3eaff)) else (if (blue) @as(u32, 0xf7ebefff) else @as(u32, 0xe6f4f1ff))),
        .backdrop_end = if (gradient) Color.rgba(if (blue) 0xf3e5eaff else 0xd9f3eeff) else null,
    };
}

/// Value-owned, allocation-free palette. Only Inkora follows appearance; Rime
/// presets and the original light designs retain their fixed colors.
pub fn resolve(scheme: Scheme, dark: bool) Palette {
    if (design(scheme)) |original| {
        const blue = scheme == .blue_sail or scheme == .blue_sail_gradient;
        const accent = Color.rgba(if (blue) 0x1572a1ff else 0x176879ff);
        const muted = Color.rgba(if (blue) 0x526b80ff else 0x606b76ff);
        return .{
            .background = Color.rgba(if (blue) 0xf2f9feff else 0xfff4f6ff),
            .preedit = muted,
            .text = Color.rgba(if (blue) 0x243442ff else 0x30353eff),
            .comment = muted,
            .label = muted,
            .selected_background = original.selection,
            .selected_text = accent,
            .selected_comment = muted,
            .selected_label = accent,
            .border = Color.rgba(if (blue) 0x9bbdd5ff else 0xe5a5b4ff),
        };
    }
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

/// Candidate and mode-hint surfaces share one exact, value-owned swatch. The
/// same choice works with either settings treatment and never adds a gradient.
pub fn resolveCandidate(scheme: Scheme, dark: bool, swatch: Swatch) Palette {
    const original = design(scheme) orelse return resolve(scheme, dark);
    const background = original.swatches[@backingInt(swatch)];
    const white_text = swatch == .first and (scheme == .blue_sail or scheme == .blue_sail_gradient);
    const text = Color.rgba(if (white_text) 0xf0f7ffff else 0x1d2a34ff);
    const accent = Color.rgba(if (white_text) 0xfff7ddff else 0x002b38ff);
    const muted = Color.rgba(if (white_text) 0xffffffff else 0x26313bff);
    return .{
        .background = background,
        .preedit = muted,
        .text = text,
        .comment = muted,
        .label = muted,
        .selected_background = background,
        .selected_text = accent,
        .selected_comment = muted,
        .selected_label = accent,
        .border = Color.rgba(if (white_text) 0x0d5b82ff else 0x557785ff),
    };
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

fn luminance(c: Color) f64 {
    var rgb: [3]f64 = .{ c.r, c.g, c.b };
    for (&rgb) |*v| v.* = if (v.* <= 0.04045) v.* / 12.92 else std.math.pow(f64, (v.* + 0.055) / 1.055, 2.4);
    return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
}

test "original candidate palettes use exact swatches with readable text in both settings treatments" {
    for ([_]Scheme{ .blue_sail, .sea_salt_rose, .blue_sail_gradient, .sea_salt_rose_gradient }) |scheme| {
        const d = design(scheme).?;
        try std.testing.expect(!metadata(scheme).dark);
        for (std.enums.values(Swatch)) |swatch| {
            const palette = resolveCandidate(scheme, false, swatch);
            try std.testing.expectEqual(d.swatches[@backingInt(swatch)], palette.background);
            try std.testing.expectEqual(palette, resolveCandidate(scheme, true, swatch));
            for ([_]Color{ palette.text, palette.selected_text, palette.label, palette.comment, palette.preedit }) |foreground| {
                const light = @max(luminance(palette.background), luminance(foreground));
                const dark = @min(luminance(palette.background), luminance(foreground));
                try std.testing.expect((light + 0.05) / (dark + 0.05) >= 4.5);
            }
        }
    }
    try std.testing.expectEqual(Color.rgba(0x1572a1ff), design(.blue_sail).?.swatches[0]);
    try std.testing.expectEqual(Color.rgba(0x3aa6b9ff), design(.sea_salt_rose).?.swatches[0]);
    for (std.enums.values(Swatch)) |swatch| {
        try std.testing.expectEqual(resolveCandidate(.blue_sail, false, swatch), resolveCandidate(.blue_sail_gradient, false, swatch));
        try std.testing.expectEqual(resolveCandidate(.sea_salt_rose, false, swatch), resolveCandidate(.sea_salt_rose_gradient, false, swatch));
    }
}
