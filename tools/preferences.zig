const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const inkora = @import("inkora");
const Preferences = @import("inkora_ui").Preferences;

const Host = struct {
    view: *Preferences,
    window: ?*nanoui.Window = null,
    closing: bool = false,
    busy: bool = false,

    fn requested(ptr: *anyopaque) void {
        nanoui.App.soon(ptr, perform);
    }

    fn perform(ptr: ?*anyopaque) callconv(.c) void {
        const self: *Host = @ptrCast(@alignCast(ptr.?));
        if (self.closing or self.busy) return;
        const action = self.view.pending orelse return;
        self.view.pending = null;
        self.busy = true;
        defer self.busy = false;
        self.apply(action) catch |err| {
            self.view.reportError(err);
        };
        if (self.window) |window| window.surface.?.requestFrame();
    }

    fn apply(self: *Host, action: @import("inkora_ui").PreferenceAction) !void {
        if (action == .browse_data or action == .browse_phrases) {
            const allocator = self.view.document.allocator;
            const paths = try nanoui.dialog.open(allocator, .{
                .title = if (action == .browse_data) "选择 Inkora 白霜数据" else "选择 UTF-8 短语表",
                .files = action == .browse_phrases,
                .directories = action == .browse_data,
                .multiple = false,
            }) orelse return;
            defer nanoui.dialog.freePaths(allocator, paths);
            if (paths.len != 1) return;
            if (action == .browse_data) self.view.shared.set(paths[0]) else self.view.phrase_path.set(paths[0]);
            return;
        }
        if (action == .archive or action == .restore or action == .import_phrases) {
            const reply = nanoui.dialog.message(.{
                .title = if (action == .archive) "归档学习数据？" else if (action == .restore) "恢复学习数据？" else "备份并替换自定义短语表？",
                .detail = "此操作只处理当前 Inkora 配置旁的私有工作区。工作区必须离线，已有数据会保留备份。",
                .kind = .warning,
                .buttons = &.{ "取消", "继续" },
            });
            if (reply.button != 1) return;
        }
        try self.view.execute(action);
    }

    fn canClose(ptr: *anyopaque, _: *nanoui.Window) bool {
        const self: *Host = @ptrCast(@alignCast(ptr));
        return self.allowClose();
    }

    fn allowClose(self: *Host) bool {
        if (self.busy or self.view.pending != null) return false;
        if (!self.view.dirty()) return true;
        const reply = nanoui.dialog.message(.{ .title = "放弃未保存的设置？", .detail = "磁盘上的配置不会改变。", .kind = .warning, .buttons = &.{ "继续编辑", "放弃更改" } });
        return reply.button == 1;
    }

    fn canQuit(ptr: ?*anyopaque) bool {
        const self: *Host = @ptrCast(@alignCast(ptr.?));
        return self.closing or self.allowClose();
    }

    fn closed(ptr: *anyopaque, window: *nanoui.Window) void {
        const self: *Host = @ptrCast(@alignCast(ptr));
        self.closing = true;
        self.window = null;
        window.app.quit();
    }
};

pub fn main(init: std.process.Init) !void {
    const pool = nanoui.objc.Pool.push();
    defer pool.pop();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var path: ?[]const u8 = null;
    var snapshot: ?[]const u8 = null;
    var native_check = false;
    var page: @import("inkora_ui").PreferencePage = .general;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--native-check")) {
            native_check = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--help")) return output(init.io, "Inkora Preferences\n--config PATH --page general|appearance|input|schemas|dictionary|advanced|about\n--snapshot PATH: offscreen preview, never saves\n--native-check: native window/Metal checks, never saves\n");
        const arg = args[i];
        i += 1;
        if (i >= args.len) return error.InvalidArguments;
        if (std.mem.eql(u8, arg, "--config")) path = args[i] else if (std.mem.eql(u8, arg, "--snapshot")) snapshot = args[i] else if (std.mem.eql(u8, arg, "--page")) page = std.meta.stringToEnum(@TypeOf(page), args[i]) orelse return error.InvalidArguments else return error.InvalidArguments;
    }
    if (path == null) {
        const home_dir = init.environ_map.get("HOME") orelse return error.HomeDirectoryUnavailable;
        path = try std.fs.path.join(init.arena.allocator(), &.{ home_dir, "Library", "Application Support", "Inkora", "ime.json" });
    }
    var document = try inkora.preferences.Document.open(init.gpa, init.io, path.?);
    defer document.deinit();
    var engine = inkora.MockEngine.initialize(init.gpa);
    defer engine.deinitialize();
    var session = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer session.deinit();
    try session.typePinyin("nihao");
    var model = try inkora.CandidateModel.init(init.gpa, inkora.CandidateDriver.fromApp(inkora.MockEngine, &session));
    defer model.deinit();
    var view = Preferences.init(&document, &model);
    defer view.deinit();
    view.page = page;
    if (snapshot) |destination| {
        var t: ui.Tester = undefined;
        try t.init(init.gpa, view.asView(), .{ .width = 1040, .height = 750 });
        defer t.deinit();
        t.frame();
        return t.screenshot(destination);
    }
    var host: Host = .{ .view = &view };
    const app = try nanoui.App.create(init, .{ .name = "Inkora Settings", .ctx = &host, .activation = if (native_check) .accessory else .regular, .should_terminate = Host.canQuit });
    defer app.destroy();
    view.on_request = .{ .ptr = &host, .call = Host.requested };
    defer view.on_request = null;
    host.window = try app.newWindow(.{ .title = "Inkora 设置", .width = 1040, .height = 750, .min_width = 1040, .min_height = 750, .content = .{ .view = view.asView() }, .should_close = .{ .ctx = &host, .func = Host.canClose }, .on_close = .{ .ctx = &host, .func = Host.closed } });
    if (native_check) {
        for (std.enums.values(@TypeOf(page))) |selected| {
            view.page = selected;
            host.window.?.surface.?.requestFrame();
            nanoui.runFor(0.06);
            const surface = host.window.?.surface.?;
            if (surface.ctx.size.w < 1040 or surface.ctx.size.h < 750 or view.pending != null) return error.NativePreferencesCheckFailed;
        }
        if (view.dirty() or view.rendered_pages != 0x7f) return error.NativePreferencesCheckFailed;
        host.window.?.close();
        nanoui.runFor(0.04);
        return output(init.io, "PASS: seven native preferences pages, Metal frames, clean draft and window teardown; no configuration written.\n");
    }
    try app.run();
}

fn output(io: std.Io, text: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &buffer);
    try writer.interface.writeAll(text);
    try writer.interface.flush();
}
