const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const inkora = @import("inkora");
const Preferences = @import("inkora_ui").Preferences;
const app_icon = @embedFile("app_icon");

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
    host.window = try app.newWindow(.{ .title = "持光输入法设置", .icon = app_icon, .width = 1040, .height = 750, .min_width = 1040, .min_height = 750, .content = .{ .view = view.asView() }, .should_close = .{ .ctx = &host, .func = Host.canClose }, .on_close = .{ .ctx = &host, .func = Host.closed } });
    if (native_check) {
        for (std.enums.values(@TypeOf(page))) |selected| {
            view.page = selected;
            host.window.?.surface.?.requestFrame();
            nanoui.runFor(0.06);
            const surface = host.window.?.surface.?;
            if (surface.ctx.size.w < 1040 or surface.ctx.size.h < 750 or view.pending != null) return error.NativePreferencesCheckFailed;
        }
        if (view.dirty() or view.rendered_pages != 0x7f) return error.NativePreferencesCheckFailed;
        try checkAppIcon(app);
        host.window.?.close();
        nanoui.runFor(0.04);
        return output(init.io, "PASS: seven native preferences pages, Metal frames, approved application icon, clean draft and window teardown; no configuration written.\n");
    }
    try app.run();
}

fn checkAppIcon(app: *nanoui.App) !void {
    const objc = nanoui.objc;
    const data = objc.msg(objc.Object, objc.class("NSData"), "dataWithBytes:length:", .{ app_icon.ptr, @as(objc.NSUInteger, app_icon.len) });
    const expected = objc.msg(?objc.Object, objc.alloc("NSImage"), "initWithData:", .{data}) orelse return error.NativePreferencesIconCheckFailed;
    // NSApplication retains its icon; only this separately decoded image is owned here.
    defer objc.release(expected);
    const actual = objc.msg(?objc.Object, app.nsapp, "applicationIconImage", .{}) orelse return error.NativePreferencesIconCheckFailed;
    if (!objc.msg(bool, actual, "isValid", .{}) or objc.msg(bool, actual, "isTemplate", .{})) return error.NativePreferencesIconCheckFailed;
    const expected_tiff = objc.msg(?objc.Object, expected, "TIFFRepresentation", .{}) orelse return error.NativePreferencesIconCheckFailed;
    const actual_tiff = objc.msg(?objc.Object, actual, "TIFFRepresentation", .{}) orelse return error.NativePreferencesIconCheckFailed;
    const expected_bitmap = objc.msg(?objc.Object, objc.alloc("NSBitmapImageRep"), "initWithData:", .{expected_tiff}) orelse return error.NativePreferencesIconCheckFailed;
    defer objc.release(expected_bitmap);
    const actual_bitmap = objc.msg(?objc.Object, objc.alloc("NSBitmapImageRep"), "initWithData:", .{actual_tiff}) orelse return error.NativePreferencesIconCheckFailed;
    defer objc.release(actual_bitmap);
    const width = objc.msg(objc.NSInteger, expected_bitmap, "pixelsWide", .{});
    const height = objc.msg(objc.NSInteger, expected_bitmap, "pixelsHigh", .{});
    if (width <= 0 or height <= 0 or width != objc.msg(objc.NSInteger, actual_bitmap, "pixelsWide", .{}) or height != objc.msg(objc.NSInteger, actual_bitmap, "pixelsHigh", .{})) return error.NativePreferencesIconCheckFailed;
    // AppKit adds shading and snapshots in the display's float color format.
    // Check the opaque tile, glyph mask and green accent in normalized sRGB.
    var mismatches: usize = 0;
    var ink_samples: usize = 0;
    var green_samples: usize = 0;
    for (0..16) |row| for (0..16) |column| {
        const x = @divTrunc((2 * @as(isize, @intCast(column)) + 1) * width, 32);
        const y = @divTrunc((2 * @as(isize, @intCast(row)) + 1) * height, 32);
        const a = try iconColor(actual_bitmap, x, y);
        const b = try iconColor(expected_bitmap, x, y);
        if (b[3] < 0.98) continue;
        if (a[3] < 0.95) return error.NativePreferencesIconCheckFailed;
        const expected_ink = b[0] + b[1] + b[2] < 1.6;
        const actual_ink = a[0] + a[1] + a[2] < 1.6;
        if (expected_ink != actual_ink) mismatches += 1;
        if (expected_ink) {
            ink_samples += 1;
            if (a[1] > a[0] + 0.04 and a[1] > a[2] + 0.005) green_samples += 1;
        }
    };
    if (mismatches > 4 or ink_samples < 8 or green_samples + 4 < ink_samples) return error.NativePreferencesIconCheckFailed;
}

fn iconColor(bitmap: nanoui.objc.Object, x: isize, y: isize) ![4]f64 {
    const objc = nanoui.objc;
    const color = objc.msg(?objc.Object, bitmap, "colorAtX:y:", .{ x, y }) orelse return error.NativePreferencesIconCheckFailed;
    const space = objc.msg(objc.Object, objc.class("NSColorSpace"), "sRGBColorSpace", .{});
    const srgb = objc.msg(?objc.Object, color, "colorUsingColorSpace:", .{space}) orelse return error.NativePreferencesIconCheckFailed;
    var rgba: [4]f64 = undefined;
    objc.msg(void, srgb, "getRed:green:blue:alpha:", .{ &rgba[0], &rgba[1], &rgba[2], &rgba[3] });
    return rgba;
}

fn output(io: std.Io, text: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &buffer);
    try writer.interface.writeAll(text);
    try writer.interface.flush();
}
