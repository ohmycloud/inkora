const std = @import("std");
const cli = @import("../cli.zig");
const Layout = @import("../core/ime_config.zig").Layout;

/// Diagnostics never accept user input or an existing user-data directory.
pub const Options = struct {
    pub const Deployment = enum { in_process, isolated };
    pub const MemoryDetail = enum { counters, regions };
    profile: cli.Profile = .bootstrap,
    schema: [:0]const u8 = "inkora_pinyin",
    cycles: usize = 1000,
    warmup: usize = 100,
    layout: Layout = .vertical,
    deployment: Deployment = .in_process,
    memory_detail: MemoryDetail = .counters,
    output: ?[]const u8 = null,
    help: bool = false,

    pub fn parse(args: []const [:0]const u8) error{InvalidArguments}!Options {
        var result: Options = .{};
        var schema_explicit = false;
        var seen: std.EnumSet(Flag) = .{};
        var index: usize = 0;
        while (index < args.len) : (index += 1) {
            const arg = args[index];
            if (std.mem.eql(u8, arg, "--help")) {
                result.help = true;
                continue;
            }
            if (!std.mem.startsWith(u8, arg, "--")) return error.InvalidArguments;
            const flag = std.meta.stringToEnum(Flag, arg[2..]) orelse return error.InvalidArguments;
            if (seen.contains(flag)) return error.InvalidArguments;
            seen.insert(flag);
            index += 1;
            if (index >= args.len or args[index].len == 0) return error.InvalidArguments;
            const value = args[index];
            switch (flag) {
                .profile => result.profile = std.meta.stringToEnum(cli.Profile, value) orelse return error.InvalidArguments,
                .schema => {
                    result.schema = value;
                    schema_explicit = true;
                },
                .cycles, .warmup => {
                    const number = std.fmt.parseInt(usize, value, 10) catch return error.InvalidArguments;
                    if (flag == .cycles) {
                        if (number == 0 or number > 100_000) return error.InvalidArguments;
                        result.cycles = number;
                    } else {
                        if (number > 10_000) return error.InvalidArguments;
                        result.warmup = number;
                    }
                },
                .layout => result.layout = std.meta.stringToEnum(Layout, value) orelse return error.InvalidArguments,
                .deployment => result.deployment = std.meta.stringToEnum(Deployment, value) orelse return error.InvalidArguments,
                .@"memory-detail" => result.memory_detail = std.meta.stringToEnum(MemoryDetail, value) orelse return error.InvalidArguments,
                .output => result.output = value,
            }
        }
        if (!schema_explicit and result.profile == .ice) result.schema = "rime_ice";
        if (result.profile == .bootstrap) {
            if (!std.mem.eql(u8, result.schema, "inkora_pinyin")) return error.InvalidArguments;
        } else if (!std.mem.eql(u8, result.schema, "rime_ice") and !std.mem.eql(u8, result.schema, "double_pinyin_flypy")) return error.InvalidArguments;
        return result;
    }

    const Flag = enum { profile, schema, cycles, warmup, layout, deployment, @"memory-detail", output };
};

test "benchmark confines workloads to fixed profiles, schemas and bounded counts" {
    for ([_][]const [:0]const u8{
        &.{ "--user-data", "/existing" },
        &.{ "--input", "arbitrary" },
        &.{ "--cycles", "0" },
        &.{ "--cycles", "100001" },
        &.{ "--warmup", "10001" },
        &.{ "--schema", "rime_ice" },
        &.{ "--profile", "ice", "--schema", "inkora_pinyin" },
        &.{ "--cycles", "1", "--cycles", "2" },
        &.{"--output"},
        &.{ "--deployment", "unknown" },
        &.{ "--memory-detail", "unknown" },
        &.{ "--memory-detail", "regions", "--memory-detail", "counters" },
    }) |args| try std.testing.expectError(error.InvalidArguments, Options.parse(args));
    const valid = try Options.parse(&.{ "--schema", "double_pinyin_flypy", "--profile", "ice", "--warmup", "0", "--layout", "horizontal" });
    try std.testing.expectEqualStrings("double_pinyin_flypy", valid.schema);
    try std.testing.expectEqual(@as(usize, 0), valid.warmup);
    try std.testing.expectEqual(Layout.horizontal, valid.layout);
    try std.testing.expectEqualStrings("rime_ice", (try Options.parse(&.{ "--profile", "ice" })).schema);
    try std.testing.expectEqual(Options.Deployment.isolated, (try Options.parse(&.{ "--deployment", "isolated" })).deployment);
    try std.testing.expectEqual(Options.MemoryDetail.counters, (try Options.parse(&.{})).memory_detail);
    try std.testing.expectEqual(Options.MemoryDetail.regions, (try Options.parse(&.{ "--memory-detail", "regions" })).memory_detail);
}
