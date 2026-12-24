const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const inkora = @import("inkora");
const themes = inkora.candidate_theme;

fn color(value: themes.Color) ui.Color {
    return .{ .r = value.r, .g = value.g, .b = value.b, .a = value.a };
}

pub const Layout = inkora.ime_config.Layout;
pub const Appearance = inkora.ime_config.Appearance;
pub const Settings = inkora.ime_config.CandidateSettings;

pub const CandidateWindow = struct {
    model: *inkora.CandidateModel,
    mode_hint: ?inkora.mode_hint.Mode = null,
    settings: Settings = .{},
    /// The platform supplies the caret display's visible size, in logical points.
    screen_limit: ?ui.Size = null,
    desired: ui.Size = .{ .w = 300, .h = 260 },
    frames: usize = 0,
    pub const inset: f32 = 12;
    pub const hint_size: ui.Size = .{ .w = 184, .h = 82 };

    pub fn asView(self: *CandidateWindow) ui.View {
        return .init(self, build);
    }

    /// Inline preedit belongs to the client, not an empty candidate panel.
    pub fn visible(self: *const CandidateWindow) bool {
        const ctx = self.model.context orelse return false;
        return ctx.candidates.len != 0 or self.mode_hint != null;
    }

    pub fn build(self: *CandidateWindow, c: *ui.Context) void {
        self.frames += 1;
        c.theme_chosen = switch (self.settings.appearance) {
            .system => null,
            .light => ui.Theme.light,
            .dark => ui.Theme.dark_theme,
        };
        const follows_dark = switch (self.settings.appearance) {
            .system => c.theme.dark,
            .light => false,
            .dark => true,
        };
        const palette = themes.resolveCandidate(self.settings.color_scheme, follows_dark, self.settings.background_swatch);
        const dark = if (self.settings.color_scheme == .inkora) follows_dark else themes.metadata(self.settings.color_scheme).dark;
        const ctx = self.model.context orelse return;
        if (ctx.candidates.len == 0) {
            if (self.mode_hint) |mode| {
                self.desired = hint_size;
                ui.column(c, .{ .padding = .all(inset), .width = .fill, .height = .fill });
                ui.row(c, .{
                    .width = .{ .px = hint_size.w - 2 * inset },
                    .height = .{ .px = hint_size.h - 2 * inset },
                    .radius = self.settings.radius,
                    .background = color(palette.background),
                    .border = color(palette.border),
                    .shadow = .{ .color = ui.Color.black.alpha(0.12), .blur = 10, .y = 3 },
                });
                ui.row(c, .{ .width = .fill, .height = .fill, .padding = .xy(12, 10), .gap = 10, .align_items = .center });
                ui.column(c, .{ .width = .{ .px = 32 }, .height = .{ .px = 32 }, .align_items = .center, .justify = .center, .radius = 8, .background = color(palette.selected_background) });
                ui.text(c, if (mode == .chinese) "中" else "英", .{ .size = 20, .weight = .semibold, .color = color(palette.selected_text) });
                ui.end(c);
                ui.column(c, .{ .gap = 2 });
                ui.text(c, mode.label(), .{ .size = 14, .weight = .semibold, .color = color(palette.text) });
                ui.text(c, "⇧ Shift", .{ .size = 10, .color = color(palette.comment) });
                ui.end(c);
                ui.end(c);
                ui.end(c);
                ui.end(c);
            }
            return;
        }
        const font_size = std.math.clamp(self.settings.font_size, 12, 36);
        const padding = std.math.clamp(self.settings.padding, 4, 24);
        const main_style: ui.TextStyle = .{ .size = font_size, .family = self.settings.font_family, .line_height = font_size + 6 };
        const max_width = if (self.screen_limit) |limit| @min(limit.w, self.settings.max_width) else self.settings.max_width;
        const max_height = if (self.screen_limit) |limit| @min(limit.h, self.settings.max_height) else self.settings.max_height;
        const available = @max(160, max_width - 2 * inset - 2 * padding);
        const horizontal = self.settings.layout == .horizontal;
        const has_comments = blk: {
            for (ctx.candidates) |item| if (item.comment.len != 0) break :blk true;
            break :blk false;
        };
        const row_height: f32 = font_size + @as(f32, if (horizontal and has_comments) 26 else 12);
        // Inverse presets use white text on a colored selection. Without that
        // fill, use its accent as the foreground to keep light themes legible.
        const inverse_selection = self.settings.color_scheme == .aqua or self.settings.color_scheme == .ink;
        const selected_text = if (inverse_selection) palette.selected_background else palette.selected_text;
        const selected_label = if (inverse_selection) selected_text else palette.selected_label;
        const selected_comment = if (inverse_selection) selected_text else palette.selected_comment;
        var content_width: f32 = @min(available, 224);
        var line_width: f32 = 0;
        var rows: usize = if (ctx.candidates.len > 0) 1 else 0;
        for (ctx.candidates) |item| {
            const width = self.itemWidth(c, item, main_style, horizontal, available);
            if (!horizontal) {
                content_width = @min(available, @max(content_width, width));
            } else {
                if (line_width > 0 and line_width + 4 + width > available) {
                    content_width = @max(content_width, line_width);
                    rows += 1;
                    line_width = 0;
                }
                line_width += (if (line_width > 0) @as(f32, 4) else 0) + width;
            }
        }
        if (horizontal) content_width = @min(available, @max(content_width, line_width)) else rows = ctx.candidates.len;
        const status_height: f32 = if (self.mode_hint != null) 24 else 0;
        const natural_height = @as(f32, @floatFromInt(rows)) * row_height + status_height + 2 * padding;
        const body_height = @min(natural_height, @max(100, max_height - 2 * inset));
        // AppKit rounds borderless window sizes to whole logical points. Keep
        // the model's requested size identical, so fractional font advances do
        // not cause a permanent resize/frame loop in the native panel.
        self.desired = .{ .w = @ceil(content_width + 2 * padding + 2 * inset), .h = @ceil(body_height + 2 * inset) };
        var action: ?inkora.CandidateAction = null;

        ui.column(c, .{ .padding = .all(inset), .width = .fill, .height = .fill });
        ui.column(c, .{
            .width = .{ .px = self.desired.w - 2 * inset },
            .height = .{ .px = body_height },
            .radius = self.settings.radius,
            .background = color(palette.background).alpha(std.math.clamp(self.settings.opacity, 0.5, 1)),
            .border = color(palette.border),
            .shadow = .{ .color = ui.Color.black.alpha(if (dark) 0.22 else 0.12), .blur = 10, .y = 3 },
        });
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(padding) });
        ui.column(c, .{ .width = .fill, .height = .fill, .scroll = natural_height > body_height, .clip = true, .scroll_bar = false });
        if (horizontal) ui.row(c, .{ .gap = 4, .height = .{ .px = row_height } });
        line_width = 0;
        for (ctx.candidates, 0..) |item, index| {
            const highlighted = ctx.highlighted == index;
            var style = main_style;
            style.color = color(if (highlighted) selected_text else palette.text);
            const width = if (horizontal) self.itemWidth(c, item, style, true, available) else content_width;
            if (horizontal and line_width > 0 and line_width + 4 + width > available) {
                ui.end(c);
                ui.row(c, .{ .gap = 4, .height = .{ .px = row_height } });
                line_width = 0;
            }
            line_width += (if (line_width > 0) @as(f32, 4) else 0) + width;
            ui.keyInt(c, @intCast(index + 100));
            const hit = ui.pressable(c, .{
                .direction = .row,
                .width = .{ .px = width },
                .height = .{ .px = row_height },
                .padding = .xy(9, 3),
                .gap = 9,
                .align_items = .center,
                .control = true,
                .clip = true,
            }, null); // No animation or repeated frame request in the input path.
            if (hit.clicked) action = .{ .select = index };
            c.addA11y(c.stack.items[c.stack.items.len - 1], .button, item.text, item.comment, highlighted, true);
            ui.textf(c, .{ .size = 11, .color = color(if (highlighted) selected_label else palette.label), .tabular = true }, "{d}", .{index + 1});
            if (horizontal) {
                ui.column(c, .{ .gap = 0, .justify = .center });
                ui.text(c, item.text, style);
                if (item.comment.len != 0) ui.text(c, item.comment, .{ .size = 10, .color = color(if (highlighted) selected_comment else palette.comment), .line_height = 14 });
                ui.end(c);
            } else {
                ui.text(c, item.text, style);
                if (item.comment.len != 0) {
                    ui.spacer(c);
                    ui.text(c, item.comment, .{ .size = 11, .color = color(if (highlighted) selected_comment else palette.comment) });
                }
            }
            ui.end(c);
        }
        if (horizontal) ui.end(c);
        ui.end(c);
        if (self.mode_hint) |mode| {
            ui.row(c, .{ .width = .fill, .height = .{ .px = status_height }, .padding = .{ .left = 9 }, .align_items = .center });
            ui.spacer(c);
            ui.text(c, mode.label(), .{ .size = 11, .color = color(palette.preedit), .line_height = 18 });
            ui.end(c);
        }
        ui.end(c);
        ui.end(c);
        ui.end(c);

        // All borrowed candidate data was copied into frame storage by ui.text.
        // Only now may core replace/free the snapshot and rebuild this frame.
        if (action) |next| {
            self.model.perform(next);
            c.changed = true;
        }
    }

    fn itemWidth(self: *CandidateWindow, c: *ui.Context, item: inkora.engine.Candidate, style: ui.TextStyle, horizontal: bool, available: f32) f32 {
        _ = self;
        const text = c.text.width(item.text, style);
        const comment = c.text.width(item.comment, .{ .size = if (horizontal) 10 else 11 });
        return @min(available, @max(70, 38 + if (horizontal) @max(text, comment) else text + (if (comment > 0) comment + 20 else 0)));
    }
};
