const std = @import("std");
const workspace = @import("../storage/workspace.zig");

pub const marker_name = ".inkora-workspace";
const marker = "Inkora workspace v1\nprofile: ice\nuser_dictionary: rime_ice\n";
const database = "rime_ice.userdb";
const backups = ".inkora-learning-backups";
const backup_marker = "Inkora learning backup v1\nprofile: ice\nuser_dictionary: rime_ice\n";

/// Called only during explicit Ice startup, before the runtime starts. Claim
/// fresh/config-only directories or a deployment identifying itself as Inkora.
pub fn claim(io: std.Io, path: []const u8) !void {
    var preview = try std.Io.Dir.cwd().openDir(io, path, .{ .follow_symlinks = false });
    defer preview.close(io);
    _ = try checkClaimable(preview, io);
    var guard = try workspace.Guard.acquire(io, path);
    defer guard.deinit();
    if (try checkClaimable(guard.dir, io)) return;
    try guard.dir.writeFile(io, .{ .sub_path = marker_name, .data = marker, .flags = .{ .exclusive = true, .permissions = .fromMode(0o600) } });
}

fn checkClaimable(dir: std.Io.Dir, io: std.Io) !bool {
    if (try matches(dir, io, marker_name, marker)) return true;
    var buffer: [4096]u8 = undefined;
    if (try readSmall(dir, io, "installation.yaml", &buffer)) |bytes| {
        var code_name = false;
        var name = false;
        var lines = std.mem.splitScalar(u8, bytes, '\n');
        while (lines.next()) |line| {
            if (std.mem.eql(u8, line, "distribution_code_name: inkora")) code_name = true;
            if (std.mem.eql(u8, line, "distribution_name: Inkora")) name = true;
        }
        if (!code_name or !name) return error.UnmanagedWorkspace;
    } else {
        var iterable = try dir.openDir(io, ".", .{ .iterate = true });
        defer iterable.close(io);
        var iterator = iterable.iterate();
        while (try iterator.next(io)) |entry| {
            if (entry.kind != .file) return error.UnmanagedWorkspace;
            const allowed = [_][]const u8{ workspace.lock_name, "custom_phrase.txt", "custom_phrase_double.txt", "default.custom.yaml", "rime_ice.custom.yaml", "double_pinyin_flypy.custom.yaml" };
            var known = false;
            for (allowed) |file| if (std.mem.eql(u8, file, entry.name)) {
                known = true;
                break;
            };
            if (!known) return error.UnmanagedWorkspace;
        }
    }
    return false;
}

/// Offline maintenance of a marked Inkora Ice workspace. No dictionary text is
/// read or printed. All archive IDs are value-owned; no allocator is retained.
pub const Manager = struct {
    guard: workspace.Guard,

    pub fn open(io: std.Io, path: []const u8) !Manager {
        // Refuse unmarked paths before creating a lock or any other file.
        var dir = try std.Io.Dir.cwd().openDir(io, path, .{ .follow_symlinks = false });
        defer dir.close(io);
        if (!try matches(dir, io, marker_name, marker)) return error.UnmanagedWorkspace;
        var guard = try workspace.Guard.acquire(io, path);
        errdefer guard.deinit();
        if (!try matches(guard.dir, io, marker_name, marker)) return error.UnmanagedWorkspace;
        return .{ .guard = guard };
    }

    pub fn deinit(self: *Manager) void {
        self.guard.deinit();
    }

    pub fn hasLearning(self: *Manager) !bool {
        return directoryExists(self.guard.dir, self.guard.io, database);
    }

    /// Atomic rename within the workspace. Backups and custom configuration are
    /// retained. The next runtime creates an empty database without deployment.
    pub fn archive(self: *Manager) ![16]u8 {
        const io = self.guard.io;
        const dir = self.guard.dir;
        if (!try self.hasLearning()) return error.NoLearningDatabase;
        dir.createDir(io, backups, .fromMode(0o700)) catch |err| {
            if (err != error.PathAlreadyExists) return err;
        };
        var root = try dir.openDir(io, backups, .{ .follow_symlinks = false });
        defer root.close(io);
        var random: [8]u8 = undefined;
        io.random(&random);
        const id = std.fmt.bytesToHex(random, .lower);
        try root.createDir(io, &id, .fromMode(0o700));
        var backup = try root.openDir(io, &id, .{ .follow_symlinks = false });
        defer backup.close(io);
        try backup.writeFile(io, .{ .sub_path = "INKORA_LEARNING_BACKUP", .data = backup_marker, .flags = .{ .exclusive = true, .permissions = .fromMode(0o600) } });
        // Marker precedes the move, so an interrupted operation is inspectable.
        try dir.renamePreserve(database, backup, database, io);
        return id;
    }

    /// Restore an exact archived database, never merge or overwrite. If a new
    /// runtime has already created learning, archive that database first.
    pub fn restore(self: *Manager, id: []const u8) !void {
        if (!validId(id)) return error.InvalidBackupId;
        const io = self.guard.io;
        const dir = self.guard.dir;
        if (try self.hasLearning()) return error.LearningDatabaseExists;
        var root = try dir.openDir(io, backups, .{ .follow_symlinks = false });
        defer root.close(io);
        var backup = try root.openDir(io, id, .{ .follow_symlinks = false });
        defer backup.close(io);
        if (!try matches(backup, io, "INKORA_LEARNING_BACKUP", backup_marker)) return error.InvalidBackup;
        if (!try directoryExists(backup, io, database)) return error.NoLearningDatabase;
        try backup.renamePreserve(database, dir, database, io);
    }
};

pub fn validId(id: []const u8) bool {
    if (id.len != 16) return false;
    for (id) |byte| if (!(byte >= '0' and byte <= '9') and !(byte >= 'a' and byte <= 'f')) return false;
    return true;
}

fn directoryExists(dir: std.Io.Dir, io: std.Io, path: []const u8) !bool {
    var child = dir.openDir(io, path, .{ .follow_symlinks = false }) catch |err| {
        if (err == error.FileNotFound) return false;
        return err;
    };
    child.close(io);
    return true;
}

fn matches(dir: std.Io.Dir, io: std.Io, path: []const u8, expected: []const u8) !bool {
    var buffer: [4096]u8 = undefined;
    const actual = try readSmall(dir, io, path, &buffer) orelse return false;
    if (!std.mem.eql(u8, expected, actual)) return error.UnmanagedWorkspace;
    return true;
}

fn readSmall(dir: std.Io.Dir, io: std.Io, path: []const u8, buffer: []u8) !?[]const u8 {
    const file = dir.openFile(io, path, .{ .follow_symlinks = false, .allow_directory = false }) catch |err| {
        if (err == error.FileNotFound) return null;
        return err;
    };
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.kind != .file or stat.size >= buffer.len) return error.UnmanagedWorkspace;
    const n = try file.readPositionalAll(io, buffer, 0);
    return buffer[0..n];
}

test "offline archive and exact restore preserve configuration and refuse overwrites" {
    const testing = std.testing;
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const path = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    try claim(testing.io, path);
    try temp.dir.writeFile(testing.io, .{ .sub_path = "custom_phrase.txt", .data = "fixed private fixture\n" });
    try temp.dir.writeFile(testing.io, .{ .sub_path = "default.custom.yaml", .data = "patch: {}\n" });
    try temp.dir.createDirPath(testing.io, database);
    try temp.dir.writeFile(testing.io, .{ .sub_path = "rime_ice.userdb/fixed", .data = "old learning fixture\n" });
    var manager = try Manager.open(testing.io, path);
    defer manager.deinit();
    try testing.expectError(error.WouldBlock, Manager.open(testing.io, path));
    try testing.expectError(error.LearningDatabaseExists, manager.restore("0123456789abcdef"));
    const first = try manager.archive();
    try testing.expect(!try manager.hasLearning());
    try testing.expectError(error.NoLearningDatabase, manager.archive());
    try testing.expectError(error.InvalidBackupId, manager.restore("../../rime_ice"));
    try testing.expectError(error.FileNotFound, manager.restore("0123456789abcdef"));
    try testing.expect(!try manager.hasLearning());
    try manager.restore(&first);
    try testing.expect(try manager.hasLearning());
    try testing.expectError(error.LearningDatabaseExists, manager.restore(&first));
    var buffer: [128]u8 = undefined;
    try testing.expectEqualStrings("old learning fixture\n", (try readSmall(temp.dir, testing.io, "rime_ice.userdb/fixed", &buffer)).?);
    try testing.expectEqualStrings("fixed private fixture\n", (try readSmall(temp.dir, testing.io, "custom_phrase.txt", &buffer)).?);
    try testing.expectEqualStrings("patch: {}\n", (try readSmall(temp.dir, testing.io, "default.custom.yaml", &buffer)).?);
}

test "maintenance refuses unmarked directories and symlinked database paths" {
    const testing = std.testing;
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const path = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    try testing.expectError(error.UnmanagedWorkspace, Manager.open(testing.io, path));
    try testing.expectError(error.FileNotFound, temp.dir.access(testing.io, workspace.lock_name, .{}));
    try claim(testing.io, path);
    try temp.dir.createDirPath(testing.io, "unrelated");
    try temp.dir.symLink(testing.io, "unrelated", database, .{ .is_directory = true });
    var manager = try Manager.open(testing.io, path);
    defer manager.deinit();
    if (manager.archive()) |_| return error.UnexpectedArchive else |err| {
        try testing.expect(err == error.NotDir or err == error.SymLinkLoop);
    }
    try temp.dir.access(testing.io, "unrelated", .{});
}

test "foreign installation identity is refused before creating a workspace lock" {
    const testing = std.testing;
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const path = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    try temp.dir.writeFile(testing.io, .{ .sub_path = "installation.yaml", .data = "distribution_code_name: foreign\ndistribution_name: Fixture\n" });
    try testing.expectError(error.UnmanagedWorkspace, claim(testing.io, path));
    try testing.expectError(error.FileNotFound, temp.dir.access(testing.io, workspace.lock_name, .{}));
    try testing.expectError(error.FileNotFound, temp.dir.access(testing.io, marker_name, .{}));
}
