const std = @import("std");
const Io = std.Io;
const core = @import("core/engine.zig");
const ice = @import("data/ice.zig");

pub const Profile = @import("core/ime_config.zig").Profile;

pub const Options = struct {
    profile: Profile = .bootstrap,
    shared_data: ?[]const u8 = null,
    user_data: ?[]const u8 = null,
    schema: [:0]const u8 = "inkora_pinyin",
    input: ?[]const u8 = null,
    selection: usize = 1,
    repeat: usize = 3,
    deploy: bool = true,
    help: bool = false,

    pub fn parse(args: []const [:0]const u8) error{InvalidArguments}!Options {
        var result: Options = .{};
        var schema_explicit = false;
        var profile_explicit = false;
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
                result.help = true;
            } else if (std.mem.eql(u8, arg, "--no-deploy")) {
                result.deploy = false;
            } else {
                i += 1;
                if (i == args.len or args[i].len == 0) return error.InvalidArguments;
                const value = args[i];
                if (std.mem.eql(u8, arg, "--shared-data")) {
                    result.shared_data = value;
                } else if (std.mem.eql(u8, arg, "--user-data")) {
                    result.user_data = value;
                } else if (std.mem.eql(u8, arg, "--schema")) {
                    result.schema = value;
                    schema_explicit = true;
                } else if (std.mem.eql(u8, arg, "--profile")) {
                    if (profile_explicit) return error.InvalidArguments;
                    result.profile = std.meta.stringToEnum(Profile, value) orelse return error.InvalidArguments;
                    profile_explicit = true;
                } else if (std.mem.eql(u8, arg, "--input")) {
                    result.input = value;
                } else if (std.mem.eql(u8, arg, "--select")) {
                    result.selection = std.fmt.parseInt(usize, value, 10) catch return error.InvalidArguments;
                    if (result.selection == 0) return error.InvalidArguments;
                } else if (std.mem.eql(u8, arg, "--repeat")) {
                    result.repeat = std.fmt.parseInt(usize, value, 10) catch return error.InvalidArguments;
                    if (result.repeat == 0 or result.repeat > 100_000) return error.InvalidArguments;
                } else return error.InvalidArguments;
            }
        }
        if (!schema_explicit and result.profile == .ice) result.schema = "rime_ice";
        return result;
    }

    pub fn requiredModules(self: Options) []const [:0]const u8 {
        return if (self.profile == .ice) ice.required_modules else &.{};
    }
};

pub const usage =
    \\Inkora — local Zig + librime development tools
    \\  zig build cli
    \\  zig build cli -- --input nihao --select 1
    \\  zig build rime-probe -- --repeat 100
    \\  zig build cli -- --profile ice --input nihao
    \\
    \\Options:
    \\  --profile NAME      bootstrap (default) or ice (requires prepare-ice and Lua)
    \\  --shared-data PATH  Schema source directory (default: bundled schemas)
    \\  --user-data PATH    Private Inkora data (probe defaults to a temporary workspace)
    \\  --schema ID         Deployed schema (default: inkora_pinyin; Ice: rime_ice)
    \\  --no-deploy         Skip startup deployment of an existing workspace
    \\  --input PINYIN      One batch conversion instead of the interactive CLI
    \\  --select N          One-based candidate on the current page (default: 1)
    \\  --repeat N          Probe conversion count (default: 3)
    \\  --help              Show this help
    \\
    \\Interactive: type pinyin; :select N, :next, :prev, :backspace,
    \\:left, :right, :up, :down, :space, :enter, :esc, :clear, :quit.
    \\Ice: :schema rime_ice, :schema double_pinyin_flypy, :traditional on|off.
    \\A bare number selects a candidate. EOF exits. Input is displayed only here.
    \\
;

/// Owns canonical, NUL-terminated paths. Does not copy data into another IME.
pub const Paths = struct {
    allocator: std.mem.Allocator,
    shared: [:0]u8,
    user: [:0]u8,

    pub fn init(process: std.process.Init, options: Options, temporary: bool) !Paths {
        const gpa = process.gpa;
        const io = process.io;
        const cwd = Io.Dir.cwd();
        const shared_source = if (options.shared_data) |path| try gpa.dupe(u8, path) else if (options.profile == .ice)
            try gpa.dupe(u8, ice.cache_path)
        else blk: {
            const exe_dir = try std.process.executableDirPathAlloc(io, gpa);
            defer gpa.free(exe_dir);
            const installed = try std.fs.path.join(gpa, &.{ exe_dir, "..", "share", "inkora", "schemas" });
            cwd.access(io, installed, .{}) catch {
                gpa.free(installed);
                break :blk try gpa.dupe(u8, "resources/schemas");
            };
            break :blk installed;
        };
        defer gpa.free(shared_source);
        if (options.profile == .ice) {
            var source = cwd.openDir(io, shared_source, .{}) catch |err| {
                if (err == error.FileNotFound) return error.IceDataNotPrepared;
                return err;
            };
            defer source.close(io);
            try ice.verify(gpa, io, source);
        }
        const shared = try cwd.realPathFileAlloc(io, shared_source, gpa);
        errdefer gpa.free(shared);

        const user_source = if (options.user_data) |path| try gpa.dupe(u8, path) else if (temporary) blk: {
            var random: [8]u8 = undefined;
            io.random(&random);
            break :blk try std.fmt.allocPrint(gpa, ".zig-cache/inkora-probe-{x}", .{std.mem.readInt(u64, &random, .little)});
        } else blk: {
            const home_dir = process.environ_map.get("HOME") orelse return error.HomeDirectoryMissing;
            break :blk try std.fs.path.join(gpa, &.{ home_dir, "Library", "Application Support", "Inkora", if (options.profile == .ice) "rime-ice" else "rime" });
        };
        defer gpa.free(user_source);
        try cwd.createDirPath(io, user_source);
        const user = try cwd.realPathFileAlloc(io, user_source, gpa);
        errdefer gpa.free(user);
        if (std.mem.eql(u8, shared, user)) return error.InvalidPath;
        if (options.profile == .ice) @import("data/learning.zig").claim(io, user) catch |err| {
            if (err == error.WouldBlock) return error.WorkspaceInUse;
            return err;
        };
        return .{ .allocator = gpa, .shared = shared, .user = user };
    }

    pub fn deinit(self: *Paths) void {
        self.allocator.free(self.shared);
        self.allocator.free(self.user);
        self.* = undefined;
    }
};

pub fn printContext(writer: *Io.Writer, ctx: core.Context) !void {
    try writer.print("Preedit: {s}\n", .{ctx.preedit});
    for (ctx.candidates, 0..) |candidate, index| {
        try writer.print("{s}{d}. {s}", .{ if (index == ctx.highlighted) "> " else "  ", index + 1, candidate.text });
        if (candidate.comment.len != 0) try writer.print("  ({s})", .{candidate.comment});
        try writer.writeByte('\n');
    }
    if (ctx.candidates.len != 0)
        try writer.print("Page: {d}{s}\n", .{ ctx.page + 1, if (ctx.is_last_page) " (last)" else "" });
}

test "CLI validates missing, unknown and invalid numeric arguments" {
    try std.testing.expectError(error.InvalidArguments, Options.parse(&.{"--schema"}));
    try std.testing.expectError(error.InvalidArguments, Options.parse(&.{ "--select", "0" }));
    try std.testing.expectError(error.InvalidArguments, Options.parse(&.{ "--select", "-1" }));
    try std.testing.expectError(error.InvalidArguments, Options.parse(&.{ "--repeat", "100001" }));
    try std.testing.expectError(error.InvalidArguments, Options.parse(&.{ "--unknown", "x" }));
    const opts = try Options.parse(&.{ "--input", "nihao", "--select", "2", "--no-deploy" });
    try std.testing.expectEqualStrings("nihao", opts.input.?);
    try std.testing.expectEqual(@as(usize, 2), opts.selection);
    try std.testing.expect(!opts.deploy);
}

test "Ice is explicit and preserves schema overrides in either argument order" {
    try std.testing.expectEqual(Profile.bootstrap, (try Options.parse(&.{})).profile);
    const ice_options = try Options.parse(&.{ "--profile", "ice" });
    try std.testing.expectEqualStrings("rime_ice", ice_options.schema);
    try std.testing.expectEqualStrings("lua", ice_options.requiredModules()[0]);
    for ([_][]const [:0]const u8{
        &.{ "--profile", "ice", "--schema", "double_pinyin_flypy" },
        &.{ "--schema", "double_pinyin_flypy", "--profile", "ice" },
    }) |args| try std.testing.expectEqualStrings("double_pinyin_flypy", (try Options.parse(args)).schema);
    try std.testing.expectError(error.InvalidArguments, Options.parse(&.{ "--profile", "unknown" }));
    try std.testing.expectError(error.InvalidArguments, Options.parse(&.{ "--profile", "ice", "--profile", "bootstrap" }));
}
