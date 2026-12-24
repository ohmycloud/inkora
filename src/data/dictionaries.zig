const std = @import("std");
const ice = @import("ice.zig");

pub const Selection = struct {
    rare_characters: bool = false,
    frost_base: bool = false,
    frost_ext: bool = false,
    /// Replaces the primary Chinese dictionary; the other entries supplement it.
    wanxiang: bool = false,

    pub fn contains(self: Selection, index: usize) bool {
        return switch (index) {
            0 => self.rare_characters,
            1 => self.frost_base,
            2 => self.frost_ext,
            3 => self.wanxiang,
            else => false,
        };
    }
    pub fn set(self: *Selection, index: usize, value: bool) void {
        switch (index) {
            0 => self.rare_characters = value,
            1 => self.frost_base = value,
            2 => self.frost_ext = value,
            3 => self.wanxiang = value,
            else => unreachable,
        }
    }
    pub fn enabled(self: Selection) bool {
        return self.rare_characters or self.frost_base or self.frost_ext or self.wanxiang;
    }
};

pub const Entry = struct {
    id: []const u8,
    title: []const u8,
    detail: []const u8,
    repository: []const u8,
    revision: []const u8,
    path: []const u8,
    sha256: []const u8,
    size: usize,
    version: []const u8,
    license: []const u8 = "GPL-3.0",
    license_sha256: []const u8 = license_hash,
    license_size: usize = 35149,
    characters: ?struct { path: []const u8, sha256: []const u8, size: usize } = null,
    pub fn url(self: Entry, allocator: std.mem.Allocator, path: []const u8) ![]u8 {
        return std.fmt.allocPrint(allocator, "https://raw.githubusercontent.com/{s}/{s}/{s}", .{ self.repository, self.revision, path });
    }
};

const frost_revision = "28f189bfb922fc8d9d6a1ab7d43a6f97d1311fab";
const license_hash = "3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986";
pub const catalog = [_]Entry{
    .{ .id = "rare_characters", .title = "雾凇 · 扩展字表", .detail = "补充生僻字与扩展汉字，保留基础字词。", .repository = "iDvel/rime-ice", .revision = ice.revision, .path = "cn_dicts/41448.dict.yaml", .sha256 = "39102601365554433396fa64947010f5a15e7a2c27d22f6cce4d80775919e7bc", .size = 387353, .version = "2026-07-01" },
    .{ .id = "frost_base", .title = "白霜 · 基础词汇", .detail = "补充白霜常用词；保留当前输入方案和基础词库。", .repository = "gaboolic/rime-frost", .revision = frost_revision, .path = "cn_dicts/base.dict.yaml", .sha256 = "db5825b653107eb349627d39ae74833208e06d52eb0231ce10c3bb59b94e4f86", .size = 9937947, .version = "28f189bf" },
    .{ .id = "frost_ext", .title = "白霜 · 扩展词汇", .detail = "三个字及以上的扩展词汇，按需启用。", .repository = "gaboolic/rime-frost", .revision = frost_revision, .path = "cn_dicts/ext.dict.yaml", .sha256 = "be99d72f2155e45ef57aeb7936a58d44f90e7d4000925e949934f9d7b334ab5e", .size = 7711375, .version = "28f189bf" },
    .{ .id = "wanxiang", .title = "万象 · 默认词库", .detail = "以万象字表和基础词库替换中文主词库；保留当前全拼、双拼及快捷键。", .repository = "amzxyz/rime-wanxiang", .revision = "22fe0a7ce1cd2aba7bccb465149eb7d295b36c13", .path = "dicts/jichu.dict.yaml", .sha256 = "44b1c395196dd25c8ae04b6d42ddd5fa96df839c903d5fb1d32d35696d77b25e", .size = 51871927, .version = "22fe0a7c", .license = "CC-BY-4.0", .license_sha256 = "9e5f1b3c610b9c2da5c313bf81d577a7d1acec686bdb0384edefa6df0f90cd94", .license_size = 18656, .characters = .{ .path = "dicts/zi.dict.yaml", .sha256 = "72d19be950e11a71688b1991534f35ddc9a56fcbf6692baa7524cdf8be478777", .size = 616595 } },
};

pub fn directory(allocator: std.mem.Allocator, root: []const u8, index: usize) ![]u8 {
    const entry = catalog[index];
    return std.fs.path.join(allocator, &.{ root, entry.id, entry.sha256 });
}

/// Reads only a selected, immutable Inkora package. Caller owns returned bytes.
pub fn read(allocator: std.mem.Allocator, io: std.Io, root: []const u8, index: usize) ![]u8 {
    var base = try std.Io.Dir.cwd().openDir(io, root, .{ .follow_symlinks = false });
    defer base.close(io);
    var identity = try base.openDir(io, catalog[index].id, .{ .follow_symlinks = false });
    defer identity.close(io);
    var dir = try identity.openDir(io, catalog[index].sha256, .{ .follow_symlinks = false, .iterate = true });
    defer dir.close(io);
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .file or (!std.mem.eql(u8, entry.name, "table.dict.yaml") and !std.mem.eql(u8, entry.name, "LICENSE") and !std.mem.eql(u8, entry.name, "SOURCE.json") and !(catalog[index].characters != null and std.mem.eql(u8, entry.name, "characters.dict.yaml")))) return error.DictionaryPackageMismatch;
    }
    const license = try regularBytes(allocator, io, dir, "LICENSE", catalog[index].license_size);
    defer allocator.free(license);
    ice.verifyBytes(catalog[index].license_sha256, license) catch return error.DictionaryPackageMismatch;
    if (catalog[index].characters) |part| {
        const characters = try regularBytes(allocator, io, dir, "characters.dict.yaml", part.size);
        defer allocator.free(characters);
        try verifyCharacters(index, characters);
    }
    const metadata = try regularBytes(allocator, io, dir, "SOURCE.json", 4096);
    defer allocator.free(metadata);
    const expected = try sourceJson(allocator, index);
    defer allocator.free(expected);
    if (!std.mem.eql(u8, expected, metadata)) return error.DictionaryPackageMismatch;
    const bytes = try regularBytes(allocator, io, dir, "table.dict.yaml", catalog[index].size);
    errdefer allocator.free(bytes);
    try validate(index, bytes);
    return bytes;
}

pub fn available(allocator: std.mem.Allocator, io: std.Io, root: []const u8, index: usize) bool {
    const bytes = read(allocator, io, root, index) catch return false;
    allocator.free(bytes);
    return true;
}

pub fn validate(index: usize, bytes: []const u8) !void {
    if (bytes.len != catalog[index].size or !std.unicode.utf8ValidateSlice(bytes)) return error.DictionaryPackageMismatch;
    ice.verifyBytes(catalog[index].sha256, bytes) catch return error.DictionaryPackageMismatch;
}

fn verifyCharacters(index: usize, bytes: []const u8) !void {
    const part = catalog[index].characters orelse return error.DictionaryPackageMismatch;
    if (bytes.len != part.size or !std.unicode.utf8ValidateSlice(bytes)) return error.DictionaryPackageMismatch;
    ice.verifyBytes(part.sha256, bytes) catch return error.DictionaryPackageMismatch;
}

/// Caller owns the verified companion table. The complete package is checked
/// first, so a valid word table cannot conceal missing/tampered character data.
pub fn readCharacters(allocator: std.mem.Allocator, io: std.Io, root: []const u8, index: usize) ![]u8 {
    const table = try read(allocator, io, root, index);
    defer allocator.free(table);
    var base = try std.Io.Dir.cwd().openDir(io, root, .{ .follow_symlinks = false });
    defer base.close(io);
    var identity = try base.openDir(io, catalog[index].id, .{ .follow_symlinks = false });
    defer identity.close(io);
    var dir = try identity.openDir(io, catalog[index].sha256, .{ .follow_symlinks = false });
    defer dir.close(io);
    const bytes = try regularBytes(allocator, io, dir, "characters.dict.yaml", catalog[index].characters.?.size);
    errdefer allocator.free(bytes);
    try verifyCharacters(index, bytes);
    return bytes;
}

/// Explicit maintenance/network action, never used by engine initialization or
/// key processing. Staging survives failures; immutable versions are not replaced.
/// Download ownership is serialized across settings windows/CLI processes.
pub fn install(allocator: std.mem.Allocator, io: std.Io, root: []const u8, index: usize) !void {
    if (!std.fs.path.isAbsolute(root) or index >= catalog.len) return error.InvalidArguments;
    try std.Io.Dir.cwd().createDirPath(io, root);
    var parent = try std.Io.Dir.cwd().openDir(io, root, .{ .follow_symlinks = false });
    defer parent.close(io);
    const lock = parent.openFile(io, ".download.lock", .{ .mode = .read_write, .follow_symlinks = false, .allow_directory = false, .lock = .exclusive, .lock_nonblocking = true }) catch |err| switch (err) {
        error.FileNotFound => try parent.createFile(io, ".download.lock", .{ .exclusive = true, .lock = .exclusive, .lock_nonblocking = true, .permissions = .fromMode(0o600) }),
        else => return err,
    };
    defer lock.close(io);
    if ((try lock.stat(io)).kind != .file) return error.DictionaryPackageMismatch;
    const entry = catalog[index];
    parent.createDir(io, entry.id, .fromMode(0o700)) catch |err| if (err != error.PathAlreadyExists) return err;
    var identity = try parent.openDir(io, entry.id, .{ .follow_symlinks = false });
    defer identity.close(io);
    if (identity.statFile(io, entry.sha256, .{ .follow_symlinks = false })) |stat| {
        if (stat.kind != .directory) return error.DictionaryPackageMismatch;
        if (read(allocator, io, root, index)) |bytes| {
            allocator.free(bytes);
            return;
        } else |err| {
            if (err == error.OutOfMemory) return err;
            // Preserve a damaged version before an explicit repair download.
            var rejected_id: [8]u8 = undefined;
            io.random(&rejected_id);
            const rejected = try std.fmt.allocPrint(allocator, ".rejected-{s}-{s}", .{ entry.id, std.fmt.bytesToHex(rejected_id, .lower) });
            defer allocator.free(rejected);
            try identity.renamePreserve(entry.sha256, parent, rejected, io);
        }
    } else |err| if (err != error.FileNotFound) return err;
    var random: [8]u8 = undefined;
    io.random(&random);
    const stage = try std.fmt.allocPrint(allocator, "{s}/.downloading-{s}-{s}", .{ root, catalog[index].id, std.fmt.bytesToHex(random, .lower) });
    defer allocator.free(stage);
    try std.Io.Dir.cwd().createDir(io, stage, .fromMode(0o700));
    var dir = try std.Io.Dir.cwd().openDir(io, stage, .{ .follow_symlinks = false });
    defer dir.close(io);
    try fetch(allocator, io, stage, index, catalog[index].path, "table.dict.yaml", catalog[index].size);
    try fetch(allocator, io, stage, index, "LICENSE", "LICENSE", entry.license_size);
    if (entry.characters) |part| try fetch(allocator, io, stage, index, part.path, "characters.dict.yaml", part.size);
    const metadata = try sourceJson(allocator, index);
    defer allocator.free(metadata);
    try dir.writeFile(io, .{ .sub_path = "SOURCE.json", .data = metadata, .flags = .{ .exclusive = true, .permissions = .fromMode(0o600) } });
    // Validate every file before publishing the version directory.
    const table = try regularBytes(allocator, io, dir, "table.dict.yaml", catalog[index].size);
    defer allocator.free(table);
    try validate(index, table);
    const license = try regularBytes(allocator, io, dir, "LICENSE", entry.license_size);
    defer allocator.free(license);
    ice.verifyBytes(entry.license_sha256, license) catch return error.DictionaryPackageMismatch;
    if (entry.characters) |part| {
        const characters = try regularBytes(allocator, io, dir, "characters.dict.yaml", part.size);
        defer allocator.free(characters);
        try verifyCharacters(index, characters);
    }
    try parent.renamePreserve(std.fs.path.basename(stage), identity, entry.sha256, io);
}

fn fetch(allocator: std.mem.Allocator, io: std.Io, stage: []const u8, index: usize, remote: []const u8, local: []const u8, limit: usize) !void {
    const url = try catalog[index].url(allocator, remote);
    defer allocator.free(url);
    const path = try std.fs.path.join(allocator, &.{ stage, local });
    defer allocator.free(path);
    const bound = try std.fmt.allocPrint(allocator, "{d}", .{limit});
    defer allocator.free(bound);
    const result = try std.process.run(allocator, io, .{
        .argv = &.{ "/usr/bin/curl", "--proto", "=https", "--proto-redir", "=https", "--location", "--max-redirs", "3", "--fail", "--silent", "--show-error", "--connect-timeout", "20", "--max-time", "300", "--max-filesize", bound, "--output", path, "--url", url },
        .stdout_limit = .limited(4096),
        .stderr_limit = .limited(8192),
        .timeout = (std.Io.Timeout{ .duration = .{ .clock = .awake, .raw = .fromSeconds(310) } }).toDeadline(io),
    });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    if (!result.term.success()) return error.DictionaryDownloadFailed;
}

fn sourceJson(allocator: std.mem.Allocator, index: usize) ![]u8 {
    const entry = catalog[index];
    if (entry.characters != null) return std.json.Stringify.valueAlloc(allocator, .{ .format = 1, .package = .{
        .id = entry.id,
        .repository = entry.repository,
        .revision = entry.revision,
        .path = entry.path,
        .sha256 = entry.sha256,
        .size = entry.size,
        .characters = entry.characters,
    }, .license = entry.license, .license_sha256 = entry.license_sha256 }, .{ .whitespace = .indent_2 });
    // Provenance is stable across UI wording/localization changes.
    return std.json.Stringify.valueAlloc(allocator, .{ .format = 1, .package = .{
        .id = entry.id,
        .repository = entry.repository,
        .revision = entry.revision,
        .path = entry.path,
        .sha256 = entry.sha256,
        .size = entry.size,
    }, .license = "GPL-3.0", .license_sha256 = license_hash }, .{ .whitespace = .indent_2 });
}

pub fn regularBytes(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8, limit: usize) ![]u8 {
    const file = try dir.openFile(io, name, .{ .follow_symlinks = false, .allow_directory = false });
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.kind != .file or stat.size > limit) return error.DictionaryPackageMismatch;
    const bytes = try allocator.alloc(u8, @intCast(stat.size));
    errdefer allocator.free(bytes);
    if (try file.readPositionalAll(io, bytes, 0) != bytes.len) return error.DictionaryPackageMismatch;
    return bytes;
}

test "catalog rejects partial or tampered dictionaries without publication" {
    try std.testing.expectError(error.DictionaryPackageMismatch, validate(0, "not a dictionary"));
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    try std.testing.expect(!available(std.testing.allocator, std.testing.io, root, 0));
    try std.testing.expect(!available(std.testing.allocator, std.testing.io, root, 1));
}

test "download locks and symbolic package directories refuse work before networking" {
    const t = std.testing;
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(root);
    const lock = try temp.dir.createFile(t.io, ".download.lock", .{ .exclusive = true, .lock = .exclusive });
    defer lock.close(t.io);
    try t.expectError(error.WouldBlock, install(t.allocator, t.io, root, 0));
    try temp.dir.createDir(t.io, "outside", .default_dir);
    try temp.dir.symLink(t.io, "outside", catalog[0].id, .{});
    try t.expect(!available(t.allocator, t.io, root, 0));
    try temp.dir.access(t.io, "outside", .{});
}
