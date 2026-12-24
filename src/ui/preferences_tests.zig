const std = @import("std");
const ui = @import("nanoui").ui;
const inkora = @import("inkora");
const Preferences = @import("preferences.zig").Preferences;
const Action = @import("preferences.zig").Action;
const t = std.testing;

test "original light designs save and reload independently of dark system appearance" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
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
    view.page = .appearance;
    view.draft.candidate.layout = .horizontal;
    view.draft.candidate.appearance = .dark;
    view.preview_dark = true;
    view.font.set("PingFang SC");
    var tester: ui.Tester = undefined;
    try tester.init(t.allocator, view.asView(), .{ .width = Preferences.window_size.w, .height = Preferences.window_size.h, .dark = true });
    defer tester.deinit();
    tester.frame();
    for ([_]inkora.candidate_theme.Scheme{ .blue_sail, .sea_salt_rose, .blue_sail_gradient, .sea_salt_rose_gradient }) |scheme| {
        try clickControl(&tester, inkora.candidate_theme.metadata(scheme).label);
        try t.expect(!tester.ctx.theme.dark and tester.hasText("纯色背景"));
        try t.expect(!tester.hasText("深色预览"));
        try t.expectEqual(inkora.ime_config.Appearance.light, view.preview.settings.appearance);
        try expectThemedGallery(&tester, scheme);
        for (std.enums.values(inkora.candidate_theme.Swatch), 0..) |swatch, index| {
            const label = ([_][]const u8{ "候选窗颜色 1", "候选窗颜色 2", "候选窗颜色 3", "候选窗颜色 4" })[index];
            try clickControl(&tester, label);
            try t.expectEqual(swatch, view.current().candidate.background_swatch);
            try t.expectEqual(swatch, view.preview.settings.background_swatch);
            try view.execute(.save);
            try document.reload();
            try t.expectEqual(swatch, document.value().candidate.background_swatch);
            try t.expectEqual(inkora.ime_config.current_version, document.value().version);
            try clickControl(&tester, label);
            try t.expect(!view.dirty() and view.pending == null);
        }
        try t.expectEqual(scheme, document.value().candidate.color_scheme);
        try t.expectEqual(inkora.ime_config.Appearance.dark, document.value().candidate.appearance);
        try t.expectEqual(inkora.ime_config.Layout.horizontal, document.value().candidate.layout);
        try t.expectEqualStrings("PingFang SC", document.value().candidate.font_family.?);
        try t.expect(!view.dirty());
        const viewport = contentViewport(&tester);
        tester.scroll(viewport.x + viewport.w / 2, viewport.y + viewport.h / 2, 100000);
        tester.frame();
        const pixels = try tester.render(t.allocator);
        defer pixels.deinit(t.allocator);
        try expectPaintedText(&tester, pixels, "候选窗预览");
        try expectPaintedText(&tester, pixels, "主题配色");
    }
}

test "fuzzy controls persist, dictionary actions defer IO, and about links use queued actions" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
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
    var tester: ui.Tester = undefined;
    try tester.init(t.allocator, view.asView(), .{ .width = Preferences.window_size.w, .height = Preferences.window_size.h });
    defer tester.deinit();
    tester.frame();
    try clickControl(&tester, "模糊音与拼写");
    try clickControl(&tester, "n → l");
    try t.expect(view.current().fuzzy.n_to_l and !view.current().fuzzy.l_to_n);
    try t.expect((try inkora.ime_config.Config.readBytes(t.allocator, t.io, path)) == null);
    try tester.clickText("保存配置");
    try perform(&view, .save);
    try t.expect(document.value().fuzzy.n_to_l and document.value().version == inkora.ime_config.current_version);
    try clickControl(&tester, "词库");
    try t.expect(tester.hasText("雾凇拼音 · 基础词库"));
    try clickControl(&tester, "下载并校验");
    try t.expectEqual(Action.download, view.pending.?);
    try t.expectEqual(@as(usize, 0), view.selected_package);
    view.pending = null;
    try t.expectError(error.PlatformActionRequired, view.execute(.download));
    try t.expectError(error.FileNotFound, temp.dir.access(t.io, "dictionaries", .{}));
    view.downloaded[0] = true;
    tester.frame();
    try clickControl(&tester, "启用");
    try t.expect(view.current().dictionaries.rare_characters);
    try t.expectError(error.DictionaryNotInstalled, view.execute(.save));
    try t.expect(!document.value().dictionaries.enabled());
    // A missing/corrupt enabled package must remain disableable offline.
    view.downloaded[0] = false;
    tester.frame();
    try clickControl(&tester, "启用");
    try t.expect(!view.current().dictionaries.enabled());
    view.downloaded[3] = true;
    tester.frame();
    try clickControl(&tester, "设为默认词库");
    try t.expect(view.current().dictionaries.wanxiang);
    try t.expectError(error.DictionaryNotInstalled, view.execute(.save));
    try t.expect(!document.value().dictionaries.wanxiang);
    view.downloaded[3] = false;
    tester.frame();
    try clickControl(&tester, "设为默认词库");
    try t.expect(!view.current().dictionaries.wanxiang);
    try clickControl(&tester, "关于");
    try t.expect(tester.hasText("INKORA"));
    try clickControl(&tester, "开源仓库");
    try t.expectEqual(Action.open_repository, view.pending.?);
    view.pending = null;
    try clickControl(&tester, "输入方案");
    try clickControl(&tester, "雾凇拼音");
    try t.expect(view.current().profile == .ice and view.current().shared_data == null);
    try view.execute(.save);
    try t.expect(document.value().profile == .ice and document.value().shared_data == null);
}

fn perform(view: *Preferences, expected: Action) !void {
    try t.expectEqual(expected, view.pending.?);
    view.pending = null;
    try view.execute(expected);
}

// Exercise visible controls through actual hit testing, including scrolled cards.
fn contentViewport(tester: *ui.Tester) ui.Rect {
    for (tester.ctx.nodes.items) |node| if (node.style.scroll) return node.rect;
    unreachable;
}

// Check actual glyph pixels as well as the UI tree: an atlas/clip regression
// can leave a correctly measured text node blank in the first rendered frame.
fn expectPaintedText(tester: *ui.Tester, pixels: anytype, label: []const u8) !void {
    for (tester.ctx.nodes.items) |node| switch (node.content) {
        .text => |text| {
            if (!std.mem.eql(u8, text.str, label)) continue;
            const r = node.rect;
            try t.expect(r.x >= 0 and r.y >= 0 and r.x + r.w <= tester.size.w and r.y + r.h <= tester.size.h);
            const left: usize = @intFromFloat(r.x * tester.scale);
            const top: usize = @intFromFloat(r.y * tester.scale);
            const right: usize = @intFromFloat((r.x + r.w) * tester.scale);
            const bottom: usize = @intFromFloat((r.y + r.h) * tester.scale);
            var ink: usize = 0;
            for (top..bottom) |y| for (left..right) |x| {
                const at = (y * pixels.width + x) * 4;
                if (@min(pixels.bytes[at], pixels.bytes[at + 1], pixels.bytes[at + 2]) < 140) ink += 1;
            };
            try t.expect(ink > 20);
            return;
        },
        else => {},
    };
    return error.MissingPreviewLabel;
}

test "cold settings frames paint body labels with every original theme" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
    var document = try inkora.preferences.Document.open(t.allocator, t.io, path);
    defer document.deinit();
    var engine = inkora.MockEngine.initialize(t.allocator);
    defer engine.deinitialize();
    var session = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer session.deinit();
    var model = try inkora.CandidateModel.init(t.allocator, inkora.CandidateDriver.fromApp(inkora.MockEngine, &session));
    defer model.deinit();
    for ([_]inkora.candidate_theme.Scheme{ .blue_sail, .sea_salt_rose, .blue_sail_gradient, .sea_salt_rose_gradient }) |scheme| {
        var view = Preferences.init(&document, &model);
        defer view.deinit();
        view.page = .appearance;
        view.draft.profile = .ice;
        view.draft.candidate.color_scheme = scheme;
        view.draft.candidate.layout = .horizontal;
        view.draft.candidate.font_size = 22;
        view.draft.defaults.offline_glosses = true;
        var tester: ui.Tester = undefined;
        try tester.init(t.allocator, view.asView(), .{ .width = Preferences.window_size.w, .height = Preferences.window_size.h });
        defer tester.deinit();
        tester.frame();
        const pixels = try tester.render(t.allocator);
        defer pixels.deinit(t.allocator);
        try expectPaintedText(&tester, pixels, "候选窗预览");
        try expectPaintedText(&tester, pixels, "主题配色");
    }
}

fn expectThemedGallery(tester: *ui.Tester, scheme: inkora.candidate_theme.Scheme) !void {
    const design = inkora.candidate_theme.design(scheme).?;
    const color = design.sidebar;
    const expected: ui.Color = .{ .r = color.r, .g = color.g, .b = color.b, .a = color.a };
    var header: ?ui.Rect = null;
    for (tester.ctx.nodes.items) |node| {
        if (node.style.background) |background| {
            if (std.meta.eql(expected, background) and node.rect.x == Preferences.sidebar_width and node.rect.y == 0) header = node.rect;
        }
    }
    const region = header orelse return error.MissingThemedHeader;
    try t.expectApproxEqAbs(tester.size.w - Preferences.sidebar_width, region.w, 0.5);
    try t.expect(region.h <= 72);
    const viewport = contentViewport(tester);
    try t.expect(region.y + region.h <= viewport.y);
    try t.expect(!tester.hasText("持光输入法设置") and !tester.hasText("从配色到留白，找到顺眼的候选窗。"));
    for ([_][]const u8{ "A1", "A2", "B1", "B2" }) |code| try t.expect(!tester.hasText(code));
    var headings: usize = 0;
    for (tester.ctx.nodes.items) |node| switch (node.content) {
        .text => |text| {
            if (node.rect.x < Preferences.sidebar_width or
                !std.mem.eql(u8, text.str, inkora.candidate_theme.metadata(scheme).label) or node.rect.y >= region.h) continue;
            try t.expect(node.rect.y >= region.y and node.rect.y + node.rect.h <= region.y + region.h);
            headings += 1;
        },
        else => {},
    };
    try t.expectEqual(@as(usize, 1), headings);
    var swatches: usize = 0;
    for (tester.ctx.a11y_items.items) |entry| {
        if (!std.mem.startsWith(u8, entry.label, "候选窗颜色 ")) continue;
        const rect = tester.ctx.nodes.items[entry.node_index].rect;
        try t.expect(rect.y >= region.y and rect.y + rect.h <= region.y + region.h);
        swatches += 1;
    }
    try t.expectEqual(@as(usize, 4), swatches);
    var previous_bottom: ?f32 = null;
    for ([_]inkora.candidate_theme.Scheme{ .blue_sail, .sea_salt_rose, .blue_sail_gradient, .sea_salt_rose_gradient, .inkora, .aqua, .ink, .apathy, .solarized_light, .azure, .luna, .mojave_dark, .solarized_dark }) |item| {
        var card: ?ui.Rect = null;
        for (tester.ctx.a11y_items.items) |entry| {
            if (std.mem.eql(u8, entry.label, inkora.candidate_theme.metadata(item).label)) card = tester.ctx.nodes.items[entry.node_index].rect;
        }
        const rect = card orelse return error.MissingThemeCard;
        try t.expectApproxEqAbs(viewport.x, rect.x, 0.5);
        try t.expectApproxEqAbs(viewport.w - 6, rect.w, 0.5);
        if (previous_bottom) |bottom| try t.expect(rect.y > bottom);
        previous_bottom = rect.y + rect.h;
    }
}

test "compact preferences keep navigation, footer and scrolled page text within bounds" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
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
    view.draft.profile = .ice;
    view.draft.candidate.layout = .horizontal;
    view.downloaded = @splat(true);
    var tester: ui.Tester = undefined;
    try tester.init(t.allocator, view.asView(), .{ .width = Preferences.window_size.w, .height = Preferences.window_size.h });
    defer tester.deinit();
    for ([_]ui.Size{ Preferences.window_size, .{ .w = 1040, .h = 750 } }) |size| {
        tester.resize(size.w, size.h);
        for ([_]inkora.candidate_theme.Scheme{ .inkora, .sea_salt_rose }) |scheme| {
            view.draft.candidate.color_scheme = scheme;
            for (std.enums.values(@import("preferences.zig").Page)) |page| {
                view.page = page;
                tester.frame();
                var viewport = contentViewport(&tester);
                tester.scroll(viewport.x + viewport.w / 2, viewport.y + viewport.h / 2, 100000);
                for (0..48) |_| {
                    tester.frame();
                    viewport = contentViewport(&tester);
                    for (tester.ctx.nodes.items) |node| switch (node.content) {
                        .text => {
                            const r = node.rect;
                            if (r.x < Preferences.sidebar_width) {
                                try t.expect(r.x >= 0 and r.x + r.w <= Preferences.sidebar_width);
                                try t.expect(r.y >= 0 and r.y + r.h <= size.h);
                            } else if (r.y + r.h > viewport.y and r.y < viewport.y + viewport.h) {
                                try t.expect(r.x >= viewport.x and r.x + r.w <= viewport.x + viewport.w + 0.5);
                            } else if (r.y >= 0 and r.y + r.h <= size.h) {
                                try t.expect(r.x + r.w <= size.w);
                            }
                        },
                        else => {},
                    };
                    var at_end = false;
                    for (tester.ctx.nodes.items) |node| if (node.style.scroll) {
                        at_end = (tester.ctx.scroll.get(node.id) orelse 0) >= (tester.ctx.scroll_max.get(node.id) orelse 0);
                        break;
                    };
                    if (at_end) break;
                    tester.scroll(viewport.x + viewport.w / 2, viewport.y + viewport.h / 2, -200);
                }
            }
        }
    }
}

fn clickControl(tester: *ui.Tester, label: []const u8) !void {
    for (0..32) |_| {
        var rect: ?ui.Rect = null;
        var scrolled = false;
        for (tester.ctx.a11y_items.items) |item| {
            if (std.mem.eql(u8, item.label, label)) {
                rect = tester.ctx.nodes.items[item.node_index].rect;
                var ancestor = item.node_index;
                while (ancestor < tester.ctx.nodes.items.len) {
                    const node = tester.ctx.nodes.items[ancestor];
                    if (node.style.scroll) scrolled = true;
                    ancestor = node.parent;
                }
                break;
            }
        }
        const r = rect orelse return error.ControlNotFound;
        const viewport = contentViewport(tester);
        if (!scrolled or (r.y >= viewport.y and r.y + r.h <= viewport.y + viewport.h)) {
            tester.click(r.x + r.w / 2, r.y + r.h / 2);
            return;
        }
        tester.scroll(viewport.x + viewport.w / 2, viewport.y + viewport.h / 2, if (r.y < viewport.y) 180 else -180);
    }
    return error.ControlNotVisible;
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
    try tester.init(t.allocator, view.asView(), .{ .width = Preferences.window_size.w, .height = Preferences.window_size.h });
    defer tester.deinit();
    tester.frame();
    try t.expect(!view.dirty());
    try clickControl(&tester, "配色与候选窗");
    try t.expect(tester.hasText("你好"));
    try clickControl(&tester, "深色预览");
    try t.expect(view.preview_dark and !view.dirty());
    try t.expectEqual(inkora.ime_config.Appearance.dark, view.preview.settings.appearance);
    try t.expectEqual(inkora.ime_config.Appearance.system, view.current().candidate.appearance);
    try clickControl(&tester, "浅色预览");
    try t.expect(!view.preview_dark and !view.dirty());
    try clickControl(&tester, "碧水");
    try t.expect(tester.hasText("等待自动应用"));
    try t.expectEqual(inkora.candidate_theme.Scheme.aqua, view.preview.settings.color_scheme);
    try clickControl(&tester, "横向");
    try clickControl(&tester, "深色");
    view.font.set("PingFang SC");
    tester.frame();
    try t.expect(view.dirty());
    try t.expectEqual(inkora.ime_config.Layout.horizontal, view.preview.settings.layout);
    try t.expectEqual(inkora.ime_config.Appearance.light, view.preview.settings.appearance);
    try t.expectEqual(inkora.ime_config.Appearance.dark, view.current().candidate.appearance);
    const first = tester.findText("你好").?;
    const second = tester.findText("拟好").?;
    try t.expectApproxEqAbs(first.y, second.y, 0.5);
    try t.expect(first.x >= 0 and second.x + second.w <= tester.size.w);
    for (std.enums.values(inkora.candidate_theme.Scheme)) |scheme| {
        try clickControl(&tester, inkora.candidate_theme.metadata(scheme).label);
        try t.expectEqual(scheme, view.draft.candidate.color_scheme);
        try t.expectEqual(scheme, view.preview.settings.color_scheme);
        try t.expectEqual(inkora.ime_config.Layout.horizontal, view.preview.settings.layout);
        try t.expectEqualStrings("PingFang SC", view.preview.settings.font_family.?);
        if (inkora.candidate_theme.design(scheme) != null) {
            try t.expect(tester.hasText("纯色背景"));
            try t.expect(!tester.hasText("深色预览"));
            try t.expect(!tester.ctx.theme.dark);
            try t.expectEqual(inkora.ime_config.Appearance.light, view.preview.settings.appearance);
        }
    }
    try clickControl(&tester, "晒经·月");
    try clickControl(&tester, "输入习惯");
    try clickControl(&tester, "默认英文输入");
    try tester.clickText("保存配置");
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
        tester.frame();
        for (tester.ctx.a11y_items.items) |item| {
            if (!std.mem.eql(u8, item.label, "垂直滚动条")) continue;
            const rail = tester.ctx.nodes.items[item.node_index];
            const thumb = tester.ctx.nodes.items[rail.first_child].rect;
            try t.expectApproxEqAbs(@as(f32, 24), thumb.h, 0.01);
            try t.expect(thumb.y >= rail.rect.y and thumb.y + thumb.h <= rail.rect.y + rail.rect.h + 0.1);
        }
        var footer_found = false;
        for (tester.ctx.a11y_items.items) |item| {
            const r = tester.ctx.nodes.items[item.node_index].rect;
            if (std.mem.eql(u8, item.label, "保存配置") and r.y >= tester.size.h - 100 and r.y + r.h <= tester.size.h) footer_found = true;
        }
        try t.expect(footer_found);
    }
    // The visual thumb is short, but the entire rail remains draggable. Wheel
    // scrolling and the custom thumb use the same public offset, including ends.
    view.page = .fuzzy;
    tester.frame();
    tester.frame();
    var rail_rect: ?ui.Rect = null;
    var thumb_rect: ?ui.Rect = null;
    var scroll_id: ?u64 = null;
    for (tester.ctx.nodes.items) |node| if (node.style.scroll) {
        scroll_id = node.id;
    };
    for (tester.ctx.a11y_items.items) |item| if (std.mem.eql(u8, item.label, "垂直滚动条")) {
        const rail = tester.ctx.nodes.items[item.node_index];
        rail_rect = rail.rect;
        thumb_rect = tester.ctx.nodes.items[rail.first_child].rect;
    };
    const rail = rail_rect.?;
    const thumb = thumb_rect.?;
    tester.down(thumb.x + 2, thumb.y + 12);
    tester.move(thumb.x + 2, rail.y + rail.h - 12);
    tester.up();
    const maximum = tester.ctx.scroll_max.get(scroll_id.?).?;
    try t.expectApproxEqAbs(maximum, tester.ctx.scroll.get(scroll_id.?).?, 0.5);
    const viewport = contentViewport(&tester);
    tester.scroll(viewport.x + viewport.w / 2, viewport.y + viewport.h / 2, 180);
    try t.expect(tester.ctx.scroll.get(scroll_id.?).? < maximum);
    try t.expectEqual(@as(usize, 0), tester.ctx.scrollbars.count());
    for ([_]inkora.preferences_apply.Phase{ .waiting, .saving, .applying, .applied, .failed }, [_][]const u8{ "正在准备应用…", "正在校验并保存配置…", "正在编译并应用配置…", "已生效", "应用未完成" }) |phase, text| {
        view.application.phase = phase;
        tester.frame();
        try t.expect(tester.hasText(text));
        if (phase == .applied) {
            try tester.clickText("已生效");
            try t.expect(view.pending == null);
            try t.expectEqual(inkora.preferences_apply.Phase.applied, view.application.phase);
            for (tester.ctx.a11y_items.items) |item| {
                const rect = tester.ctx.nodes.items[item.node_index].rect;
                if (rect.y < contentViewport(&tester).y) try t.expect(!std.mem.eql(u8, item.label, "保存配置"));
            }
        }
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

test "health actions preserve drafts and explicit app mode strings survive save and reload" {
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const parent = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(parent);
    const path = try std.fs.path.join(t.allocator, &.{ parent, "ime.json" });
    defer t.allocator.free(path);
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
    var tester: ui.Tester = undefined;
    try tester.init(t.allocator, view.asView(), .{ .width = Preferences.window_size.w, .height = Preferences.window_size.h });
    defer tester.deinit();
    view.mode_apps[0].set("com.example.editor");
    view.draft.app_modes[0] = .{ .identifier = "", .ascii = true };
    view.draft.defaults.offline_glosses = true;
    view.draft.typos.transposition = true;
    tester.frame();
    try clickControl(&tester, "检查运行状态");
    try t.expectEqual(Action.refresh_health, view.pending.?);
    view.pending = null;
    try t.expectError(error.PlatformActionRequired, view.execute(.refresh_health));
    try t.expect(view.dirty());
    try t.expect((try inkora.ime_config.Config.readBytes(t.allocator, t.io, path)) == null);
    view.help_query.set("Unicode");
    tester.frame();
    try t.expect(tester.hasText("Unicode"));
    try view.execute(.save);
    try t.expect(!view.dirty());
    try t.expectEqualStrings("com.example.editor", document.value().app_modes[0].?.identifier);
    try view.execute(.reload);
    try t.expect(view.current().app_modes[0].?.ascii and view.current().defaults.offline_glosses and view.current().typos.transposition);
    view.mode_apps[0].set("invalid identifier");
    try t.expectError(error.InvalidApplicationIdentifier, view.execute(.save));
    try t.expectEqualStrings("com.example.editor", document.value().app_modes[0].?.identifier);
    try view.execute(.reset);
    try t.expect(view.current().app_modes[0] == null and !view.current().defaults.offline_glosses);
}
