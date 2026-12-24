const std = @import("std");
const inkora = @import("inkora");
const packages = inkora.dictionaries;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var root: ?[]const u8 = null;
    var selected: ?usize = null;
    var default_dictionary: ?bool = null;
    var config_path: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--help")) return output(init.io, "Inkora dictionaries\n--list (default): catalog/status only, no network\n--download ID: explicitly download and verify a pinned package\n--root PATH: private package store (default: beside configuration)\n--config ABSOLUTE_PATH: Inkora configuration (default: Inkora/ime.json)\n--use-default wanxiang|standard: explicit download/preflight and backed-up configuration save; restart required\nDownload alone does not enable a package. No input source is installed or registered.\n");
        if (std.mem.eql(u8, args[i], "--list")) continue;
        const arg = args[i];
        i += 1;
        if (i == args.len) return error.InvalidArguments;
        if (std.mem.eql(u8, arg, "--config") and config_path == null) {
            if (!std.fs.path.isAbsolute(args[i])) return error.InvalidPath;
            config_path = args[i];
        } else if (std.mem.eql(u8, arg, "--use-default") and default_dictionary == null) {
            default_dictionary = if (std.mem.eql(u8, args[i], "wanxiang")) true else if (std.mem.eql(u8, args[i], "standard")) false else return error.InvalidArguments;
        } else if (std.mem.eql(u8, arg, "--root") and root == null) root = args[i] else if (std.mem.eql(u8, arg, "--download") and selected == null) {
            for (packages.catalog, 0..) |entry, index| if (std.mem.eql(u8, entry.id, args[i])) {
                selected = index;
                break;
            };
            if (selected == null) return error.UnknownDictionary;
        } else return error.InvalidArguments;
    }
    if (config_path == null) config_path = try std.fs.path.join(init.arena.allocator(), &.{ init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing, "Library", "Application Support", "Inkora", "ime.json" });
    const adjacent = try std.fs.path.join(init.arena.allocator(), &.{ std.fs.path.dirname(config_path.?).?, "dictionaries" });
    if (root == null) root = adjacent;
    if (!std.fs.path.isAbsolute(root.?)) return error.InvalidPath;
    if (default_dictionary != null and !std.mem.eql(u8, root.?, adjacent)) return error.PackageStoreMustMatchConfiguration;
    if (selected) |index| try packages.install(init.gpa, init.io, root.?, index);
    if (default_dictionary) |wanxiang| {
        var document = try inkora.preferences.Document.open(init.gpa, init.io, config_path.?);
        defer document.deinit();
        if (wanxiang) try packages.install(init.gpa, init.io, root.?, 3);
        var requested = document.value();
        requested.dictionaries.wanxiang = wanxiang;
        if (wanxiang and requested.profile != .ice) {
            requested.profile = .ice;
            requested.schema = .rime_ice;
            requested.shared_data = null;
        }
        var verified = requested;
        verified.fallback_to_bootstrap = false;
        var bootstrap = try inkora.cli.Paths.init(init, .{}, true);
        defer bootstrap.deinit();
        var started = try inkora.Started.openWithPackages(init, verified, bootstrap.shared, true, null, true, root.?);
        defer started.deinit();
        // Explicit maintenance diagnostics only, never an installed session.
        try started.checkFixture();
        _ = try document.save(requested);
    }
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    for (packages.catalog, 0..) |entry, index| try out.interface.print("{s}\t{s}\t{d} bytes\t{s}\t{s}\t{s}\n", .{ entry.id, entry.title, entry.size + if (entry.characters) |part| part.size else 0, entry.version, entry.license, if (packages.available(init.gpa, init.io, root.?, index)) "Downloaded (verified)" else "Not downloaded" });
    if (default_dictionary) |wanxiang| try out.interface.print("Saved default dictionary: {s}. Exact previous configuration retained; restart Inkora to apply.\n", .{if (wanxiang) "Wanxiang" else "schema standard"});
    try out.interface.flush();
}

fn output(io: std.Io, bytes: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.writeAll(bytes);
    try out.interface.flush();
}
