const std = @import("std");
const Config = @import("ime_config.zig").Config;
const ice = @import("../data/ice.zig");
pub const backup_root = ".inkora-preferences-backups";

/// Owns the path, exact disk snapshot and parsed strings. Editing callers borrow
/// Config strings only until reload/save/deinit; draft text needs its own storage.
pub const Document = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []u8,
    bytes: ?[]u8,
    parsed: ?std.json.Parsed(Config),

    pub fn open(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !Document {
        if (!std.fs.path.isAbsolute(path) or std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidPath;
        const owned = try allocator.dupe(u8, path);
        errdefer allocator.free(owned);
        const bytes = try Config.readBytes(allocator, io, path);
        errdefer if (bytes) |data| allocator.free(data);
        const parsed = if (bytes) |data| try Config.parse(allocator, data) else null;
        return .{ .allocator = allocator, .io = io, .path = owned, .bytes = bytes, .parsed = parsed };
    }

    pub fn deinit(self: *Document) void {
        if (self.parsed) |*parsed| parsed.deinit();
        if (self.bytes) |bytes| self.allocator.free(bytes);
        self.allocator.free(self.path);
        self.* = undefined;
    }

    /// Independent owned snapshot for a maintenance worker. Stale-save checks
    /// retain the editor's exact baseline, even if disk changes before work starts.
    pub fn clone(self: *const Document, allocator: std.mem.Allocator) !Document {
        const path = try allocator.dupe(u8, self.path);
        errdefer allocator.free(path);
        const bytes = if (self.bytes) |data| try allocator.dupe(u8, data) else null;
        errdefer if (bytes) |data| allocator.free(data);
        const parsed = if (bytes) |data| try Config.parse(allocator, data) else null;
        return .{ .allocator = allocator, .io = self.io, .path = path, .bytes = bytes, .parsed = parsed };
    }

    pub fn value(self: *const Document) Config {
        return if (self.parsed) |parsed| parsed.value else .{};
    }

    pub fn reload(self: *Document) !void {
        var next = try Document.open(self.allocator, self.io, self.path);
        std.mem.swap(Document, self, &next);
        next.deinit();
    }

    /// User-initiated maintenance only. No engine/runtime is started. Preserve
    /// exact previous bytes, refuse external edits and publish a synced file by
    /// atomic rename. Advisory locking does not control unrelated editors.
    pub fn save(self: *Document, requested: Config) !?[16]u8 {
        var next = requested;
        next.version = @import("ime_config.zig").current_version;
        try next.validate();
        if (next.dictionaries.enabled()) {
            const packages = @import("../data/dictionaries.zig");
            const root = try std.fs.path.join(self.allocator, &.{ std.fs.path.dirname(self.path).?, "dictionaries" });
            defer self.allocator.free(root);
            for (packages.catalog, 0..) |_, index| if (next.dictionaries.contains(index)) {
                const data = packages.read(self.allocator, self.io, root, index) catch return error.DictionaryNotInstalled;
                self.allocator.free(data);
            };
        }
        if (next.profile == .ice and next.shared_data != null) {
            var source = try std.Io.Dir.cwd().openDir(self.io, next.shared_data.?, .{ .follow_symlinks = false });
            defer source.close(self.io);
            try ice.verify(self.allocator, self.io, source);
        }
        const json = try std.json.Stringify.valueAlloc(self.allocator, next, .{ .whitespace = .indent_2 });
        defer self.allocator.free(json);
        if (json.len > 16 * 1024) return error.InvalidConfigurationFile;
        // Allocate the new owned snapshot before publishing. No allocation or
        // file reread is required to keep the editor state valid after success.
        const new_bytes = try self.allocator.dupe(u8, json);
        errdefer self.allocator.free(new_bytes);
        var new_parsed = try Config.parse(self.allocator, new_bytes);
        errdefer new_parsed.deinit();
        const parent = std.fs.path.dirname(self.path).?;
        const filename = std.fs.path.basename(self.path);
        try std.Io.Dir.cwd().createDirPath(self.io, parent);
        var dir = try std.Io.Dir.cwd().openDir(self.io, parent, .{ .follow_symlinks = false });
        defer dir.close(self.io);
        const lock = dir.openFile(self.io, ".inkora-preferences.lock", .{ .mode = .read_write, .follow_symlinks = false, .allow_directory = false, .lock = .exclusive, .lock_nonblocking = true }) catch |err| switch (err) {
            error.FileNotFound => try dir.createFile(self.io, ".inkora-preferences.lock", .{ .exclusive = true, .lock = .exclusive, .lock_nonblocking = true, .permissions = .fromMode(0o600) }),
            else => return err,
        };
        defer lock.close(self.io);
        if ((try lock.stat(self.io)).kind != .file) return error.InvalidConfigurationFile;
        try self.ensureUnchanged();
        if (self.bytes) |old| if (std.mem.eql(u8, old, json)) {
            new_parsed.deinit();
            self.allocator.free(new_bytes);
            return null;
        };
        dir.createDir(self.io, backup_root, .fromMode(0o700)) catch |err| {
            if (err != error.PathAlreadyExists) return err;
        };
        var root = try dir.openDir(self.io, backup_root, .{ .follow_symlinks = false });
        defer root.close(self.io);
        var random: [8]u8 = undefined;
        self.io.random(&random);
        const id = std.fmt.bytesToHex(random, .lower);
        try root.createDir(self.io, &id, .fromMode(0o700));
        var backup = try root.openDir(self.io, &id, .{ .follow_symlinks = false });
        defer backup.close(self.io);
        try writeSynced(backup, self.io, "INKORA_PREFERENCES_BACKUP", if (self.bytes != null) "Inkora preferences backup v1\nprevious: present\n" else "Inkora preferences backup v1\nprevious: absent\n");
        if (self.bytes) |old| try writeSynced(backup, self.io, "previous.json", old);
        try writeSynced(backup, self.io, "next.json", json);
        try self.ensureUnchanged();
        if (self.bytes == null) try backup.renamePreserve("next.json", dir, filename, self.io) else try backup.rename("next.json", dir, filename, self.io);
        if (self.parsed) |*old| old.deinit();
        if (self.bytes) |old| self.allocator.free(old);
        self.bytes = new_bytes;
        self.parsed = new_parsed;
        return id;
    }

    fn ensureUnchanged(self: *Document) !void {
        const current = try Config.readBytes(self.allocator, self.io, self.path);
        defer if (current) |bytes| self.allocator.free(bytes);
        if ((current != null) != (self.bytes != null)) return error.ConfigurationChanged;
        if (current) |bytes| if (!std.mem.eql(u8, bytes, self.bytes.?)) return error.ConfigurationChanged;
    }
};

fn writeSynced(dir: std.Io.Dir, io: std.Io, name: []const u8, bytes: []const u8) !void {
    const file = try dir.createFile(io, name, .{ .exclusive = true, .permissions = .fromMode(0o600) });
    defer file.close(io);
    try file.writePositionalAll(io, bytes, 0);
    try file.sync(io);
}

test "preferences migrate legacy configuration, preserve exact backup and refuse stale saves" {
    const t = std.testing;
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
    const original = "{\"version\":1,\"defaults\":{\"ascii\":true}}\n";
    try temp.dir.writeFile(t.io, .{ .sub_path = "ime.json", .data = original });
    var doc = try Document.open(t.allocator, t.io, path);
    defer doc.deinit();
    var stale = try Document.open(t.allocator, t.io, path);
    defer stale.deinit();
    var worker = try doc.clone(t.allocator);
    defer worker.deinit();
    var next = doc.value();
    next.candidate = .{ .layout = .horizontal, .appearance = .dark, .font_family = "PingFang SC", .font_size = 24 };
    const id = (try doc.save(next)).?;
    try t.expectEqual(@import("ime_config.zig").current_version, doc.value().version);
    try t.expect(doc.value().defaults.ascii);
    const saved_path = try std.fs.path.join(t.allocator, &.{ backup_root, &id, "previous.json" });
    defer t.allocator.free(saved_path);
    const saved = try temp.dir.readFileAlloc(t.io, saved_path, t.allocator, .limited(16 * 1024));
    defer t.allocator.free(saved);
    try t.expectEqualStrings(original, saved);
    try t.expectError(error.ConfigurationChanged, stale.save(.{}));
    try t.expectError(error.ConfigurationChanged, worker.save(.{}));
    try t.expectEqualStrings(original, worker.bytes.?);
    try t.expect(worker.value().defaults.ascii and worker.value().version == 1);
    try t.expect((try doc.save(doc.value())) == null);
    try stale.reload();
    try t.expectEqualStrings("PingFang SC", stale.value().candidate.font_family.?);
    try t.expectEqual(@as(f32, 24), stale.value().candidate.font_size);
}

test "preferences invalid settings and symlink destinations preserve existing bytes" {
    const t = std.testing;
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
    var doc = try Document.open(t.allocator, t.io, path);
    defer doc.deinit();
    var invalid: Config = .{};
    invalid.candidate.font_size = std.math.nan(f32);
    try t.expectError(error.InvalidCandidateSettings, doc.save(invalid));
    try t.expectError(error.FileNotFound, temp.dir.access(t.io, "ime.json", .{}));
    _ = try doc.save(.{});
    try temp.dir.writeFile(t.io, .{ .sub_path = "other.json", .data = "{}" });
    const link = try std.fs.path.join(t.allocator, &.{ parent, "link.json" });
    defer t.allocator.free(link);
    try temp.dir.symLink(t.io, "other.json", "link.json", .{});
    try t.expectError(error.InvalidConfigurationFile, Document.open(t.allocator, t.io, link));
    const other = try temp.dir.readFileAlloc(t.io, "other.json", t.allocator, .limited(100));
    defer t.allocator.free(other);
    try t.expectEqualStrings("{}", other);
}
