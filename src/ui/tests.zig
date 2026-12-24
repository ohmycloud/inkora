const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const inkora = @import("inkora");
const CandidateWindow = @import("candidate_window.zig").CandidateWindow;
const testing = std.testing;

test "preedit without candidates keeps inline composition but draws no empty panel" {
    var engine = inkora.MockEngine.initialize(testing.allocator);
    defer engine.deinitialize();
    var app = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer app.deinit();
    var model = try inkora.CandidateModel.init(testing.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &app));
    defer model.deinit();
    // Replace the owned empty snapshot with a composing, untranslated snapshot.
    const untranslated: inkora.engine.Context = blk: {
        const preedit = try testing.allocator.dupe(u8, "lll");
        errdefer testing.allocator.free(preedit);
        const candidates = try testing.allocator.alloc(inkora.engine.Candidate, 0);
        break :blk .{ .allocator = testing.allocator, .preedit = preedit, .cursor = 3, .selection_start = 0, .selection_end = 3, .candidates = candidates, .page = 0, .page_size = 5, .is_last_page = true, .highlighted = 0 };
    };
    model.context.?.deinit();
    model.context = untranslated;
    var view: CandidateWindow = .{ .model = &model };
    var tester: ui.Tester = undefined;
    try tester.init(testing.allocator, view.asView(), .{ .width = 640, .height = 360 });
    defer tester.deinit();
    tester.frame();
    try testing.expect(model.visible() and !view.visible());
    try testing.expect(!tester.hasText("lll"));
    view.mode_hint = .chinese;
    tester.frame();
    try testing.expect(view.visible() and tester.hasText("中文"));
    try testing.expectEqual(CandidateWindow.hint_size, view.desired);
}

test "Shift status renders compactly in an empty editor and alongside candidates" {
    var engine = inkora.MockEngine.initialize(testing.allocator);
    defer engine.deinitialize();
    var app = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer app.deinit();
    var model = try inkora.CandidateModel.init(testing.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &app));
    defer model.deinit();
    var view: CandidateWindow = .{ .model = &model, .mode_hint = .chinese };
    var tester: ui.Tester = undefined;
    try tester.init(testing.allocator, view.asView(), .{ .width = 640, .height = 360 });
    defer tester.deinit();
    for ([_]inkora.ime_config.Appearance{ .light, .dark }) |appearance| {
        view.settings.appearance = appearance;
        for ([_]inkora.mode_hint.Mode{ .chinese, .english }) |mode| {
            view.mode_hint = mode;
            tester.frame();
            try testing.expect(tester.hasText(mode.label()) and tester.hasText("⇧ Shift"));
            try testing.expectEqual(CandidateWindow.hint_size, view.desired);
            try testing.expect(!tester.ctx.animating and tester.ctx.frame_in == null);
            const pixels = try tester.render(testing.allocator);
            pixels.deinit(testing.allocator);
        }
    }
    for ([_]inkora.candidate_theme.Scheme{ .blue_sail_gradient, .sea_salt_rose_gradient }) |scheme| {
        view.settings.color_scheme = scheme;
        for (std.enums.values(inkora.candidate_theme.Swatch)) |swatch| {
            view.settings.background_swatch = swatch;
            tester.frame();
            for (tester.ctx.nodes.items) |node| switch (node.content) {
                .image => return error.UnexpectedCandidateGradient,
                else => {},
            };
            try testing.expectEqual(CandidateWindow.hint_size, view.desired);
            const pixels = try tester.render(testing.allocator);
            pixels.deinit(testing.allocator);
        }
    }
    try app.typePinyin("nihao");
    try model.refresh();
    view.mode_hint = .chinese;
    tester.frame();
    try testing.expect(tester.hasText("你好") and tester.hasText("中文"));
    try app.clear();
    try model.refresh();
    view.mode_hint = null;
    tester.frame();
    try testing.expect(!tester.hasText("中文") and !tester.hasText("English"));
}

test "solid swatches render in both layouts and settings gradients never enter candidate surfaces" {
    var engine = inkora.MockEngine.initialize(testing.allocator);
    defer engine.deinitialize();
    var app = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer app.deinit();
    try app.typePinyin("nihao");
    var model = try inkora.CandidateModel.init(testing.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &app));
    defer model.deinit();
    var view: CandidateWindow = .{ .model = &model };
    var tester: ui.Tester = undefined;
    try tester.init(testing.allocator, view.asView(), .{ .width = 680, .height = 420 });
    defer tester.deinit();
    for ([_]inkora.ime_config.Layout{ .vertical, .horizontal }) |layout| {
        view.settings.layout = layout;
        for (std.enums.values(inkora.candidate_theme.Swatch)) |swatch| {
            view.settings.background_swatch = swatch;
            var hashes: [std.enums.values(inkora.candidate_theme.Scheme).len]u64 = undefined;
            for (std.enums.values(inkora.candidate_theme.Scheme), 0..) |scheme, index| {
                view.settings.color_scheme = scheme;
                tester.frame();
                try testing.expect(tester.hasText("你好") and tester.hasText("Hello") and tester.hasText("你好 👋"));
                var controls: usize = 0;
                for (tester.ctx.nodes.items) |node| {
                    if (node.style.control) {
                        controls += 1;
                        try testing.expect(node.style.background == null);
                    }
                    switch (node.content) {
                        .text => |text| {
                            try testing.expectEqual(ui.Weight.regular, text.style.weight);
                            if (std.mem.eql(u8, text.str, "你好")) {
                                // Inverse light presets must remain legible after
                                // removing their blue/black selection backgrounds.
                                if (scheme == .aqua or scheme == .ink) try testing.expect(text.color.r < 0.1 and text.color.g < 0.3);
                            }
                            var ancestor = node.parent;
                            while (ancestor < tester.ctx.nodes.items.len) {
                                const parent = tester.ctx.nodes.items[ancestor];
                                if (parent.style.control) {
                                    try testing.expect(node.rect.y >= parent.rect.y and node.rect.y + node.rect.h <= parent.rect.y + parent.rect.h + 0.5);
                                    break;
                                }
                                ancestor = parent.parent;
                            }
                        },
                        else => {},
                    }
                }
                try testing.expectEqual(model.context.?.candidates.len, controls);
                const before_highlight = view.desired;
                model.perform(.{ .key = inkora.engine.Key.down });
                tester.frame();
                try testing.expectEqual(before_highlight, view.desired);
                model.perform(.{ .key = inkora.engine.Key.up });
                tester.frame();
                const pixels = try tester.render(testing.allocator);
                defer pixels.deinit(testing.allocator);
                hashes[index] = std.hash.Wyhash.hash(0, pixels.bytes);
                const equivalent: ?inkora.candidate_theme.Scheme = switch (scheme) {
                    .blue_sail_gradient => .blue_sail,
                    .sea_salt_rose_gradient => .sea_salt_rose,
                    else => null,
                };
                for (hashes[0..index], 0..) |earlier, earlier_index| {
                    try testing.expect((hashes[index] == earlier) == (equivalent != null and @backingInt(equivalent.?) == earlier_index));
                }
                if (inkora.candidate_theme.design(scheme) != null) {
                    for (tester.ctx.nodes.items) |node| switch (node.content) {
                        .image => return error.UnexpectedCandidateGradient,
                        else => {},
                    };
                    // Empty padding must remain the same color horizontally and
                    // vertically, independent of the selected settings treatment.
                    const y: usize = @intFromFloat((CandidateWindow.inset + 4) * tester.scale);
                    const left: usize = @intFromFloat((CandidateWindow.inset + 20) * tester.scale);
                    const right: usize = @intFromFloat((view.desired.w - CandidateWindow.inset - 20) * tester.scale);
                    var difference: i32 = 0;
                    for (0..3) |channel| difference += @intCast(@abs(@as(i32, pixels.bytes[(y * pixels.width + left) * 4 + channel]) - @as(i32, pixels.bytes[(y * pixels.width + right) * 4 + channel])));
                    try testing.expect(difference <= 3);
                    const bottom: usize = @intFromFloat((view.desired.h - CandidateWindow.inset - 4) * tester.scale);
                    for (0..3) |channel| {
                        const top_color = pixels.bytes[(y * pixels.width + left) * 4 + channel];
                        const bottom_color = pixels.bytes[(bottom * pixels.width + left) * 4 + channel];
                        try testing.expect(@abs(@as(i32, top_color) - @as(i32, bottom_color)) <= 1);
                    }
                }
                try testing.expect(!tester.ctx.animating and tester.ctx.frame_in == null);
            }
        }
    }
}

const CommitSink = struct {
    matched: bool = false,
    fn receive(ptr: *anyopaque, text: []const u8) void {
        const self: *@This() = @ptrCast(@alignCast(ptr));
        self.matched = std.mem.eql(u8, text, "拟好");
    }
};

test "mock candidate selection, page controls, UTF-8 and empty-state visibility" {
    var engine = inkora.MockEngine.initialize(testing.allocator);
    defer engine.deinitialize();
    var app = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer app.deinit();
    try app.typePinyin("nihao");
    var model = try inkora.CandidateModel.init(testing.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &app));
    defer model.deinit();
    var sink: CommitSink = .{};
    model.on_commit = .{ .ptr = &sink, .call = CommitSink.receive };
    var view: CandidateWindow = .{ .model = &model };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, view.asView(), .{ .width = 660, .height = 380 });
    defer t.deinit();
    t.ctx.transparent_root = true;
    t.theme.background = .{ .a = 0 };
    t.frame();
    try testing.expect(!t.hasText("ni hao"));
    try testing.expect(t.hasText("你好"));
    try testing.expect(t.hasText("Hello"));
    try testing.expect(t.hasText("你好 👋"));
    try testing.expect(!t.ctx.animating);
    try testing.expect(t.ctx.frame_in == null);
    const first = t.findText("你好").?;
    const second = t.findText("拟好").?;
    try testing.expect(first.y < CandidateWindow.inset + view.settings.padding + view.settings.font_size);
    // The only "1" is the candidate selection label, never a page counter.
    var first_labels: usize = 0;
    for (t.ctx.nodes.items) |node| switch (node.content) {
        .text => |text| if (std.mem.eql(u8, text.str, "1")) {
            first_labels += 1;
        },
        else => {},
    };
    try testing.expectEqual(@as(usize, 1), first_labels);
    try testing.expect(second.y > first.y);
    try testing.expect(!t.hasText("‹") and !t.hasText("›"));
    model.perform(.{ .key = .{ .code = '=' } });
    t.frame();
    try testing.expectEqual(@as(usize, 1), model.context.?.page);
    try testing.expect(t.hasText("🙂"));
    try testing.expect(!t.hasText("2 / end") and !t.hasText("ni hao"));
    model.perform(.{ .key = .{ .code = '=' } }); // Last-page presses are consumed.
    t.frame();
    try testing.expectEqual(@as(usize, 1), model.context.?.page);
    model.perform(.{ .key = .{ .code = '-' } });
    t.frame();
    try testing.expectEqual(@as(usize, 0), model.context.?.page);
    try t.clickText("拟好");
    try testing.expectEqual(@as(usize, 1), model.commits);
    try testing.expect(sink.matched);
    try testing.expect(!model.visible());
    try testing.expect(!t.hasText("你好"));
    try testing.expect(!t.ctx.animating);
}

test "horizontal layout wraps within bounds and dynamic settings update immediately" {
    var engine = inkora.MockEngine.initialize(testing.allocator);
    defer engine.deinitialize();
    var app = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer app.deinit();
    try app.typePinyin("nihao");
    var model = try inkora.CandidateModel.init(testing.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &app));
    defer model.deinit();
    var view: CandidateWindow = .{ .model = &model, .settings = .{ .layout = .horizontal, .appearance = .light } };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, view.asView(), .{ .width = 680, .height = 400 });
    defer t.deinit();
    t.ctx.transparent_root = true;
    t.theme.background = .{ .a = 0 };
    t.frame();
    const first = t.findText("你好").?;
    const second = t.findText("拟好").?;
    try testing.expect(!t.hasText("ni hao"));
    try testing.expectApproxEqAbs(first.y, second.y, 0.5);
    try testing.expect(second.x > first.x);
    const wide = view.desired;
    {
        const previous = model.context.?.preedit;
        const long_preedit = try testing.allocator.dupe(u8, "ni hao ni hao ni hao ni hao ni hao ni hao ni hao ni hao ni hao ni hao");
        model.context.?.preedit = long_preedit;
        defer {
            model.context.?.preedit = previous;
            testing.allocator.free(long_preedit);
        }
        t.frame();
        try testing.expect(!t.hasText(long_preedit));
        try testing.expectEqual(wide, view.desired);
    }
    view.settings.max_width = 280;
    view.settings.font_size = 24;
    view.settings.appearance = .dark;
    t.frame();
    try testing.expect(view.desired.w <= 280);
    try testing.expect(view.desired.h > wide.h);
    for ([_][]const u8{ "你好", "拟好", "你号", "Hello", "你好 👋" }) |label| {
        const rect = t.findText(label) orelse return error.MissingCandidate;
        try testing.expect(rect.x >= 0 and rect.x + rect.w <= 280);
    }
    const pixels = try t.render(testing.allocator);
    defer pixels.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), pixels.bytes[3]);
    try testing.expect(!t.ctx.animating and t.ctx.frame_in == null);

    // Native window geometry must stay stable with fractional CoreText widths.
    view.settings.font_family = "PingFang SC";
    view.settings.font_size = 23.5;
    t.frame();
    try testing.expectEqual(@ceil(view.desired.w), view.desired.w);
    try testing.expectEqual(@ceil(view.desired.h), view.desired.h);

    // A smaller target display constrains content before native window clamping.
    view.screen_limit = .{ .w = 280, .h = 190 };
    t.resize(280, 190);
    try testing.expect(view.desired.h <= 190);
    try testing.expect(!t.hasText("‹") and !t.hasText("›"));
    model.perform(.{ .key = .{ .code = '=' } });
    t.frame();
    try testing.expectEqual(@as(usize, 1), model.context.?.page);
}

test "model rejects invalid replacement without discarding composition and survives repeated updates" {
    var engine = inkora.MockEngine.initialize(testing.allocator);
    defer engine.deinitialize();
    var app = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer app.deinit();
    var model = try inkora.CandidateModel.init(testing.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &app));
    defer model.deinit();
    model.perform(.{ .compose = "nihao" });
    model.perform(.{ .compose = "ni好" });
    try testing.expectEqualStrings("InvalidPinyin", model.error_name.?);
    try testing.expectEqualStrings("ni hao", model.context.?.preedit);
    for (0..100) |_| {
        model.perform(.{ .compose = "nihao" });
        model.perform(.{ .key = inkora.engine.Key.down });
        try testing.expectEqual(@as(usize, 1), model.context.?.highlighted);
        model.perform(.{ .select = 0 });
        try testing.expect(!model.visible());
    }
    try testing.expectEqual(@as(usize, 100), model.commits);
    try testing.expect(model.error_name == null);
}
