const std = @import("std");

/// Schema-level spelling preferences. No key rewriting or client text is stored.
/// Rules derive accepted input from a dictionary spelling, in the arrow direction.
pub const Settings = struct {
    retroflex_to_flat: bool = false,
    flat_to_retroflex: bool = false,
    n_to_l: bool = false,
    l_to_n: bool = false,
    f_to_h: bool = false,
    h_to_f: bool = false,
    en_eng: bool = false,
    an_ang: bool = false,

    pub fn enabled(self: Settings) bool {
        inline for (@typeInfo(Settings).@"struct".field_names) |name| if (@field(self, name)) return true;
        return false;
    }

    /// Caller owns the YAML fragment. Insert ahead of upstream abbreviation
    /// rules; original spellings remain valid and retain normal ranking.
    pub fn patch(self: Settings, allocator: std.mem.Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        if (self.enabled()) try out.writer.writeAll("  speller/algebra/0+:\n");
        inline for (rules) |rule| if (@field(self, rule.field)) {
            inline for (rule.values) |value| try out.writer.print("    - '{s}'\n", .{value});
        };
        return out.toOwnedSlice();
    }
};

const rules = .{
    .{ .field = "retroflex_to_flat", .values = &.{"derive/^([zcs])h/$1/"} },
    .{ .field = "flat_to_retroflex", .values = &.{"derive/^([zcs])([^h])/$1h$2/"} },
    .{ .field = "n_to_l", .values = &.{"derive/^n/l/"} },
    .{ .field = "l_to_n", .values = &.{"derive/^l/n/"} },
    .{ .field = "f_to_h", .values = &.{"derive/^f/h/"} },
    .{ .field = "h_to_f", .values = &.{"derive/^h/f/"} },
    .{ .field = "en_eng", .values = &.{ "derive/eng$/en/", "derive/en$/eng/", "derive/ing$/in/", "derive/in$/ing/" } },
    .{ .field = "an_ang", .values = &.{ "derive/ang$/an/", "derive/an$/ang/" } },
};

test "directional fuzzy preferences generate only selected non-destructive rules" {
    const t = std.testing;
    const off = try (Settings{}).patch(t.allocator);
    defer t.allocator.free(off);
    try t.expectEqualStrings("", off);
    const selected = try (Settings{ .n_to_l = true, .en_eng = true }).patch(t.allocator);
    defer t.allocator.free(selected);
    try t.expect(std.mem.indexOf(u8, selected, "derive/^n/l/") != null);
    try t.expect(std.mem.indexOf(u8, selected, "derive/^l/n/") == null);
    try t.expect(std.mem.indexOf(u8, selected, "derive/ing$/in/") != null);
    try t.expect(std.mem.indexOf(u8, selected, "xform/") == null);
}
