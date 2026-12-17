const std = @import("std");
const inkora = @import("inkora");
const t = std.testing;
const Client = inkora.App(inkora.RimeEngine);

test "verified optional dictionaries enable and disable in bootstrap and Ice without changing private phrases" {
    const root = try std.Io.Dir.cwd().realPathFileAlloc(t.io, @import("dictionary_fixtures").root, t.allocator);
    defer t.allocator.free(root);
    for (inkora.dictionaries.catalog, 0..) |_, index| {
        const data = try inkora.dictionaries.read(t.allocator, t.io, root, index);
        t.allocator.free(data);
    }
    for ([_]inkora.ime_config.Profile{ .bootstrap, .ice }) |profile| {
        var temp = t.tmpDir(.{});
        defer temp.cleanup();
        const user = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
        defer t.allocator.free(user);
        const shared = try std.Io.Dir.cwd().realPathFileAlloc(t.io, if (profile == .ice) inkora.ice.cache_path else "resources/schemas", t.allocator);
        defer t.allocator.free(shared);
        if (profile == .ice) try inkora.learning.claim(t.io, user);
        const private = "# Inkora fixed private fixture\n保留短语\tfixture\t1\n";
        try temp.dir.writeFile(t.io, .{ .sub_path = "custom_phrase.txt", .data = private });
        for (0..2) |phase| {
            var engine = try inkora.RimeEngine.initialize(t.allocator, .{
                .io = t.io,
                .shared_data_dir = shared,
                .user_data_dir = user,
                .required_modules = if (profile == .ice) inkora.ice.required_modules else &.{},
                .customization = .{ .profile = profile, .downloads = root, .dictionaries = .{ .rare_characters = phase == 0, .frost_base = phase == 0, .frost_ext = phase == 0 } },
            });
            defer engine.deinitialize();
            try engine.deploy();
            var client = try Client.init(&engine, if (profile == .ice) "rime_ice" else "inkora_pinyin");
            defer client.deinit();
            try t.expectEqual(phase == 0, try candidate(&client, "chua", "䫄"));
            try t.expectEqual(phase == 0, try candidate(&client, "alianna", "阿莉安娜"));
            try t.expectEqual(phase == 0, try candidate(&client, "adeleide", "阿德雷德"));
            try t.expect(try candidate(&client, "nihao", "你好"));
            if (profile == .ice) {
                try client.clear();
                try client.selectSchema("double_pinyin_flypy");
                try t.expect(try candidate(&client, "nihc", "你好"));
            }
            const retained = try temp.dir.readFileAlloc(t.io, "custom_phrase.txt", t.allocator, .limited(4096));
            defer t.allocator.free(retained);
            try t.expectEqualStrings(private, retained);
        }
    }
}

test "tampered packages cannot be enabled and failed initialization releases runtime ownership" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(root);
    const source = try inkora.dictionaries.directory(t.allocator, @import("dictionary_fixtures").root, 0);
    defer t.allocator.free(source);
    const destination = try inkora.dictionaries.directory(t.allocator, root, 0);
    defer t.allocator.free(destination);
    try std.Io.Dir.cwd().createDirPath(t.io, destination);
    var src = try std.Io.Dir.cwd().openDir(t.io, source, .{});
    defer src.close(t.io);
    var dst = try std.Io.Dir.cwd().openDir(t.io, destination, .{});
    defer dst.close(t.io);
    for ([_][]const u8{ "table.dict.yaml", "LICENSE", "SOURCE.json" }) |name| {
        const data = try src.readFileAlloc(t.io, name, t.allocator, .limited(1024 * 1024));
        defer t.allocator.free(data);
        try dst.writeFile(t.io, .{ .sub_path = name, .data = data });
    }
    try t.expect(inkora.dictionaries.available(t.allocator, t.io, root, 0));
    try dst.writeFile(t.io, .{ .sub_path = "table.dict.yaml", .data = "tampered fixture" });
    try t.expectError(error.DictionaryPackageMismatch, inkora.dictionaries.read(t.allocator, t.io, root, 0));
    try temp.dir.createDir(t.io, "user", .default_dir);
    const user = try temp.dir.realPathFileAlloc(t.io, "user", t.allocator);
    defer t.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(t.io, "resources/schemas", t.allocator);
    defer t.allocator.free(shared);
    try t.expectError(error.DictionaryNotInstalled, inkora.RimeEngine.initialize(t.allocator, .{ .io = t.io, .shared_data_dir = shared, .user_data_dir = user, .customization = .{ .profile = .bootstrap, .downloads = root, .dictionaries = .{ .rare_characters = true } } }));
    var recovered = try inkora.RimeEngine.initialize(t.allocator, .{ .io = t.io, .shared_data_dir = shared, .user_data_dir = user });
    defer recovered.deinitialize();
}

fn candidate(client: *Client, input: []const u8, expected: []const u8) !bool {
    try client.clear();
    try client.typePinyin(input);
    for (0..50) |_| {
        var context = try client.context();
        defer context.deinit();
        for (context.candidates) |value| if (std.mem.eql(u8, value.text, expected)) return true;
        if (context.is_last_page or context.candidates.len == 0) return false;
        _ = try client.changePage(.next);
    }
    return false;
}
