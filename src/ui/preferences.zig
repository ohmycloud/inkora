const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const inkora = @import("inkora");
const CandidateWindow = @import("candidate_window.zig").CandidateWindow;
const Config = inkora.ime_config.Config;
const themes = inkora.candidate_theme;

pub const Page = enum { general, appearance, input, fuzzy, schemas, dictionary, advanced, about };
pub const Action = enum { save, reload, reset, browse_data, browse_phrases, validate_phrases, import_phrases, archive, restore, download, open_repository, open_engine, open_ice, open_licenses, open_package_home };
const titles = [_][]const u8{ "概览", "外观", "输入习惯", "模糊音与拼写", "输入方案", "词库", "高级", "关于" };
const subtitles = [_][]const u8{
    "让输入合乎习惯，让表达自在流动。",
    "从配色到留白，找到顺眼的候选窗。",
    "设置新会话的语言、Emoji 与简繁体默认值。",
    "按自己的发音习惯输入，保留标准拼写。",
    "选择基础拼音、雾凇全拼或小鹤双拼。",
    "内置雾凇拼音；扩展字词按需下载，全部在本机使用。",
    "启动回退、配置位置与备份。",
    "持光 · Inkora，本地运行的中文输入法。",
};

/// Borrows Document and preview model; owns all editable text buffers. Disk work
/// is queued for the host, never executed while constructing a UI frame.
pub const Preferences = struct {
    document: *inkora.preferences.Document,
    preview: CandidateWindow,
    draft: Config = .{},
    page: Page = .general,
    font: ui.TextBuffer = .{},
    shared: ui.TextBuffer = .{},
    phrase_path: ui.TextBuffer = .{},
    restore_id: ui.TextBuffer = .{},
    phrase_schema: usize = 0,
    // View-only state: comparing appearances never changes the saved draft.
    preview_dark: bool = false,
    pending: ?Action = null,
    on_request: ?struct { ptr: *anyopaque, call: *const fn (*anyopaque) void } = null,
    status: [256]u8 = @splat(0),
    status_len: usize = 0,
    failed: bool = false,
    rendered_pages: u8 = 0,
    downloaded: [inkora.dictionaries.catalog.len]bool = @splat(false),
    selected_package: usize = 0,
    download_busy: bool = false,
    downloading_package: ?usize = null,

    pub fn init(document: *inkora.preferences.Document, model: *inkora.CandidateModel) Preferences {
        var self: Preferences = .{ .document = document, .preview = .{ .model = model, .screen_limit = .{ .w = 420, .h = 350 } } };
        self.synchronize();
        return self;
    }

    pub fn deinit(self: *Preferences) void {
        self.font.deinit();
        self.shared.deinit();
        self.phrase_path.deinit();
        self.restore_id.deinit();
    }

    fn synchronize(self: *Preferences) void {
        self.draft = self.document.value();
        self.font.set(self.draft.candidate.font_family orelse "");
        self.shared.set(self.draft.shared_data orelse "");
        // No draft field borrows strings invalidated by a later Document save.
        self.draft.candidate.font_family = null;
        self.draft.shared_data = null;
    }

    pub fn current(self: *const Preferences) Config {
        var result = self.draft;
        result.candidate.font_family = if (self.font.text().len == 0) null else self.font.text();
        result.shared_data = if (result.profile == .ice and self.shared.text().len != 0) self.shared.text() else null;
        return result;
    }

    pub fn dirty(self: *const Preferences) bool {
        var a = self.current();
        var b = self.document.value();
        if (!std.mem.eql(u8, a.schemaId(), b.schemaId()) or
            !std.mem.eql(u8, a.shared_data orelse "", b.shared_data orelse "") or
            !std.mem.eql(u8, a.candidate.font_family orelse "", b.candidate.font_family orelse "")) return true;
        a.version = 4;
        b.version = 4;
        a.schema = null;
        b.schema = null;
        a.shared_data = null;
        b.shared_data = null;
        a.candidate.font_family = null;
        b.candidate.font_family = null;
        return !std.meta.eql(a, b);
    }

    pub fn report(self: *Preferences, failed: bool, comptime fmt: []const u8, args: anytype) void {
        const text = std.fmt.bufPrint(&self.status, fmt, args) catch "操作未完成";
        self.status_len = text.len;
        self.failed = failed;
    }

    pub fn reportError(self: *Preferences, err: anyerror) void {
        const message: ?[]const u8 = switch (err) {
            error.ConfigurationChanged => "配置已被其他程序修改，请重新读取后再编辑。",
            error.WouldBlock => "Inkora 正在使用此工作区，请关闭输入法进程后再维护词库。",
            error.InvalidCandidateSettings => "外观参数无效，请检查字体和数值范围。",
            error.IceDataPathRequired, error.InvalidPath, error.FileNotFound => "路径无效或文件不存在，请重新选择。",
            error.UnmanagedWorkspace => "该目录不是 Inkora 管理的工作区，已拒绝修改。",
            error.LearningDatabaseExists => "已有新的学习数据，请先归档，再恢复旧备份。",
            error.NoLearningDatabase => "没有可归档或恢复的学习数据库。",
            error.InvalidPhraseTable, error.DuplicatePhrase, error.EmptyPhraseTable, error.PhraseTableTooLarge => "短语表格式无效、存在重复项或超过大小限制，请检查文件。",
            error.InvalidBackupId, error.InvalidBackup => "恢复编号或备份无效，请检查后重试。",
            error.AccessDenied, error.PermissionDenied => "没有文件访问权限，请检查所选路径。",
            error.DictionaryNotInstalled => "请先下载并校验所选词库，再保存启用设置。",
            error.DictionaryPackageMismatch => "词库校验未通过，未启用；请检查下载或选择其他版本。",
            error.DictionaryDownloadFailed => "下载未完成，请检查网络后重试；已有词库保持可用。",
            error.CustomizationConflict => "工作区已有个人定制，已保留原文件；请先处理定制冲突。",
            else => null,
        };
        if (message) |text| self.report(true, "{s}", .{text}) else self.report(true, "操作未完成：{s}", .{@errorName(err)});
    }

    fn request(self: *Preferences, action: Action) void {
        if (self.pending != null) return;
        self.pending = action;
        if (self.on_request) |notify| notify.call(notify.ptr);
    }

    /// Called by the host after painting. Browse actions are platform-owned.
    pub fn execute(self: *Preferences, action: Action) !void {
        const doc = self.document;
        switch (action) {
            .save => {
                const id = try doc.save(self.current());
                self.synchronize();
                if (id) |value| self.report(false, "已保存 · 备份 {s} · 重启 Inkora 后生效", .{value}) else self.report(false, "配置未变化", .{});
            },
            .reload => {
                try doc.reload();
                self.synchronize();
                self.report(false, "已重新读取磁盘配置", .{});
            },
            .reset => {
                self.draft = .{};
                self.font.clear();
                self.shared.clear();
                self.report(false, "默认值已载入草稿，点击保存后写入", .{});
            },
            .validate_phrases, .import_phrases => {
                if (!std.fs.path.isAbsolute(self.phrase_path.text())) return error.InvalidPath;
                const bytes = try inkora.phrases.readFile(doc.allocator, doc.io, .cwd(), self.phrase_path.text()) orelse return error.FileNotFound;
                defer doc.allocator.free(bytes);
                var prepared = try inkora.phrases.Prepared.init(doc.allocator, if (self.phrase_schema == 0) .rime_ice else .double_pinyin_flypy, bytes);
                defer prepared.deinit();
                if (action == .validate_phrases) {
                    self.report(false, "格式有效 · {d} 条短语 · 尚未导入", .{prepared.entries});
                } else {
                    var manager = try self.openLearning();
                    defer manager.deinit();
                    const id = try prepared.apply(&manager);
                    if (id) |value| self.report(false, "已导入 {d} 条 · 备份 {s}", .{ prepared.entries, value }) else self.report(false, "词库未变化", .{});
                }
            },
            .archive => {
                var manager = try self.openLearning();
                defer manager.deinit();
                const id = try manager.archive();
                self.restore_id.set(&id);
                self.report(false, "学习数据已归档 · 恢复编号 {s}", .{id});
            },
            .restore => {
                var manager = try self.openLearning();
                defer manager.deinit();
                try manager.restore(self.restore_id.text());
                self.report(false, "学习数据已恢复", .{});
            },
            .browse_data, .browse_phrases, .download, .open_repository, .open_engine, .open_ice, .open_licenses, .open_package_home => return error.PlatformActionRequired,
        }
    }

    fn openLearning(self: *Preferences) !inkora.learning.Manager {
        const path = try std.fs.path.join(self.document.allocator, &.{ std.fs.path.dirname(self.document.path).?, "rime-ice" });
        defer self.document.allocator.free(path);
        return inkora.learning.Manager.open(self.document.io, path);
    }

    /// Host calls between frames. Hashing package files is never rendering work.
    pub fn refreshDownloads(self: *Preferences) !void {
        const root = try std.fs.path.join(self.document.allocator, &.{ std.fs.path.dirname(self.document.path).?, "dictionaries" });
        defer self.document.allocator.free(root);
        for (&self.downloaded, 0..) |*available, index| available.* = inkora.dictionaries.available(self.document.allocator, self.document.io, root, index);
    }

    pub fn asView(self: *Preferences) ui.View {
        return .init(self, build);
    }

    pub fn build(self: *Preferences, c: *ui.Context) void {
        self.rendered_pages |= @as(u8, 1) << @intCast(@backingInt(self.page));
        // The settings chrome follows the system, independently of candidate previews.
        c.theme_chosen = null;
        ui.row(c, .{ .width = .fill, .height = .fill, .background = c.theme.background });
        defer ui.end(c);
        self.sidebar(c);
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .xy(26, 20), .gap = 16 });
        defer ui.end(c);
        ui.row(c, .{ .width = .fill, .height = .{ .px = 30 }, .align_items = .center });
        ui.text(c, "持光输入法设置", .{ .size = 14, .weight = .medium });
        ui.spacer(c);
        ui.row(c, .{ .padding = .xy(10, 5), .radius = 12, .background = brand(c).alpha(0.08) });
        ui.text(c, if (self.dirty()) "有未保存的更改" else "与磁盘配置一致", .{ .size = 11, .color = brand(c) });
        ui.end(c);
        ui.end(c);

        // Each page keeps a separate scroll identity; the save bar never scrolls away.
        ui.keyInt(c, 200 + @as(u64, @backingInt(self.page)));
        ui.column(c, .{ .width = .fill, .height = .fill, .gap = 18, .padding = .{ .right = 10, .bottom = 16 }, .scroll = true, .clip = true });
        ui.column(c, .{ .width = .fill, .gap = 6, .padding = .{ .bottom = 4 } });
        ui.text(c, titles[@backingInt(self.page)], .{ .size = 25, .weight = .semibold });
        note(c, subtitles[@backingInt(self.page)]);
        ui.end(c);
        switch (self.page) {
            .general => self.general(c),
            .appearance => self.appearance(c),
            .input => self.input(c),
            .fuzzy => self.fuzzy(c),
            .schemas => self.schemas(c),
            .dictionary => self.dictionary(c),
            .advanced => self.advanced(c),
            .about => self.about(c),
        }
        ui.end(c);
        self.footer(c);
    }

    fn sidebar(self: *Preferences, c: *ui.Context) void {
        ui.column(c, .{ .width = .{ .px = 184 }, .height = .fill, .padding = .xy(14, 24), .gap = 5, .background = if (c.theme.dark) ui.Color.hex(0x222825) else ui.Color.hex(0xeef2ef) });
        defer ui.end(c);
        ui.row(c, .{ .width = .fill, .gap = 10, .padding = .{ .left = 8, .bottom = 20 }, .align_items = .center });
        ui.column(c, .{ .width = .{ .px = 38 }, .height = .{ .px = 38 }, .radius = 11, .background = ui.Color.hex(0xf5efdf), .align_items = .center, .justify = .center });
        ui.text(c, "文", .{ .size = 26, .color = ui.Color.hex(0x244f43) });
        ui.end(c);
        ui.column(c, .{ .gap = 2 });
        ui.text(c, "持光", .{ .size = 17, .weight = .medium });
        ui.text(c, "INKORA", .{ .size = 10, .color = c.theme.muted });
        ui.end(c);
        ui.end(c);
        self.nav(c, .general, "square.grid.2x2");
        navHeading(c, "输入");
        self.nav(c, .schemas, "character.book.closed");
        self.nav(c, .input, "keyboard");
        self.nav(c, .fuzzy, "waveform");
        navHeading(c, "个性化");
        self.nav(c, .appearance, "paintpalette");
        navHeading(c, "数据");
        self.nav(c, .dictionary, "books.vertical");
        navHeading(c, "系统");
        self.nav(c, .advanced, "slider.horizontal.3");
        self.nav(c, .about, "info.circle");
        ui.spacer(c);
        ui.text(c, "自在输入，持光而行。", .{ .size = 11, .color = c.theme.muted });
    }

    fn nav(self: *Preferences, c: *ui.Context, page: Page, symbol: []const u8) void {
        ui.keyInt(c, 100 + @as(u64, @backingInt(page)));
        const selected = self.page == page;
        const foreground = if (selected) brand(c) else c.theme.text;
        const hit = ui.pressable(c, .{ .direction = .row, .width = .fill, .height = .{ .px = 36 }, .padding = .xy(11, 8), .gap = 10, .align_items = .center, .radius = 8, .background = if (selected) brand(c).alpha(0.12) else .transparent, .control = true }, c.theme.surface_hover);
        c.addA11y(c.stack.items[c.stack.items.len - 1], .button, titles[@backingInt(page)], "", selected, true);
        ui.icon(c, symbol, .{ .size = 16, .frame = 18, .color = foreground });
        ui.text(c, titles[@backingInt(page)], .{ .size = 13, .color = foreground });
        ui.end(c);
        if (hit.clicked) {
            self.page = page;
            c.changed = true;
        }
    }

    fn general(self: *Preferences, c: *ui.Context) void {
        panel(c);
        ui.text(c, "你的持光", .{ .size = 17, .weight = .medium });
        ui.textf(c, .{ .size = 14 }, "当前方案  {s}", .{self.current().schemaId()});
        note(c, "设置先保留为草稿，点击保存后写入，下次启动输入法时生效。");
        ui.end(c);
        section(c, "常用设置");
        ui.row(c, .{ .width = .fill, .gap = 12 });
        self.shortcut(c, .appearance, "配色与候选窗", "主题、字体、留白");
        self.shortcut(c, .input, "输入默认值", "语言、Emoji、简繁体");
        self.shortcut(c, .schemas, "选择输入方案", "全拼与小鹤双拼");
        ui.end(c);
        section(c, "配置与数据");
        panel(c);
        note(c, "配置文件");
        ui.text(c, self.document.path, .{ .size = 12, .wrap = true });
        ui.divider(c);
        note(c, "保存前保留原配置备份；遇到外部修改时会提示冲突。");
        note(c, "设置页的候选示例是固定文字，不读取正在输入的内容。");
        ui.end(c);
    }

    fn shortcut(self: *Preferences, c: *ui.Context, page: Page, title: []const u8, detail: []const u8) void {
        const hit = ui.pressable(c, .{ .width = .fill, .height = .{ .px = 92 }, .padding = .all(16), .gap = 8, .radius = 12, .background = c.theme.surface, .border = c.theme.border.alpha(0.5), .control = true }, c.theme.surface_hover);
        c.addA11y(c.stack.items[c.stack.items.len - 1], .button, title, detail, false, true);
        ui.text(c, title, .{ .size = 14, .color = brand(c) });
        ui.text(c, detail, .{ .size = 11, .wrap = true, .color = c.theme.muted });
        ui.end(c);
        if (hit.clicked) {
            self.page = page;
            c.changed = true;
        }
    }

    fn appearance(self: *Preferences, c: *ui.Context) void {
        panel(c);
        ui.row(c, .{ .width = .fill, .align_items = .center });
        ui.text(c, "候选窗预览", .{ .size = 14, .weight = .medium });
        ui.spacer(c);
        var mode: usize = if (self.preview_dark) 1 else 0;
        if (ui.segmented(c, &.{ "浅色预览", "深色预览" }, &mode)) self.preview_dark = mode == 1;
        ui.end(c);
        if (!self.preview.model.visible()) self.preview.model.perform(.{ .compose = "nihao" });
        self.preview.settings = self.current().candidate;
        self.preview.settings.appearance = if (self.preview_dark) .dark else .light;
        self.preview.screen_limit = .{ .w = @max(320, @min(720, c.size.w - 286)), .h = 220 };
        ui.column(c, .{ .width = .fill, .height = .{ .px = if (self.draft.candidate.layout == .horizontal) 138 else 230 }, .padding = .all(8), .radius = 10, .background = if (self.preview_dark) ui.Color.hex(0x303532) else ui.Color.hex(0xf0f3f0), .clip = true });
        const choice = c.theme_chosen;
        self.preview.build(c);
        c.theme_chosen = choice;
        ui.end(c);
        note(c, "固定示例 · 预览明暗不会修改配置 · 候选文字保持普通字重");
        ui.end(c);

        section(c, "主题配色");
        note(c, "持光配色可跟随系统；Rime 主题保留各自的浅色或深色色板。");
        ui.row(c, .{ .width = .fill, .gap = 12 });
        self.themeCard(c, .inkora);
        // Empty space here would imply more adaptive presets, so explain the single choice.
        ui.column(c, .{ .width = .fill, .height = .{ .px = 112 }, .padding = .all(16), .gap = 8, .justify = .center });
        ui.text(c, "持光 · 自适应", .{ .size = 14, .color = brand(c) });
        note(c, "同一套配色，适应明暗环境。\n下方也可以选择固定色板。");
        ui.end(c);
        ui.end(c);
        self.themeGroup(c, false);
        self.themeGroup(c, true);
        note(c, "选中颜色表示首选候选；保留纤薄外框，不添加内层高亮背景。");

        section(c, "布局与字体");
        panel(c);
        settingRow(c, "候选排列", "横排紧凑，竖排便于逐项浏览。");
        var layout: usize = @backingInt(self.draft.candidate.layout);
        if (ui.segmented(c, &.{ "横向", "纵向" }, &layout)) self.draft.candidate.layout = @fromBackingInt(@intCast(layout));
        ui.end(c);
        ui.divider(c);
        settingRow(c, "默认主题明暗", "仅持光自适应配色使用此选项；保存后应用。");
        var appearance_index: usize = @backingInt(self.draft.candidate.appearance);
        if (ui.segmented(c, &.{ "跟随系统", "浅色", "深色" }, &appearance_index)) self.draft.candidate.appearance = @fromBackingInt(@intCast(appearance_index));
        ui.end(c);
        ui.divider(c);
        settingRow(c, "候选字体", "留空使用系统字体，缺失的字体会自动回退。");
        _ = ui.textField(c, &self.font, .{ .placeholder = "系统字体", .width = .{ .px = 230 } });
        ui.end(c);
        ui.divider(c);
        sliderRow(c, "候选字号", "候选文字的大小，单位为点。", &self.draft.candidate.font_size, 12, 36, false);
        ui.end(c);
        section(c, "尺寸与留白");
        panel(c);
        sliderRow(c, "候选窗圆角", "设为 0 使用直角。", &self.draft.candidate.radius, 0, 24, false);
        ui.divider(c);
        sliderRow(c, "内边距", "调整文字与外框之间的留白。", &self.draft.candidate.padding, 4, 24, false);
        ui.divider(c);
        sliderRow(c, "不透明度", "调整候选窗整体透明程度。", &self.draft.candidate.opacity, 0.5, 1, true);
        ui.divider(c);
        sliderRow(c, "最大宽度", "长候选超过可用宽度时换行，屏幕边界优先。", &self.draft.candidate.max_width, 160, 4096, false);
        ui.end(c);
    }

    fn themeGroup(self: *Preferences, c: *ui.Context, dark: bool) void {
        ui.text(c, if (dark) "深色配色 · 4" else "浅色配色 · 4", .{ .size = 12, .color = c.theme.muted });
        const schemes = if (dark) [_]themes.Scheme{ .azure, .luna, .mojave_dark, .solarized_dark } else [_]themes.Scheme{ .aqua, .ink, .apathy, .solarized_light };
        for (0..2) |row| {
            ui.row(c, .{ .width = .fill, .gap = 12 });
            for (schemes[row * 2 .. row * 2 + 2]) |scheme| self.themeCard(c, scheme);
            ui.end(c);
        }
    }

    fn themeCard(self: *Preferences, c: *ui.Context, scheme: themes.Scheme) void {
        const palette = themes.resolve(scheme, self.preview_dark);
        const active = self.draft.candidate.color_scheme == scheme;
        const meta = themes.metadata(scheme);
        const accent = if (scheme == .aqua or scheme == .ink) palette.selected_background else palette.selected_text;
        ui.keyInt(c, 1000 + @as(u64, @backingInt(scheme)));
        const hit = ui.pressable(c, .{ .width = .fill, .height = .{ .px = 112 }, .padding = .all(1), .gap = 0, .radius = 12, .background = c.theme.surface, .border = if (active) brand(c) else c.theme.border.alpha(0.65), .border_width = if (active) 2 else 1, .control = true, .clip = true }, null);
        c.addA11y(c.stack.items[c.stack.items.len - 1], .button, meta.label, meta.name, active, true);
        ui.column(c, .{ .width = .fill, .height = .{ .px = 69 }, .padding = .xy(12, 10), .align_items = .center, .justify = .center, .background = if (meta.dark or (scheme == .inkora and self.preview_dark)) ui.Color.hex(0x343738) else ui.Color.hex(0xeef0ef) });
        ui.row(c, .{ .padding = .xy(10, 6), .gap = 9, .radius = 7, .background = themeColor(palette.background), .border = themeColor(palette.border), .align_items = .center });
        for ([_][]const u8{ "持光", "输入", "你好" }, 0..) |sample, index| {
            ui.textf(c, .{ .size = 9, .color = themeColor(if (index == 0) accent else palette.label) }, "{d}", .{index + 1});
            ui.text(c, sample, .{ .size = 16, .color = themeColor(if (index == 0) accent else palette.text) });
        }
        ui.end(c);
        ui.end(c);
        ui.row(c, .{ .width = .fill, .height = .fill, .padding = .xy(12, 8), .gap = 8, .align_items = .center });
        ui.text(c, meta.label, .{ .size = 12 });
        ui.text(c, meta.name, .{ .size = 10, .color = c.theme.muted });
        ui.spacer(c);
        if (active) ui.icon(c, "checkmark.circle.fill", .{ .size = 15, .color = brand(c) });
        ui.end(c);
        ui.end(c);
        if (hit.clicked) {
            self.draft.candidate.color_scheme = scheme;
            c.changed = true;
        }
    }

    fn input(self: *Preferences, c: *ui.Context) void {
        section(c, "新会话默认值");
        panel(c);
        toggleRow(c, "默认英文输入", "关闭时从中文开始；轻按 Shift 可切换中英文。", &self.draft.defaults.ascii);
        ui.divider(c);
        toggleRow(c, "显示 Emoji 候选", "让方案提供的表情参与候选。", &self.draft.defaults.emoji);
        if (self.draft.profile == .ice) {
            ui.divider(c);
            toggleRow(c, "默认繁体中文", "在新建雾凇会话中启用繁体转换。", &self.draft.defaults.traditional);
        }
        ui.end(c);
        if (self.draft.profile != .ice) note(c, "繁体转换可在输入方案中选择雾凇后设置。");
        section(c, "打字时的快捷操作");
        panel(c);
        keyRow(c, "中英文切换", "轻按 Shift 切换；按住时在光标旁显示当前模式。", "⇧ Shift");
        ui.divider(c);
        keyRow(c, "候选翻页", "有候选时，减号向前翻页，等号向后翻页。", "−  /  =");
        ui.divider(c);
        keyRow(c, "选词与取消", "空格确认首选，数字选择候选，Escape 取消。", "Space  /  Esc");
        ui.end(c);
    }

    fn schemas(self: *Preferences, c: *ui.Context) void {
        panel(c);
        settingRow(c, "输入方案", "基础拼音与雾凇拼音随应用提供，无需另找数据目录。");
        var profile: usize = @backingInt(self.draft.profile);
        if (ui.segmented(c, &.{ "基础拼音", "雾凇拼音" }, &profile)) {
            self.draft.profile = @fromBackingInt(@intCast(profile));
            self.draft.schema = null;
            if (profile == 0) self.draft.defaults.traditional = false;
        }
        ui.end(c);
        if (self.draft.profile == .ice) {
            ui.divider(c);
            settingRow(c, "雾凇方案", "选择全拼或小鹤双拼。");
            var schema: usize = if (self.draft.schema == .double_pinyin_flypy) 1 else 0;
            if (ui.segmented(c, &.{ "雾凇全拼", "小鹤双拼" }, &schema)) self.draft.schema = if (schema == 0) .rime_ice else .double_pinyin_flypy;
            ui.end(c);
            ui.divider(c);
            note(c, "数据来源");
            note(c, if (self.shared.text().len == 0) "使用应用内置的雾凇拼音，启动时校验完整性。" else "使用自选的 Inkora 雾凇数据目录。");
            ui.row(c, .{ .width = .fill, .gap = 8 });
            if (ui.button(c, "使用内置雾凇", .{}).clicked) self.shared.clear();
            if (ui.button(c, "选择其他数据目录…", .{}).clicked) self.request(.browse_data);
            ui.end(c);
            if (self.shared.text().len != 0) _ = ui.textField(c, &self.shared, .{ .placeholder = "已准备的雾凇数据目录", .width = .fill });
        }
        ui.end(c);
        note(c, "切换方案只修改草稿，保存后在输入法下次启动时生效。");
    }

    fn fuzzy(self: *Preferences, c: *ui.Context) void {
        note(c, "适用于基础拼音和雾凇全拼。默认关闭；可单向或成对开启，小鹤双拼保留原键位。");
        panel(c);
        const rows = .{
            .{ "retroflex_to_flat", "zh/ch/sh → z/c/s", "平舌音也能找到翘舌音的字，例如 zi 也能输入「知」。" },
            .{ "flat_to_retroflex", "z/c/s → zh/ch/sh", "翘舌音也能找到平舌音的字，例如 zhi 也能输入「资」。" },
            .{ "n_to_l", "n → l", "以 l 开头的拼音也能找到 n 声母的字。" },
            .{ "l_to_n", "l → n", "以 n 开头的拼音也能找到 l 声母的字。" },
            .{ "f_to_h", "f → h", "以 h 开头的拼音也能找到 f 声母的字。" },
            .{ "h_to_f", "h → f", "以 f 开头的拼音也能找到 h 声母的字。" },
            .{ "en_eng", "en ↔ eng · in ↔ ing", "前后鼻音通用，例如 chen 与 cheng、lin 与 ling。" },
            .{ "an_ang", "an ↔ ang", "前后鼻音通用，也包含 ian/iang、uan/uang。" },
        };
        inline for (rows, 0..) |row, index| {
            ui.keyInt(c, 4000 + index);
            if (index != 0) ui.divider(c);
            ui.row(c, .{ .width = .fill, .gap = 14, .align_items = .center });
            toggleRow(c, row[1], row[2], &@field(self.draft.fuzzy, row[0]));
            if (ui.button(c, "还原", .{ .variant = .ghost, .disabled = !@field(self.draft.fuzzy, row[0]) }).clicked) @field(self.draft.fuzzy, row[0]) = false;
            ui.end(c);
        }
        ui.end(c);
        note(c, "开启后仍保留标准拼写和常用候选排序。保存后重启输入法生效。");
    }

    fn about(self: *Preferences, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .gap = 14, .padding = .xy(20, 22), .align_items = .center });
        ui.row(c, .{ .gap = 18, .align_items = .center, .justify = .center });
        _ = ui.image(c, .{ .key = "inkora-about-brand", .bytes = @embedFile("brand_icon"), .box = .{ .w = 82, .h = 82 }, .radius = 18 });
        ui.column(c, .{ .gap = 3 });
        ui.text(c, "INKORA", .{ .size = 36, .weight = .semibold });
        ui.text(c, "持光输入法", .{ .size = 23, .weight = .medium });
        ui.end(c);
        ui.end(c);
        ui.text(c, "自在输入，持光而行。", .{ .size = 17 });
        note(c, "基于 Rime 的开源中文输入法，本地运行，无遥测。");
        ui.end(c);
        panel(c);
        ui.textf(c, .{ .size = 19, .weight = .medium }, "版本 {s}", .{@import("build_info").version});
        aboutValue(c, "设置构建号", @import("build_info").build_number);
        aboutValue(c, "源码版本", @import("build_info").revision);
        aboutValue(c, "源码日期", @import("build_info").source_date);
        aboutValue(c, "构建模式", @import("build_info").mode);
        ui.end(c);
        panel(c);
        self.aboutLink(c, "开源仓库", "github.com/ohmycloud/inkora", "chevron.left.forwardslash.chevron.right", .open_repository);
        ui.divider(c);
        self.aboutLink(c, "Rime 引擎", "rime.im · 感谢中州韵社区", "globe", .open_engine);
        ui.divider(c);
        self.aboutLink(c, "雾凇拼音", "github.com/iDvel/rime-ice", "books.vertical", .open_ice);
        ui.end(c);
        section(c, "开源与许可");
        note(c, "Inkora 原创源码采用 MIT 协议。雾凇词库与部分主题数据采用 GPL-3.0；librime、nanoui 及其他依赖遵循各自许可，保留来源与声明。");
        if (ui.button(c, "第三方许可与声明 ↗", .{ .variant = .ghost }).clicked) self.request(.open_licenses);
        note(c, "© 2026 Inkora contributors · 感谢 Rime 与开源社区。");
    }

    fn aboutLink(self: *Preferences, c: *ui.Context, title: []const u8, detail: []const u8, symbol: []const u8, action: Action) void {
        const hit = ui.pressable(c, .{ .direction = .row, .width = .fill, .padding = .xy(4, 8), .gap = 15, .align_items = .center, .radius = 8, .control = true }, c.theme.surface_hover);
        c.addA11y(c.stack.items[c.stack.items.len - 1], .button, title, detail, false, true);
        ui.icon(c, symbol, .{ .size = 23, .frame = 30, .color = brand(c) });
        ui.column(c, .{ .width = .fill, .gap = 5 });
        ui.text(c, title, .{ .size = 14, .weight = .medium });
        note(c, detail);
        ui.end(c);
        ui.icon(c, "arrow.up.right", .{ .size = 14, .color = brand(c) });
        ui.end(c);
        if (hit.clicked) self.request(action);
    }

    fn dictionary(self: *Preferences, c: *ui.Context) void {
        section(c, "内置");
        panel(c);
        ui.row(c, .{ .width = .fill, .gap = 12, .align_items = .center });
        ui.icon(c, "books.vertical", .{ .size = 24, .color = brand(c) });
        ui.column(c, .{ .width = .fill, .gap = 5 });
        ui.text(c, "雾凇拼音 · 基础词库", .{ .size = 16, .weight = .medium });
        note(c, "常用字词、全拼与小鹤双拼 · GPL-3.0");
        ui.textf(c, .{ .size = 11, .color = c.theme.muted }, "锁定版本 {s} · 已内置", .{inkora.ice.revision[0..8]});
        ui.end(c);
        if (ui.button(c, if (self.draft.profile == .ice) "当前方案" else "使用雾凇", .{ .disabled = self.draft.profile == .ice }).clicked) {
            self.draft.profile = .ice;
            self.draft.schema = .rime_ice;
            self.shared.clear();
        }
        ui.end(c);
        ui.end(c);
        section(c, "可下载词库");
        for (inkora.dictionaries.catalog, 0..) |entry, index| {
            ui.keyInt(c, 3000 + index);
            panel(c);
            ui.row(c, .{ .width = .fill, .gap = 12, .align_items = .center });
            ui.column(c, .{ .width = .fill, .gap = 5 });
            ui.text(c, entry.title, .{ .size = 15, .weight = .medium });
            note(c, entry.detail);
            ui.textf(c, .{ .size = 11, .color = c.theme.muted }, "{d:.1} MB · GPL-3.0 · {s}", .{ @as(f64, @floatFromInt(entry.size)) / 1_000_000, entry.version });
            ui.end(c);
            if (self.downloaded[index] or self.draft.dictionaries.contains(index)) {
                var selected = self.draft.dictionaries.contains(index);
                if (ui.checkbox(c, "启用", &selected)) self.draft.dictionaries.set(index, selected);
            }
            if (!self.downloaded[index] and ui.button(c, if (self.downloading_package == index) "正在下载…" else "下载并校验", .{ .disabled = self.download_busy }).clicked) {
                self.selected_package = index;
                self.request(.download);
            }
            if (ui.button(c, "主页 ↗", .{ .variant = .ghost }).clicked) {
                self.selected_package = index;
                self.request(.open_package_home);
            }
            ui.end(c);
            if (self.downloaded[index]) note(c, "已下载并校验 · 勾选启用后保存，重启输入法生效。");
            if (!self.downloaded[index] and self.draft.dictionaries.contains(index)) note(c, "词库缺失或校验未通过，可关闭启用或重新下载。");
            ui.end(c);
        }
        note(c, "下载仅在点击时联网，校验通过后才可启用。关闭启用会保留下载文件；学习数据与自定义短语不受影响。");
        section(c, "个人词库维护");
        note(c, "以下操作只处理当前配置旁的持光私有工作区，要求输入法已关闭。");
        section(c, "自定义短语");
        panel(c);
        _ = ui.segmented(c, &.{ "全拼短语", "双拼短语" }, &self.phrase_schema);
        _ = ui.textField(c, &self.phrase_path, .{ .placeholder = "UTF-8 短语表的绝对路径", .width = .fill });
        note(c, "用 Tab 分隔短语、字母编码与可选整数权重。先检查格式，再备份并替换所选方案的短语表。");
        ui.row(c, .{ .width = .fill, .gap = 8 });
        if (ui.button(c, "选择短语表…", .{}).clicked) self.request(.browse_phrases);
        if (ui.button(c, "检查格式", .{}).clicked) self.request(.validate_phrases);
        if (ui.button(c, "备份并导入", .{}).clicked) self.request(.import_phrases);
        ui.end(c);
        ui.end(c);
        section(c, "学习数据");
        panel(c);
        note(c, "归档会保留原数据库，下次启动后重新学习。恢复时要求当前没有新的数据库。");
        if (ui.button(c, "归档学习数据…", .{}).clicked) self.request(.archive);
        ui.divider(c);
        _ = ui.textField(c, &self.restore_id, .{ .placeholder = "16 位恢复编号", .width = .fill });
        if (ui.button(c, "恢复学习数据…", .{}).clicked) self.request(.restore);
        ui.end(c);
    }

    fn advanced(self: *Preferences, c: *ui.Context) void {
        panel(c);
        toggleRow(c, "雾凇不可用时回退基础拼音", "仅在启动雾凇失败时使用独立的基础拼音工作区。", &self.draft.fallback_to_bootstrap);
        ui.end(c);
        section(c, "配置与备份");
        panel(c);
        ui.text(c, self.document.path, .{ .size = 12, .wrap = true });
        note(c, "原配置备份保存在同目录的 .inkora-preferences-backups 中。");
        note(c, "保存会检测外部修改。遇到冲突请先重新读取，避免覆盖其他程序的修改。");
        note(c, "重新读取会放弃当前草稿；恢复默认只修改草稿，保存后才写入。");
        ui.end(c);
    }

    fn footer(self: *Preferences, c: *ui.Context) void {
        ui.divider(c);
        ui.column(c, .{ .width = .fill, .height = .{ .px = 75 }, .gap = 10 });
        defer ui.end(c);
        ui.text(c, if (self.status_len == 0) "保存前自动保留原配置备份 · 重启持光后生效" else self.status[0..self.status_len], .{ .size = 11, .wrap = true, .color = if (self.failed) c.theme.danger else c.theme.muted, .max_lines = 2 });
        ui.row(c, .{ .width = .fill, .gap = 10, .align_items = .center });
        if (ui.button(c, "恢复默认", .{ .variant = .ghost, .disabled = self.pending != null or self.download_busy }).clicked) self.request(.reset);
        ui.spacer(c);
        if (ui.button(c, "重新读取", .{ .disabled = self.pending != null or self.download_busy }).clicked) self.request(.reload);
        if (ui.button(c, "保存设置", .{ .variant = .primary, .disabled = self.pending != null or self.download_busy }).clicked) self.request(.save);
        ui.end(c);
    }
};

fn aboutValue(c: *ui.Context, label: []const u8, value: []const u8) void {
    ui.row(c, .{ .width = .fill, .gap = 18, .align_items = .center });
    ui.column(c, .{ .width = .{ .px = 100 } });
    note(c, label);
    ui.end(c);
    ui.text(c, value, .{ .size = 12 });
    ui.end(c);
}

fn brand(c: *ui.Context) ui.Color {
    return if (c.theme.dark) .hex(0x99c6b2) else .hex(0x285e4b);
}

fn panel(c: *ui.Context) void {
    ui.column(c, .{ .width = .fill, .padding = .all(16), .gap = 14, .radius = 13, .background = c.theme.surface, .border = c.theme.border.alpha(0.5) });
}

fn navHeading(c: *ui.Context, title: []const u8) void {
    ui.column(c, .{ .padding = .{ .top = 15, .left = 11, .bottom = 4 } });
    ui.text(c, title, .{ .size = 10, .color = c.theme.muted });
    ui.end(c);
}

fn section(c: *ui.Context, title: []const u8) void {
    ui.text(c, title, .{ .size = 13, .weight = .medium, .color = c.theme.muted });
}

fn settingRow(c: *ui.Context, title: []const u8, detail: []const u8) void {
    ui.row(c, .{ .width = .fill, .gap = 24, .align_items = .center });
    ui.column(c, .{ .width = .fill, .gap = 4 });
    ui.text(c, title, .{ .size = 13 });
    note(c, detail);
    ui.end(c);
}

fn toggleRow(c: *ui.Context, title: []const u8, detail: []const u8, value: *bool) void {
    const hit = ui.pressable(c, .{ .direction = .row, .width = .fill, .gap = 24, .align_items = .center, .control = true }, null);
    c.addA11y(c.stack.items[c.stack.items.len - 1], .switch_toggle, title, detail, value.*, true);
    ui.column(c, .{ .width = .fill, .gap = 4 });
    ui.text(c, title, .{ .size = 13 });
    note(c, detail);
    ui.end(c);
    ui.row(c, .{ .width = .{ .px = 38 }, .height = .{ .px = 22 }, .padding = .all(2), .justify = if (value.*) .end else .start, .radius = 11, .background = if (value.*) brand(c) else c.theme.track });
    ui.column(c, .{ .width = .{ .px = 18 }, .height = .{ .px = 18 }, .radius = 9, .background = .white });
    ui.end(c);
    ui.end(c);
    ui.end(c);
    if (hit.clicked) {
        value.* = !value.*;
        c.changed = true;
    }
}

fn keyRow(c: *ui.Context, title: []const u8, detail: []const u8, key: []const u8) void {
    settingRow(c, title, detail);
    ui.row(c, .{ .padding = .xy(9, 5), .radius = 5, .background = c.theme.background });
    ui.text(c, key, .{ .size = 11, .color = c.theme.muted });
    ui.end(c);
    ui.end(c);
}

fn sliderRow(c: *ui.Context, title: []const u8, detail: []const u8, value: *f32, min: f32, max: f32, percent: bool) void {
    settingRow(c, title, detail);
    ui.row(c, .{ .width = .{ .px = 230 }, .gap = 12, .align_items = .center });
    _ = ui.slider(c, value, .{ .min = min, .max = max, .width = .fill, .label = title });
    ui.column(c, .{ .width = .{ .px = 48 }, .align_items = .end });
    if (percent) ui.textf(c, .{ .size = 12, .color = c.theme.muted, .tabular = true }, "{d:.0}%", .{value.* * 100}) else ui.textf(c, .{ .size = 12, .color = c.theme.muted, .tabular = true }, "{d:.0} pt", .{value.*});
    ui.end(c);
    ui.end(c);
    ui.end(c);
}

fn themeColor(value: themes.Color) ui.Color {
    return .{ .r = value.r, .g = value.g, .b = value.b, .a = value.a };
}

fn note(c: *ui.Context, text: []const u8) void {
    ui.text(c, text, .{ .size = 12, .wrap = true, .color = c.theme.muted });
}
