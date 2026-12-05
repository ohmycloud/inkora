const std = @import("std");
const learning = @import("inkora").learning;

const Action = union(enum) { status, archive, restore: []const u8 };

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var path: ?[]const u8 = null;
    var action: Action = .status;
    var action_set = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--help")) return print(init.io,
            \\Inkora offline Ice learning maintenance
            \\--user-data PATH [--status | --dry-run | --archive | --restore ID]
            \\Default is status. Close all Inkora clients using this workspace first.
            \\Archive moves only rime_ice.userdb into a private, recoverable backup.
            \\Restore requires no current database; archive new learning first.
            \\No files are deleted, no phrases printed, no runtime started.
            \\
        , .{});
        if (std.mem.eql(u8, arg, "--user-data")) {
            i += 1;
            if (i == args.len or path != null or args[i].len == 0) return error.InvalidArguments;
            path = args[i];
        } else {
            if (action_set) return error.InvalidArguments;
            action_set = true;
            if (std.mem.eql(u8, arg, "--archive")) {
                action = .archive;
            } else if (std.mem.eql(u8, arg, "--restore")) {
                i += 1;
                if (i == args.len or !learning.validId(args[i])) return error.InvalidArguments;
                action = .{ .restore = args[i] };
            } else if (!std.mem.eql(u8, arg, "--status") and !std.mem.eql(u8, arg, "--dry-run")) return error.InvalidArguments;
        }
    }
    const source = path orelse return error.UserDataRequired;
    var manager = learning.Manager.open(init.io, source) catch |err| {
        if (err == error.WouldBlock) {
            try print(init.io, "Workspace is in use. Close the Inkora runtime using this directory before maintenance.\n", .{});
            return error.WorkspaceInUse;
        }
        return err;
    };
    defer manager.deinit();
    switch (action) {
        .status => try print(init.io, "Ice workspace: {s}\nLearning database: {s}\nNo learning moved or restored.\n", .{ source, if (try manager.hasLearning()) "present" else "absent" }),
        .archive => {
            const id = try manager.archive();
            try print(init.io, "Archived learning. Backup ID: {s}\nPath: {s}/.inkora-learning-backups/{s}/rime_ice.userdb\nCustom phrases and configuration are retained.\n", .{ &id, source, &id });
        },
        .restore => |id| {
            try manager.restore(id);
            try print(init.io, "Restored learning from backup {s}.\nNo current database was overwritten.\n", .{id});
        },
    }
}

fn print(io: std.Io, comptime format: []const u8, args: anytype) !void {
    var buffer: [2048]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print(format, args);
    try out.interface.flush();
}
