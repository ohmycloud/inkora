const std = @import("std");
const inkora = @import("inkora");
const testing = std.testing;
const Client = inkora.App(inkora.RimeEngine);

test "managed fuzzy settings retain real Ice adapters and standard Flypy keys" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, inkora.ice.cache_path, testing.allocator);
    defer testing.allocator.free(shared);
    try inkora.learning.claim(testing.io, user);
    var engine = try inkora.RimeEngine.initialize(testing.allocator, .{ .io = testing.io, .shared_data_dir = shared, .user_data_dir = user, .required_modules = inkora.ice.required_modules, .customization = .{ .profile = .ice, .fuzzy = .{ .n_to_l = true }, .english = .{ .completion = false } } });
    defer engine.deinitialize();
    try engine.deploy();
    var client = try Client.init(&engine, "rime_ice");
    defer client.deinit();
    try expectPagedConversion(&client, "qqhao", "QQ号");
    try expectConversion(&client, "Hello", "Hello");
    try client.typePinyin("comput");
    for (0..40) |_| {
        var partial = try client.context();
        defer partial.deinit();
        for (partial.candidates) |candidate| try testing.expect(!std.mem.eql(u8, candidate.text, "computer"));
        if (partial.is_last_page or !try client.changePage(.next)) break;
    }
    try client.clear();
    try client.typePinyin("lihao");
    var found = false;
    for (0..30) |_| {
        var context = try client.context();
        defer context.deinit();
        for (context.candidates) |candidate| if (std.mem.eql(u8, candidate.text, "你好")) {
            found = true;
            break;
        };
        if (found or context.is_last_page) break;
        _ = try client.changePage(.next);
    }
    try testing.expect(found);
    try client.clear();
    try client.selectSchema("double_pinyin_flypy");
    try expectConversion(&client, "nihc", "你好");
    try expectPagedConversion(&client, "qqhc", "QQ号");
    const report = try inkora.ice_checks.run(&engine);
    try testing.expectEqual(@as(usize, 0), report.failed);
}

test "Ice plugin compatibility report passes both schemas in an isolated runtime" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, inkora.ice.cache_path, testing.allocator);
    defer testing.allocator.free(shared);
    try inkora.learning.claim(testing.io, user);
    var engine = try inkora.RimeEngine.initialize(testing.allocator, .{ .io = testing.io, .shared_data_dir = shared, .user_data_dir = user, .required_modules = inkora.ice.required_modules });
    defer engine.deinitialize();
    try engine.deploy();
    const report = try inkora.ice_checks.run(&engine);
    for (report.checks) |result| if (!result.passed) std.debug.print("FAIL {s}/{s}: {s}\n", .{ result.schema, result.check, result.failure.? });
    try testing.expectEqual(@as(usize, 0), report.failed);
    try testing.expectEqual(inkora.ice_checks.count, report.passed);
    var source = try std.Io.Dir.cwd().openDir(testing.io, shared, .{});
    defer source.close(testing.io);
    try inkora.ice.verify(testing.allocator, testing.io, source);
}

test "offline phrase imports load in both schemas and reload without deployment or learning reset" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, inkora.ice.cache_path, testing.allocator);
    defer testing.allocator.free(shared);
    try inkora.learning.claim(testing.io, user);
    var full_table = try inkora.phrases.Prepared.init(testing.allocator, .rime_ice, "墨珂全拼\tinkora\t100\n");
    defer full_table.deinit();
    var double_table = try inkora.phrases.Prepared.init(testing.allocator, .double_pinyin_flypy, "墨珂双拼\tinkora\t100\n");
    defer double_table.deinit();
    {
        var manager = try inkora.learning.Manager.open(testing.io, user);
        defer manager.deinit();
        try testing.expect((try full_table.apply(&manager)) != null);
        try testing.expect((try double_table.apply(&manager)) != null);
    }
    const config: inkora.RimeConfig = .{ .io = testing.io, .shared_data_dir = shared, .user_data_dir = user, .required_modules = inkora.ice.required_modules };
    var engine = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer engine.deinitialize();
    try engine.deploy();
    var full = try Client.init(&engine, "rime_ice");
    defer full.deinit();
    var double = try Client.init(&engine, "double_pinyin_flypy");
    defer double.deinit();
    try expectConversion(&full, "inkora", "墨珂全拼");
    try expectConversion(&double, "inkora", "墨珂双拼");
    try expectConversion(&full, "zhongguo", "中国");
    try testing.expectError(error.WouldBlock, inkora.learning.Manager.open(testing.io, user));
    full.deinit();
    double.deinit();
    engine.deinitialize();
    {
        var manager = try inkora.learning.Manager.open(testing.io, user);
        defer manager.deinit();
        try testing.expect(try manager.hasLearning());
        var next = try inkora.phrases.Prepared.init(testing.allocator, .rime_ice, "墨珂新版\tinkora\t100\n");
        defer next.deinit();
        const id = (try next.apply(&manager)).?;
        const backup = try std.fs.path.join(testing.allocator, &.{ inkora.phrases.backup_root, &id, "previous.txt" });
        defer testing.allocator.free(backup);
        const old = (try inkora.phrases.readFile(testing.allocator, testing.io, temp.dir, backup)).?;
        defer testing.allocator.free(old);
        try testing.expectEqualStrings(full_table.bytes, old);
        try testing.expect(try manager.hasLearning());
        try testing.expect((try double_table.inspect(&manager)).identical);
    }
    var reopened = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer reopened.deinitialize();
    var after = try Client.init(&reopened, "rime_ice");
    defer after.deinit();
    try expectConversion(&after, "inkora", "墨珂新版");
    try after.selectSchema("double_pinyin_flypy");
    try expectConversion(&after, "inkora", "墨珂双拼");
    var source = try std.Io.Dir.cwd().openDir(testing.io, shared, .{});
    defer source.close(testing.io);
    try inkora.ice.verify(testing.allocator, testing.io, source);
}

test "Ice profile rejects unreviewed script injection before runtime startup" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.writeFile(testing.io, .{ .sub_path = "rime.lua", .data = "error('unreviewed fixture')\n" });
    try testing.expectError(error.IceDataMismatch, inkora.ice.verify(testing.allocator, testing.io, temp.dir));
}

test "Ice switcher clear discards its underlying composition and preserves another client" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, inkora.ice.cache_path, testing.allocator);
    defer testing.allocator.free(shared);
    try inkora.learning.claim(testing.io, user);
    var engine = try inkora.RimeEngine.initialize(testing.allocator, .{
        .io = testing.io,
        .shared_data_dir = shared,
        .user_data_dir = user,
        .required_modules = inkora.ice.required_modules,
    });
    defer engine.deinitialize();
    try engine.deploy();
    var other = try Client.init(&engine, "rime_ice");
    defer other.deinit();
    try other.typePinyin("shijie");
    const hotkeys = [_]inkora.engine.Key{ .{ .code = 0xffc1 }, .{ .code = '`', .modifiers = 4 } };
    for ([_][:0]const u8{ "rime_ice", "double_pinyin_flypy" }, 0..) |schema, index| {
        var app = try Client.init(&engine, schema);
        defer app.deinit();
        try app.configure(.{ .emoji = false });
        const keys = if (index == 0) "zhongguo" else "vsgo";
        for ([_]bool{ false, true }) |composing| {
            for (hotkeys) |hotkey| {
                if (composing) try app.typePinyin(keys);
                try testing.expect(try app.processKey(hotkey));
                var menu = try app.context();
                defer menu.deinit();
                try testing.expect(menu.candidates.len >= 2);
                try app.clear();
                var empty = try app.context();
                defer empty.deinit();
                try testing.expectEqual(@as(usize, 0), empty.preedit.len);
                try testing.expectEqual(@as(usize, 0), empty.candidates.len);
                try testing.expect((try app.takeCommit()) == null);
                try expectConversion(&app, keys, "中国");
                var retained = try other.context();
                defer retained.deinit();
                try testing.expectEqualStrings("shi jie", retained.preedit);
                try testing.expect((try other.takeCommit()) == null);
            }
        }
        try app.typePinyin(keys);
        try testing.expect(try app.processKey(hotkeys[0]));
        var pending_menu = try app.context();
        defer pending_menu.deinit();
        try testing.expectError(error.SchemaUnavailable, app.selectSchema("inkora_missing_schema"));
        var unchanged_menu = try app.context();
        defer unchanged_menu.deinit();
        try testing.expectEqualStrings(pending_menu.preedit, unchanged_menu.preedit);
        try testing.expectEqual(pending_menu.candidates.len, unchanged_menu.candidates.len);
        // Explicit schema selection must leave the old menu as well as its
        // composition, while an invalid schema preserves both until then.
        try app.selectSchema(schema);
        var selected = try app.context();
        defer selected.deinit();
        try testing.expectEqual(@as(usize, 0), selected.preedit.len);
        try testing.expectEqual(@as(usize, 0), selected.candidates.len);
        try testing.expect((try app.takeCommit()) == null);
        try app.configure(.{ .emoji = false });
        try expectConversion(&app, keys, "中国");
    }
}

test "pinned Ice deployment, Lua, full/Flypy, private phrases and per-session switches" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, inkora.ice.cache_path, testing.allocator);
    defer testing.allocator.free(shared);
    var source = try std.Io.Dir.cwd().openDir(testing.io, shared, .{});
    defer source.close(testing.io);
    try inkora.ice.verify(testing.allocator, testing.io, source);
    try inkora.learning.claim(testing.io, user);
    // Fixed test phrases belong only to this temporary Inkora workspace.
    try temp.dir.writeFile(testing.io, .{ .sub_path = "custom_phrase.txt", .data = "墨珂测试\tinkora\t100\n" });
    try temp.dir.writeFile(testing.io, .{ .sub_path = "custom_phrase_double.txt", .data = "墨珂双拼\tinkora\t100\n" });
    const config: inkora.RimeConfig = .{
        .io = testing.io,
        .shared_data_dir = shared,
        .user_data_dir = user,
        .required_modules = inkora.ice.required_modules,
    };
    // Failed module validation must finalize and release the global owner.
    var missing = config;
    missing.required_modules = &.{"inkora_missing_module"};
    try testing.expectError(error.RequiredModuleUnavailable, inkora.RimeEngine.initialize(testing.allocator, missing));
    var invalid = config;
    invalid.required_modules = &.{"lu\x00a"};
    try testing.expectError(error.InvalidModule, inkora.RimeEngine.initialize(testing.allocator, invalid));

    var engine = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer engine.deinitialize();
    try engine.deploy();
    var full = try Client.init(&engine, "rime_ice");
    defer full.deinit();
    var flypy = try Client.init(&engine, "double_pinyin_flypy");
    defer flypy.deinit();
    try testing.expect(full.session != flypy.session);
    try full.setOption("emoji", false);
    try flypy.setOption("emoji", false);
    try full.setOption("traditionalization", false);
    try flypy.setOption("traditionalization", false);

    try full.setOption("emoji", true);
    try expectConversion(&full, "nihao", "👋");
    try full.setOption("emoji", false);
    try full.typePinyin("nihao");
    var no_emoji = try full.context();
    defer no_emoji.deinit();
    for (no_emoji.candidates) |candidate| try testing.expect(!std.mem.eql(u8, candidate.text, "👋"));
    try full.clear();
    try flypy.setOption("emoji", true);
    try expectConversion(&flypy, "nihc", "👋");
    try flypy.setOption("emoji", false);

    try expectConversion(&full, "nihao", "你好");
    try expectConversion(&full, "zhongguo", "中国");
    try expectConversion(&full, "shijie", "世界");
    try expectConversion(&flypy, "nihc", "你好");
    try expectConversion(&flypy, "vsgo", "中国");
    try expectConversion(&flypy, "uijp", "世界");
    try expectConversion(&full, "inkora", "墨珂测试");
    try expectConversion(&flypy, "inkora", "墨珂双拼");
    // This result requires a working Lua translator, not just a registered name.
    try expectConversion(&full, "cC1+2", "3");
    try full.setOption("traditionalization", true);
    try expectConversion(&full, "zhongguo", "中國");
    try expectConversion(&flypy, "vsgo", "中国");
    try full.setOption("traditionalization", false);
    try expectConversion(&full, "zhongguo", "中国");

    try full.setAsciiMode(true);
    try testing.expect(!try full.processKey(.{ .code = 'a' }));
    try expectConversion(&flypy, "nihc", "你好");
    try full.setAsciiMode(false);
    try full.typePinyin("nihao");
    try flypy.selectSchema("rime_ice");
    try expectConversion(&flypy, "shijie", "世界");
    // Changing the other client's schema cannot clear this client's composition.
    try selectAndExpect(&full, "你好");
    try testing.expectError(error.SchemaUnavailable, flypy.selectSchema("inkora_missing_schema"));
    try expectConversion(&flypy, "nihao", "你好");
    full.deinit();
    flypy.deinit();
    engine.deinitialize();

    // Reopen the compiled workspace without deployment or touching bootstrap data.
    var reopened = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer reopened.deinitialize();
    var after = try Client.init(&reopened, "double_pinyin_flypy");
    defer after.deinit();
    try after.setOption("traditionalization", false);
    try expectConversion(&after, "nihc", "你好");
    try expectConversion(&after, "inkora", "墨珂双拼");
    // Runtime activity must not mutate the hash-verified shared source profile.
    try inkora.ice.verify(testing.allocator, testing.io, source);
    after.deinit();
    // Export only this test's fixed-fixture dictionary through the public C ABI.
    // Production maintenance never exports or prints dictionary contents.
    const learned = try fixtureExport(&reopened, user, "learned.tsv");
    defer testing.allocator.free(learned);
    try testing.expect(std.mem.indexOf(u8, learned, "你好\tni hao\t") != null);
    reopened.deinitialize();

    var persisted = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer persisted.deinitialize();
    const disk = try fixtureExport(&persisted, user, "persisted.tsv");
    defer testing.allocator.free(disk);
    try testing.expectEqualStrings(learned, disk);
    // A live runtime owns the workspace even with no active sessions.
    try testing.expectError(error.WouldBlock, inkora.learning.Manager.open(testing.io, user));
    persisted.deinitialize();
    var manager = try inkora.learning.Manager.open(testing.io, user);
    const backup = try manager.archive();
    manager.deinit();

    var cleared = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer cleared.deinitialize();
    var clean_client = try Client.init(&cleared, "rime_ice");
    defer clean_client.deinit();
    clean_client.deinit();
    const empty = try fixtureExport(&cleared, user, "empty.tsv");
    defer testing.allocator.free(empty);
    try testing.expectEqual(@as(usize, 0), fixtureRows(empty));
    var custom = try Client.init(&cleared, "rime_ice");
    defer custom.deinit();
    try expectConversion(&custom, "inkora", "墨珂测试");
    custom.deinit();
    cleared.deinitialize();
    // A newly-created database is retained in its own archive before restoring.
    manager = try inkora.learning.Manager.open(testing.io, user);
    _ = try manager.archive();
    try manager.restore(&backup);
    manager.deinit();
    var restored = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer restored.deinitialize();
    const original = try fixtureExport(&restored, user, "restored.tsv");
    defer testing.allocator.free(original);
    try testing.expectEqualStrings(learned, original);
    var restored_client = try Client.init(&restored, "double_pinyin_flypy");
    defer restored_client.deinit();
    try expectConversion(&restored_client, "inkora", "墨珂双拼");
}

fn fixtureExport(engine: *inkora.RimeEngine, user: []const u8, filename: []const u8) ![]u8 {
    const abi = inkora.bindings;
    const find = try abi.require(engine.api, "find_module");
    const raw_module = find("levers");
    if (raw_module == null) return error.LeversUnavailable;
    const module: *abi.c.RimeModule = @ptrCast(raw_module);
    const get_api = try abi.require(module, "get_api");
    const raw_api = get_api() orelse return error.LeversUnavailable;
    const levers: *abi.c.RimeLeversApi = @ptrCast(@alignCast(raw_api));
    const export_dict = try abi.require(levers, "export_user_dict");
    const path = try std.fs.path.join(testing.allocator, &.{ user, filename });
    defer testing.allocator.free(path);
    const terminated = try testing.allocator.dupeSentinel(u8, path, 0);
    defer testing.allocator.free(terminated);
    if (export_dict("rime_ice", terminated) < 0) return error.FixtureExportFailed;
    return std.Io.Dir.cwd().readFileAlloc(testing.io, path, testing.allocator, .limited(1024 * 1024));
}

fn fixtureRows(bytes: []const u8) usize {
    var count: usize = 0;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| if (line.len != 0 and line[0] != '#') {
        count += 1;
    };
    return count;
}

fn expectConversion(client: *Client, keys: []const u8, expected: []const u8) !void {
    try client.clear();
    for (keys) |byte| try testing.expect(try client.processKey(.{ .code = byte }));
    try selectAndExpect(client, expected);
}

fn selectAndExpect(client: *Client, expected: []const u8) !void {
    var context = try client.context();
    defer context.deinit();
    for (context.candidates, 0..) |candidate, i| {
        if (std.mem.eql(u8, expected, candidate.text)) {
            try client.selectCandidate(i);
            const commit = try client.takeCommit() orelse return error.NoCommit;
            defer testing.allocator.free(commit);
            try testing.expectEqualStrings(expected, commit);
            try testing.expect((try client.takeCommit()) == null);
            return;
        }
    }
    // These are fixed fixtures only, never user input or external app content.
    std.debug.print("Missing fixture candidate: {s}\n", .{expected});
    for (context.candidates) |candidate| std.debug.print("  {s}\n", .{candidate.text});
    return error.ExpectedCandidateMissing;
}

test "opt-in one-edit spelling and English switches retain exact selection and Flypy" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, inkora.ice.cache_path, testing.allocator);
    defer testing.allocator.free(shared);
    try inkora.learning.claim(testing.io, user);
    var engine = try inkora.RimeEngine.initialize(testing.allocator, .{
        .io = testing.io,
        .shared_data_dir = shared,
        .user_data_dir = user,
        .required_modules = inkora.ice.required_modules,
        .customization = .{ .profile = .ice, .fuzzy = .{ .n_to_l = true }, .typos = .{ .transposition = true, .neighbor = true, .missing = true, .extra = true }, .english = .{ .words = false, .completion = false, .mixed = false } },
    });
    defer engine.deinitialize();
    try engine.deploy();
    var client = try Client.init(&engine, "rime_ice");
    defer client.deinit();
    for ([_][]const u8{ "shagn", "shabg", "shng", "sjhang" }) |query| try expectConversion(&client, query, "上");
    try expectConversion(&client, "nihao", "你好");
    try client.typePinyin("hello");
    var context = try client.context();
    defer context.deinit();
    for (context.candidates) |candidate| try testing.expect(!std.mem.eql(u8, candidate.text, "hello"));
    try client.clear();
    try client.typePinyin("qqhao");
    var mixed = try client.context();
    defer mixed.deinit();
    for (mixed.candidates) |candidate| try testing.expect(!std.mem.eql(u8, candidate.text, "QQ号"));
    try client.clear();
    try client.setAsciiMode(true);
    for ("shagn") |ch| try testing.expect(!try client.processKey(.{ .code = ch }));
    var ascii = try client.context();
    defer ascii.deinit();
    try testing.expect(ascii.candidates.len == 0 and ascii.preedit.len == 0);
    try client.setAsciiMode(false);
    try client.selectSchema("double_pinyin_flypy");
    try expectConversion(&client, "nihc", "你好");
    try client.selectSchema("rime_ice");
    try expectConversion(&client, "U62fc", "拼");
}

fn expectPagedConversion(client: *Client, keys: []const u8, expected: []const u8) !void {
    try client.clear();
    try client.typePinyin(keys);
    for (0..40) |_| {
        var context = try client.context();
        defer context.deinit();
        for (context.candidates, 0..) |candidate, i| if (std.mem.eql(u8, candidate.text, expected)) {
            try client.selectCandidate(i);
            const committed = (try client.takeCommit()).?;
            defer testing.allocator.free(committed);
            try testing.expectEqualStrings(expected, committed);
            return;
        };
        if (context.is_last_page or !try client.changePage(.next)) break;
    }
    return error.ExpectedMixedCandidateMissing;
}
