const std = @import("std");
const inkora = @import("inkora");
const nanoui = @import("nanoui");
const objc = nanoui.objc;
const imk = @import("inkora_imk");

pub fn main(init: std.process.Init) !void {
    const pool = objc.Pool.push();
    defer pool.pop();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var check_path: ?[]const u8 = null;
    var config_path: ?[]const u8 = null;
    var options: inkora.cli.Options = .{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--check-bundle")) {
            i += 1;
            if (i >= args.len or check_path != null) return error.InvalidArguments;
            check_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--config")) {
            i += 1;
            if (i >= args.len or config_path != null or args[i].len == 0) return error.InvalidArguments;
            config_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--no-deploy")) options.deploy = false else if (std.mem.eql(u8, args[i], "--user-data")) {
            i += 1;
            if (i >= args.len) return error.InvalidArguments;
            options.user_data = args[i];
        } else if (std.mem.eql(u8, args[i], "--help")) {
            return print(init.io, "Inkora InputMethodKit service. Run from Inkora.app.\n--check-bundle PATH: isolated startup and fixed conversion checks against PATH.\n--config PATH: explicit versioned startup JSON; normal default is Inkora/ime.json.\n--user-data PATH --no-deploy: dedicated Inkora data/deployment overrides.\n");
        } else return error.InvalidArguments;
    }
    const check = check_path != null;
    const identity = if (check) imk.bundle_check_server else imk.production_server;
    const carrier = objc.msg(objc.Object, objc.class("NSBundle"), "mainBundle", .{});
    try validateBundle(carrier, identity);
    try imk.requireEndpointAvailable(identity);
    const bundle = if (check_path) |path| target: {
        const url = objc.msg(objc.Object, objc.class("NSURL"), "fileURLWithPath:", .{objc.nsString(path)});
        const inspected = objc.msg(?objc.Object, objc.class("NSBundle"), "bundleWithURL:", .{url}) orelse return error.InvalidBundleMetadata;
        try validateBundle(inspected, imk.production_server);
        break :target inspected;
    } else carrier;
    const resources = objc.fromNSString(objc.msg(?objc.Object, bundle, "resourcePath", .{}));
    const shared = try std.fs.path.join(init.gpa, &.{ resources, "schemas" });
    defer init.gpa.free(shared);
    if (check) {
        const ice_path = try std.fs.path.join(init.gpa, &.{ resources, "ice" });
        defer init.gpa.free(ice_path);
        var data = try std.Io.Dir.cwd().openDir(init.io, ice_path, .{ .follow_symlinks = false });
        defer data.close(init.io);
        try inkora.ice.verify(init.gpa, init.io, data);
    }
    const default_config = if (!check and config_path == null) blk: {
        const home_dir = init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing;
        break :blk try std.fs.path.join(init.arena.allocator(), &.{ home_dir, "Library", "Application Support", "Inkora", "ime.json" });
    } else null;
    var source_bytes: ?[]u8 = null;
    defer if (source_bytes) |bytes| init.gpa.free(bytes);
    var loaded: ?std.json.Parsed(inkora.ime_config.Config) = if (config_path orelse default_config) |path|
        loadConfiguration(init, path, &source_bytes) catch |err| recovery: {
            if (config_path != null) return err;
            try reportFallback(init.io, err);
            break :recovery null;
        }
    else
        null;
    defer if (loaded) |*parsed| parsed.deinit();
    // Explicit diagnostic paths must exist; ordinary absence means defaults.
    if (config_path != null and loaded == null) return error.ConfigurationUnavailable;
    const selected: inkora.ime_config.Config = if (loaded) |parsed| parsed.value else .{};
    const download_root = if (config_path orelse default_config) |path| try std.fs.path.join(init.gpa, &.{ std.fs.path.dirname(path).?, "dictionaries" }) else null;
    defer if (download_root) |path| init.gpa.free(path);
    var started = try inkora.Started.openWithPackages(init, selected, shared, check, options.user_data, options.deploy, download_root);
    defer started.deinit();
    if (started.fallback_reason) |reason| try reportFallback(init.io, reason);
    if (check) try started.checkFixture();
    var runtime: imk.Runtime = undefined;
    const app = try nanoui.App.create(init, .{ .name = "Inkora", .activation = .accessory, .ctx = &runtime, .quit_on_last_window_closed = false });
    defer app.destroy();
    try runtime.init(app, &started.engine, started.selected.schemaId(), init.io);
    runtime.session_defaults = started.selected.defaults;
    runtime.app_modes = started.selected.app_modes;
    runtime.candidate_settings = started.selected.candidate;
    runtime.preferences_config = config_path orelse default_config;
    defer runtime.deinit();
    const server = try runtime.createServer(identity);
    defer objc.release(server);
    if (check) {
        var buffer: [1024]u8 = undefined;
        var out = std.Io.File.stdout().writer(init.io, &buffer);
        try out.interface.print("PASS: profile={s} schema={s} fallback={s}; fixed core conversion, inspected production bundle, isolated Rime workspace, nanoui runtime and diagnostic IMKServer endpoint ownership. No input source installed or registered.\n", .{ @tagName(started.selected.profile), started.selected.schemaId(), if (started.fallback_reason != null) "yes" else "no" });
        return out.interface.flush();
    }
    if (source_bytes) |bytes| {
        const info = objc.msg(objc.Object, objc.class("NSProcessInfo"), "processInfo", .{});
        inkora.preferences_apply.publish(init.gpa, init.io, (config_path orelse default_config).?, .{
            .digest = inkora.preferences_apply.hash(bytes),
            .pid = objc.msg(i32, info, "processIdentifier", .{}),
            .fallback = loaded == null or started.fallback_reason != null,
        }) catch |err| std.debug.print("Inkora: configuration acknowledgement failed ({s}).\n", .{@errorName(err)});
    }
    try app.run();
}

fn loadConfiguration(init: std.process.Init, path: []const u8, bytes: *?[]u8) !?std.json.Parsed(inkora.ime_config.Config) {
    bytes.* = try inkora.ime_config.Config.readBytes(init.gpa, init.io, path);
    return if (bytes.*) |data| try inkora.ime_config.Config.parse(init.gpa, data) else null;
}

fn reportFallback(io: std.Io, reason: anyerror) !void {
    var buffer: [256]u8 = undefined;
    var out = std.Io.File.stderr().writer(io, &buffer);
    try out.interface.print("Inkora: startup configuration unavailable ({s}); using bundled bootstrap.\n", .{@errorName(reason)});
    try out.interface.flush();
}

fn validateBundle(bundle: objc.Object, identity: imk.ServerIdentity) !void {
    const identifier = objc.fromNSString(objc.msg(?objc.Object, bundle, "bundleIdentifier", .{}));
    if (!std.mem.eql(u8, identifier, identity.bundle)) return error.RunFromInkoraBundle;
    const controller = objc.fromNSString(objc.msg(?objc.Object, bundle, "objectForInfoDictionaryKey:", .{objc.nsString("InputMethodServerControllerClass")}));
    const connection = objc.fromNSString(objc.msg(?objc.Object, bundle, "objectForInfoDictionaryKey:", .{objc.nsString("InputMethodConnectionName")}));
    if (!std.mem.eql(u8, controller, imk.controller_name) or !std.mem.eql(u8, connection, identity.connection)) return error.InvalidBundleMetadata;
}

fn print(io: std.Io, message: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.writeAll(message);
    try out.interface.flush();
}
