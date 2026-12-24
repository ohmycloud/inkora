//! Static horizontal ramps for settings decoration, never candidate surfaces.
//! The image atlas borrows process-lifetime BGRA bytes and owns its cached copy.
const ui = @import("nanoui").ui;
const themes = @import("inkora").candidate_theme;

pub fn color(value: themes.Color) ui.Color {
    return .{ .r = value.r, .g = value.g, .b = value.b, .a = value.a };
}

fn ramp(comptime scheme: themes.Scheme) [1024]u8 {
    @setEvalBranchQuota(12000);
    const d = themes.design(scheme).?;
    const start = d.backdrop;
    const end = d.backdrop_end.?;
    var bytes: [1024]u8 = undefined;
    for (0..256) |x| {
        const t: f32 = @as(f32, @floatFromInt(x)) / 255;
        inline for (.{ "b", "g", "r" }, 0..) |channel, i| {
            bytes[x * 4 + i] = @intFromFloat(@round((@field(start, channel) * (1 - t) + @field(end, channel) * t) * 255));
        }
        bytes[x * 4 + 3] = 255;
    }
    return bytes;
}

/// Call first inside an unpadded surface. Absolute decoration cannot affect
/// layout, hit testing, scrolling, candidate geometry or frame scheduling.
pub fn decorate(c: *ui.Context, scheme: themes.Scheme, radius: f32) void {
    const d = themes.design(scheme) orelse return;
    if (d.backdrop_end == null) return;
    const pixels: []const u8 = switch (scheme) {
        .blue_sail_gradient => &comptime ramp(.blue_sail_gradient),
        .sea_salt_rose_gradient => &comptime ramp(.sea_salt_rose_gradient),
        else => unreachable,
    };
    const key = 0x494e_4b4f_5242_0000 + @as(u64, @backingInt(scheme));
    // Sample texel centers, including the single row's center. Sampling its
    // edges would blend the atlas's transparent padding into the surface.
    _ = c.leaf(.{ .absolute = true, .width = .fill, .height = .fill, .radius = radius }, .{ .image = .{ .key = key, .source = .{ .pixels = .{ .bgra = pixels, .width = 256, .height = 1 } }, .part = .{ 0.5 / 256.0, 0.5, 1 - 0.5 / 256.0, 0.5 } } }, null);
}
