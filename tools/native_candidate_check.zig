//! Events are delivered only to Inkora's own NSWindow. No global event posting,
//! keyboard monitoring, Accessibility permission, or client text is involved.
const std = @import("std");
const nanoui = @import("nanoui");
const objc = nanoui.objc;
const inkora = @import("inkora");
const candidate = @import("inkora_ui");
const Panel = @import("inkora_panel").Panel;

fn frontmostPid() c_int {
    const workspace = objc.msg(objc.Object, objc.class("NSWorkspace"), "sharedWorkspace", .{});
    const front = objc.msg(?objc.Object, workspace, "frontmostApplication", .{}) orelse return 0;
    return objc.msg(c_int, front, "processIdentifier", .{});
}

fn require(value: bool) !void {
    if (!value) return error.NativeCandidateCheckFailed;
}

fn blank(_: *usize, _: *nanoui.ui.Context) void {}

const GeometryWatch = struct {
    callback: ?*const fn (?*anyopaque, *nanoui.Surface) bool,
    ctx: ?*anyopaque,
    mismatched_frames: usize = 0,

    fn after(ptr: ?*anyopaque, surface: *nanoui.Surface) bool {
        const self: *GeometryWatch = @ptrCast(@alignCast(ptr.?));
        const changed = if (self.callback) |callback| callback(self.ctx, surface) else false;
        // Paint instances and the Metal viewport must describe the same frame.
        if (@abs(surface.ctx.size.w - surface.size.w) > 0.5 or @abs(surface.ctx.size.h - surface.size.h) > 0.5) self.mismatched_frames += 1;
        if (surface.renderer.given_drawable) |drawable| {
            const texture = objc.msg(objc.Object, drawable, "texture", .{});
            const width = objc.msg(usize, texture, "width", .{});
            const height = objc.msg(usize, texture, "height", .{});
            if (@abs(@as(f64, @floatFromInt(width)) - @round(surface.size.w * surface.scale)) > 1 or
                @abs(@as(f64, @floatFromInt(height)) - @round(surface.size.h * surface.scale)) > 1) self.mismatched_frames += 1;
        }
        return changed;
    }

    fn check(self: *const GeometryWatch, panel: *Panel) !void {
        if (self.mismatched_frames != 0) return error.FrameViewportChangedDuringLayout;
        const surface = panel.window.surface.?;
        const bounds = objc.msg(objc.CGRect, surface.nsview, "bounds", .{});
        try require(@abs(surface.ctx.size.w - bounds.size.width) <= 0.5 and @abs(surface.ctx.size.h - bounds.size.height) <= 0.5);
        const drawable = objc.msg(objc.CGSize, surface.renderer.layer, "drawableSize", .{});
        try require(@abs(drawable.width - @round(surface.size.w * surface.scale)) <= 1 and @abs(drawable.height - @round(surface.size.h * surface.scale)) <= 1);
        const frame = panel.window.frame();
        try require(@abs(frame.width - bounds.size.width) <= 0.5 and @abs(frame.height - bounds.size.height) <= 0.5);
        for (surface.ctx.nodes.items) |node| switch (node.content) {
            .text => try require(node.rect.y >= 0 and node.rect.y + node.rect.h <= surface.size.h),
            else => {},
        };
    }
};

const QueueDuringFrame = struct {
    panel: *Panel,
    queued: bool = false,

    fn after(ptr: ?*anyopaque, _: *nanoui.Surface) bool {
        const self: *QueueDuringFrame = @ptrCast(@alignCast(ptr.?));
        self.panel.setGeometry(.{ .w = 420, .h = 140 });
        self.queued = true;
        return false;
    }
};

fn checkQueuedClose(app: *nanoui.App) !void {
    var blank_state: usize = 0;
    var panel = try Panel.create(app, .init(&blank_state, blank));
    const delegate = objc.retain(panel.window.delegate);
    defer objc.release(delegate);
    var queue: QueueDuringFrame = .{ .panel = &panel };
    const surface = panel.window.surface.?;
    surface.after_frame = QueueDuringFrame.after;
    surface.after_frame_ctx = &queue;
    surface.frame();
    try require(queue.queued);
    // Close after CPU frame completion, before the main queue runs its resize.
    panel.window.close();
    try require(objc.getZig(nanoui.Window, delegate) == null);
    // Drain the queued geometry callback after native teardown. It must use the
    // cleared delegate token, without touching the freed window/geometry state.
    nanoui.runFor(0.04);
}

pub fn run(app: *nanoui.App, model: *inkora.CandidateModel, view: *candidate.CandidateWindow, panel: *Panel) !void {
    if (model.context.?.candidates.len == 0) return error.NoCandidates;
    const pool = objc.Pool.push();
    defer pool.pop();
    const surface = panel.window.surface.?;
    var geometry: GeometryWatch = .{ .callback = surface.after_frame, .ctx = surface.after_frame_ctx };
    surface.after_frame = GeometryWatch.after;
    surface.after_frame_ctx = &geometry;
    defer {
        surface.after_frame = geometry.callback;
        surface.after_frame_ctx = geometry.ctx;
    }
    objc.msg(void, app.nsapp, "finishLaunching", .{});
    const front = frontmostPid();
    const key = objc.msg(?objc.Object, app.nsapp, "keyWindow", .{});
    const active = objc.msg(objc.BOOL, app.nsapp, "isActive", .{});
    try require(panel.isNonActivating());
    try require(!objc.msg(objc.BOOL, panel.window.surface.?.nsview, "acceptsFirstResponder", .{}));
    var blank_state: usize = 0;
    const host = try app.newWindow(.{ .title = "Inkora Focus Fixture", .visible = false, .content = .{ .view = .init(&blank_state, blank) } });
    defer host.close();
    try require(objc.msg(bool, host.surface.?.nsview, "acceptsFirstResponder", .{}));
    panel.setGeometry(view.desired);
    panel.show();
    defer panel.hide();
    nanoui.runFor(0.3);
    try require(objc.msg(objc.BOOL, panel.window.nswindow, "isVisible", .{}));
    try require(frontmostPid() == front);
    try require(objc.msg(?objc.Object, app.nsapp, "keyWindow", .{}) == key);
    try require(objc.msg(objc.BOOL, app.nsapp, "isActive", .{}) == active);
    try require(!objc.msg(objc.BOOL, panel.window.nswindow, "isKeyWindow", .{}));
    try require(!objc.msg(objc.BOOL, panel.window.nswindow, "isMainWindow", .{}));
    try require(!objc.msg(objc.BOOL, panel.window.nswindow, "isOpaque", .{}));
    try geometry.check(panel);

    // Replay the reported first-composition growth/backspace sequence.
    const initial_y = panel.window.frame().y;
    for ([_][]const u8{ "n", "ni", "n", "l", "ll", "l", "nihao" }) |input| {
        model.perform(.{ .compose = input });
        try require(view.visible() and model.context.?.candidates.len != 0);
        nanoui.runFor(0.12);
        try geometry.check(panel);
        try require(@abs(panel.window.frame().y - initial_y) <= 0.5);
    }
    // Font changes also force growth/shrink with fixed-size mock candidates.
    for ([_]f32{ 12, 30, 12, 18 }) |font_size| {
        view.settings.font_size = font_size;
        panel.show();
        nanoui.runFor(0.12);
        try geometry.check(panel);
        try require(@abs(panel.window.frame().y - initial_y) <= 0.5);
    }

    var target: ?nanoui.ui.Rect = null;
    const first_text = model.context.?.candidates[0].text;
    for (surface.ctx.nodes.items) |node| switch (node.content) {
        .text => |text| if (std.mem.eql(u8, text.str, first_text)) {
            target = node.rect;
            break;
        },
        else => {},
    };
    const rect = target orelse return error.CandidateNotRendered;
    const location = objc.msg(objc.CGPoint, surface.nsview, "convertPoint:toView:", .{
        objc.CGPoint{ .x = rect.x + rect.w / 2, .y = rect.y + rect.h / 2 }, @as(?objc.Object, null),
    });
    const number = objc.msg(objc.NSInteger, panel.window.nswindow, "windowNumber", .{});
    const before = model.commits;
    for ([_]objc.NSUInteger{ 1, 2 }) |kind| {
        const event = objc.msg(?objc.Object, objc.class("NSEvent"), "mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:", .{
            kind,                    location,               @as(objc.NSUInteger, 0), nanoui.ui.clock.now(),             number,
            @as(?objc.Object, null), @as(objc.NSInteger, 1), @as(objc.NSInteger, 1),  @as(f32, if (kind == 1) 1 else 0),
        }) orelse return error.NativeEventCreationFailed;
        objc.msg(void, panel.window.nswindow, "sendEvent:", .{event});
        nanoui.runFor(0.04);
    }
    try require(model.commits == before + 1);
    try require(!model.visible());
    try require(frontmostPid() == front);
    try require(objc.msg(?objc.Object, app.nsapp, "keyWindow", .{}) == key);
    try require(!objc.msg(objc.BOOL, panel.window.nswindow, "isKeyWindow", .{}));
    try require(!objc.msg(objc.BOOL, panel.window.nswindow, "isMainWindow", .{}));
    try require(objc.msg(objc.BOOL, app.nsapp, "isActive", .{}) == active);
    try checkQueuedClose(app);
    for (0..100) |_| model.perform(.{ .compose = "nihao" });
    nanoui.runFor(0.35);
    const frames_before = view.frames;
    nanoui.runFor(0.25);
    const idle_frames = view.frames - frames_before;
    try require(idle_frames == 0);
    try require(frontmostPid() == front);
    try require(objc.msg(?objc.Object, app.nsapp, "keyWindow", .{}) == key);
    try require(objc.msg(objc.BOOL, app.nsapp, "isActive", .{}) == active);
    var output_buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(app.io, &output_buffer);
    try out.interface.print("PASS: non-key/non-main panel, transparent window, visible show, native candidate click, frontmost process/key-window retention, 100 updates; n/ni/n, l/ll/l and font-size transitions kept layout, view, Metal texture and anchor coherent; queued resize survived close.\nIdle observation: {d} extra candidate frames in 250 ms.\nNative clicks were sent only to Inkora's own window; external client/manual/Spaces checks remain separate.\n", .{idle_frames});
    try out.interface.flush();
}
