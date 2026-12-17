const std = @import("std");
const inkora = @import("inkora");
const testing = std.testing;
const Client = inkora.App(inkora.RimeEngine);

test "each fuzzy sound accepts its derived spelling and resets to standard spelling" {
    const cases = [_]struct { settings: inkora.fuzzy.Settings, input: []const u8, expected: []const u8 }{
        .{ .settings = .{ .retroflex_to_flat = true }, .input = "zi", .expected = "知" },
        .{ .settings = .{ .flat_to_retroflex = true }, .input = "zhi", .expected = "资" },
        .{ .settings = .{ .n_to_l = true }, .input = "li", .expected = "你" },
        .{ .settings = .{ .l_to_n = true }, .input = "ni", .expected = "里" },
        .{ .settings = .{ .f_to_h = true }, .input = "han", .expected = "反" },
        .{ .settings = .{ .h_to_f = true }, .input = "fan", .expected = "汉" },
        .{ .settings = .{ .en_eng = true }, .input = "cen", .expected = "层" },
        .{ .settings = .{ .an_ang = true }, .input = "shan", .expected = "上" },
    };
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, "resources/schemas", testing.allocator);
    defer testing.allocator.free(shared);
    for (cases) |case| {
        var temp = testing.tmpDir(.{});
        defer temp.cleanup();
        const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
        defer testing.allocator.free(user);
        var settings: inkora.customization.Settings = .{ .profile = .bootstrap, .fuzzy = case.settings };
        for (0..2) |phase| {
            if (phase == 1) settings.fuzzy = .{};
            var engine = try inkora.RimeEngine.initialize(testing.allocator, .{ .io = testing.io, .shared_data_dir = shared, .user_data_dir = user, .customization = settings });
            defer engine.deinitialize();
            try engine.deploy();
            var client = try Client.init(&engine, "inkora_pinyin");
            defer client.deinit();
            const found = try fuzzyCandidate(&client, case.input, case.expected);
            if (found != (phase == 0)) std.debug.print("Fuzzy fixture {s}, enabled={any}\n", .{ case.input, phase == 0 });
            try testing.expectEqual(phase == 0, found);
            try testing.expect(try fuzzyCandidate(&client, "nihao", "你好"));
        }
    }
}

fn fuzzyCandidate(client: *Client, input: []const u8, expected: []const u8) !bool {
    try client.clear();
    try client.typePinyin(input);
    for (0..50) |_| {
        var context = try client.context();
        defer context.deinit();
        for (context.candidates) |candidate| if (std.mem.eql(u8, expected, candidate.text)) return true;
        if (context.is_last_page or context.candidates.len == 0) return false;
        _ = try client.changePage(.next);
    }
    return false;
}

test "real deployment, independent sessions, editing, paging, commits and runtime lifecycle" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, "resources/schemas", testing.allocator);
    defer testing.allocator.free(shared);
    const config: inkora.RimeConfig = .{ .io = testing.io, .shared_data_dir = shared, .user_data_dir = user };
    var engine = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer engine.deinitialize();
    try testing.expectEqualStrings("1.18.0", try engine.version());
    try testing.expectError(error.AlreadyInitialized, inkora.RimeEngine.initialize(testing.allocator, config));
    try engine.deploy();
    var first = try Client.init(&engine, "inkora_pinyin");
    defer first.deinit();
    var second = try Client.init(&engine, "inkora_pinyin");
    defer second.deinit();
    try testing.expect(first.session != second.session);
    try testing.expectError(error.MaintenanceInProgress, engine.deploy());

    // Initial abbreviations must continue to yield Chinese candidates as the
    // second initial is typed, and survive deletion back to the first initial.
    for (0..3) |step| {
        try testing.expect(try first.processKey(if (step == 2) inkora.engine.Key.backspace else .{ .code = 'l' }));
        var initials = try first.context();
        defer initials.deinit();
        try testing.expect(initials.candidates.len > 0);
        for (initials.candidates) |item| {
            try testing.expect(std.unicode.utf8ValidateSlice(item.text));
            try testing.expect(item.text.len > 0 and item.text[0] >= 0x80);
        }
        try testing.expectEqualStrings(if (step == 1) "l l" else "l", initials.preedit);
        try testing.expect((try first.takeCommit()) == null);
    }
    try first.clear();
    try first.typePinyin("nihao");
    try second.typePinyin("zhongguo");
    var before = try first.context();
    defer before.deinit();
    try testing.expect(before.candidates.len > 0);
    try testing.expect(std.unicode.utf8ValidateSlice(before.preedit));
    try testing.checkAllAllocationFailures(testing.allocator, copyContextWithAllocator, .{ &engine, first.session });
    const expected = try testing.allocator.dupe(u8, before.candidates[0].text);
    defer testing.allocator.free(expected);
    try testing.expectError(error.CandidateOutOfRange, first.selectCandidate(100_000));
    try first.selectCandidate(0);
    const commit = try first.takeCommit() orelse return error.NoCommit;
    defer testing.allocator.free(commit);
    try testing.expectEqualStrings(expected, commit);
    try testing.expect(std.unicode.utf8ValidateSlice(commit));
    try testing.expect((try first.takeCommit()) == null);
    // An old snapshot still owns valid text after the engine has been mutated.
    try testing.expectEqualStrings(expected, before.candidates[0].text);
    var other = try second.context();
    defer other.deinit();
    try testing.expect(other.preedit.len > 0);
    try testing.expect(other.candidates.len > 0);
    try testing.expect((try second.takeCommit()) == null);
    _ = try second.processKey(inkora.engine.Key.backspace);
    try second.clear();
    var empty = try second.context();
    defer empty.deinit();
    try testing.expectEqual(@as(usize, 0), empty.preedit.len);
    try testing.expectEqual(@as(usize, 0), empty.candidates.len);

    try first.typePinyin("shi");
    try testing.expect(try first.processKey(.{ .code = '-' }));
    try testing.expect(try first.processKey(.{ .code = '=' }));
    try testing.expect(!try first.isAsciiMode());
    var page_two = try first.context();
    defer page_two.deinit();
    try testing.expectEqual(@as(usize, 1), page_two.page);
    try testing.expectEqualStrings("shi", page_two.preedit);
    const page_choice = try testing.allocator.dupe(u8, page_two.candidates[0].text);
    defer testing.allocator.free(page_choice);
    try first.selectCandidate(0);
    const page_commit = try first.takeCommit() orelse return error.NoCommit;
    defer testing.allocator.free(page_commit);
    try testing.expectEqualStrings(page_choice, page_commit);
    try first.typePinyin("nihao");
    _ = try first.processKey(inkora.engine.Key.escape);
    var cancelled = try first.context();
    defer cancelled.deinit();
    try testing.expectEqual(@as(usize, 0), cancelled.preedit.len);
    try first.setAsciiMode(true);
    try testing.expect(try first.isAsciiMode());
    try testing.expect(!try second.isAsciiMode());
    try testing.expect(!try first.processKey(.{ .code = 'a' }));
    _ = try first.processKey(.{ .code = 0xffe1, .modifiers = 1 });
    _ = try first.processKey(.{ .code = 0xffe1, .modifiers = 1 << 30 });
    try testing.expect(!try first.isAsciiMode());
    _ = try first.processKey(.{ .code = 0xffe2, .modifiers = 1 });
    _ = try first.processKey(.{ .code = 0xffe2, .modifiers = 1 << 30 });
    try testing.expect(try first.isAsciiMode());
    try first.setAsciiMode(false);
    try testing.expectError(error.InvalidPinyin, first.typePinyin("ni好"));
    try testing.expectError(error.InvalidPinyin, first.typePinyin("ni hao"));
    try testing.expectError(error.SchemaUnavailable, Client.init(&engine, "inkora_schema_does_not_exist"));

    const stale = first.session;
    first.deinit();
    try testing.expectError(error.InvalidSession, engine.processKey(stale, inkora.engine.Key.space));
    try testing.expectError(error.InvalidSession, engine.destroySession(stale));
    try testing.expectError(error.InvalidSession, first.context());
    second.deinit();
    for (0..32) |_| {
        var client = try Client.init(&engine, "inkora_pinyin");
        defer client.deinit();
        try client.typePinyin("nihao");
        try client.selectCandidate(0);
        const text = try client.takeCommit() orelse return error.NoCommit;
        testing.allocator.free(text);
    }
    // finalize must clean up even a session its caller forgot to destroy.
    _ = try engine.createSession();
    engine.deinitialize();
    try testing.expectError(error.NotInitialized, engine.createSession());
    var restarted = try inkora.RimeEngine.initialize(testing.allocator, config);
    defer restarted.deinitialize();
    var after_restart = try Client.init(&restarted, "inkora_pinyin");
    defer after_restart.deinit();
    try after_restart.typePinyin("nihao");
    try after_restart.selectCandidate(0);
    const final_commit = try after_restart.takeCommit() orelse return error.NoCommit;
    testing.allocator.free(final_commit);
}

fn copyContextWithAllocator(allocator: std.mem.Allocator, engine: *inkora.RimeEngine, session: inkora.engine.SessionId) !void {
    // Only getContext allocates in this scope. Existing runtime/session storage
    // retains its original allocator; restore it before any other operation.
    const original = engine.allocator;
    engine.allocator = allocator;
    defer engine.allocator = original;
    var snapshot = try engine.getContext(session);
    defer snapshot.deinit();
    try testing.expect(snapshot.candidates.len > 0);
}

test "reject relative and shared/user-identical paths before touching librime" {
    try testing.expectError(error.InvalidPath, inkora.RimeEngine.initialize(testing.allocator, .{ .io = testing.io, .shared_data_dir = "relative", .user_data_dir = "/tmp/inkora-test" }));
    try testing.expectError(error.InvalidPath, inkora.RimeEngine.initialize(testing.allocator, .{ .io = testing.io, .shared_data_dir = "/tmp/inkora-same", .user_data_dir = "/tmp/inkora-same" }));
}

test "bootstrap punctuation commits Chinese marks, preserves English and numeric separators" {
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(user);
    const shared = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, "resources/schemas", testing.allocator);
    defer testing.allocator.free(shared);
    var engine = try inkora.RimeEngine.initialize(testing.allocator, .{ .io = testing.io, .shared_data_dir = shared, .user_data_dir = user });
    defer engine.deinitialize();
    try engine.deploy();

    const cases = [_]struct { key: u8, text: []const u8 }{
        .{ .key = '.', .text = "。" },
        .{ .key = ',', .text = "，" },
        .{ .key = '?', .text = "？" },
        .{ .key = '!', .text = "！" },
        .{ .key = ';', .text = "；" },
        .{ .key = ':', .text = "：" },
    };
    for (cases) |case| {
        var client = try Client.init(&engine, "inkora_pinyin");
        defer client.deinit();
        try testing.expect(try client.processKey(.{ .code = case.key }));
        try expectCommit(&client, case.text);
        var context = try client.context();
        defer context.deinit();
        try testing.expect(context.preedit.len == 0 and context.candidates.len == 0);
        try client.setAsciiMode(true);
        try testing.expect(!try client.processKey(.{ .code = case.key }));
        try testing.expect((try client.takeCommit()) == null);
        try client.setAsciiMode(false);
        try testing.expect(try client.processKey(.{ .code = case.key }));
        try expectCommit(&client, case.text);
    }

    var composed = try Client.init(&engine, "inkora_pinyin");
    defer composed.deinit();
    try composed.typePinyin("nihao");
    try testing.expect(try composed.processKey(.{ .code = '.' }));
    try expectCommit(&composed, "你好。");
    try testing.expect(try composed.processKey(.{ .code = '.' }));
    try expectCommit(&composed, "。");

    for (".,:") |separator| {
        var numeric = try Client.init(&engine, "inkora_pinyin");
        defer numeric.deinit();
        try testing.expect(!try numeric.processKey(.{ .code = '3' }));
        try testing.expect(try numeric.processKey(.{ .code = separator }));
        try expectCommit(&numeric, &.{separator});
        try testing.expect(!try numeric.processKey(.{ .code = '1' }));
        try testing.expect(!try numeric.processKey(.{ .code = '4' }));
        try testing.expect((try numeric.takeCommit()) == null);
    }
}

fn expectCommit(client: *Client, expected: []const u8) !void {
    // takeCommit returns a Zig-owned copy; the client/backend retains no borrow.
    const committed = try client.takeCommit() orelse return error.NoCommit;
    defer testing.allocator.free(committed);
    try testing.expectEqualStrings(expected, committed);
    try testing.expect((try client.takeCommit()) == null);
}
