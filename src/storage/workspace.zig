const std = @import("std");

pub const lock_name = ".inkora-runtime.lock";

/// Owns one directory and advisory lock handle. Keep it until librime finalizes;
/// closing releases the lock even after a failed startup. Never unlink the lock.
pub const Guard = struct {
    io: std.Io,
    dir: std.Io.Dir,
    file: std.Io.File,

    pub fn acquire(io: std.Io, path: []const u8) !Guard {
        var dir = try std.Io.Dir.cwd().openDir(io, path, .{ .follow_symlinks = false });
        errdefer dir.close(io);
        const file = dir.openFile(io, lock_name, .{
            .mode = .read_write,
            .allow_directory = false,
            .follow_symlinks = false,
            .lock = .exclusive,
            .lock_nonblocking = true,
        }) catch |err| switch (err) {
            error.FileNotFound => try dir.createFile(io, lock_name, .{
                .exclusive = true,
                .lock = .exclusive,
                .lock_nonblocking = true,
                .permissions = .fromMode(0o600),
            }),
            else => return err,
        };
        errdefer file.close(io);
        if ((try file.stat(io)).kind != .file) return error.InvalidWorkspace;
        return .{ .io = io, .dir = dir, .file = file };
    }

    pub fn deinit(self: *Guard) void {
        self.file.close(self.io);
        self.dir.close(self.io);
        self.* = undefined;
    }
};
