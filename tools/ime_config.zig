const std = @import("std");
const inkora = @import("inkora");

/// Emits a reviewable startup configuration. An explicit output path is created
/// exclusively; existing configuration files are never overwritten or removed.
pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var config: inkora.ime_config.Config = .{};
    var profile_set = false;
    var output: ?[]const u8 = null;
    var check = false;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(init.gpa);
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const key = args[i];
        if ((try seen.getOrPut(init.gpa, key)).found_existing) return error.InvalidArguments;
        if (std.mem.eql(u8, key, "--help")) {
            var buffer: [1024]u8 = undefined;
            var out = std.Io.File.stdout().writer(init.io, &buffer);
            try out.interface.writeAll("zig build ime-config -- --profile bootstrap|ice [options]\n--schema ID --shared-data PATH --traditional on|off --emoji on|off --ascii on|off\n--strict: fail instead of falling back if Ice is unavailable.\n--check: deploy and verify a fixed conversion in temporary data before output.\n--output PATH: create a new JSON file exclusively; otherwise print JSON.\nRestart the IME to load the chosen configuration. No installation or system settings are changed.\n");
            return out.interface.flush();
        }
        if (std.mem.eql(u8, key, "--strict")) {
            config.fallback_to_bootstrap = false;
            continue;
        }
        if (std.mem.eql(u8, key, "--check")) {
            check = true;
            continue;
        }
        i += 1;
        if (i == args.len or args[i].len == 0) return error.InvalidArguments;
        const value = args[i];
        if (std.mem.eql(u8, key, "--profile")) {
            config.profile = std.meta.stringToEnum(inkora.ime_config.Profile, value) orelse return error.InvalidArguments;
            profile_set = true;
        } else if (std.mem.eql(u8, key, "--schema")) {
            config.schema = std.meta.stringToEnum(inkora.ime_config.Schema, value) orelse return error.InvalidArguments;
        } else if (std.mem.eql(u8, key, "--shared-data")) {
            config.shared_data = value;
        } else if (std.mem.eql(u8, key, "--output")) {
            output = value;
        } else if (std.mem.eql(u8, key, "--traditional")) {
            config.defaults.traditional = try boolean(value);
        } else if (std.mem.eql(u8, key, "--emoji")) {
            config.defaults.emoji = try boolean(value);
        } else if (std.mem.eql(u8, key, "--ascii")) {
            config.defaults.ascii = try boolean(value);
        } else return error.InvalidArguments;
    }
    if (!profile_set) return error.ProfileRequired;
    if (config.profile == .ice) {
        config.shared_data = try std.Io.Dir.cwd().realPathFileAlloc(init.io, config.shared_data orelse inkora.ice.cache_path, arena);
        var source = try std.Io.Dir.cwd().openDir(init.io, config.shared_data.?, .{});
        defer source.close(init.io);
        try inkora.ice.verify(init.gpa, init.io, source);
    }
    try config.validate();
    if (check) {
        var bootstrap = try inkora.cli.Paths.init(init, .{}, true);
        defer bootstrap.deinit();
        var started = try inkora.Started.open(init, config, bootstrap.shared, true, null, true);
        defer started.deinit();
        if (started.fallback_reason != null) return error.ConfigurationVerificationFailed;
        try started.checkFixture();
    }
    const json = try std.json.Stringify.valueAlloc(init.gpa, config, .{ .whitespace = .indent_2 });
    defer init.gpa.free(json);
    if (output) |path| {
        if (std.fs.path.dirname(path)) |parent| try std.Io.Dir.cwd().createDirPath(init.io, parent);
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = json, .flags = .{ .exclusive = true, .permissions = .fromMode(0o600) } });
    } else {
        var buffer: [2048]u8 = undefined;
        var out = std.Io.File.stdout().writer(init.io, &buffer);
        try out.interface.writeAll(json);
        try out.interface.writeByte('\n');
        try out.interface.flush();
    }
}

fn boolean(value: []const u8) !bool {
    if (std.mem.eql(u8, value, "on")) return true;
    if (std.mem.eql(u8, value, "off")) return false;
    return error.InvalidArguments;
}
