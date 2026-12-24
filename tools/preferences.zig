const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const inkora = @import("inkora");
const Preferences = @import("inkora_ui").Preferences;
const health = @import("mac_health.zig");
const app_icon = @embedFile("app_icon");
const applying = inkora.preferences_apply;

/// Each worker owns a complete document snapshot and parsed draft. Neither the
/// editor nor native window is accessed from the worker thread.
const ApplyJob = struct {
    document: inkora.preferences.Document,
    requested: std.json.Parsed(inkora.ime_config.Config),
    helper: ?[]u8 = null,
    bundle: ?[]u8 = null,
    done: std.atomic.Value(bool) = .init(false),
    stage: std.atomic.Value(applying.Phase) = .init(.saving),
    saved: bool = false,
    failure: ?anyerror = null,

    fn run(self: *ApplyJob) void {
        self.work() catch |err| {
            self.failure = err;
        };
        self.done.store(true, .release);
    }

    fn work(self: *ApplyJob) !void {
        _ = try self.document.save(self.requested.value);
        self.saved = true;
        self.stage.store(.applying, .release);
        const helper = self.helper orelse return error.ApplyHelperUnavailable;
        const digest = applying.hash(self.document.bytes.?);
        const hex = std.fmt.bytesToHex(digest, .lower);
        const a = self.document.allocator;
        const result = try std.process.run(a, self.document.io, .{
            .argv = &.{ helper, "--bundle", self.bundle.?, "--apply-config", self.document.path, "--expect-digest", &hex, "--timeout", "120" },
            .stdout_limit = .limited(8192),
            .stderr_limit = .limited(8192),
            .timeout = (std.Io.Timeout{ .duration = .{ .clock = .awake, .raw = .fromSeconds(130) } }).toDeadline(self.document.io),
        });
        defer a.free(result.stdout);
        defer a.free(result.stderr);
        // The helper verifies both endpoint/PID and the exact startup receipt.
        // Never display subprocess diagnostics that might contain local paths.
        if (!result.term.success()) return error.ConfigurationApplyFailed;
    }

    fn deinit(self: *ApplyJob) void {
        const a = std.heap.smp_allocator;
        if (self.helper) |s| a.free(s);
        if (self.bundle) |s| a.free(s);
        self.requested.deinit();
        self.document.deinit();
        a.destroy(self);
    }
};

const Host = struct {
    init: std.process.Init,
    view: *Preferences,
    window: ?*nanoui.Window = null,
    closing: bool = false,
    busy: bool = false,
    download_thread: ?std.Thread = null,
    download_done: std.atomic.Value(bool) = .init(false),
    download_error: ?anyerror = null,
    download_root: ?[]u8 = null,
    download_index: usize = 0,
    automatic: bool = false,
    apply_thread: ?std.Thread = null,
    apply_job: ?*ApplyJob = null,

    fn now(self: *Host) i64 {
        return @intCast(std.Io.Clock.now(.awake, self.init.io).toMilliseconds());
    }

    fn observe(self: *Host) !bool {
        const digest = try applying.fingerprint(self.view.document.allocator, self.view.current());
        return self.view.application.observe(digest, self.view.dirty(), self.now());
    }

    fn tick(ptr: ?*anyopaque) callconv(.c) void {
        const self: *Host = @ptrCast(@alignCast(ptr.?));
        if (self.closing) return;
        self.update() catch |err| self.view.reportError(err);
        nanoui.App.after(100, self, tick);
    }

    fn update(self: *Host) !void {
        var redraw = try self.observe();
        if (self.apply_job) |job| {
            if (job.done.load(.acquire)) {
                self.apply_thread.?.join();
                self.apply_thread = null;
                if (job.saved) std.mem.swap(inkora.preferences.Document, self.view.document, &job.document);
                self.view.application.finish(job.failure == null);
                if (job.failure) |err| self.view.reportError(err) else if (self.view.application.phase == .applied) {
                    self.view.report(false, "已生效 · 配置已保存并由输入法确认加载", .{});
                } else {
                    self.view.report(false, "正在准备应用后续更改…", .{});
                }
                job.deinit();
                self.apply_job = null;
                redraw = true;
            } else {
                const stage = job.stage.load(.acquire);
                if (stage != self.view.application.phase) {
                    self.view.application.phase = stage;
                    redraw = true;
                }
            }
        }
        if (self.automatic and !self.busy and !self.view.download_busy and self.view.pending == null and self.view.application.begin(self.now(), false)) {
            self.startApply() catch |err| {
                self.view.application.finish(false);
                self.view.reportError(err);
            };
            redraw = true;
        }
        if (redraw) if (self.window) |window| window.surface.?.requestFrame();
    }

    fn startApply(self: *Host) !void {
        const a = std.heap.smp_allocator;
        const job = try a.create(ApplyJob);
        errdefer a.destroy(job);
        var document = try self.view.document.clone(a);
        errdefer document.deinit();
        const json = try std.json.Stringify.valueAlloc(a, self.view.current(), .{});
        defer a.free(json);
        var requested_config = try inkora.ime_config.Config.parse(a, json);
        errdefer requested_config.deinit();
        job.* = .{ .document = document, .requested = requested_config };
        errdefer {
            if (job.helper) |s| a.free(s);
            if (job.bundle) |s| a.free(s);
        }
        const exe = try std.process.executableDirPathAlloc(self.init.io, a);
        defer a.free(exe);
        if (std.mem.endsWith(u8, exe, "/Inkora Settings.app/Contents/MacOS")) {
            job.bundle = try std.fs.path.resolve(a, &.{ exe, "../../../../.." });
            job.helper = try std.fs.path.join(a, &.{ job.bundle.?, "Contents", "Helpers", "inkora-restart" });
        }
        self.apply_thread = try std.Thread.spawn(.{}, ApplyJob.run, .{job});
        self.apply_job = job;
        self.view.report(false, "正在校验并保存配置…", .{});
    }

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
        if (action == .save) {
            _ = try self.observe();
            if (self.view.application.begin(self.now(), true)) self.startApply() catch |err| {
                self.view.application.finish(false);
                return err;
            };
            return;
        }
        if (action == .refresh_health) {
            var owned = try health.collect(self.init, self.view.document.path);
            defer owned.deinit();
            const text = try health.summary(self.view.document.allocator, owned.report);
            defer self.view.document.allocator.free(text);
            self.view.health_text.set(text);
            return;
        }
        if (action == .open_licenses) {
            const allocator = self.view.document.allocator;
            const exe = try std.process.executableDirPathAlloc(self.view.document.io, allocator);
            defer allocator.free(exe);
            const licenses = try std.fs.path.join(allocator, &.{ exe, "..", "..", "..", "..", "Resources", "licenses" });
            defer allocator.free(licenses);
            if (std.Io.Dir.cwd().access(self.view.document.io, licenses, .{})) |_| {
                if (!nanoui.shell.openPath(licenses)) return error.OpenLinkFailed;
                return;
            } else |_| {}
        }
        const url: ?[]const u8 = switch (action) {
            .open_repository => "https://github.com/ohmycloud/inkora",
            .open_engine => "https://rime.im",
            .open_ice => "https://github.com/iDvel/rime-ice",
            .open_licenses => "https://github.com/ohmycloud/inkora/tree/main/third_party/licenses",
            else => null,
        };
        if (url) |value| {
            if (!nanoui.shell.openUrl(value)) return error.OpenLinkFailed;
            return;
        }
        if (action == .open_package_home) {
            const value = try std.fmt.allocPrint(self.view.document.allocator, "https://github.com/{s}", .{inkora.dictionaries.catalog[self.view.selected_package].repository});
            defer self.view.document.allocator.free(value);
            if (!nanoui.shell.openUrl(value)) return error.OpenLinkFailed;
            return;
        }
        if (action == .download) return self.startDownload();
        if (action == .browse_data or action == .browse_phrases) {
            const allocator = self.view.document.allocator;
            const paths = try nanoui.dialog.open(allocator, .{
                .title = if (action == .browse_data) "选择 Inkora 雾凇数据" else "选择 UTF-8 短语表",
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

    fn startDownload(self: *Host) !void {
        if (self.download_thread != null) return;
        self.download_root = try std.fs.path.join(self.view.document.allocator, &.{ std.fs.path.dirname(self.view.document.path).?, "dictionaries" });
        errdefer {
            self.view.document.allocator.free(self.download_root.?);
            self.download_root = null;
            self.view.download_busy = false;
            self.view.downloading_package = null;
        }
        self.download_index = self.view.selected_package;
        self.download_done.store(false, .release);
        self.download_error = null;
        self.view.download_busy = true;
        self.view.downloading_package = self.download_index;
        self.view.report(false, "正在下载 {s} · 完成后校验，尚未启用", .{inkora.dictionaries.catalog[self.download_index].title});
        self.download_thread = try std.Thread.spawn(.{}, download, .{self});
        nanoui.App.after(100, self, pollDownload);
    }

    fn download(self: *Host) void {
        // The worker owns only package buffers. Draft/document/native objects
        // stay on the main thread; release/acquire publishes the result.
        inkora.dictionaries.install(std.heap.smp_allocator, self.init.io, self.download_root.?, self.download_index) catch |err| {
            self.download_error = err;
        };
        self.download_done.store(true, .release);
    }

    fn pollDownload(ptr: ?*anyopaque) callconv(.c) void {
        const self: *Host = @ptrCast(@alignCast(ptr.?));
        if (!self.download_done.load(.acquire)) {
            nanoui.App.after(100, self, pollDownload);
            return;
        }
        self.download_thread.?.join();
        self.download_thread = null;
        self.view.document.allocator.free(self.download_root.?);
        self.download_root = null;
        self.view.download_busy = false;
        self.view.downloading_package = null;
        if (self.download_error) |err| self.view.reportError(err) else {
            self.view.refreshDownloads() catch |err| {
                self.view.reportError(err);
                if (self.window) |window| window.surface.?.requestFrame();
                return;
            };
            self.view.report(false, "下载与校验完成 · 勾选启用后自动应用", .{});
        }
        if (self.window) |window| window.surface.?.requestFrame();
    }

    fn canClose(ptr: *anyopaque, _: *nanoui.Window) bool {
        const self: *Host = @ptrCast(@alignCast(ptr));
        return self.allowClose();
    }

    fn allowClose(self: *Host) bool {
        if (self.busy or self.download_thread != null or self.apply_thread != null or self.view.pending != null or self.view.application.phase == .waiting) return false;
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
    var download_check: ?usize = null;
    var explicit_config = false;
    var auto_apply_check = false;
    var page: @import("inkora_ui").PreferencePage = .general;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--native-check")) {
            native_check = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--check-auto-apply-worker")) {
            auto_apply_check = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--help")) return output(init.io, "Inkora Preferences\n--config PATH --page general|appearance|input|fuzzy|schemas|dictionary|advanced|about\n--snapshot PATH: offscreen preview, never saves\n--native-check: native window/Metal checks, never saves\n--check-download-worker ID: explicit package download; requires --native-check and --config\n--check-auto-apply-worker: writes only a marked fixture; requires --native-check and --config\n");
        const arg = args[i];
        i += 1;
        if (i >= args.len) return error.InvalidArguments;
        if (std.mem.eql(u8, arg, "--config")) {
            path = args[i];
            explicit_config = true;
        } else if (std.mem.eql(u8, arg, "--check-download-worker")) {
            for (inkora.dictionaries.catalog, 0..) |entry, index| if (std.mem.eql(u8, entry.id, args[i])) {
                download_check = index;
                break;
            };
            if (download_check == null) return error.InvalidArguments;
        } else if (std.mem.eql(u8, arg, "--snapshot")) snapshot = args[i] else if (std.mem.eql(u8, arg, "--page")) page = std.meta.stringToEnum(@TypeOf(page), args[i]) orelse return error.InvalidArguments else return error.InvalidArguments;
    }
    if (download_check != null and (!native_check or !explicit_config or snapshot != null)) return error.InvalidArguments;
    if (auto_apply_check and (!native_check or !explicit_config or snapshot != null or download_check != null)) return error.InvalidArguments;
    if (path == null) {
        const home_dir = init.environ_map.get("HOME") orelse return error.HomeDirectoryUnavailable;
        path = try std.fs.path.join(init.arena.allocator(), &.{ home_dir, "Library", "Application Support", "Inkora", "ime.json" });
    }
    var document = try inkora.preferences.Document.open(init.gpa, init.io, path.?);
    defer document.deinit();
    if (auto_apply_check) {
        // Explicit destructive diagnostic scope: only a marked temporary editor
        // fixture, never the production config or installed service.
        const marker = try std.fs.path.join(init.arena.allocator(), &.{ std.fs.path.dirname(path.?).?, "INKORA_PREFERENCES_FIXTURE" });
        try std.Io.Dir.cwd().access(init.io, marker, .{});
        const exe = try std.process.executableDirPathAlloc(init.io, init.arena.allocator());
        if (std.mem.endsWith(u8, exe, "/Contents/MacOS")) return error.DiagnosticRequiresUnbundledTool;
        if (std.mem.endsWith(u8, path.?, "/Library/Application Support/Inkora/ime.json")) return error.DiagnosticRequiresPrivateFixture;
    }
    var engine = inkora.MockEngine.initialize(init.gpa);
    defer engine.deinitialize();
    var session = try inkora.App(inkora.MockEngine).init(&engine, "mock_pinyin");
    defer session.deinit();
    try session.typePinyin("nihao");
    var model = try inkora.CandidateModel.init(init.gpa, inkora.CandidateDriver.fromApp(inkora.MockEngine, &session));
    defer model.deinit();
    var view = Preferences.init(&document, &model);
    defer view.deinit();
    try view.refreshDownloads();
    view.page = page;
    if (snapshot) |destination| {
        var t: ui.Tester = undefined;
        try t.init(init.gpa, view.asView(), .{ .width = Preferences.window_size.w, .height = Preferences.window_size.h });
        defer t.deinit();
        t.frame();
        return t.screenshot(destination);
    }
    var host: Host = .{ .init = init, .view = &view };
    const app = try nanoui.App.create(init, .{ .name = "Inkora Settings", .ctx = &host, .activation = if (native_check) .accessory else .regular, .should_terminate = Host.canQuit });
    defer app.destroy();
    view.on_request = .{ .ptr = &host, .call = Host.requested };
    defer view.on_request = null;
    host.window = try app.newWindow(.{ .title = "持光输入法设置", .icon = app_icon, .width = Preferences.window_size.w, .height = Preferences.window_size.h, .min_width = Preferences.window_size.w, .min_height = Preferences.window_size.h, .content = .{ .view = view.asView() }, .should_close = .{ .ctx = &host, .func = Host.canClose }, .on_close = .{ .ctx = &host, .func = Host.closed } });
    if (native_check) {
        for ([_]ui.Size{ Preferences.window_size, .{ .w = 1040, .h = 750 }, Preferences.window_size }) |size| {
            host.window.?.setSize(size.w, size.h);
            for (std.enums.values(@TypeOf(page))) |selected| {
                view.page = selected;
                host.window.?.surface.?.requestFrame();
                nanoui.runFor(0.06);
                const surface = host.window.?.surface.?;
                if (@abs(surface.ctx.size.w - size.w) > 1 or @abs(surface.ctx.size.h - size.h) > 1 or view.pending != null) return error.NativePreferencesCheckFailed;
            }
        }
        if (view.dirty() or view.rendered_pages != 0xff) return error.NativePreferencesCheckFailed;
        if (auto_apply_check) try checkAutoApply(&host);
        if (download_check) |index| {
            view.page = .dictionary;
            view.selected_package = index;
            try host.startDownload();
            var ticks: usize = 0;
            while (host.download_thread != null) {
                host.window.?.surface.?.requestFrame();
                nanoui.runFor(0.05);
                ticks += 1;
            }
            if (view.failed or !view.downloaded[index] or view.download_busy or view.dirty() or ticks == 0) return error.NativeDownloadCheckFailed;
        }
        try checkAppIcon(app);
        host.window.?.close();
        nanoui.runFor(0.04);
        return output(init.io, if (auto_apply_check)
            "PASS: native auto-save worker, debounce, latest-edit coalescing, responsive frames, close lifetime guard, exact backup, saved bytes and apply-failure status without a false success. Only the marked fixture was written; no installed service was restarted.\n"
        else if (download_check != null)
            "PASS: eight native preferences pages and explicit download worker with the event loop running; verified package, clean draft, approved icon and window teardown; no configuration written.\n"
        else
            "PASS: eight native preferences pages at 740x640, 1040x750 and back; Metal frames, approved application icon, clean draft and window teardown; no configuration written.\n");
    }
    host.automatic = true;
    _ = try host.observe();
    nanoui.App.after(100, &host, Host.tick);
    try app.run();
}

fn checkAutoApply(host: *Host) !void {
    const view = host.view;
    host.automatic = true;
    _ = try host.observe();
    view.draft.defaults.ascii = !view.draft.defaults.ascii;
    const expected_ascii = view.draft.defaults.ascii;
    const expected_size = view.draft.candidate.font_size + 1;
    var edited_while_busy = false;
    var frames: usize = 0;
    const start = host.now();
    while (host.now() - start < 6000) {
        try host.update();
        if (host.apply_job != null and !edited_while_busy) {
            if (host.allowClose()) return error.NativeAutoApplyLifetimeCheckFailed;
            view.draft.candidate.font_size = expected_size;
            edited_while_busy = true;
        }
        host.window.?.surface.?.requestFrame();
        nanoui.runFor(0.025);
        frames += 1;
        if (edited_while_busy and host.apply_job == null and view.application.phase == .failed and !view.dirty()) break;
    }
    if (!edited_while_busy or frames < 10 or host.apply_job != null or view.dirty() or !view.failed or view.application.phase != .failed or view.document.value().defaults.ascii != expected_ascii or view.document.value().candidate.font_size != expected_size) return error.NativeAutoApplyCheckFailed;
    // A later external edit must survive the worker's cloned baseline check.
    const external = "{\"version\":6}";
    try std.Io.Dir.cwd().writeFile(host.init.io, .{ .sub_path = view.document.path, .data = external });
    view.draft.candidate.font_size += 1;
    _ = try host.observe();
    if (!view.application.begin(host.now(), true)) return error.NativeAutoApplyCheckFailed;
    try host.startApply();
    while (host.apply_job != null) {
        try host.update();
        nanoui.runFor(0.025);
    }
    const bytes = (try inkora.ime_config.Config.readBytes(host.init.gpa, host.init.io, view.document.path)).?;
    defer host.init.gpa.free(bytes);
    if (!std.mem.eql(u8, bytes, external) or view.application.phase != .failed) return error.NativeAutoApplyConflictCheckFailed;
    // End this fixture-only check with a clean editor so close needs no dialog.
    try view.execute(.reload);
    _ = try host.observe();
    host.automatic = false;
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
