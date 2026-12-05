const std = @import("std");
const ice = @import("inkora").ice;

/// Explicit source-to-cache preparation only. Never downloads, deploys, installs,
/// replaces an existing directory, or reads another input method's user data.
pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var source_path: ?[]const u8 = null;
    var destination: []const u8 = ice.cache_path;
    var destination_set = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--help")) {
            var buffer: [512]u8 = undefined;
            var out = std.Io.File.stdout().writer(init.io, &buffer);
            try out.interface.writeAll("zig build prepare-ice -- --source PATH [--dest PATH]\nCopies only hash-verified files from the pinned Rime Ice checkout.\n");
            return out.interface.flush();
        }
        const key = args[i];
        i += 1;
        if (i == args.len or args[i].len == 0) return error.InvalidArguments;
        if (std.mem.eql(u8, key, "--source") and source_path == null) {
            source_path = args[i];
        } else if (std.mem.eql(u8, key, "--dest") and !destination_set) {
            destination = args[i];
            destination_set = true;
        } else return error.InvalidArguments;
    }
    const source = source_path orelse return error.SourceRequired;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    var src = try cwd.openDir(io, source, .{});
    defer src.close(io);
    if (cwd.openDir(io, destination, .{})) |existing| {
        defer existing.close(io);
        try ice.verify(init.gpa, io, existing);
    } else |err| {
        if (err != error.FileNotFound) return err;
        if (std.fs.path.dirname(destination)) |parent| try cwd.createDirPath(io, parent);
        var random: [8]u8 = undefined;
        io.random(&random);
        const staging = try std.fmt.allocPrint(arena, "{s}.preparing-{x}", .{ destination, std.mem.readInt(u64, &random, .little) });
        try cwd.createDir(io, staging, .default_dir);
        var dst = try cwd.openDir(io, staging, .{});
        defer dst.close(io);
        // A failed preparation leaves its own staging directory for inspection.
        // The final path appears only after every byte and notice is validated.
        for (ice.files) |file| {
            const bytes = try src.readFileAlloc(io, file.path, init.gpa, .limited(64 * 1024 * 1024));
            defer init.gpa.free(bytes);
            try ice.verifyBytes(file.sha256, bytes);
            if (std.fs.path.dirname(file.path)) |parent| try dst.createDirPath(io, parent);
            try dst.writeFile(io, .{ .sub_path = file.path, .data = bytes, .flags = .{ .exclusive = true } });
        }
        for (ice.generated) |file| {
            if (std.fs.path.dirname(file.path)) |parent| try dst.createDirPath(io, parent);
            try dst.writeFile(io, .{ .sub_path = file.path, .data = file.data, .flags = .{ .exclusive = true } });
        }
        try ice.verify(init.gpa, io, dst);
        try cwd.renamePreserve(staging, cwd, destination, io);
    }
    const absolute = try cwd.realPathFileAlloc(io, destination, arena);
    var buffer: [2048]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print("Prepared {d} unchanged upstream files at {s}\nRevision: {s}\nFull pinyin + Flypy; Lua required. Default IME data is unchanged.\n", .{ ice.files.len, absolute, ice.revision });
    try out.interface.flush();
}
