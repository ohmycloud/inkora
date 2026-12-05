const std = @import("std");
const ui = @import("nanoui").ui;
const inkora = @import("inkora");
const Preferences = @import("preferences.zig").Preferences;
const Action = @import("preferences.zig").Action;
const t = std.testing;

fn perform(view: *Preferences, expected: Action) !void {
    try t.expectEqual(expected, view.pending.?);
    view.pending = null;
    try view.execute(expected);
}

test "preferences navigation, preview, queued save, conflict, reload and draft-only reset" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
    const original = "{\"version\":1}";
    try temp.dir.writeFile(t.io, .{ .sub_path = "ime.json", .data = original });
    var document = try inkora.preferences.Document.open(t.allocator, t.io, path);
    defer document.deinit();
    var engine = inkora.MockEngine.initialize(t.allocator);
    defer engine.deinitialize();
    var session = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer session.deinit();
    try session.typePinyin("nihao");
    var model = try inkora.CandidateModel.init(t.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &session));
    defer model.deinit();
    var view = Preferences.init(&document, &model);
    defer view.deinit();
    var tester: ui.Tester = undefined;
    try tester.init(t.allocator, view.asView(), .{ .width = 1040, .height = 750 });
    defer tester.deinit();
    tester.frame();
    try t.expect(!view.dirty());
    try tester.clickText("外观");
    try t.expect(tester.hasText("你好"));
    try tester.clickText("碧水");
    try t.expect(tester.hasText("有未保存的更改"));
    try t.expectEqual(inkora.candidate_theme.Scheme.aqua, view.preview.settings.color_scheme);
    try tester.clickText("横向");
    try tester.clickText("深色");
    view.font.set("PingFang SC");
    tester.frame();
    try t.expect(view.dirty());
    try t.expectEqual(inkora.ime_config.Layout.horizontal, view.preview.settings.layout);
    try t.expectEqual(inkora.ime_config.Appearance.dark, view.preview.settings.appearance);
    const first = tester.findText("你好").?;
    const second = tester.findText("拟好").?;
    try t.expectApproxEqAbs(first.y, second.y, 0.5);
    try t.expect(first.x >= 0 and second.x + second.w <= 1040);
    for (std.enums.values(inkora.candidate_theme.Scheme)) |scheme| {
        try tester.clickText(inkora.candidate_theme.metadata(scheme).label);
        try t.expectEqual(scheme, view.draft.candidate.color_scheme);
        try t.expectEqual(scheme, view.preview.settings.color_scheme);
        try t.expectEqual(inkora.ime_config.Layout.horizontal, view.preview.settings.layout);
        try t.expectEqualStrings("PingFang SC", view.preview.settings.font_family.?);
    }
    try tester.clickText("输入");
    try tester.clickText("默认英文输入");
    try tester.clickText("保存设置");
    const before = try inkora.ime_config.Config.readBytes(t.allocator, t.io, path);
    defer t.allocator.free(before.?);
    try t.expectEqualStrings(original, before.?); // Saving is deferred past paint.
    try perform(&view, .save);
    try t.expect(!view.dirty());
    try t.expect(document.value().defaults.ascii);
    try t.expectEqualStrings("PingFang SC", document.value().candidate.font_family.?);
    try t.expectEqual(inkora.candidate_theme.Scheme.solarized_dark, document.value().candidate.color_scheme);
    try tester.clickText("恢复默认");
    try perform(&view, .reset);
    try t.expect(view.dirty() and document.value().defaults.ascii);
    try t.expectEqual(inkora.candidate_theme.Scheme.inkora, view.draft.candidate.color_scheme);
    try tester.clickText("重新读取");
    try perform(&view, .reload);
    try t.expect(!view.dirty() and view.draft.defaults.ascii);
    try t.expectEqual(inkora.candidate_theme.Scheme.solarized_dark, view.draft.candidate.color_scheme);
    // An external edit survives both a stale save and an invalid reload.
    try temp.dir.writeFile(t.io, .{ .sub_path = "ime.json", .data = "invalid" });
    try t.expectError(error.ConfigurationChanged, view.execute(.save));
    try t.expectError(error.SyntaxError, view.execute(.reload));
    try t.expect(document.value().defaults.ascii);
    for (std.enums.values(@import("preferences.zig").Page)) |page| {
        view.page = page;
        tester.frame();
        try t.expect(tester.hasText("保存设置"));
    }
}

test "preferences phrase validation, offline lock refusal, backup import and learning restore" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
    const workspace = try std.fs.path.join(t.allocator, &.{ parent, "rime-ice" });
    defer t.allocator.free(workspace);
    try temp.dir.createDir(t.io, "rime-ice", .default_dir);
    try inkora.learning.claim(t.io, workspace);
    const phrases = try std.fs.path.join(t.allocator, &.{ parent, "source.txt" });
    defer t.allocator.free(phrases);
    try temp.dir.writeFile(t.io, .{ .sub_path = "source.txt", .data = "测试短语\tceshi\t10\n" });
    var document = try inkora.preferences.Document.open(t.allocator, t.io, path);
    defer document.deinit();
    var engine = inkora.MockEngine.initialize(t.allocator);
    defer engine.deinitialize();
    var session = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer session.deinit();
    var model = try inkora.CandidateModel.init(t.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &session));
    defer model.deinit();
    var view = Preferences.init(&document, &model);
    defer view.deinit();
    view.phrase_path.set(phrases);
    try view.execute(.validate_phrases);
    try t.expectError(error.FileNotFound, temp.dir.access(t.io, "rime-ice/custom_phrase.txt", .{}));
    {
        var manager = try inkora.learning.Manager.open(t.io, workspace);
        defer manager.deinit();
        try t.expectError(error.WouldBlock, view.execute(.import_phrases));
        try t.expectError(error.WouldBlock, view.execute(.archive));
    }
    try view.execute(.import_phrases);
    try temp.dir.access(t.io, "rime-ice/custom_phrase.txt", .{});
    try temp.dir.createDir(t.io, "rime-ice/rime_ice.userdb", .default_dir);
    try view.execute(.archive);
    try t.expect(inkora.learning.validId(view.restore_id.text()));
    try view.execute(.restore);
    try t.expectError(error.LearningDatabaseExists, view.execute(.restore));
    try t.expectError(error.FileNotFound, temp.dir.access(t.io, "ime.json", .{}));
}
