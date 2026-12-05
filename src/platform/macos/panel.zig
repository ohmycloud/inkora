//! Minimal native adaptation around nanoui; no upstream source modifications.
const std = @import("std");
const nanoui = @import("nanoui");
const objc = nanoui.objc;
const placement = @import("inkora_ui").placement;

extern "c" fn class_replaceMethod(cls: objc.Class, selector: objc.SEL, implementation: *const anyopaque, types: [*:0]const u8) ?*const anyopaque;

fn no(_: objc.Object, _: objc.SEL) callconv(.c) objc.BOOL {
    return false;
}

fn acceptsFocus(view: objc.Object, _: objc.SEL) callconv(.c) bool {
    const window = objc.msg(?objc.Object, view, "window", .{}) orelse return false;
    return objc.msg(bool, window, "canBecomeKeyWindow", .{});
}

const Geometry = struct {
    window: *nanoui.Window,
    desired: ?placement.Rect = null,
    pending: bool = false,

    fn differs(self: *const Geometry, rect: placement.Rect) bool {
        const old = self.window.frame();
        return @abs(old.x - rect.x) > 0.5 or @abs(old.y - rect.y) > 0.5 or
            @abs(old.width - rect.width) > 0.5 or @abs(old.height - rect.height) > 0.5;
    }

    fn request(self: *Geometry, rect: placement.Rect) void {
        self.desired = rect;
        if (!self.differs(rect)) return;
        if (!self.window.surface.?.in_frame) return self.apply();
        // A frame's paint instances already use its original logical size.
        // Resize only after that frame has finished; coalesce to the latest rect.
        if (self.pending) return;
        self.pending = true;
        _ = objc.retain(self.window.delegate);
        objc.dispatchMain(self.window.delegate, finish);
    }

    fn apply(self: *Geometry) void {
        const rect = self.desired orelse return;
        if (!self.differs(rect)) return;
        const screens = objc.msg(objc.Object, objc.class("NSScreen"), "screens", .{});
        if (objc.msg(usize, screens, "count", .{}) == 0) return;
        const primary = objc.msg(objc.Object, screens, "objectAtIndex:", .{@as(usize, 0)});
        const height = objc.msg(objc.CGRect, primary, "frame", .{}).size.height;
        const frame = objc.CGRect{ .origin = .{ .x = rect.x, .y = height - rect.y - rect.height }, .size = .{ .width = rect.width, .height = rect.height } };
        // Borderless frame == content frame. Move and resize atomically instead
        // of displaying a resized window at the previous caret position first.
        objc.msg(void, self.window.nswindow, "setFrame:display:animate:", .{ frame, true, false });
        self.window.surface.?.requestFrame();
    }

    fn finish(ptr: ?*anyopaque) callconv(.c) void {
        const delegate: objc.Object = @ptrCast(ptr.?);
        defer objc.release(delegate);
        // Window teardown clears this Zig pointer. The retained delegate is a
        // lifetime token, never a borrowed Panel/Runtime pointer in the queue.
        const window = objc.getZig(nanoui.Window, delegate) orelse return;
        if (window.closed) return;
        const owner = window.on_close orelse return;
        if (owner.func != closed) return;
        const self: *Geometry = @ptrCast(@alignCast(owner.ctx));
        self.pending = false;
        self.apply();
    }

    fn closed(ptr: *anyopaque, window: *nanoui.Window) void {
        const self: *Geometry = @ptrCast(@alignCast(ptr));
        window.app.gpa.destroy(self);
    }
};

pub const Panel = struct {
    window: *nanoui.Window,
    /// Allocated once from App.gpa; the window's on_close callback owns/frees it.
    geometry: *Geometry,
    caret: placement.Rect = .{ .x = 80, .y = 120, .width = 2, .height = 20 },

    pub fn create(app: *nanoui.App, view: nanoui.ui.View) !Panel {
        // Reserve nanoui's borderless-panel class BEFORE any native instance
        // exists. Replacing NSWindow's isa after init breaks AppKit KVO teardown.
        // Inkora reserves this class for non-key candidate panels.
        _ = objc.defineClass(.{ .name = "NanoUIBorderlessPanel", .superclass = "NSPanel", .methods = &.{
            .{ .name = "canBecomeKeyWindow", .imp = &no, .types = "B@:" },
            .{ .name = "canBecomeMainWindow", .imp = &no, .types = "B@:" },
        } });
        const window = try app.newWindow(.{
            .title = "Inkora Candidates",
            .width = 300,
            .height = 260,
            .min_width = 1,
            .min_height = 1,
            .content = .{ .view = view },
            .visible = false,
            .kind = .panel,
            .decorations = false,
            .resizable = false,
            .non_activating = true,
            .all_spaces = true,
            .stationary = true,
            .skip_taskbar = true,
            .hides_on_deactivate = false,
            .level = .pop_up_menu,
        });
        errdefer window.close();
        if (objc.msg(bool, window.nswindow, "canBecomeKeyWindow", .{}) or objc.msg(bool, window.nswindow, "canBecomeMainWindow", .{})) return error.PanelClassAlreadyRegistered;
        const surface = window.surface orelse return error.MissingNativeSurface;
        // Preserve every native instance's isa and KVO machinery. Normal host
        // windows retain focus eligibility; candidate views reject it.
        _ = class_replaceMethod(objc.class("NanoUIView"), objc.sel("acceptsFirstResponder"), &acceptsFocus, "B@:");
        _ = class_replaceMethod(objc.class("NanoUIView"), objc.sel("needsPanelToBecomeKey"), &acceptsFocus, "B@:");
        const pool = objc.Pool.push();
        defer pool.pop();
        objc.msg(void, window.nswindow, "setBecomesKeyOnlyIfNeeded:", .{true});
        objc.msg(void, window.nswindow, "setOpaque:", .{false});
        objc.msg(void, window.nswindow, "setBackgroundColor:", .{objc.msg(objc.Object, objc.class("NSColor"), "clearColor", .{})});
        objc.msg(void, window.nswindow, "setHasShadow:", .{false});
        objc.msg(void, window.nswindow, "setMovable:", .{false});
        _ = objc.msg(objc.BOOL, window.nswindow, "makeFirstResponder:", .{@as(?objc.Object, null)});
        surface.setTransparent(true);
        const geometry = try app.gpa.create(Geometry);
        geometry.* = .{ .window = window };
        window.on_close = .{ .ctx = geometry, .func = Geometry.closed };
        return .{ .window = window, .geometry = geometry };
    }

    /// Never call nanoui Window.show(), which makes the panel key.
    pub fn show(self: *Panel) void {
        objc.msg(void, self.window.nswindow, "orderFrontRegardless", .{});
        self.window.surface.?.requestFrame();
    }

    pub fn hide(self: *Panel) void {
        self.window.hide();
    }

    fn visibleBounds(self: *Panel) ?placement.Rect {
        var screens: [16]nanoui.Screen = undefined;
        const connected = self.window.app.screens(&screens);
        var bounds: [16]placement.Rect = undefined;
        for (connected, 0..) |screen, i| bounds[i] = .{ .x = screen.visible.x, .y = screen.visible.y, .width = screen.visible.width, .height = screen.visible.height };
        const index = placement.screenIndex(self.caret, bounds[0..connected.len]) orelse return null;
        return bounds[index];
    }

    pub fn visibleSize(self: *Panel) ?nanoui.ui.Size {
        const bounds = self.visibleBounds() orelse return null;
        return .{ .w = @floatCast(bounds.width), .h = @floatCast(bounds.height) };
    }

    pub fn setGeometry(self: *Panel, size: nanoui.ui.Size) void {
        const bounds = self.visibleBounds() orelse return;
        const rect = placement.place(self.caret, .{ .x = 0, .y = 0, .width = size.w, .height = size.h }, bounds);
        self.geometry.request(rect);
    }

    pub fn isNonActivating(self: *const Panel) bool {
        return !objc.msg(objc.BOOL, self.window.nswindow, "canBecomeKeyWindow", .{}) and
            !objc.msg(objc.BOOL, self.window.nswindow, "canBecomeMainWindow", .{}) and
            objc.msg(objc.NSUInteger, self.window.nswindow, "styleMask", .{}) & (1 << 7) != 0;
    }
};
