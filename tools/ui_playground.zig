const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const objc = nanoui.objc;
const inkora = @import("inkora");
const candidate = @import("inkora_ui");
const Panel = @import("inkora_panel").Panel;

const Options = struct {
    rime: bool = false,
    snapshot: ?[]const u8 = null,
    native_check: bool = false,
    mode_hint: ?inkora.mode_hint.Mode = null,
    settings: candidate.Settings = .{},
    engine: inkora.cli.Options = .{},
    input: []const u8 = "nihao",
    help: bool = false,

    fn parse(args: []const [:0]const u8) !Options {
        var result: Options = .{};
        var index: usize = 0;
        while (index < args.len) : (index += 1) {
            const arg = args[index];
            if (std.mem.eql(u8, arg, "--mode-hint")) {
                index += 1;
                if (index >= args.len) return error.InvalidArguments;
                result.mode_hint = std.meta.stringToEnum(inkora.mode_hint.Mode, args[index]) orelse return error.InvalidArguments;
                continue;
            }
            if (std.mem.eql(u8, arg, "--rime")) {
                result.rime = true;
                continue;
            }
            if (std.mem.eql(u8, arg, "--native-check")) {
                result.native_check = true;
                continue;
            }
            if (std.mem.eql(u8, arg, "--no-deploy")) {
                result.engine.deploy = false;
                continue;
            }
            if (std.mem.eql(u8, arg, "--help")) {
                result.help = true;
                continue;
            }
            index += 1;
            if (index >= args.len) return error.InvalidArguments;
            const value = args[index];
            if (std.mem.eql(u8, arg, "--background-swatch")) {
                const swatch = std.fmt.parseInt(u8, value, 10) catch return error.InvalidArguments;
                if (swatch < 1 or swatch > 4) return error.InvalidArguments;
                result.settings.background_swatch = @fromBackingInt(@intCast(swatch - 1));
                continue;
            }
            if (std.mem.eql(u8, arg, "--snapshot")) result.snapshot = value else if (std.mem.eql(u8, arg, "--color-scheme")) result.settings.color_scheme = std.meta.stringToEnum(inkora.candidate_theme.Scheme, value) orelse return error.InvalidArguments else if (std.mem.eql(u8, arg, "--theme")) result.settings.appearance = std.meta.stringToEnum(candidate.Appearance, value) orelse return error.InvalidArguments else if (std.mem.eql(u8, arg, "--layout")) result.settings.layout = std.meta.stringToEnum(candidate.Layout, value) orelse return error.InvalidArguments else if (std.mem.eql(u8, arg, "--input")) result.input = value else if (std.mem.eql(u8, arg, "--user-data")) result.engine.user_data = value else if (std.mem.eql(u8, arg, "--shared-data")) result.engine.shared_data = value else if (std.mem.eql(u8, arg, "--schema")) result.engine.schema = value else if (std.mem.eql(u8, arg, "--font")) result.settings.font_family = value else if (std.mem.eql(u8, arg, "--font-size")) {
                result.settings.font_size = try std.fmt.parseFloat(f32, value);
                if (!std.math.isFinite(result.settings.font_size) or result.settings.font_size < 12 or result.settings.font_size > 36) return error.InvalidArguments;
            } else return error.InvalidArguments;
        }
        if (result.mode_hint != null and (result.snapshot == null or result.native_check)) return error.InvalidArguments;
        if (result.mode_hint != null) result.input = "";
        return result;
    }
};

pub fn main(init: std.process.Init) !void {
    const pool = objc.Pool.push();
    defer pool.pop();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const options = try Options.parse(args[1..]);
    if (options.help) {
        var buffer: [1024]u8 = undefined;
        var out = std.Io.File.stdout().writer(init.io, &buffer);
        try out.interface.writeAll("Inkora Candidate Playground\n  --theme system|light|dark  --layout vertical|horizontal\n  --color-scheme ID         inkora, aqua, azure, luna, ink, apathy, mojave_dark, solarized_light, solarized_dark\n  --snapshot PATH           Render offscreen and exit\n  --rime --input PINYIN      Use the real Rime engine (isolated workspace)\n  --user-data PATH          Override the isolated Rime workspace\n  --shared-data PATH --schema ID --no-deploy\n  --font FAMILY --font-size 12..36\n  --native-check            Brief nonactivating panel / targeted in-process event checks\n");
        try out.interface.writeAll("  Original schemes: blue_sail, sea_salt_rose, blue_sail_gradient, sea_salt_rose_gradient\n  --background-swatch 1..4   Solid candidate background from the selected family (default 2)\n  --mode-hint chinese|english  Snapshot the compact input-mode badge\n");
        return out.interface.flush();
    }
    if (options.rime) {
        var paths = try inkora.cli.Paths.init(init, options.engine, true);
        defer paths.deinit();
        var engine = try inkora.RimeEngine.initialize(init.gpa, .{ .io = init.io, .shared_data_dir = paths.shared, .user_data_dir = paths.user });
        defer engine.deinitialize();
        if (options.engine.deploy) try engine.deploy();
        var app = try inkora.App(inkora.RimeEngine).init(&engine, options.engine.schema);
        defer app.deinit();
        try app.typePinyin(options.input);
        try run(init, options, inkora.CandidateDriver.fromApp(inkora.RimeEngine, &app));
    } else {
        var engine = inkora.MockEngine.initialize(init.gpa);
        defer engine.deinitialize();
        var app = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
        defer app.deinit();
        try app.typePinyin(options.input);
        try run(init, options, inkora.CandidateDriver.fromApp(inkora.MockEngine, &app));
    }
}

const Playground = struct {
    model: *inkora.CandidateModel,
    view: candidate.CandidateWindow,
    panel: ?Panel = null,
    host: ?*nanoui.Window = null,
    input: ui.TextBuffer = .{},
    real: bool,

    fn notify(ptr: *anyopaque) void {
        const self: *Playground = @ptrCast(@alignCast(ptr));
        if (self.host) |host| host.surface.?.requestFrame();
        if (self.panel) |*panel| {
            self.view.screen_limit = panel.visibleSize();
            if (self.view.visible()) {
                panel.show();
                panel.window.surface.?.requestFrame();
            } else panel.hide();
        }
    }

    fn afterCandidate(ptr: ?*anyopaque, _: *nanoui.Surface) bool {
        const self: *Playground = @ptrCast(@alignCast(ptr.?));
        if (self.panel) |*panel| panel.setGeometry(self.view.desired);
        return false;
    }

    fn controls(self: *Playground, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(28), .gap = 16 });
        defer ui.end(c);
        ui.text(c, "Inkora", .{ .size = 26, .weight = .semibold });
        ui.text(c, "Candidate Playground", .{ .size = 13, .color = c.theme.muted });
        ui.text(c, if (self.real) "Real librime · isolated local data" else "Mock engine · Chinese / English / Emoji fixtures", .{ .size = 12, .color = c.theme.muted });
        ui.row(c, .{ .width = .fill, .gap = 8, .align_items = .center });
        const edit = ui.textField(c, &self.input, .{ .placeholder = "Pinyin", .width = .fill });
        const preview = ui.button(c, "Preview", .{ .variant = .primary }).clicked;
        ui.end(c);
        if (preview or edit.submitted) self.model.perform(.{ .compose = self.input.text() });
        ui.row(c, .{ .gap = 8 });
        if (ui.button(c, "Vertical", .{}).clicked) {
            self.view.settings.layout = .vertical;
            notify(self);
        }
        if (ui.button(c, "Horizontal", .{}).clicked) {
            self.view.settings.layout = .horizontal;
            notify(self);
        }
        ui.end(c);
        ui.row(c, .{ .gap = 8 });
        if (ui.button(c, "System", .{}).clicked) {
            self.view.settings.appearance = .system;
            notify(self);
        }
        if (ui.button(c, "Light", .{}).clicked) {
            self.view.settings.appearance = .light;
            notify(self);
        }
        if (ui.button(c, "Dark", .{}).clicked) {
            self.view.settings.appearance = .dark;
            notify(self);
        }
        if (ui.button(c, "Clear", .{ .variant = .ghost }).clicked) self.model.perform(.clear);
        ui.end(c);
        ui.textf(c, .{ .size = 12, .color = c.theme.muted }, "{d} selection(s) committed locally", .{self.model.commits});
        if (self.model.error_name) |err| ui.text(c, err, .{ .size = 12, .color = c.theme.danger });
        ui.text(c, "Click candidates while this window keeps keyboard focus.", .{ .size = 12, .color = c.theme.muted });
    }

    fn closed(ptr: *anyopaque, window: *nanoui.Window) void {
        const self: *Playground = @ptrCast(@alignCast(ptr));
        self.host = null;
        if (self.panel) |*panel| panel.hide();
        window.app.quit();
    }

    fn moved(ptr: *anyopaque, window: *nanoui.Window) void {
        const self: *Playground = @ptrCast(@alignCast(ptr));
        const frame = window.frame();
        if (self.panel) |*panel| {
            panel.caret = .{ .x = frame.x + 28, .y = frame.y + 168, .width = 2, .height = 22 };
            self.view.screen_limit = panel.visibleSize();
            panel.setGeometry(self.view.desired);
            panel.window.surface.?.requestFrame();
        }
    }
};

fn run(init: std.process.Init, options: Options, driver: inkora.CandidateDriver) !void {
    var model = try inkora.CandidateModel.init(init.gpa, driver);
    defer model.deinit();
    var state: Playground = .{ .model = &model, .view = .{ .model = &model, .settings = options.settings, .mode_hint = options.mode_hint }, .real = options.rime };
    if (options.snapshot) |path| {
        var t: ui.Tester = undefined;
        try t.init(init.gpa, state.view.asView(), .{ .width = 680, .height = 420, .dark = options.settings.appearance == .dark });
        defer t.deinit();
        t.ctx.transparent_root = true;
        t.theme.background = .{ .a = 0 };
        t.frame();
        t.resize(state.view.desired.w, state.view.desired.h);
        return t.screenshot(path);
    }
    const app = try nanoui.App.create(init, .{ .name = "Inkora Playground", .ctx = &state, .activation = if (options.native_check) .accessory else .regular });
    defer app.destroy();
    state.panel = try Panel.create(app, state.view.asView());
    state.view.screen_limit = state.panel.?.visibleSize();
    const surface = state.panel.?.window.surface.?;
    surface.after_frame_ctx = &state;
    surface.after_frame = Playground.afterCandidate;
    state.model.on_change = .{ .ptr = &state, .call = Playground.notify };
    defer state.model.on_change = null;
    if (options.native_check) return nativeCheck(app, &state);
    state.input.set(options.input);
    defer state.input.deinit();
    state.host = try app.newWindow(.{ .title = "Inkora · Candidate Playground", .width = 560, .height = 410, .content = .{ .view = .init(&state, Playground.controls) }, .on_move = .{ .ctx = &state, .func = Playground.moved }, .on_close = .{ .ctx = &state, .func = Playground.closed } });
    Playground.moved(&state, state.host.?);
    if (state.view.visible()) state.panel.?.show();
    try app.run();
}

fn nativeCheck(app: *nanoui.App, state: *Playground) !void {
    const checks = @import("native_candidate_check.zig");
    try checks.run(app, state.model, &state.view, &state.panel.?);
}
