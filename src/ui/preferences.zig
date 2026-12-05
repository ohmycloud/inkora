const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const inkora = @import("inkora");
const CandidateWindow = @import("candidate_window.zig").CandidateWindow;
const Config = inkora.ime_config.Config;
const themes = inkora.candidate_theme;

pub const Page = enum { general, appearance, input, schemas, dictionary, advanced, about };
pub const Action = enum { save, reload, reset, browse_data, browse_phrases, validate_phrases, import_phrases, archive, restore };
const titles = [_][]const u8{ "常规", "外观", "输入", "方案", "词库", "高级", "关于" };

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
    pending: ?Action = null,
    on_request: ?struct { ptr: *anyopaque, call: *const fn (*anyopaque) void } = null,
    status: [256]u8 = @splat(0),
    status_len: usize = 0,
    failed: bool = false,
    rendered_pages: u8 = 0,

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
        result.shared_data = if (result.profile == .ice) self.shared.text() else null;
        return result;
    }

    pub fn dirty(self: *const Preferences) bool {
        var a = self.current();
        var b = self.document.value();
        if (!std.mem.eql(u8, a.schemaId(), b.schemaId()) or
            !std.mem.eql(u8, a.shared_data orelse "", b.shared_data orelse "") or
            !std.mem.eql(u8, a.candidate.font_family orelse "", b.candidate.font_family orelse "")) return true;
        a.version = 3;
        b.version = 3;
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
            .browse_data, .browse_phrases => return error.PlatformActionRequired,
        }
    }

    fn openLearning(self: *Preferences) !inkora.learning.Manager {
        const path = try std.fs.path.join(self.document.allocator, &.{ std.fs.path.dirname(self.document.path).?, "rime-ice" });
        defer self.document.allocator.free(path);
        return inkora.learning.Manager.open(self.document.io, path);
    }

    pub fn asView(self: *Preferences) ui.View {
        return .init(self, build);
    }

    pub fn build(self: *Preferences, c: *ui.Context) void {
        self.rendered_pages |= @as(u8, 1) << @intCast(@backingInt(self.page));
        c.theme_chosen = switch (self.draft.candidate.appearance) {
            .system => null,
            .light => ui.Theme.light,
            .dark => ui.Theme.dark_theme,
        };
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 16 });
        defer ui.end(c);
        ui.row(c, .{ .width = .fill, .gap = 14, .align_items = .center });
        ui.text(c, "Inkora 设置", .{ .size = 24, .weight = .semibold });
        ui.text(c, if (self.dirty()) "有未保存的更改" else "与磁盘配置一致", .{ .size = 12, .color = c.theme.muted });
        ui.end(c);
        ui.row(c, .{ .width = .fill, .height = .fill, .gap = 24 });
        ui.column(c, .{ .width = .{ .px = 130 }, .height = .fill, .gap = 8 });
        for (titles, 0..) |title, index| {
            ui.keyInt(c, index);
            if (ui.button(c, title, .{ .variant = if (@backingInt(self.page) == index) .primary else .ghost }).clicked) self.page = @fromBackingInt(@intCast(index));
        }
        ui.end(c);
        ui.column(c, .{ .width = .fill, .height = .fill, .gap = 14, .scroll = true, .clip = true });
        ui.text(c, titles[@backingInt(self.page)], .{ .size = 20, .weight = .semibold });
        switch (self.page) {
            .general => {
                note(c, "设置仅在点击保存后写入。候选窗预览使用固定示例，不读取输入内容。");
                ui.textf(c, .{ .size = 14 }, "当前方案：{s}", .{self.current().schemaId()});
                note(c, "保存后的设置在 Inkora 下次启动时生效。重新读取会放弃当前草稿；恢复默认仅修改草稿。");
                note(c, "配置文件");
                note(c, self.document.path);
            },
            .appearance => {
                ui.row(c, .{ .width = .fill, .gap = 16 });
                ui.column(c, .{ .width = .{ .px = 265 }, .gap = 10 });
                ui.text(c, "默认主题明暗", .{});
                var theme: usize = @backingInt(self.draft.candidate.appearance);
                if (ui.segmented(c, &.{ "跟随系统", "浅色", "深色" }, &theme)) self.draft.candidate.appearance = @fromBackingInt(@intCast(theme));
                ui.text(c, "候选排列", .{});
                var layout: usize = @backingInt(self.draft.candidate.layout);
                if (ui.segmented(c, &.{ "横向", "纵向" }, &layout)) self.draft.candidate.layout = @fromBackingInt(@intCast(layout));
                ui.text(c, "字体（留空使用系统字体）", .{});
                _ = ui.textField(c, &self.font, .{ .placeholder = "系统字体", .width = .fill });
                slider(c, "字号", &self.draft.candidate.font_size, 12, 36);
                slider(c, "圆角", &self.draft.candidate.radius, 0, 24);
                slider(c, "内边距", &self.draft.candidate.padding, 4, 24);
                slider(c, "不透明度", &self.draft.candidate.opacity, 0.5, 1);
                ui.end(c);
                ui.column(c, .{ .width = .fill, .gap = 8 });
                ui.text(c, "主题配色", .{ .size = 14, .weight = .semibold });
                const schemes = std.enums.values(themes.Scheme);
                for (0..3) |row| {
                    ui.row(c, .{ .width = .fill, .gap = 8 });
                    for (schemes[row * 3 .. row * 3 + 3]) |scheme| self.themeCard(c, scheme);
                    ui.end(c);
                }
                const selected_theme = themes.metadata(self.draft.candidate.color_scheme);
                ui.textf(c, .{ .size = 12, .color = c.theme.muted }, "{s} · 示例预览", .{selected_theme.name});
                if (!self.preview.model.visible()) self.preview.model.perform(.{ .compose = "nihao" });
                self.preview.settings = self.current().candidate;
                self.preview.screen_limit = .{ .w = 360, .h = 280 };
                ui.column(c, .{ .width = .fill, .height = .{ .px = 280 }, .clip = true });
                self.preview.build(c);
                ui.end(c);
                ui.end(c);
                ui.end(c);
                note(c, "Rime 配色为固定色板；持光主题可跟随系统明暗。字体与排列可单独调整。");
            },
            .input => {
                note(c, "以下默认值用于新建输入会话。");
                _ = ui.toggle(c, "默认英文输入", &self.draft.defaults.ascii);
                _ = ui.toggle(c, "显示 Emoji 候选", &self.draft.defaults.emoji);
                if (self.draft.profile == .ice) _ = ui.toggle(c, "默认繁体中文", &self.draft.defaults.traditional) else note(c, "繁体转换需要白霜方案。");
            },
            .schemas => {
                var profile: usize = @backingInt(self.draft.profile);
                if (ui.segmented(c, &.{ "基础拼音", "白霜" }, &profile)) {
                    self.draft.profile = @fromBackingInt(@intCast(profile));
                    self.draft.schema = null;
                    if (profile == 0) self.draft.defaults.traditional = false;
                }
                if (self.draft.profile == .ice) {
                    var schema: usize = if (self.draft.schema == .double_pinyin_flypy) 1 else 0;
                    if (ui.segmented(c, &.{ "白霜全拼", "小鹤双拼" }, &schema)) self.draft.schema = if (schema == 0) .rime_ice else .double_pinyin_flypy;
                    note(c, "选择由 Inkora prepare-ice 准备的固定版本数据目录。保存时验证完整性。");
                    _ = ui.textField(c, &self.shared, .{ .placeholder = "白霜数据目录的绝对路径", .width = .fill });
                    if (ui.button(c, "选择数据目录…", .{}).clicked) self.request(.browse_data);
                } else note(c, "使用随 Inkora 提供的基础拼音数据。");
            },
            .dictionary => {
                note(c, "仅维护此配置目录下的 Inkora/rime-ice 数据。导入、归档和恢复要求该工作区已关闭；忙碌时会拒绝操作。");
                _ = ui.segmented(c, &.{ "全拼短语", "双拼短语" }, &self.phrase_schema);
                _ = ui.textField(c, &self.phrase_path, .{ .placeholder = "UTF-8 短语表的绝对路径", .width = .fill });
                note(c, "格式：短语、字母编码、可选整数权重，以 Tab 分隔。导入会备份并替换自定义短语表。");
                ui.row(c, .{ .gap = 8 });
                if (ui.button(c, "选择短语表…", .{}).clicked) self.request(.browse_phrases);
                if (ui.button(c, "检查格式", .{}).clicked) self.request(.validate_phrases);
                if (ui.button(c, "备份并导入", .{}).clicked) self.request(.import_phrases);
                ui.end(c);
                note(c, "学习数据归档保留原数据库，下一次启动重新学习。恢复要求当前没有新数据库。");
                if (ui.button(c, "归档学习数据…", .{}).clicked) self.request(.archive);
                _ = ui.textField(c, &self.restore_id, .{ .placeholder = "16 位恢复编号", .width = .fill });
                if (ui.button(c, "恢复学习数据…", .{}).clicked) self.request(.restore);
            },
            .advanced => {
                _ = ui.toggle(c, "白霜不可用时回退基础拼音", &self.draft.fallback_to_bootstrap);
                note(c, "配置备份保存在配置目录的 .inkora-preferences-backups 中。文件保存前检测外部修改，发生冲突时请重新读取。");
                note(c, "此窗口不注册输入源，不切换系统设置，也不自动重启输入法。");
                note(c, self.document.path);
            },
            .about => {
                ui.text(c, "Inkora · Development build", .{ .size = 18, .weight = .semibold });
                note(c, "Zig 0.17.1 · librime 1.18.0 · nanoui · InputMethodKit");
                note(c, "本地运行，无遥测，不记录原始输入，不访问其他输入法的数据。");
                note(c, "开发包依赖本机 librime。发布签名、依赖打包与完整许可审核属于后续发布阶段。");
            },
        }
        ui.end(c);
        ui.end(c);
        ui.column(c, .{ .width = .fill, .height = .{ .px = 48 } });
        ui.text(c, if (self.status_len == 0) "保存前自动保留原配置备份 · 重启 Inkora 后生效" else self.status[0..self.status_len], .{ .size = 12, .wrap = true, .color = if (self.failed) c.theme.danger else c.theme.muted });
        ui.end(c);
        ui.row(c, .{ .width = .fill, .gap = 10 });
        if (ui.button(c, "保存设置", .{ .variant = .primary, .disabled = self.pending != null }).clicked) self.request(.save);
        if (ui.button(c, "重新读取", .{ .disabled = self.pending != null }).clicked) self.request(.reload);
        if (ui.button(c, "恢复默认", .{ .variant = .ghost, .disabled = self.pending != null }).clicked) self.request(.reset);
        ui.end(c);
    }

    fn themeCard(self: *Preferences, c: *ui.Context, scheme: themes.Scheme) void {
        const palette = themes.resolve(scheme, self.draft.candidate.appearance == .dark or (self.draft.candidate.appearance == .system and c.theme.dark));
        const active = self.draft.candidate.color_scheme == scheme;
        const meta = themes.metadata(scheme);
        ui.keyInt(c, 1000 + @as(u64, @backingInt(scheme)));
        const hit = ui.pressable(c, .{ .width = .fill, .height = .{ .px = 42 }, .padding = .xy(9, 6), .gap = 4, .radius = 7, .background = themeColor(palette.background), .border = if (active) c.theme.accent else c.theme.border, .control = true, .clip = true }, null);
        c.addA11y(c.stack.items[c.stack.items.len - 1], .button, meta.label, meta.name, active, true);
        ui.text(c, meta.label, .{ .size = 12, .weight = if (active) .semibold else .regular, .color = themeColor(palette.text) });
        ui.row(c, .{ .width = .fill, .height = .{ .px = 8 }, .gap = 3 });
        for ([_]themes.Color{ palette.selected_background, palette.selected_text, palette.comment }) |swatch| {
            ui.column(c, .{ .width = .fill, .height = .fill, .radius = 2, .background = themeColor(swatch) });
            ui.end(c);
        }
        ui.end(c);
        ui.end(c);
        if (hit.clicked) {
            self.draft.candidate.color_scheme = scheme;
            c.changed = true;
        }
    }
};

fn themeColor(value: themes.Color) ui.Color {
    return .{ .r = value.r, .g = value.g, .b = value.b, .a = value.a };
}

fn note(c: *ui.Context, text: []const u8) void {
    ui.text(c, text, .{ .size = 13, .wrap = true, .color = c.theme.muted });
}

fn slider(c: *ui.Context, label: []const u8, value: *f32, min: f32, max: f32) void {
    ui.textf(c, .{ .size = 13 }, "{s} · {d:.2}", .{ label, value.* });
    _ = ui.slider(c, value, .{ .min = min, .max = max, .width = .fill, .label = label });
}
