const std = @import("std");
const learning = @import("learning.zig");

pub const Schema = enum { rime_ice, double_pinyin_flypy };
pub const max_bytes = 1024 * 1024;
pub const backup_root = ".inkora-phrase-backups";

pub fn fileName(schema: Schema) []const u8 {
    return if (schema == .rime_ice) "custom_phrase.txt" else "custom_phrase_double.txt";
}

/// Owns canonical UTF-8 bytes independently of the source. Only fixed schema
/// filenames are writable; callers retain the offline Manager/workspace guard.
pub const Prepared = struct {
    allocator: std.mem.Allocator,
    schema: Schema,
    bytes: []u8,
    entries: usize,

    pub fn init(allocator: std.mem.Allocator, schema: Schema, source: []const u8) !Prepared {
        if (source.len > max_bytes) return error.PhraseTableTooLarge;
        if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidPhraseTable;
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(allocator);
        const header = try std.fmt.allocPrint(allocator, "# Rime table\n# coding: utf-8\n#@/db_name\t{s}\n#@/db_type\ttabledb\n# Inkora private phrases; use offline import to preserve a backup.\n", .{fileName(schema)});
        defer allocator.free(header);
        try out.appendSlice(allocator, header);
        // Duplicate keys borrow source bytes only until this function returns.
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        defer seen.deinit(allocator);
        const input = if (std.mem.startsWith(u8, source, "\xef\xbb\xbf")) source[3..] else source;
        var lines = std.mem.splitScalar(u8, input, '\n');
        var count: usize = 0;
        while (lines.next()) |raw| {
            const line = if (std.mem.endsWith(u8, raw, "\r")) raw[0 .. raw.len - 1] else raw;
            if (line.len == 0) continue;
            if (line[0] == '#') {
                if (count != 0) return error.InvalidPhraseTable;
                continue; // Source metadata never controls the output filename.
            }
            var fields = std.mem.splitScalar(u8, line, '\t');
            const phrase = fields.next().?;
            const code = fields.next() orelse return error.InvalidPhraseTable;
            const weight_text = fields.next();
            if (fields.next() != null or phrase.len == 0 or phrase.len > 4096 or code.len == 0 or code.len > 64)
                return error.InvalidPhraseTable;
            for (phrase) |byte| if (byte < 0x20 or byte == 0x7f) return error.InvalidPhraseTable;
            // A deliberate, predictable subset of Rime table codes. Multiple
            // phrases can share a code; duplicate phrase/code pairs are refused.
            for (code) |byte| if (!std.ascii.isAlphabetic(byte)) return error.InvalidPhraseTable;
            var weight: u32 = 0;
            if (weight_text) |text| {
                for (text) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidPhraseTable;
                if (text.len != 0) weight = std.fmt.parseInt(u32, text, 10) catch return error.InvalidPhraseTable;
            }
            // Pinned table_db.cc uses stoi and adds one before conversion.
            if (weight > std.math.maxInt(i32) - 1) return error.InvalidPhraseTable;
            const pair = line[0 .. phrase.len + 1 + code.len];
            if ((try seen.getOrPut(allocator, pair)).found_existing) return error.DuplicatePhrase;
            count += 1;
            if (count > 10_000) return error.PhraseTableTooLarge;
            const row = try std.fmt.allocPrint(allocator, "{s}\t{s}\t{d}\n", .{ phrase, code, weight });
            defer allocator.free(row);
            try out.appendSlice(allocator, row);
            if (out.items.len > max_bytes) return error.PhraseTableTooLarge;
        }
        if (count == 0) return error.EmptyPhraseTable;
        return .{ .allocator = allocator, .schema = schema, .bytes = try out.toOwnedSlice(allocator), .entries = count };
    }

    pub fn deinit(self: *Prepared) void {
        self.allocator.free(self.bytes);
        self.* = undefined;
    }

    pub fn inspect(self: *const Prepared, manager: *learning.Manager) !struct { present: bool, identical: bool } {
        const previous = try readFile(self.allocator, manager.guard.io, manager.guard.dir, fileName(self.schema));
        defer if (previous) |bytes| self.allocator.free(bytes);
        return .{ .present = previous != null, .identical = if (previous) |bytes| std.mem.eql(u8, bytes, self.bytes) else false };
    }

    /// Preserve the exact prior bytes before atomic publication. Null means the
    /// current canonical file already matches; no backup is created in that case.
    /// Files are synced before rename; this is not a power-loss transaction.
    pub fn apply(self: *const Prepared, manager: *learning.Manager) !?[16]u8 {
        const io = manager.guard.io;
        const dir = manager.guard.dir;
        const target = fileName(self.schema);
        const previous = try readFile(self.allocator, io, dir, target);
        defer if (previous) |bytes| self.allocator.free(bytes);
        if (previous) |bytes| if (std.mem.eql(u8, bytes, self.bytes)) return null;
        dir.createDir(io, backup_root, .fromMode(0o700)) catch |err| {
            if (err != error.PathAlreadyExists) return err;
        };
        var root = try dir.openDir(io, backup_root, .{ .follow_symlinks = false });
        defer root.close(io);
        var random: [8]u8 = undefined;
        io.random(&random);
        const id = std.fmt.bytesToHex(random, .lower);
        try root.createDir(io, &id, .fromMode(0o700));
        var backup = try root.openDir(io, &id, .{ .follow_symlinks = false });
        defer backup.close(io);
        const marker = try std.fmt.allocPrint(self.allocator, "Inkora phrase import v1\nschema: {s}\nprevious: {s}\n", .{ @tagName(self.schema), if (previous != null) "present" else "absent" });
        defer self.allocator.free(marker);
        try writeSynced(backup, io, "INKORA_PHRASE_BACKUP", marker);
        if (previous) |bytes| try writeSynced(backup, io, "previous.txt", bytes);
        try writeSynced(backup, io, "next.txt", self.bytes);
        // Catch changes made by an editor that does not honor Inkora's lock.
        // Such programs must remain closed throughout offline maintenance.
        const current = try readFile(self.allocator, io, dir, target);
        defer if (current) |bytes| self.allocator.free(bytes);
        if ((previous != null) != (current != null)) return error.PhraseFileChanged;
        if (previous) |bytes| if (!std.mem.eql(u8, bytes, current.?)) return error.PhraseFileChanged;
        if (previous != null) try backup.rename("next.txt", dir, target, io) else try backup.renamePreserve("next.txt", dir, target, io);
        return id;
    }
};

/// Caller owns the result. Refuse symlinks, special files and oversized content;
/// growth/shrinkage during the bounded read is reported rather than truncated.
pub fn readFile(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, path: []const u8) !?[]u8 {
    // Inspect before opening: a read-only open of a named pipe can block before
    // the descriptor-level check. External editors must still remain closed.
    const before = dir.statFile(io, path, .{ .follow_symlinks = false }) catch |err| {
        if (err == error.FileNotFound) return null;
        return err;
    };
    if (before.kind != .file) return error.InvalidPhraseFile;
    const file = dir.openFile(io, path, .{ .follow_symlinks = false, .allow_directory = false }) catch |err| {
        if (err == error.FileNotFound) return null;
        return err;
    };
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.kind != .file) return error.InvalidPhraseFile;
    if (stat.size > max_bytes) return error.PhraseTableTooLarge;
    const bytes = try allocator.alloc(u8, @as(usize, @intCast(stat.size)) + 1);
    errdefer allocator.free(bytes);
    const n = try file.readPositionalAll(io, bytes, 0);
    if (n != stat.size) return error.PhraseFileChanged;
    return try allocator.realloc(bytes, n);
}

fn writeSynced(dir: std.Io.Dir, io: std.Io, name: []const u8, bytes: []const u8) !void {
    const file = try dir.createFile(io, name, .{ .exclusive = true, .permissions = .fromMode(0o600) });
    defer file.close(io);
    try file.writePositionalAll(io, bytes, 0);
    try file.sync(io);
}

test "phrase preparation owns canonical UTF-8 and fixes schema metadata" {
    const testing = std.testing;
    var input = "\xef\xbb\xbf#@/db_name\tforeign.txt\r\n墨珂短语\tinkora\t100\r\n第二项\tinkora\r\n".*;
    var prepared = try Prepared.init(testing.allocator, .double_pinyin_flypy, &input);
    defer prepared.deinit();
    @memset(&input, 0);
    try testing.expectEqual(@as(usize, 2), prepared.entries);
    try testing.expect(std.mem.indexOf(u8, prepared.bytes, "#@/db_name\tcustom_phrase_double.txt\n") != null);
    try testing.expect(std.mem.indexOf(u8, prepared.bytes, "墨珂短语\tinkora\t100\n第二项\tinkora\t0\n") != null);
    try testing.expect(std.mem.indexOf(u8, prepared.bytes, "foreign") == null);
}

test "phrase preparation rejects ambiguous, unsafe and empty tables" {
    const testing = std.testing;
    for ([_][]const u8{ "短语", "短语\t../code", "短语\tcode\t-1", "短语\tcode\t1.2", "短语\tcode\t2147483647", "短语\tcode\t1\textra", "\x00\tcode", "\xff\tcode", "短语\tcode\n# late comment" }) |input| {
        try testing.expectError(error.InvalidPhraseTable, Prepared.init(testing.allocator, .rime_ice, input));
    }
    try testing.expectError(error.DuplicatePhrase, Prepared.init(testing.allocator, .rime_ice, "短语\tcode\t1\n短语\tcode\t2\n"));
    try testing.expectError(error.EmptyPhraseTable, Prepared.init(testing.allocator, .rime_ice, "# header only\n"));
    const huge = try testing.allocator.alloc(u8, max_bytes + 1);
    defer testing.allocator.free(huge);
    @memset(huge, 'a');
    try testing.expectError(error.PhraseTableTooLarge, Prepared.init(testing.allocator, .rime_ice, huge));
}

test "offline phrase publication preserves exact previous bytes and unrelated files" {
    const testing = std.testing;
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const path = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    try learning.claim(testing.io, path);
    const old = "# original fixture\n旧短语\tinkora\t7\n";
    try temp.dir.writeFile(testing.io, .{ .sub_path = "custom_phrase.txt", .data = old });
    try temp.dir.writeFile(testing.io, .{ .sub_path = "custom_phrase_double.txt", .data = "double fixture" });
    try temp.dir.writeFile(testing.io, .{ .sub_path = "default.custom.yaml", .data = "patch: {}\n" });
    try temp.dir.createDirPath(testing.io, "rime_ice.userdb");
    try temp.dir.writeFile(testing.io, .{ .sub_path = "rime_ice.userdb/fixed", .data = "learning fixture" });
    var prepared = try Prepared.init(testing.allocator, .rime_ice, "新短语\tinkora\t100\n");
    defer prepared.deinit();
    var manager = try learning.Manager.open(testing.io, path);
    defer manager.deinit();
    try testing.expectError(error.WouldBlock, learning.Manager.open(testing.io, path));
    try testing.expect((try prepared.inspect(&manager)).present);
    try testing.expectError(error.FileNotFound, temp.dir.access(testing.io, backup_root, .{}));
    const id = (try prepared.apply(&manager)).?;
    const backup = try std.fs.path.join(testing.allocator, &.{ backup_root, &id, "previous.txt" });
    defer testing.allocator.free(backup);
    const saved = (try readFile(testing.allocator, testing.io, temp.dir, backup)).?;
    defer testing.allocator.free(saved);
    try testing.expectEqualStrings(old, saved);
    try testing.expect((try prepared.inspect(&manager)).identical);
    try testing.expect((try prepared.apply(&manager)) == null);
    for ([_][2][]const u8{ .{ "custom_phrase_double.txt", "double fixture" }, .{ "default.custom.yaml", "patch: {}\n" }, .{ "rime_ice.userdb/fixed", "learning fixture" } }) |entry| {
        const bytes = (try readFile(testing.allocator, testing.io, temp.dir, entry[0])).?;
        defer testing.allocator.free(bytes);
        try testing.expectEqualStrings(entry[1], bytes);
    }
}

test "phrase publication refuses symlinked targets and backup directories" {
    const testing = std.testing;
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const path = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    try learning.claim(testing.io, path);
    try temp.dir.writeFile(testing.io, .{ .sub_path = "unrelated.txt", .data = "unchanged fixture" });
    try temp.dir.symLink(testing.io, "unrelated.txt", "custom_phrase.txt", .{});
    var manager = try learning.Manager.open(testing.io, path);
    defer manager.deinit();
    var full = try Prepared.init(testing.allocator, .rime_ice, "短语\tinkora\n");
    defer full.deinit();
    try testing.expectError(error.InvalidPhraseFile, full.apply(&manager));
    try testing.expectError(error.FileNotFound, temp.dir.access(testing.io, backup_root, .{}));
    try temp.dir.createDirPath(testing.io, "unrelated");
    try temp.dir.symLink(testing.io, "unrelated", backup_root, .{ .is_directory = true });
    var double = try Prepared.init(testing.allocator, .double_pinyin_flypy, "短语\tinkora\n");
    defer double.deinit();
    if (double.apply(&manager)) |_| return error.UnexpectedPublication else |err| {
        try testing.expect(err == error.SymLinkLoop or err == error.NotDir);
    }
    try testing.expectError(error.FileNotFound, temp.dir.access(testing.io, "custom_phrase_double.txt", .{}));
    const unchanged = (try readFile(testing.allocator, testing.io, temp.dir, "unrelated.txt")).?;
    defer testing.allocator.free(unchanged);
    try testing.expectEqualStrings("unchanged fixture", unchanged);
}
