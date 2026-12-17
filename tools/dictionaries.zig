const std = @import("std");
const packages = @import("inkora").dictionaries;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var root: ?[]const u8 = null;
    var selected: ?usize = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--help")) return output(init.io, "Inkora dictionaries\n--list (default): catalog/status only, no network\n--download ID: explicitly download and verify a pinned package\n--root PATH: private package store (default: Inkora/dictionaries)\nDownloads do not enable packages or change an installed input source.\n");
        if (std.mem.eql(u8, args[i], "--list")) continue;
        const arg = args[i];
        i += 1;
        if (i == args.len) return error.InvalidArguments;
        if (std.mem.eql(u8, arg, "--root") and root == null) root = args[i] else if (std.mem.eql(u8, arg, "--download") and selected == null) {
            for (packages.catalog, 0..) |entry, index| if (std.mem.eql(u8, entry.id, args[i])) {
                selected = index;
                break;
            };
            if (selected == null) return error.UnknownDictionary;
        } else return error.InvalidArguments;
    }
    if (root == null) root = try std.fs.path.join(init.arena.allocator(), &.{ init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing, "Library", "Application Support", "Inkora", "dictionaries" });
    if (!std.fs.path.isAbsolute(root.?)) return error.InvalidPath;
    if (selected) |index| try packages.install(init.gpa, init.io, root.?, index);
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    for (packages.catalog, 0..) |entry, index| try out.interface.print("{s}\t{s}\t{d} bytes\t{s}\tGPL-3.0\t{s}\n", .{ entry.id, entry.title, entry.size, entry.version, if (packages.available(init.gpa, init.io, root.?, index)) "Downloaded (verified)" else "Not downloaded" });
    try out.interface.flush();
}

fn output(io: std.Io, bytes: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.writeAll(bytes);
    try out.interface.flush();
}
