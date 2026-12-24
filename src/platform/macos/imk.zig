//! Main-thread InputMethodKit adapter. The runtime outlives every controller.
const std = @import("std");
const nanoui = @import("nanoui");
const objc = nanoui.objc;
const inkora = @import("inkora");
const ui = @import("inkora_ui");
const Panel = @import("inkora_panel").Panel;
pub const key = inkora.macos_key;
pub const text = inkora.cocoa_text;

pub const bundle_id = "org.inkora.inputmethod.Inkora";
pub const connection_name = "Inkora_Connection";
pub const controller_name = "InkoraInputController";
pub const ServerIdentity = struct {
    bundle: [:0]const u8,
    connection: [:0]const u8,
    endpoint: [:0]const u8,
};
pub const production_server: ServerIdentity = .{
    .bundle = bundle_id,
    .connection = connection_name,
    .endpoint = "org.inkora.inputmethod.Inkora_Connection",
};
pub const probe_server: ServerIdentity = .{
    .bundle = "org.inkora.testing.IMKProbe",
    .connection = "org.inkora.testing.IMKProbe_Connection",
    .endpoint = "org.inkora.testing.IMKProbe_Connection",
};
pub const bundle_check_server: ServerIdentity = .{
    .bundle = "org.inkora.testing.BundleCheck",
    .connection = "org.inkora.testing.BundleCheck_Connection",
    .endpoint = "org.inkora.testing.BundleCheck_Connection",
};
extern "c" fn IsSecureEventInputEnabled() u8;
extern "c" fn inkora_client_mark(objc.Object, [*]const u8, usize, text.Range) bool;
extern "c" fn inkora_client_insert(objc.Object, [*]const u8, usize) bool;
extern "c" fn inkora_client_caret(objc.Object, usize, *objc.CGRect, *i32) bool;
extern "c" fn inkora_server_create([*:0]const u8, [*:0]const u8) ?objc.Object;
extern "c" fn inkora_server_endpoint_status([*:0]const u8) i32;

pub fn requireEndpointAvailable(identity: ServerIdentity) !void {
    return switch (inkora_server_endpoint_status(identity.endpoint)) {
        0 => {},
        1, 2 => error.ServerEndpointOccupied,
        else => error.ServerEndpointQueryFailed,
    };
}

pub fn ownsEndpoint(identity: ServerIdentity) bool {
    return inkora_server_endpoint_status(identity.endpoint) == 2;
}

pub const Security = struct {
    ctx: ?*anyopaque = null,
    query: *const fn (?*anyopaque) bool = systemSecure,
    fn systemSecure(_: ?*anyopaque) bool {
        return IsSecureEventInputEnabled() != 0;
    }
    pub fn enabled(self: Security) bool {
        return self.query(self.ctx);
    }
};

pub const Runtime = struct {
    allocator: std.mem.Allocator,
    engine: *inkora.RimeEngine,
    app: *nanoui.App,
    io: std.Io,
    schema: [:0]const u8,
    app_modes: inkora.typing.AppModes = inkora.typing.no_apps,
    session_defaults: ?inkora.ime_config.SessionDefaults = null,
    candidate_settings: inkora.ime_config.CandidateSettings = .{},
    /// Borrowed startup path; the process Init/arena outlives this runtime.
    preferences_config: ?[]const u8 = null,
    panel: ?Panel = null,
    active: ?*Controller = null,
    controllers: std.ArrayList(*Controller) = .empty,
    security: Security = .{},
    errors: usize = 0,

    /// Initialize at a stable address; nanoui callbacks borrow this pointer.
    pub fn init(self: *Runtime, app: *nanoui.App, engine: *inkora.RimeEngine, schema: [:0]const u8, io: std.Io) !void {
        self.* = .{ .allocator = app.gpa, .engine = engine, .app = app, .schema = schema, .io = io };
        self.panel = try Panel.create(app, .init(self, render));
        const surface = self.panel.?.window.surface.?;
        surface.after_frame_ctx = self;
        surface.after_frame = afterFrame;
    }

    pub fn deinit(self: *Runtime) void {
        self.active = null;
        self.panel.?.hide();
        const surface = self.panel.?.window.surface.?;
        surface.after_frame = null;
        surface.after_frame_ctx = null;
        while (self.controllers.items.len != 0) self.controllers.items[self.controllers.items.len - 1].destroy();
        self.controllers.deinit(self.allocator);
        // nanoui App owns the panel/surface and is destroyed after this runtime.
    }

    pub fn createServer(self: *Runtime, identity: ServerIdentity) !objc.Object {
        _ = self;
        try requireEndpointAvailable(identity);
        _ = registerController();
        const server = inkora_server_create(identity.connection, identity.bundle) orelse return error.ServerCreationFailed;
        errdefer objc.release(server);
        // A non-null IMKServer may have failed registration. Verify that its
        // published receive port belongs to a live connection in this process.
        if (!ownsEndpoint(identity)) return error.ServerEndpointOwnershipFailed;
        return server;
    }

    fn render(self: *Runtime, context: *nanoui.ui.Context) void {
        if (self.active) |state| {
            if (!state.acquire()) {
                state.render_pending = true;
                return;
            }
            defer state.release();
            state.view.settings = self.candidate_settings;
            state.view.build(context);
        }
    }
    fn afterFrame(ptr: ?*anyopaque, _: *nanoui.Surface) bool {
        const self: *Runtime = @ptrCast(@alignCast(ptr.?));
        if (self.active) |state| self.panel.?.setGeometry(state.view.desired);
        return false;
    }
    fn report(self: *Runtime, err: anyerror) void {
        self.errors += 1;
        // Diagnostics contain error identifiers only, never keys or client text.
        std.debug.print("Inkora: {s}\n", .{@errorName(err)});
    }
};

pub const Controller = struct {
    runtime: *Runtime,
    object: objc.Object,
    /// Retained independently of IMK; released in destroy, never another client.
    client: objc.Object,
    app: inkora.App(inkora.RimeEngine),
    model: inkora.CandidateModel,
    view: ui.CandidateWindow,
    marked: bool = false,
    failed_client: bool = false,
    processed_keys: usize = 0,
    busy: bool = false,
    closing: bool = false,
    cancel_pending: bool = false,
    render_pending: bool = false,
    mode_hint: inkora.mode_hint.Hint = .{},
    shift_gesture: key.ShiftGesture = .{},
    hint_timer_pending: bool = false,

    /// Attach state after IMK's designated initializer. Probe carriers exercise
    /// this same state/dispatch boundary without impersonating private proxies.
    pub fn attach(runtime: *Runtime, object: objc.Object, client: objc.Object) !*Controller {
        const self = try runtime.allocator.create(Controller);
        errdefer runtime.allocator.destroy(self);
        self.* = .{ .runtime = runtime, .object = object, .client = objc.retain(client), .app = undefined, .model = undefined, .view = undefined };
        errdefer objc.release(self.client);
        self.app = try inkora.App(inkora.RimeEngine).init(runtime.engine, runtime.schema);
        errdefer self.app.deinit();
        if (runtime.session_defaults) |defaults| try self.app.configure(defaults);
        self.model = try inkora.CandidateModel.init(runtime.allocator, .{ .ptr = self, .read = read, .perform = perform, .commit = takeCommit });
        errdefer self.model.deinit();
        self.model.on_commit = .{ .ptr = self, .call = insert };
        self.model.on_change = .{ .ptr = self, .call = changed };
        self.view = .{ .model = &self.model };
        try runtime.controllers.append(runtime.allocator, self);
        objc.setZig(object, self);
        return self;
    }

    pub fn destroy(self: *Controller) void {
        std.debug.assert(!self.busy);
        const runtime = self.runtime;
        if (runtime.active == self) {
            runtime.active = null;
            runtime.panel.?.hide();
        }
        objc.setZig(self.object, null);
        for (runtime.controllers.items, 0..) |item, index| if (item == self) {
            _ = runtime.controllers.swapRemove(index);
            break;
        };
        self.cancel();
        self.model.deinit();
        self.app.deinit();
        objc.release(self.client);
        runtime.allocator.destroy(self);
    }

    fn acquire(self: *Controller) bool {
        if (self.busy or self.closing) return false;
        self.busy = true;
        _ = objc.retain(self.object);
        return true;
    }
    fn release(self: *Controller) void {
        const object = self.object;
        // Remote IMK calls may reenter with a close/focus-change callback.
        // Keep state and its native owner alive until the outer operation ends.
        if (self.cancel_pending) {
            self.cancel_pending = false;
            self.cancel();
        }
        self.busy = false;
        if (self.closing) self.destroy() else {
            self.armHintTimer();
            if (self.render_pending) {
                self.render_pending = false;
                if (self.runtime.active == self) self.runtime.panel.?.window.surface.?.requestFrame();
            }
        }
        objc.release(object);
    }
    pub fn requestClose(self: *Controller) void {
        if (self.closing) return;
        self.closing = true;
        if (self.runtime.active == self) {
            self.runtime.active = null;
            self.runtime.panel.?.hide();
        }
        if (!self.busy) self.destroy();
    }

    fn read(ptr: *anyopaque) inkora.engine.Error!inkora.engine.Context {
        const self: *Controller = @ptrCast(@alignCast(ptr));
        return self.app.context();
    }
    fn takeCommit(ptr: *anyopaque) inkora.engine.Error!?[]u8 {
        const self: *Controller = @ptrCast(@alignCast(ptr));
        return self.app.takeCommit();
    }
    fn perform(ptr: *anyopaque, action: inkora.CandidateAction) @import("inkora").CandidateDriverPerformError!void {
        const self: *Controller = @ptrCast(@alignCast(ptr));
        self.mode_hint.cancel();
        self.shift_gesture.cancel();
        if (self.runtime.active != self or self.runtime.security.enabled() or self.failed_client) {
            self.cancel();
            return error.InputSuppressed;
        }
        const driver = inkora.CandidateDriver.fromApp(inkora.RimeEngine, &self.app);
        return driver.perform(driver.ptr, action);
    }
    fn insert(ptr: *anyopaque, bytes: []const u8) void {
        const self: *Controller = @ptrCast(@alignCast(ptr));
        if (self.runtime.security.enabled() or self.failed_client) return;
        if (!inkora_client_insert(self.client, bytes.ptr, bytes.len)) {
            self.failed_client = true;
            self.runtime.report(error.ClientUnavailable);
        } else self.marked = false;
    }
    fn changed(ptr: *anyopaque) void {
        const self: *Controller = @ptrCast(@alignCast(ptr));
        self.publish();
    }

    /// Discard, never commit/learn, when entering secure input or losing a client.
    fn cancel(self: *Controller) void {
        self.mode_hint.cancel();
        self.shift_gesture.cancel();
        self.view.mode_hint = null;
        self.app.clear() catch {};
        if (self.app.takeCommit() catch null) |pending| self.runtime.allocator.free(pending);
        self.model.refresh() catch {
            if (self.model.context) |*snapshot| snapshot.deinit();
            self.model.context = null;
        };
        if (self.marked) {
            _ = inkora_client_mark(self.client, "".ptr, 0, .{ .location = 0, .length = 0 });
            self.marked = false;
        }
        if (self.runtime.active == self) self.runtime.panel.?.hide();
    }

    fn publish(self: *Controller) void {
        if (self.runtime.active != self) return;
        if (self.runtime.security.enabled() or self.failed_client or self.model.error_name != null) {
            self.cancel();
            return;
        }
        const snapshot = self.model.context orelse {
            self.runtime.panel.?.hide();
            return;
        };
        const cursor = text.utf16Offset(snapshot.preedit, snapshot.cursor) catch {
            self.cancel();
            return;
        };
        if (snapshot.preedit.len != 0 or self.marked) {
            if (!inkora_client_mark(self.client, snapshot.preedit.ptr, snapshot.preedit.len, .{ .location = cursor, .length = 0 })) {
                self.failed_client = true;
                self.runtime.report(error.ClientUnavailable);
                self.cancel();
                return;
            }
            self.marked = snapshot.preedit.len != 0;
        }
        if (self.closing or self.runtime.active != self) return;
        var panel = &self.runtime.panel.?;
        self.view.mode_hint = if (self.mode_hint.visible) self.mode_hint.mode else null;
        if (!self.view.visible()) {
            panel.hide();
            return;
        }
        if (snapshot.candidates.len == 0) self.view.desired = ui.CandidateWindow.hint_size;
        var rectangle: objc.CGRect = .{};
        var level: i32 = 0;
        // IMK expects a character index within the inline session. The editing
        // cursor can be one past its final character; clients may return an
        // empty rectangle there. Zero anchors the inline start and also means
        // the current selection when no inline session exists (SDK contract).
        if (!inkora_client_caret(self.client, 0, &rectangle, &level)) {
            panel.hide();
            return;
        }
        if (self.closing or self.runtime.active != self) return;
        const converted = caretRect(rectangle, primaryHeight()) orelse {
            panel.hide();
            return;
        };
        panel.caret = converted;
        self.view.screen_limit = panel.visibleSize();
        objc.msg(void, panel.window.nswindow, "setLevel:", .{@as(objc.NSInteger, @max(101, @min(@as(i64, level) + 1, 1000)))});
        panel.setGeometry(self.view.desired);
        panel.show();
    }

    pub fn activate(self: *Controller) void {
        if (self.runtime.active) |old| if (old != self) {
            // Finishing the previous client can reenter close or activate a
            // different client. Protect its state through the entire finish.
            if (old.acquire()) {
                old.deactivate();
                old.release();
            } else old.cancel_pending = true;
            if (self.closing) return;
            if (self.runtime.active) |current| if (current != old and current != self) return;
        };
        if (self.closing) return;
        self.runtime.active = self;
        self.mode_hint.cancel();
        self.shift_gesture.cancel();
        self.failed_client = false;
        // Public foreground-application metadata only; never ask the editor for text.
        const workspace = objc.msg(objc.Object, objc.class("NSWorkspace"), "sharedWorkspace", .{});
        if (objc.msg(?objc.Object, workspace, "frontmostApplication", .{})) |front| {
            const identifier = objc.fromNSString(objc.msg(?objc.Object, front, "bundleIdentifier", .{}));
            if (inkora.typing.asciiFor(self.runtime.app_modes, identifier)) |ascii| self.app.setAsciiMode(ascii) catch |err| self.runtime.report(err);
        }
        if (self.runtime.security.enabled()) self.cancel() else self.publish();
    }
    pub fn deactivate(self: *Controller) void {
        if (self.runtime.active != self) return;
        self.finish();
        // A newer activation delivered by a remote commit must remain active.
        if (self.runtime.active == self) {
            self.runtime.active = null;
            self.runtime.panel.?.hide();
        }
    }
    pub fn finish(self: *Controller) void {
        if (self.runtime.active != self or self.runtime.security.enabled() or self.failed_client) {
            self.cancel();
            return;
        }
        self.model.perform(.commit);
        // A partial/failed composition must not survive the end of an IMK session.
        self.cancel();
    }

    pub fn handle(self: *Controller, event: objc.Object) bool {
        // Check before characters/charactersIgnoringModifiers, including UI actions.
        if (self.runtime.active != self or self.runtime.security.enabled() or self.failed_client) {
            self.cancel();
            return false;
        }
        const kind = objc.msg(objc.NSUInteger, event, "type", .{});
        if (kind != 10 and kind != 12) return false;
        const flags = objc.msg(objc.NSUInteger, event, "modifierFlags", .{});
        const code = objc.msg(u16, event, "keyCode", .{});
        // Observe before shortcut/untranslatable early exits, so every chord
        // disarms the gesture without retaining or inspecting client text.
        const deferred_press = self.shift_gesture.observe(.{ .kind = if (kind == 12) .flags else .down, .code = code, .flags = flags });
        if (kind == 10 and flags & (key.Flags.command | key.Flags.option) != 0) {
            // A global capture chord must pass through without committing the
            // inline composition or dismissing the candidate panel. Modifier
            // transitions still reach Rime to keep Shift chord state correct.
            const chord = key.Flags.shift | key.Flags.control | key.Flags.option | key.Flags.command;
            if (code == 0x00 and flags & chord == key.Flags.control | key.Flags.command) {
                const had_hint = self.mode_hint.visible;
                self.mode_hint.cancel();
                if (had_hint) self.publish();
                return false;
            }
            self.finish();
            return false;
        }
        if (kind == 10 or flags & key.Flags.control != 0) self.mode_hint.cancel();
        const chars = if (kind == 12) "" else objc.fromNSString(objc.msg(?objc.Object, event, if (flags & key.Flags.control != 0) "charactersIgnoringModifiers" else "characters", .{}));
        const translated = key.translate(.{ .kind = if (kind == 12) .flags else .down, .code = code, .flags = flags, .text = chars }) orelse {
            if (kind == 10) self.finish();
            return false;
        };
        const shift_press = kind == 12 and (code == 0x38 or code == 0x3c) and translated.modifiers & key.release_mask == 0;
        const handled = (if (shift_press) false else blk: {
            // A standalone physical release delivers a fresh balanced pair.
            // This preserves Rime's schema action without its hold deadline,
            // direct option forcing, text replay or key-path deployment.
            if (deferred_press) |press| _ = self.app.processKey(.{ .code = press.code, .modifiers = press.modifiers }) catch |err| break :blk err;
            break :blk self.app.processKey(.{ .code = translated.code, .modifiers = translated.modifiers });
        }) catch |err| {
            self.runtime.report(err);
            self.cancel();
            return false;
        };
        self.processed_keys += 1;
        self.model.refresh() catch |err| {
            self.runtime.report(err);
            self.cancel();
            return handled;
        };
        if (kind == 12 and (code == 0x38 or code == 0x3c) and flags & (key.Flags.control | key.Flags.command | key.Flags.option) == 0) {
            const mode = inkora.mode_hint.Mode.fromAscii(self.app.isAsciiMode() catch |err| {
                self.runtime.report(err);
                self.cancel();
                return handled;
            });
            const side: inkora.mode_hint.Hint.Side = if (code == 0x38) .left else .right;
            if (translated.modifiers & key.release_mask != 0) {
                self.mode_hint.release(side, mode, self.now());
            } else self.mode_hint.press(side, mode);
            self.armHintTimer();
        } else if (kind == 12) self.mode_hint.cancel();
        self.publish();
        return handled;
    }

    fn now(self: *const Controller) i96 {
        return std.Io.Clock.Timestamp.now(self.runtime.io, .awake).raw.toNanoseconds();
    }

    fn armHintTimer(self: *Controller) void {
        if (self.hint_timer_pending or self.runtime.active != self) return;
        const delay = self.mode_hint.remaining(self.now()) orelse return;
        self.hint_timer_pending = true;
        // A retained native owner is the lifetime token, never a borrowed Zig
        // pointer. Close clears its state; late callbacks then only release it.
        _ = objc.retain(self.object);
        objc.dispatchAfter(delay, self.object, hintExpired);
    }

    fn hintExpired(ptr: ?*anyopaque) callconv(.c) void {
        const object: objc.Object = @ptrCast(ptr.?);
        defer objc.release(object);
        const self = objc.getZig(Controller, object) orelse return;
        self.hint_timer_pending = false;
        if (!self.acquire()) return; // The outer release re-arms a pending expiry.
        defer self.release();
        if (self.mode_hint.expire(self.now())) self.publish();
    }
};

pub fn primaryHeight() f64 {
    const screens = objc.msg(objc.Object, objc.class("NSScreen"), "screens", .{});
    if (objc.msg(usize, screens, "count", .{}) == 0) return 0;
    const primary = objc.msg(objc.Object, screens, "objectAtIndex:", .{@as(usize, 0)});
    return objc.msg(objc.CGRect, primary, "frame", .{}).size.height;
}
pub fn caretRect(rect: objc.CGRect, primary_height: f64) ?ui.placement.Rect {
    if (!std.math.isFinite(rect.origin.x) or !std.math.isFinite(rect.origin.y) or !std.math.isFinite(rect.size.width) or !std.math.isFinite(rect.size.height) or !std.math.isFinite(primary_height) or rect.size.height == 0 or primary_height <= 0) return null;
    return .{ .x = rect.origin.x + @min(0, rect.size.width), .y = primary_height - rect.origin.y - @max(0, rect.size.height), .width = @max(1, @abs(rect.size.width)), .height = @abs(rect.size.height) };
}

fn runtimeFromApp() ?*Runtime {
    const app = objc.msg(objc.Object, objc.class("NSApplication"), "sharedApplication", .{});
    const delegate = objc.msg(?objc.Object, app, "delegate", .{}) orelse return null;
    const nano = objc.getZig(nanoui.App, delegate) orelse return null;
    return @ptrCast(@alignCast(nano.options.ctx orelse return null));
}

fn initialize(object: objc.Object, _: objc.SEL, server: objc.Object, delegate: ?objc.Object, client: objc.Object) callconv(.c) ?objc.Object {
    const result = objc.msgSuper(?objc.Object, object, objc.class("IMKInputController"), "initWithServer:delegate:client:", .{ server, delegate, client }) orelse return null;
    const runtime = runtimeFromApp() orelse {
        objc.release(result);
        return null;
    };
    _ = Controller.attach(runtime, result, client) catch |err| {
        runtime.report(err);
        objc.release(result);
        return null;
    };
    return result;
}
fn deallocate(object: objc.Object, _: objc.SEL) callconv(.c) void {
    if (objc.getZig(Controller, object)) |state| state.destroy();
    objc.msgSuper(void, object, objc.class("IMKInputController"), "dealloc", .{});
}
fn activate(object: objc.Object, _: objc.SEL, _: ?objc.Object) callconv(.c) void {
    const state = objc.getZig(Controller, object) orelse return;
    if (!state.acquire()) return;
    defer state.release();
    state.activate();
}
fn deactivate(object: objc.Object, _: objc.SEL, _: ?objc.Object) callconv(.c) void {
    const state = objc.getZig(Controller, object) orelse return;
    if (!state.acquire()) {
        state.cancel_pending = true;
        return;
    }
    defer state.release();
    state.deactivate();
}
fn commit(object: objc.Object, _: objc.SEL, _: ?objc.Object) callconv(.c) void {
    const state = objc.getZig(Controller, object) orelse return;
    if (!state.acquire()) {
        state.cancel_pending = true;
        return;
    }
    defer state.release();
    state.finish();
}
fn close(object: objc.Object, _: objc.SEL) callconv(.c) void {
    const state = objc.getZig(Controller, object) orelse return;
    if (state.closing) return;
    _ = objc.retain(object);
    defer objc.release(object);
    state.requestClose();
    objc.msgSuper(void, object, objc.class("IMKInputController"), "inputControllerWillClose", .{});
}
fn hide(object: objc.Object, _: objc.SEL) callconv(.c) void {
    if (objc.getZig(Controller, object)) |state| {
        state.mode_hint.cancel();
        state.shift_gesture.cancel();
        state.view.mode_hint = null;
        if (state.runtime.active == state) state.runtime.panel.?.hide();
    }
}
fn events(_: objc.Object, _: objc.SEL, _: ?objc.Object) callconv(.c) usize {
    return (1 << 10) | (1 << 12);
}
fn handle(object: objc.Object, _: objc.SEL, event: objc.Object, _: ?objc.Object) callconv(.c) bool {
    const state = objc.getZig(Controller, object) orelse return false;
    if (!state.acquire()) return false;
    defer state.release();
    return state.handle(event);
}

pub const callbacks = [_]objc.Method{
    .{ .name = "menu", .imp = &preferencesMenu, .types = "@@:" },
    .{ .name = "showPreferences:", .imp = &showPreferences, .types = "v@:@" },
    .{ .name = "activateServer:", .imp = &activate, .types = "v@:@" },
    .{ .name = "deactivateServer:", .imp = &deactivate, .types = "v@:@" },
    .{ .name = "commitComposition:", .imp = &commit, .types = "v@:@" },
    .{ .name = "hidePalettes", .imp = &hide, .types = "v@:" },
    .{ .name = "recognizedEvents:", .imp = &events, .types = "Q@:@" },
    .{ .name = "handleEvent:client:", .imp = &handle, .types = "B@:@@" },
};

pub fn registerController() objc.Class {
    return objc.defineClass(.{ .name = controller_name, .superclass = "IMKInputController", .methods = &([_]objc.Method{
        .{ .name = "initWithServer:delegate:client:", .imp = &initialize, .types = "@@:@@@" },
        .{ .name = "dealloc", .imp = &deallocate, .types = "v@:" },
        .{ .name = "inputControllerWillClose", .imp = &close, .types = "v@:" },
    } ++ callbacks) });
}

// IMKInputController's public menu contract requires an autoreleased NSMenu.
// The companion has its own process and no librime runtime. Opening it cannot
// change this controller's session or deploy data on the input handling path.
fn preferencesMenu(_: objc.Object, _: objc.SEL) callconv(.c) objc.Object {
    const menu = objc.msg(objc.Object, objc.msg(objc.Object, objc.class("NSMenu"), "alloc", .{}), "initWithTitle:", .{objc.nsString("Inkora")});
    objc.autorelease(menu);
    _ = objc.msg(objc.Object, menu, "addItemWithTitle:action:keyEquivalent:", .{ objc.nsString("Inkora 设置…"), objc.sel("showPreferences:"), objc.nsString("") });
    return menu;
}

fn showPreferences(object: objc.Object, _: objc.SEL, _: ?objc.Object) callconv(.c) void {
    const bundle = objc.msg(objc.Object, objc.class("NSBundle"), "mainBundle", .{});
    const root = objc.msg(objc.Object, bundle, "bundleURL", .{});
    const url = objc.msg(objc.Object, root, "URLByAppendingPathComponent:isDirectory:", .{ objc.nsString("Contents/Applications/Inkora Settings.app"), true });
    const manager = objc.msg(objc.Object, objc.class("NSFileManager"), "defaultManager", .{});
    if (!objc.msg(bool, manager, "fileExistsAtPath:", .{objc.msg(objc.Object, url, "path", .{})})) {
        if (objc.getZig(Controller, object)) |state| state.runtime.report(error.PreferencesCompanionUnavailable);
        return;
    }
    const config = objc.msg(objc.Object, objc.class("NSWorkspaceOpenConfiguration"), "configuration", .{});
    if (objc.getZig(Controller, object)) |state| if (state.runtime.preferences_config) |path| {
        const arguments = objc.msg(objc.Object, objc.class("NSArray"), "arrayWithObjects:count:", .{ &[_]objc.Object{ objc.nsString("--config"), objc.nsString(path) }, @as(usize, 2) });
        objc.msg(void, config, "setArguments:", .{arguments});
    };
    const workspace = objc.msg(objc.Object, objc.class("NSWorkspace"), "sharedWorkspace", .{});
    objc.msg(void, workspace, "openApplicationAtURL:configuration:completionHandler:", .{ url, config, @as(?objc.Object, null) });
}
