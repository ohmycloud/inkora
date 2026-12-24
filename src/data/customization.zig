const std = @import("std");
const ice = @import("ice.zig");
const dictionaries = @import("dictionaries.zig");
const workspace = @import("../storage/workspace.zig");
const marker = "# Inkora managed spelling/dictionary settings v1\n";

pub const Settings = struct {
    profile: @import("../core/ime_config.zig").Profile,
    fuzzy: @import("../core/fuzzy.zig").Settings = .{},
    dictionaries: dictionaries.Selection = .{},
    english: @import("../core/typing.zig").English = .{},
    typos: @import("../core/typing.zig").Typos = .{},
    /// Borrowed only during initialization. Never used for network access.
    downloads: ?[]const u8 = null,
};

/// Startup maintenance under the runtime's still-held private workspace guard.
/// Only fixed Inkora-generated names are written. Foreign customizations are
/// refused; changed managed files retain exact historical bytes, including when
/// disabling every setting. Private phrases and learned databases are untouched.
pub fn apply(allocator: std.mem.Allocator, guard: *workspace.Guard, shared: []const u8, settings: Settings) !void {
    const io = guard.io;
    const dir = guard.dir;
    if (settings.dictionaries.enabled()) {
        const root = settings.downloads orelse return error.DictionaryNotInstalled;
        // Validate all packages before the first publication.
        for (dictionaries.catalog, 0..) |_, index| if (settings.dictionaries.contains(index)) {
            const data = dictionaries.read(allocator, io, root, index) catch return error.DictionaryNotInstalled;
            allocator.free(data);
        };
        for (dictionaries.catalog, 0..) |entry, index| if (settings.dictionaries.contains(index)) {
            const data = try dictionaries.read(allocator, io, root, index);
            defer allocator.free(data);
            const name = try std.fmt.allocPrint(allocator, "inkora_dicts/{s}.dict.yaml", .{entry.id});
            defer allocator.free(name);
            const owned = try std.mem.concat(allocator, u8, &.{ marker, data });
            defer allocator.free(owned);
            try writeManaged(allocator, io, dir, name, owned);
            if (entry.characters != null) {
                const characters = try dictionaries.readCharacters(allocator, io, root, index);
                defer allocator.free(characters);
                const managed = try std.mem.concat(allocator, u8, &.{ marker, characters });
                defer allocator.free(managed);
                try writeManaged(allocator, io, dir, "inkora_dicts/wanxiang_characters.dict.yaml", managed);
            }
        };
        const composite = try dictionary(allocator, io, shared, settings);
        defer allocator.free(composite);
        try writeManaged(allocator, io, dir, if (settings.dictionaries.wanxiang) "inkora_wanxiang.dict.yaml" else if (settings.profile == .ice) "inkora_ice.dict.yaml" else "inkora_pinyin.dict.yaml", composite);
    }
    if (settings.profile == .ice) {
        try schema(allocator, io, dir, "rime_ice.custom.yaml", settings, false);
        try schema(allocator, io, dir, "double_pinyin_flypy.custom.yaml", settings, true);
    } else try schema(allocator, io, dir, "inkora_pinyin.custom.yaml", settings, false);
}

fn schema(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8, settings: Settings, flypy: bool) !void {
    const previous = try readOptional(allocator, io, dir, name);
    defer if (previous) |bytes| allocator.free(bytes);
    const active = settings.dictionaries.enabled() or (!flypy and (settings.fuzzy.enabled() or settings.typos.enabled())) or (settings.profile == .ice and !std.meta.eql(settings.english, @import("../core/typing.zig").English{}));
    if (!active and (previous == null or !std.mem.startsWith(u8, previous.?, marker))) return;
    if (previous) |bytes| if (!std.mem.startsWith(u8, bytes, marker)) return error.CustomizationConflict;
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try out.writer.writeAll(marker ++ "patch:\n");
    if (settings.profile == .ice) {
        // A user custom file shadows the shared one; retain all v3 adapters.
        const compatibility = ice.generated[3].data;
        const start = (std.mem.indexOf(u8, compatibility, "patch:\n") orelse unreachable) + "patch:\n".len;
        var lines = std.mem.splitScalar(u8, compatibility[start..], '\n');
        while (lines.next()) |line| {
            if (!std.meta.eql(settings.english, @import("../core/typing.zig").English{}) and std.mem.indexOf(u8, line, "engine/translators/@") != null) continue;
            if (line.len != 0) try out.writer.print("{s}\n", .{line});
        }
        if (!std.meta.eql(settings.english, @import("../core/typing.zig").English{})) {
            try out.writer.writeAll("  engine/translators:\n");
            const translators = [_][]const u8{ "punct_translator", "script_translator", "lua_translator@*date_translator", "lua_translator@*lunar", "lua_translator@*uuid", "table_translator@custom_phrase", "table_translator@melt_eng", "table_translator@cn_en", "table_translator@radical_lookup", "lua_translator@*inkora_unicode", "lua_translator@*number_translator", "lua_translator@*inkora_calc", "lua_translator@*force_gc" };
            for (translators, 0..) |translator, i| {
                if ((i == 6 and !settings.english.words) or (i == 7 and !settings.english.mixed)) continue;
                try out.writer.print("    - '{s}'\n", .{translator});
            }
            try out.writer.print("  melt_eng/enable_completion: {}\n", .{settings.english.completion});
        }
    }
    if (settings.dictionaries.wanxiang) {
        // Public Rime algebra normalizes spelling before the existing full/
        // Flypy rules. The pinned dictionary bytes and weights stay unchanged.
        try out.writer.writeAll("  speller/algebra/0+:\n    - 'xlit/āáǎàēéěèīíǐìōóǒòūúǔùüǖǘǚǜńňǹḿ/aaaaeeeeiiiioooouuuuvvvvvnnnm/'\n    - 'xform/[̄̀]//'\n    - 'xform/^ng$/eng/'\n    - 'xform/^n$/en/'\n    - 'xform/^m$/me/'\n");
    }
    if (!flypy) {
        const rules = try settings.fuzzy.patch(allocator);
        defer allocator.free(rules);
        // Both normalizing and fuzzy rules share one YAML append operation.
        const header = "  speller/algebra/0+:\n";
        try out.writer.writeAll(if (settings.dictionaries.wanxiang and std.mem.startsWith(u8, rules, header)) rules[header.len..] else rules);
        const typos = try @import("../core/typing.zig").patch(allocator, settings.typos);
        defer allocator.free(typos);
        try out.writer.writeAll(typos);
    }
    if (settings.profile == .ice and settings.dictionaries.wanxiang) try out.writer.writeAll("  radical_reverse_lookup/dictionary: inkora_wanxiang\n");
    if (settings.dictionaries.enabled()) {
        try out.writer.print("  translator/dictionary: {s}\n  translator/user_dict: {s}\n", .{
            if (settings.dictionaries.wanxiang) "inkora_wanxiang" else if (settings.profile == .ice) "inkora_ice" else "inkora_pinyin",
            if (settings.profile == .ice) "rime_ice" else "pinyin_simp",
        });
    }
    // Empty bootstrap patches must remain a YAML map when switches are disabled.
    if (settings.profile == .bootstrap and !active) try out.writer.writeAll("  {}\n");
    if (previous == null or !std.mem.eql(u8, previous.?, out.written())) {
        // Pinned Rime compares source mtimes in whole seconds. Archive only the
        // derived schema before publication, so rapid on/off changes rebuild
        // reliably without sleeping, deleting caches or touching learned data.
        try archiveCompiled(allocator, io, dir, name);
    }
    try writeManaged(allocator, io, dir, name, out.written());
}

fn archiveCompiled(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, custom: []const u8) !void {
    var build = dir.openDir(io, "build", .{ .follow_symlinks = false }) catch |err| {
        if (err == error.FileNotFound) return;
        return err;
    };
    defer build.close(io);
    const filename = try std.fmt.allocPrint(allocator, "{s}.schema.yaml", .{custom[0 .. custom.len - ".custom.yaml".len]});
    defer allocator.free(filename);
    const stat = build.statFile(io, filename, .{ .follow_symlinks = false }) catch |err| {
        if (err == error.FileNotFound) return;
        return err;
    };
    if (stat.kind != .file) return error.CustomizationConflict;
    try dir.createDirPath(io, ".inkora-customization-backups");
    var root = try dir.openDir(io, ".inkora-customization-backups", .{ .follow_symlinks = false });
    defer root.close(io);
    var random: [8]u8 = undefined;
    io.random(&random);
    const id = std.fmt.bytesToHex(random, .lower);
    try root.createDir(io, &id, .fromMode(0o700));
    var backup = try root.openDir(io, &id, .{ .follow_symlinks = false });
    defer backup.close(io);
    try synced(backup, io, "TARGET", filename);
    try build.renamePreserve(filename, backup, "compiled-schema.yaml", io);
}

fn dictionary(allocator: std.mem.Allocator, io: std.Io, shared: []const u8, settings: Settings) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try out.writer.writeAll(marker);
    if (settings.dictionaries.wanxiang) {
        try out.writer.writeAll("# Wanxiang data by amzxyz and contributors, CC-BY-4.0.\n# Original source, LICENSE and hashes remain in the selected package.\n---\nname: inkora_wanxiang\nversion: '22fe0a7c'\nsort: by_weight\nuse_preset_vocabulary: false\nimport_tables:\n  - inkora_dicts/wanxiang_characters\n  - inkora_dicts/wanxiang\n");
        for (dictionaries.catalog, 0..) |entry, index| if (index != 3 and settings.dictionaries.contains(index)) try out.writer.print("  - inkora_dicts/{s}\n", .{entry.id});
        try out.writer.writeAll("...\n");
    } else if (settings.profile == .ice) {
        var source = try std.Io.Dir.cwd().openDir(io, shared, .{ .follow_symlinks = false });
        defer source.close(io);
        const original = try dictionaries.regularBytes(allocator, io, source, "rime_ice.dict.yaml", 64 * 1024);
        defer allocator.free(original);
        const name = std.mem.indexOf(u8, original, "name: rime_ice\n") orelse return error.IceDataMismatch;
        const end = std.mem.indexOf(u8, original, "\n...\n") orelse return error.IceDataMismatch;
        try out.writer.writeAll(original[0..name]);
        try out.writer.writeAll("name: inkora_ice\n");
        try out.writer.writeAll(original[name + "name: rime_ice\n".len .. end]);
        for (dictionaries.catalog, 0..) |entry, index| if (settings.dictionaries.contains(index)) try out.writer.print("\n  - inkora_dicts/{s}", .{entry.id});
        try out.writer.writeAll(original[end..]);
    } else {
        try out.writer.writeAll("---\nname: inkora_pinyin\nversion: '1'\nsort: by_weight\nimport_tables:\n  - pinyin_simp\n");
        for (dictionaries.catalog, 0..) |entry, index| if (settings.dictionaries.contains(index)) try out.writer.print("  - inkora_dicts/{s}\n", .{entry.id});
        try out.writer.writeAll("...\n");
    }
    return out.toOwnedSlice();
}

fn readOptional(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8) !?[]u8 {
    return dictionaries.regularBytes(allocator, io, dir, name, 128 * 1024 * 1024) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
}

fn writeManaged(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8, bytes: []const u8) !void {
    if (std.fs.path.dirname(name)) |parent| {
        dir.createDir(io, parent, .fromMode(0o700)) catch |err| if (err != error.PathAlreadyExists) return err;
        var child = try dir.openDir(io, parent, .{ .follow_symlinks = false });
        defer child.close(io);
        return writeManaged(allocator, io, child, std.fs.path.basename(name), bytes);
    }
    const old = try readOptional(allocator, io, dir, name);
    defer if (old) |data| allocator.free(data);
    if (old) |data| {
        if (!std.mem.startsWith(u8, data, marker)) return error.CustomizationConflict;
        if (std.mem.eql(u8, data, bytes)) return;
    }
    try dir.createDirPath(io, ".inkora-customization-backups");
    var root = try dir.openDir(io, ".inkora-customization-backups", .{ .follow_symlinks = false });
    defer root.close(io);
    var random: [8]u8 = undefined;
    io.random(&random);
    const id = std.fmt.bytesToHex(random, .lower);
    try root.createDir(io, &id, .fromMode(0o700));
    var backup = try root.openDir(io, &id, .{ .follow_symlinks = false });
    defer backup.close(io);
    try backup.writeFile(io, .{ .sub_path = "TARGET", .data = name, .flags = .{ .exclusive = true, .permissions = .fromMode(0o600) } });
    if (old) |data| try synced(backup, io, "previous", data);
    try synced(backup, io, "next", bytes);
    if (std.fs.path.dirname(name)) |parent| try dir.createDirPath(io, parent);
    if (old == null) try backup.renamePreserve("next", dir, name, io) else try backup.rename("next", dir, name, io);
}

fn synced(dir: std.Io.Dir, io: std.Io, name: []const u8, bytes: []const u8) !void {
    const file = try dir.createFile(io, name, .{ .exclusive = true, .permissions = .fromMode(0o600) });
    defer file.close(io);
    try file.writePositionalAll(io, bytes, 0);
    try file.sync(io);
}

test "managed spelling changes reset cleanly, preserve history and refuse foreign customization" {
    const t = std.testing;
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const path = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(path);
    var guard = try workspace.Guard.acquire(t.io, path);
    defer guard.deinit();
    try apply(t.allocator, &guard, path, .{ .profile = .bootstrap, .fuzzy = .{ .n_to_l = true } });
    const before = (try readOptional(t.allocator, t.io, temp.dir, "inkora_pinyin.custom.yaml")).?;
    defer t.allocator.free(before);
    try t.expect(std.mem.indexOf(u8, before, "derive/^n/l/") != null);
    try apply(t.allocator, &guard, path, .{ .profile = .bootstrap });
    const reset = (try readOptional(t.allocator, t.io, temp.dir, "inkora_pinyin.custom.yaml")).?;
    defer t.allocator.free(reset);
    try t.expect(std.mem.indexOf(u8, reset, "derive/") == null);
    try temp.dir.writeFile(t.io, .{ .sub_path = "inkora_pinyin.custom.yaml", .data = "# personal\npatch: {}\n" });
    try t.expectError(error.CustomizationConflict, apply(t.allocator, &guard, path, .{ .profile = .bootstrap, .fuzzy = .{ .n_to_l = true } }));
    const foreign = (try readOptional(t.allocator, t.io, temp.dir, "inkora_pinyin.custom.yaml")).?;
    defer t.allocator.free(foreign);
    try t.expectEqualStrings("# personal\npatch: {}\n", foreign);
}
