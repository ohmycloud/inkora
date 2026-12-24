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
    for (input) |key| if (!try client.processKey(.{ .code = key })) return error.UnhandledFixtureKey;
    for (0..50) |_| {
        var context = try client.context();
        defer context.deinit();
        for (context.candidates) |value| if (std.mem.eql(u8, value.text, expected)) return true;
        if (context.is_last_page or context.candidates.len == 0) return false;
        _ = try client.changePage(.next);
    }
    return false;
}

test "Wanxiang replaces the primary vocabulary, preserves full/Flypy selection and restores the original dictionary" {
    const root = try std.Io.Dir.cwd().realPathFileAlloc(t.io, @import("dictionary_fixtures").root, t.allocator);
    defer t.allocator.free(root);
    for ([_]inkora.ime_config.Profile{ .bootstrap, .ice }) |profile| {
        var temp = t.tmpDir(.{});
        defer temp.cleanup();
        const user = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
        defer t.allocator.free(user);
        const shared = try std.Io.Dir.cwd().realPathFileAlloc(t.io, if (profile == .ice) inkora.ice.cache_path else "resources/schemas", t.allocator);
        defer t.allocator.free(shared);
        if (profile == .ice) try inkora.learning.claim(t.io, user);
        const phrase = "# Inkora fixed private fixture\n保留短语\tfixture\t1\n";
        try temp.dir.writeFile(t.io, .{ .sub_path = "custom_phrase.txt", .data = phrase });
        for (0..2) |phase| {
            var engine = try inkora.RimeEngine.initialize(t.allocator, .{
                .io = t.io,
                .shared_data_dir = shared,
                .user_data_dir = user,
                .required_modules = if (profile == .ice) inkora.ice.required_modules else &.{},
                .customization = .{ .profile = profile, .downloads = root, .dictionaries = .{ .wanxiang = phase == 0 }, .fuzzy = .{ .n_to_l = true }, .typos = .{ .transposition = true } },
            });
            defer engine.deinitialize();
            try engine.deploy();
            var client = try Client.init(&engine, if (profile == .ice) "rime_ice" else "inkora_pinyin");
            defer client.deinit();
            try client.configure(.{ .emoji = false });
            try commitFixture(&client, "nihao", "你好");
            try commitFixture(&client, "zhongguo", "中国");
            try commitFixture(&client, "lvse", "绿色");
            try commitFixture(&client, "lihao", "你好");
            try commitFixture(&client, "shagn", "上");
            if (phase == 0) {
                const composite = try temp.dir.readFileAlloc(t.io, "inkora_wanxiang.dict.yaml", t.allocator, .limited(4096));
                defer t.allocator.free(composite);
                try t.expect(std.mem.indexOf(u8, composite, "inkora_dicts/wanxiang_characters") != null);
                try t.expect(std.mem.indexOf(u8, composite, "inkora_dicts/wanxiang\n") != null);
                for ([_][]const u8{ "cn_dicts/", "pinyin_simp", "rime_ice" }) |old| try t.expect(std.mem.indexOf(u8, composite, old) == null);
            }
            if (profile == .ice) {
                try commitFixture(&client, "Hello", "Hello");
                if (phase == 0) {
                    const report = try inkora.ice_checks.run(&engine);
                    try t.expectEqual(@as(usize, 0), report.failed);
                    try t.expect(try candidate(&client, "uUbaishao", "的"));
                    var radical = try client.context();
                    defer radical.deinit();
                    for (radical.candidates) |value| if (std.mem.eql(u8, value.text, "的")) {
                        try t.expect(value.comment.len != 0);
                        try t.expect(std.unicode.utf8ValidateSlice(value.comment));
                    };
                }
                try client.selectSchema("double_pinyin_flypy");
                try client.configure(.{ .emoji = false });
                try commitFixture(&client, "nihc", "你好");
                try commitFixture(&client, "vsgo", "中国");
                try commitFixture(&client, "lvse", "绿色");
            }
            const retained = try temp.dir.readFileAlloc(t.io, "custom_phrase.txt", t.allocator, .limited(4096));
            defer t.allocator.free(retained);
            try t.expectEqualStrings(phrase, retained);
        }
    }
}

test "a missing or tampered Wanxiang companion refuses publication and preserves private bytes" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(root);
    const source = try inkora.dictionaries.directory(t.allocator, @import("dictionary_fixtures").root, 3);
    defer t.allocator.free(source);
    const destination = try inkora.dictionaries.directory(t.allocator, root, 3);
    defer t.allocator.free(destination);
    try std.Io.Dir.cwd().createDirPath(t.io, destination);
    var src = try std.Io.Dir.cwd().openDir(t.io, source, .{});
    defer src.close(t.io);
    var dst = try std.Io.Dir.cwd().openDir(t.io, destination, .{});
    defer dst.close(t.io);
    for ([_][]const u8{ "table.dict.yaml", "LICENSE", "SOURCE.json" }) |name| {
        const data = try src.readFileAlloc(t.io, name, t.allocator, .limited(64 * 1024 * 1024));
        defer t.allocator.free(data);
        try dst.writeFile(t.io, .{ .sub_path = name, .data = data });
    }
    try t.expect(!inkora.dictionaries.available(t.allocator, t.io, root, 3));
    try dst.writeFile(t.io, .{ .sub_path = "characters.dict.yaml", .data = "tampered fixture" });
    try t.expectError(error.DictionaryPackageMismatch, inkora.dictionaries.read(t.allocator, t.io, root, 3));
    try temp.dir.createDir(t.io, "user", .default_dir);
    const user = try temp.dir.realPathFileAlloc(t.io, "user", t.allocator);
    defer t.allocator.free(user);
    const private = "# preserved fixture\n保留短语\tfixture\t1\n";
    try temp.dir.writeFile(t.io, .{ .sub_path = "user/custom_phrase.txt", .data = private });
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(t.io, "resources/schemas", t.allocator);
    defer t.allocator.free(shared);
    try t.expectError(error.DictionaryNotInstalled, inkora.RimeEngine.initialize(t.allocator, .{ .io = t.io, .shared_data_dir = shared, .user_data_dir = user, .customization = .{ .profile = .bootstrap, .downloads = root, .dictionaries = .{ .wanxiang = true } } }));
    try t.expectError(error.FileNotFound, temp.dir.access(t.io, "user/inkora_wanxiang.dict.yaml", .{}));
    const retained = try temp.dir.readFileAlloc(t.io, "user/custom_phrase.txt", t.allocator, .limited(4096));
    defer t.allocator.free(retained);
    try t.expectEqualStrings(private, retained);
    var recovered = try inkora.RimeEngine.initialize(t.allocator, .{ .io = t.io, .shared_data_dir = shared, .user_data_dir = user });
    defer recovered.deinitialize();
}

fn commitFixture(client: *Client, input: []const u8, expected: []const u8) !void {
    try t.expect(try candidate(client, input, expected));
    var context = try client.context();
    defer context.deinit();
    for (context.candidates, 0..) |value, index| if (std.mem.eql(u8, value.text, expected)) {
        try client.selectCandidate(index);
        const commit = (try client.takeCommit()).?;
        defer client.backend.allocator.free(commit);
        try t.expectEqualStrings(expected, commit);
        try t.expect((try client.takeCommit()) == null);
        return;
    };
    return error.ExpectedCandidateMissing;
}
