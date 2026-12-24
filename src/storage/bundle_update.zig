const std = @import("std");

/// Caller holds the maintenance lock, validates signed bundles and stops their
/// processes first. All paths are borrowed. Rename retains every previous byte.
pub fn publish(io: std.Io, dir: std.Io.Dir, destination: []const u8, incoming: []const u8, backup: []const u8) !void {
    for ([_][]const u8{ destination, incoming }) |path| {
        if ((try dir.statFile(io, path, .{ .follow_symlinks = false })).kind != .directory) return error.InvalidBundleDirectory;
    }
    try dir.renamePreserve(destination, dir, backup, io);
    dir.renamePreserve(incoming, dir, destination, io) catch |err| {
        dir.renamePreserve(backup, dir, destination, io) catch return error.BundleRestorationRequired;
        return err;
    };
}

test "bundle publication retains the full previous directory and refuses backup collisions" {
    const t = std.testing;
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.createDir(t.io, "installed", .default_dir);
    try temp.dir.createDir(t.io, "incoming", .default_dir);
    try temp.dir.writeFile(t.io, .{ .sub_path = "installed/bytes", .data = "old exact bytes" });
    try temp.dir.writeFile(t.io, .{ .sub_path = "incoming/bytes", .data = "new bytes" });
    try publish(t.io, temp.dir, "installed", "incoming", "previous");
    const old = try temp.dir.readFileAlloc(t.io, "previous/bytes", t.allocator, .limited(100));
    defer t.allocator.free(old);
    try t.expectEqualStrings("old exact bytes", old);
    const current = try temp.dir.readFileAlloc(t.io, "installed/bytes", t.allocator, .limited(100));
    defer t.allocator.free(current);
    try t.expectEqualStrings("new bytes", current);
    try temp.dir.createDir(t.io, "another", .default_dir);
    if (publish(t.io, temp.dir, "installed", "another", "previous")) |_| return error.BackupOverwritten else |_| {}
    try temp.dir.access(t.io, "installed/bytes", .{});
    try temp.dir.access(t.io, "another", .{});
}
