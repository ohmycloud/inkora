//! In-process IMKTextInput fixtures. No system input source or global events.
const std = @import("std");
const inkora = @import("inkora");
const nanoui = @import("nanoui");
const objc = nanoui.objc;
const imk = @import("inkora_imk");
const Range = imk.text.Range;
extern "c" fn inkora_test_make_faulty(objc.Object) bool;
extern "c" fn inkora_test_native_text_client_create() ?objc.Object;
extern "c" fn inkora_client_mark(objc.Object, [*]const u8, usize, Range) bool;
extern "c" fn inkora_client_insert(objc.Object, [*]const u8, usize) bool;

const Fixture = struct {
    allocator: std.mem.Allocator,
    object: objc.Object,
    id: usize,
    marked: []u8 = &.{},
    committed: []u8 = &.{},
    commits: usize = 0,
    selection: Range = .{ .location = 0, .length = 0 },
    replacement: Range = imk.text.replacement,
    queried_cursor: usize = 0,
    reject_end_caret: bool = false,
    close_on_mark: ?objc.Object = null,
    close_on_insert: ?objc.Object = null,
    activate_on_insert: ?objc.Object = null,

    fn init(self: *Fixture, allocator: std.mem.Allocator, id: usize) void {
        const cls = objc.defineClass(.{ .name = "InkoraFixtureClient", .protocols = &.{"IMKTextInput"}, .methods = &.{
            .{ .name = "setMarkedText:selectionRange:replacementRange:", .imp = &mark, .types = "v@:@{_NSRange=QQ}{_NSRange=QQ}" },
            .{ .name = "insertText:replacementRange:", .imp = &insert, .types = "v@:@{_NSRange=QQ}" },
            .{ .name = "attributesForCharacterIndex:lineHeightRectangle:", .imp = &caret, .types = "@@:Q^{CGRect={CGPoint=dd}{CGSize=dd}}" },
            .{ .name = "selectedRange", .imp = &selected, .types = "{_NSRange=QQ}@:" },
            .{ .name = "markedRange", .imp = &markedRange, .types = "{_NSRange=QQ}@:" },
            .{ .name = "bundleIdentifier", .imp = &identifier, .types = "@@:" },
            .{ .name = "uniqueClientIdentifierString", .imp = &unique, .types = "@@:" },
            .{ .name = "windowLevel", .imp = &level, .types = "i@:" },
            .{ .name = "supportsUnicode", .imp = &yes, .types = "B@:" },
            .{ .name = "validAttributesForMarkedText", .imp = &attributes, .types = "@@:" },
        } });
        const object = objc.msg(objc.Object, cls, "new", .{});
        self.* = .{ .allocator = allocator, .object = object, .id = id };
        objc.setZig(object, self);
    }
    fn deinit(self: *Fixture) void {
        objc.setZig(self.object, null);
        objc.release(self.object);
        self.allocator.free(self.marked);
        self.allocator.free(self.committed);
    }
    fn state(object: objc.Object) *Fixture {
        return objc.getZig(Fixture, object).?;
    }
    fn mark(object: objc.Object, _: objc.SEL, string: objc.Object, selection: Range, replacement: Range) callconv(.c) void {
        const self = Fixture.state(object);
        const owned = self.allocator.dupe(u8, objc.fromNSString(string)) catch @panic("fixture allocation failed");
        self.allocator.free(self.marked);
        self.marked = owned;
        self.selection = selection;
        self.replacement = replacement;
        if (self.close_on_mark) |controller| {
            self.close_on_mark = null;
            objc.msg(void, controller, "inputControllerWillClose", .{});
        }
    }
    fn insert(object: objc.Object, _: objc.SEL, string: objc.Object, replacement: Range) callconv(.c) void {
        const self = Fixture.state(object);
        const owned = self.allocator.dupe(u8, objc.fromNSString(string)) catch @panic("fixture allocation failed");
        self.allocator.free(self.committed);
        self.committed = owned;
        self.allocator.free(self.marked);
        self.marked = &.{};
        self.commits += 1;
        self.replacement = replacement;
        if (self.close_on_insert) |controller| {
            self.close_on_insert = null;
            objc.msg(void, controller, "inputControllerWillClose", .{});
        }
        if (self.activate_on_insert) |controller| {
            self.activate_on_insert = null;
            objc.msg(void, controller, "activateServer:", .{@as(?objc.Object, null)});
        }
    }
    fn caret(object: objc.Object, _: objc.SEL, cursor: usize, rect: *objc.CGRect) callconv(.c) objc.Object {
        const self = Fixture.state(object);
        self.queried_cursor = cursor;
        rect.* = if (self.reject_end_caret and cursor != 0 and cursor >= self.selection.location) .{} else .{ .origin = .{ .x = 120, .y = imk.primaryHeight() - 180 }, .size = .{ .width = 2, .height = 20 } };
        return objc.msg(objc.Object, objc.class("NSDictionary"), "dictionary", .{});
    }
    fn selected(object: objc.Object, _: objc.SEL) callconv(.c) Range {
        return Fixture.state(object).selection;
    }
    fn markedRange(object: objc.Object, _: objc.SEL) callconv(.c) Range {
        return if (Fixture.state(object).marked.len != 0) .{ .location = 0, .length = Fixture.state(object).marked.len } else imk.text.replacement;
    }
    fn identifier(_: objc.Object, _: objc.SEL) callconv(.c) objc.Object {
        return objc.nsString("org.inkora.FixtureClient");
    }
    fn unique(object: objc.Object, _: objc.SEL) callconv(.c) objc.Object {
        var buffer: [64]u8 = undefined;
        return objc.nsString(std.fmt.bufPrint(&buffer, "InkoraFixture-{d}", .{Fixture.state(object).id}) catch unreachable);
    }
    fn level(_: objc.Object, _: objc.SEL) callconv(.c) i32 {
        return 0;
    }
    fn yes(_: objc.Object, _: objc.SEL) callconv(.c) bool {
        return true;
    }
    fn attributes(_: objc.Object, _: objc.SEL) callconv(.c) objc.Object {
        return objc.msg(objc.Object, objc.class("NSArray"), "array", .{});
    }
};

fn require(condition: bool) !void {
    if (!condition) return error.IMKProbeFailed;
}
fn create(runtime: *imk.Runtime, client: objc.Object) !objc.Object {
    // macOS 27.2 rejects arbitrary protocol mocks in IMK's designated init.
    // Use a plain carrier for the exact production callbacks and Zig state;
    // real IMK client transport remains an installed-source verification item.
    const cls = objc.defineClass(.{ .name = "InkoraFixtureController", .methods = &(imk.callbacks ++ [_]objc.Method{.{ .name = "inputControllerWillClose", .imp = &closeFixture, .types = "v@:" }}) });
    const object = objc.msg(objc.Object, cls, "new", .{});
    errdefer objc.release(object);
    _ = try imk.Controller.attach(runtime, object, client);
    return object;
}
fn closeFixture(object: objc.Object, _: objc.SEL) callconv(.c) void {
    if (objc.getZig(imk.Controller, object)) |value| value.requestClose();
}
fn destroy(controller: objc.Object) void {
    if (objc.getZig(imk.Controller, controller)) |value| value.requestClose();
    objc.release(controller);
}
fn activate(controller: objc.Object, client: objc.Object) void {
    objc.msg(void, controller, "activateServer:", .{client});
}
fn state(controller: objc.Object) *imk.Controller {
    return objc.getZig(imk.Controller, controller).?;
}
fn event(controller: objc.Object, client: objc.Object, code: u16, chars: []const u8, flags: usize, kind: usize) !bool {
    const native = objc.msg(?objc.Object, objc.class("NSEvent"), "keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:", .{
        kind, objc.CGPoint{}, flags, @as(f64, 0), @as(isize, 0), @as(?objc.Object, null), objc.nsString(chars), objc.nsString(chars), false, code,
    }) orelse return error.EventCreationFailed;
    return objc.msg(bool, controller, "handleEvent:client:", .{ native, client });
}
fn compose(controller: objc.Object, client: objc.Object, input: []const u8) !void {
    for (input) |ch| try require(try event(controller, client, 0, &.{ch}, 0, 10));
}
fn secure(ptr: ?*anyopaque) bool {
    return @as(*bool, @ptrCast(@alignCast(ptr.?))).*;
}

fn checkHeldShift(runtime: *imk.Runtime, allocator: std.mem.Allocator, sensitive: *bool) !void {
    var fixture: Fixture = undefined;
    fixture.init(allocator, 94);
    defer fixture.deinit();
    const controller = try create(runtime, fixture.object);
    defer destroy(controller);
    activate(controller, fixture.object);
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(try state(controller).app.isAsciiMode());
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    nanoui.runFor(0.65); // Beyond pinned Rime's 500 ms modifier-tap deadline.
    try require(state(controller).mode_hint.visible and state(controller).mode_hint.mode == .english);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());
    try require(state(controller).mode_hint.mode == .chinese);
    try require(fixture.marked.len == 0 and fixture.commits == 0);

    _ = try event(controller, fixture.object, 0x3c, "", imk.key.Flags.shift | 4, 12);
    nanoui.runFor(1.1);
    _ = try event(controller, fixture.object, 0x3c, "", 0, 12);
    try require(try state(controller).app.isAsciiMode());
    try require(state(controller).mode_hint.mode == .english);

    // Duplicate press notifications preserve one held tap, on either side.
    for ([_]u16{ 0x38, 0x3c }) |code| {
        const flags = imk.key.Flags.shift | @as(u64, if (code == 0x38) 2 else 4);
        const before = try state(controller).app.isAsciiMode();
        _ = try event(controller, fixture.object, code, "", flags, 12);
        _ = try event(controller, fixture.object, code, "", flags, 12);
        nanoui.runFor(0.65);
        _ = try event(controller, fixture.object, code, "", flags, 12);
        _ = try event(controller, fixture.object, code, "", 0, 12);
        try require(try state(controller).app.isAsciiMode() != before);
        _ = try event(controller, fixture.object, code, "", 0, 12);
        try require(try state(controller).app.isAsciiMode() != before);
        try require(fixture.marked.len == 0 and fixture.commits == 0);
    }

    // Shift+letter and Shift+Command must retain ASCII/shortcut semantics.
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    try require(!try event(controller, fixture.object, 0, "A", imk.key.Flags.shift, 10));
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(try state(controller).app.isAsciiMode());
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x37, "", imk.key.Flags.shift | imk.key.Flags.command | 10, 12);
    try require(!try event(controller, fixture.object, 0, "A", imk.key.Flags.shift | imk.key.Flags.command, 10));
    _ = try event(controller, fixture.object, 0x37, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(try state(controller).app.isAsciiMode());

    // Neither releasing an overlap nor a duplicate release may toggle modes.
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x3c, "", imk.key.Flags.shift | 6, 12);
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 4, 12);
    _ = try event(controller, fixture.object, 0x3c, "", 0, 12);
    _ = try event(controller, fixture.object, 0x3c, "", 0, 12);
    try require(try state(controller).app.isAsciiMode());
    try require(fixture.marked.len == 0 and fixture.commits == 0);
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());

    // The schema's commit_code action still commits the composition once.
    try compose(controller, fixture.object, "nihao");
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    nanoui.runFor(0.65);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(try state(controller).app.isAsciiMode());
    try require(fixture.commits == 1 and std.mem.eql(u8, fixture.committed, "nihao"));
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    nanoui.runFor(0.65);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());
    try compose(controller, fixture.object, "nihao");
    try require(try event(controller, fixture.object, 0x31, " ", 0, 10));
    try require(fixture.commits == 2 and std.mem.eql(u8, fixture.committed, "你好"));

    var other: Fixture = undefined;
    other.init(allocator, 95);
    defer other.deinit();
    const other_controller = try create(runtime, other.object);
    defer destroy(other_controller);
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    activate(other_controller, other.object);
    _ = try event(other_controller, other.object, 0x38, "", 0, 12);
    try require(!try state(other_controller).app.isAsciiMode());
    activate(controller, fixture.object);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());

    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    sensitive.* = true;
    const before_secure = state(controller).processed_keys;
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(state(controller).processed_keys == before_secure);
    sensitive.* = false;
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    objc.msg(void, controller, "hidePalettes", .{});
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());
    try require(fixture.marked.len == 0 and fixture.commits == 2 and other.commits == 0);
}

fn checkBootstrapPunctuation(runtime: *imk.Runtime, allocator: std.mem.Allocator) !void {
    var fixture: Fixture = undefined;
    fixture.init(allocator, 91);
    defer fixture.deinit();
    const controller = try create(runtime, fixture.object);
    defer destroy(controller);
    activate(controller, fixture.object);
    try require(try event(controller, fixture.object, 0x2f, ".", 0, 10));
    try require(fixture.commits == 1 and std.mem.eql(u8, fixture.committed, "。"));
    try require(fixture.marked.len == 0 and !state(controller).model.visible());
    try require(try event(controller, fixture.object, 0x2b, ",", 0, 10));
    try require(fixture.commits == 2 and std.mem.eql(u8, fixture.committed, "，"));

    // Use physical Shift events rather than setting the engine option directly.
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(try state(controller).app.isAsciiMode());
    try require(!try event(controller, fixture.object, 0x2f, ".", 0, 10));
    try require(fixture.commits == 2);
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());
    try compose(controller, fixture.object, "nihao");
    try require(try event(controller, fixture.object, 0x2f, ".", 0, 10));
    try require(fixture.commits == 3 and std.mem.eql(u8, fixture.committed, "你好。"));
    try require(fixture.marked.len == 0 and !state(controller).model.visible());

    try require(!try event(controller, fixture.object, 0x14, "3", 0, 10));
    try require(try event(controller, fixture.object, 0x2f, ".", 0, 10));
    try require(fixture.commits == 4 and std.mem.eql(u8, fixture.committed, "."));
    try require(!try event(controller, fixture.object, 0x12, "1", 0, 10));
    try require(!try event(controller, fixture.object, 0x15, "4", 0, 10));
    try require(fixture.commits == 4 and fixture.marked.len == 0);
    try require(!objc.msg(bool, runtime.panel.?.window.nswindow, "isVisible", .{}));
}

fn checkKeyboardPaging(runtime: *imk.Runtime, allocator: std.mem.Allocator) !void {
    var fixture: Fixture = undefined;
    fixture.init(allocator, 92);
    defer fixture.deinit();
    const controller = try create(runtime, fixture.object);
    defer destroy(controller);
    activate(controller, fixture.object);
    try require(!try event(controller, fixture.object, 0x18, "=", 0, 10));
    try require(!try event(controller, fixture.object, 0x1b, "-", 0, 10));
    // Plus retains normal backend handling, including Shift chord bookkeeping.
    _ = try event(controller, fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    try require(!try event(controller, fixture.object, 0x18, "+", imk.key.Flags.shift, 10));
    _ = try event(controller, fixture.object, 0x38, "", 0, 12);
    try require(!try state(controller).app.isAsciiMode());
    try compose(controller, fixture.object, "nihao");
    const preedit = try allocator.dupe(u8, fixture.marked);
    defer allocator.free(preedit);
    try require(try event(controller, fixture.object, 0x1b, "-", 0, 10));
    try require(state(controller).model.context.?.page == 0);
    try require(try event(controller, fixture.object, 0x18, "=", 0, 10));
    try require(!try state(controller).app.isAsciiMode());
    try require(state(controller).model.context.?.page == 1);
    // Rime can reformat preedit for a different selected candidate/page.
    try require(fixture.marked.len != 0 and fixture.commits == 0);
    try require(std.mem.eql(u8, fixture.marked, state(controller).model.context.?.preedit));
    try require(try event(controller, fixture.object, 0x1b, "-", 0, 10));
    try require(state(controller).model.context.?.page == 0);
    try require(std.mem.eql(u8, preedit, fixture.marked));
    try require(try event(controller, fixture.object, 0x18, "=", 0, 10));
    try require(state(controller).model.context.?.page == 1);
    var attempts: usize = 0;
    while (!state(controller).model.context.?.is_last_page) : (attempts += 1) {
        try require(attempts < 128);
        try require(try event(controller, fixture.object, 0x18, "=", 0, 10));
    }
    const last_page = state(controller).model.context.?.page;
    const last_preedit = try allocator.dupe(u8, fixture.marked);
    defer allocator.free(last_preedit);
    try require(try event(controller, fixture.object, 0x18, "=", 0, 10));
    try require(state(controller).model.context.?.page == last_page);
    try require(std.mem.eql(u8, last_preedit, fixture.marked) and fixture.commits == 0);
    // Late pages can contain partial-word candidates. Return to the full phrase
    // before testing commit, without resetting or retyping the composition.
    while (state(controller).model.context.?.page > 0) {
        try require(try event(controller, fixture.object, 0x1b, "-", 0, 10));
    }
    try require(std.mem.eql(u8, preedit, fixture.marked));
    try require(try event(controller, fixture.object, 0x31, " ", 0, 10));
    try require(fixture.commits == 1 and fixture.marked.len == 0);
    try require(std.mem.eql(u8, fixture.committed, "你好"));
    try require(!try event(controller, fixture.object, 0x1b, "-", 0, 10));
    try state(controller).app.setAsciiMode(true);
    try require(!try event(controller, fixture.object, 0x18, "=", 0, 10));
    try require(!try event(controller, fixture.object, 0x1b, "-", 0, 10));
    try require(fixture.commits == 1);
}

fn candidateFrame(controller: objc.Object) !nanoui.Window.Frame {
    nanoui.runFor(0.08);
    const current = state(controller);
    const panel = &current.runtime.panel.?;
    const surface = panel.window.surface.?;
    const frame = panel.window.frame();
    try require(objc.msg(bool, panel.window.nswindow, "isVisible", .{}));
    try require(@abs(surface.ctx.size.w - surface.size.w) <= 0.5 and @abs(surface.ctx.size.h - surface.size.h) <= 0.5);
    if (@abs(frame.width - current.view.desired.w) > 0.5 or @abs(frame.height - current.view.desired.h) > 0.5) std.debug.print("Fixture geometry mismatch: native={d:.2}x{d:.2}, desired={d:.2}x{d:.2}, frames={d}, active={any}\n", .{ frame.width, frame.height, current.view.desired.w, current.view.desired.h, current.view.frames, current.runtime.active == current });
    try require(@abs(frame.width - current.view.desired.w) <= 0.5 and @abs(frame.height - current.view.desired.h) <= 0.5);
    const settled_frames = current.view.frames;
    nanoui.runFor(0.1);
    try require(current.view.frames == settled_frames);
    return frame;
}

fn checkCompositionCapture(runtime: *imk.Runtime, allocator: std.mem.Allocator, sensitive: *bool) !void {
    var fixture: Fixture = undefined;
    fixture.init(allocator, 93);
    defer fixture.deinit();
    const controller = try create(runtime, fixture.object);
    defer destroy(controller);
    const current = state(controller);
    const original_settings = runtime.candidate_settings;
    defer runtime.candidate_settings = original_settings;
    runtime.candidate_settings.layout = .horizontal;
    runtime.candidate_settings.font_size = 16;
    runtime.candidate_settings.padding = 4;
    runtime.candidate_settings.max_width = 640;
    activate(controller, fixture.object);
    try compose(controller, fixture.object, "l");
    const one = try candidateFrame(controller);
    try compose(controller, fixture.object, "l");
    const two = try candidateFrame(controller);
    try require(current.model.context.?.candidates.len > 0);
    try require(two.width >= one.width and two.height >= one.height);
    const preedit = try allocator.dupe(u8, fixture.marked);
    defer allocator.free(preedit);
    const first_candidate = try allocator.dupe(u8, current.model.context.?.candidates[0].text);
    defer allocator.free(first_candidate);
    const ctrl = imk.key.Flags.control;
    const cmd = imk.key.Flags.command;
    // Global hotkeys may consume A before delivery. Both modifier press orders
    // must preserve candidates whether the final key reaches IMK or not.
    for ([_]bool{ false, true }) |command_first| {
        const first: u16 = if (command_first) 0x37 else 0x3b;
        const second: u16 = if (command_first) 0x3b else 0x37;
        const first_flags: usize = if (command_first) cmd else ctrl;
        _ = try event(controller, fixture.object, first, "", first_flags, 12);
        try require(fixture.commits == 0 and std.mem.eql(u8, preedit, fixture.marked));
        _ = try event(controller, fixture.object, second, "", ctrl | cmd, 12);
        _ = try candidateFrame(controller);
        try require(!try event(controller, fixture.object, 0x00, "a", ctrl | cmd, 10));
        _ = try event(controller, fixture.object, second, "", first_flags, 12);
        _ = try event(controller, fixture.object, first, "", 0, 12);
        const after = try candidateFrame(controller);
        try require(fixture.commits == 0 and std.mem.eql(u8, preedit, fixture.marked));
        try require(std.mem.eql(u8, first_candidate, current.model.context.?.candidates[0].text));
        try require(!try current.app.isAsciiMode());
        try require(@abs(after.width - two.width) <= 0.5 and @abs(after.height - two.height) <= 0.5);
    }
    try require(try event(controller, fixture.object, 0x33, "", 0, 10));
    const back = try candidateFrame(controller);
    try require(@abs(back.width - one.width) <= 0.5 and @abs(back.height - one.height) <= 0.5);
    try require(try event(controller, fixture.object, 0x31, " ", 0, 10));
    try require(fixture.commits == 1 and fixture.marked.len == 0);
    try compose(controller, fixture.object, "nihao");
    try require(!try event(controller, fixture.object, 0x00, "a", cmd, 10));
    try require(fixture.commits == 2 and !current.view.visible());
    try compose(controller, fixture.object, "nihao");
    sensitive.* = true;
    defer sensitive.* = false;
    try require(!try event(controller, fixture.object, 0x00, "a", ctrl | cmd, 10));
    try require(fixture.commits == 2 and fixture.marked.len == 0 and !current.view.visible());
    try require(!objc.msg(bool, runtime.panel.?.window.nswindow, "isVisible", .{}));
}

fn requireNativeText(client: objc.Object, expected: []const u8, marked: ?Range, selection: Range) !void {
    // Borrow only this test-owned view's current value; never retain or log it.
    const value = objc.fromNSString(objc.msg(objc.Object, client, "string", .{}));
    if (!std.mem.eql(u8, value, expected)) return error.NativeTextMismatch;
    const actual_mark = objc.msg(Range, client, "markedRange", .{});
    const actual_selection = objc.msg(Range, client, "selectedRange", .{});
    if (objc.msg(bool, client, "hasMarkedText", .{}) != (marked != null)) return error.NativeMarkedStateMismatch;
    if (marked) |expected_mark| {
        if (actual_mark.location != expected_mark.location or actual_mark.length != expected_mark.length) return error.NativeMarkedRangeMismatch;
    } else {
        // This offscreen AppKit view keeps a zero-length range at the document
        // end after commit. Its inactive mark location is not a text boundary.
        if (actual_mark.length != 0) return error.NativeMarkedRangeMismatch;
    }
    if (actual_selection.location != selection.location or actual_selection.length != selection.length) return error.NativeSelectionRangeMismatch;
}

fn verifyNativeUnicode(runtime: *imk.Runtime) !void {
    // This retained real NSTextView adapts only the IMK marked-text selector.
    // It is not an IMK proxy; controller transport remains a separate check.
    const client = inkora_test_native_text_client_create() orelse return error.NativeTextClientCreationFailed;
    defer objc.release(client);
    const controller = try create(runtime, client);
    defer destroy(controller);
    const prefix = "A👩‍💻e\u{301}";
    const seed = prefix ++ "[replace]Z";
    objc.msg(void, client, "setString:", .{objc.nsString(seed)});
    objc.msg(void, client, "setSelectedRange:", .{Range{ .location = 8, .length = 9 }});
    activate(controller, client);
    try compose(controller, client, "nihao");
    try requireNativeText(client, prefix ++ "ni haoZ", .{ .location = 8, .length = 6 }, .{ .location = 14, .length = 0 });
    try require(try event(controller, client, 0x31, " ", 0, 10));
    try requireNativeText(client, prefix ++ "你好Z", null, .{ .location = 10, .length = 0 });
    try compose(controller, client, "shijie");
    try requireNativeText(client, prefix ++ "你好shi jieZ", .{ .location = 10, .length = 7 }, .{ .location = 17, .length = 0 });
    try require(try event(controller, client, 0x35, "", 0, 10));
    try requireNativeText(client, prefix ++ "你好Z", null, .{ .location = 10, .length = 0 });

    // Exercise the production native boundary with non-ASCII inline selections
    // as well as the real-Rime ASCII preedit above. NSNotFound must replace the
    // complete marked range even when its selection lies inside that range.
    // The selected ranges here always include whole scalars, never split pairs.
    objc.msg(void, client, "setString:", .{objc.nsString(seed)});
    objc.msg(void, client, "setSelectedRange:", .{Range{ .location = 8, .length = 9 }});
    const preedit = "你👋e\u{301}";
    const cursor = try imk.text.utf16Offset(preedit, "你👋".len);
    try require(cursor == 3);
    try require(inkora_client_mark(client, preedit.ptr, preedit.len, .{ .location = cursor, .length = 0 }));
    try requireNativeText(client, prefix ++ preedit ++ "Z", .{ .location = 8, .length = 5 }, .{ .location = 11, .length = 0 });
    const commit = "界👩‍💻";
    try require(inkora_client_insert(client, commit.ptr, commit.len));
    const committed = prefix ++ commit ++ "Z";
    try requireNativeText(client, committed, null, .{ .location = 14, .length = 0 });
    try require(inkora_client_mark(client, preedit.ptr, preedit.len, .{ .location = 1, .length = 2 }));
    try requireNativeText(client, prefix ++ commit ++ preedit ++ "Z", .{ .location = 14, .length = 5 }, .{ .location = 15, .length = 2 });
    const updated = "中👋";
    try require(inkora_client_mark(client, updated.ptr, updated.len, .{ .location = 1, .length = 2 }));
    try requireNativeText(client, prefix ++ commit ++ updated ++ "Z", .{ .location = 14, .length = 3 }, .{ .location = 15, .length = 2 });
    try require(inkora_client_mark(client, "".ptr, 0, .{ .location = 0, .length = 0 }));
    try requireNativeText(client, committed, null, .{ .location = 14, .length = 0 });
    try require(!inkora_client_mark(client, "\xff".ptr, 1, .{ .location = 0, .length = 0 }));
    try require(!inkora_client_insert(client, "\xff".ptr, 1));
    try requireNativeText(client, committed, null, .{ .location = 14, .length = 0 });
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len == 3 and std.mem.eql(u8, args[1], "--config")) return checkConfigured(init, args[2]);
    if (args.len != 1) return error.InvalidArguments;
    try imk.requireEndpointAvailable(imk.probe_server);
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer if (debug.deinit() == .leak) @panic("IMK probe leaked Zig-owned memory");
    const allocator = debug.allocator();
    const pool = objc.Pool.push();
    defer pool.pop();
    var paths = try inkora.cli.Paths.init(init, .{}, true);
    defer paths.deinit();
    var engine = try inkora.RimeEngine.initialize(allocator, .{ .io = init.io, .shared_data_dir = paths.shared, .user_data_dir = paths.user });
    defer engine.deinitialize();
    try engine.deploy();
    var runtime: imk.Runtime = undefined;
    var app_init = init;
    app_init.gpa = allocator;
    const app = try nanoui.App.create(app_init, .{ .name = "Inkora IMK Probe", .activation = .accessory, .ctx = &runtime, .quit_on_last_window_closed = false });
    defer app.destroy();
    try runtime.init(app, &engine, "inkora_pinyin", init.io);
    defer runtime.deinit();
    var sensitive = false;
    runtime.security = .{ .ctx = &sensitive, .query = secure };
    const server = try runtime.createServer(imk.probe_server);
    defer objc.release(server);
    try require(imk.ownsEndpoint(imk.probe_server));
    if (runtime.createServer(imk.probe_server)) |duplicate| {
        objc.release(duplicate);
        return error.DuplicateServerAccepted;
    } else |err| try require(err == error.ServerEndpointOccupied);
    try require(imk.ownsEndpoint(imk.probe_server));
    try checkHeldShift(&runtime, allocator, &sensitive);
    try checkBootstrapPunctuation(&runtime, allocator);
    try checkKeyboardPaging(&runtime, allocator);
    try checkCompositionCapture(&runtime, allocator, &sensitive);
    var first: Fixture = undefined;
    first.init(allocator, 1);
    first.reject_end_caret = true;
    defer first.deinit();
    var second: Fixture = undefined;
    second.init(allocator, 2);
    defer second.deinit();
    const a = try create(&runtime, first.object);
    defer destroy(a);
    const b = try create(&runtime, second.object);
    defer destroy(b);
    try require(state(a).app.session != state(b).app.session);
    activate(a, first.object);
    // Shift must show status even without composition, never mark/insert text,
    // follow the actual engine option, expire once and retain no idle animation.
    _ = try event(a, first.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    try require(state(a).mode_hint.visible and state(a).mode_hint.mode == .chinese);
    try require(!try state(a).app.isAsciiMode());
    try require(first.marked.len == 0 and first.commits == 0);
    nanoui.runFor(0.05);
    try require(@abs(runtime.panel.?.window.frame().width - 184) < 0.5);
    _ = try event(a, first.object, 0x38, "", 0, 12);
    try require(try state(a).app.isAsciiMode());
    try require(state(a).mode_hint.mode == .english and state(a).hint_timer_pending);
    nanoui.runFor(0.45);
    _ = try event(a, first.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(a, first.object, 0x38, "", 0, 12);
    nanoui.runFor(0.45); // The first expiry must not dismiss the newer result.
    try require(state(a).mode_hint.visible and state(a).mode_hint.mode == .chinese);
    _ = try event(a, first.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(a, first.object, 0x38, "", 0, 12);
    nanoui.runFor(0.9);
    try require(!state(a).mode_hint.visible and !state(a).hint_timer_pending);
    try require(!objc.msg(bool, runtime.panel.?.window.nswindow, "isVisible", .{}));
    _ = try event(a, first.object, 0x3c, "", imk.key.Flags.shift | 4, 12);
    _ = try event(a, first.object, 0x3c, "", 0, 12);
    try require(!try state(a).app.isAsciiMode());
    try require(state(a).mode_hint.visible and state(a).mode_hint.mode == .chinese);
    _ = try event(a, first.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(a, first.object, 0, "A", imk.key.Flags.shift, 10);
    _ = try event(a, first.object, 0x38, "", 0, 12);
    try require(!state(a).mode_hint.visible and !try state(a).app.isAsciiMode());
    try require(first.commits == 0 and first.marked.len == 0);
    activate(b, second.object);
    try require(!state(a).mode_hint.visible and !state(b).mode_hint.visible);
    activate(a, first.object);
    sensitive = true;
    const shift_before_secure = state(a).processed_keys;
    _ = try event(a, first.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    try require(!state(a).mode_hint.visible and state(a).processed_keys == shift_before_secure);
    sensitive = false;
    // A delayed callback holds a native lifetime token after explicit close.
    var hint_fixture: Fixture = undefined;
    hint_fixture.init(allocator, 99);
    defer hint_fixture.deinit();
    const hint_controller = try create(&runtime, hint_fixture.object);
    activate(hint_controller, hint_fixture.object);
    _ = try event(hint_controller, hint_fixture.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(hint_controller, hint_fixture.object, 0x38, "", 0, 12);
    destroy(hint_controller);
    nanoui.runFor(0.9);
    activate(a, first.object);
    try compose(a, first.object, "nihao");
    try require(std.mem.eql(u8, first.marked, state(a).model.context.?.preedit));
    try require(first.selection.location == first.marked.len and first.selection.length == 0);
    try require(first.replacement.location == imk.text.not_found and first.replacement.length == imk.text.not_found);
    try require(first.queried_cursor == 0);
    try require(objc.msg(bool, runtime.panel.?.window.nswindow, "isVisible", .{}));
    try require(runtime.panel.?.caret.x == 120 and runtime.panel.?.caret.y == 160);
    const expected = try allocator.dupe(u8, state(a).model.context.?.candidates[0].text);
    defer allocator.free(expected);
    try require(try event(a, first.object, 0x31, " ", 0, 10));
    try require(first.commits == 1 and std.mem.eql(u8, expected, first.committed));
    try require(first.marked.len == 0 and !state(a).model.visible());

    // The reported n -> ni -> Backspace sequence uses one real Rime session
    // and the production IMK frame callback, with a fixed fixture caret.
    try compose(a, first.object, "n");
    const short_frame = try candidateFrame(a);
    try compose(a, first.object, "i");
    const expanded_frame = try candidateFrame(a);
    try require(expanded_frame.height > short_frame.height);
    try require(@abs(expanded_frame.y - short_frame.y) <= 0.5);
    try require(try event(a, first.object, 0x33, "", 0, 10));
    const restored_frame = try candidateFrame(a);
    try require(@abs(restored_frame.height - short_frame.height) <= 0.5 and @abs(restored_frame.y - short_frame.y) <= 0.5);
    try require(try event(a, first.object, 0x35, "", 0, 10));

    try compose(a, first.object, "nihao");
    try require(try event(a, first.object, 0x79, "", 0, 10));
    try require(state(a).model.context.?.page == 1);
    try require(try event(a, first.object, 0x74, "", 0, 10));
    try require(state(a).model.context.?.page == 0);
    _ = try event(a, first.object, 0x7d, "", 0, 10);
    try require(state(a).model.context.?.highlighted == 1);
    _ = try event(a, first.object, 0x7e, "", 0, 10);
    try require(state(a).model.context.?.highlighted == 0);
    _ = try event(a, first.object, 0x12, "1", 0, 10);
    try require(first.commits == 2 and !state(a).model.visible());
    try compose(a, first.object, "nihao");
    _ = try event(a, first.object, 0x33, "", 0, 10);
    try require(state(a).model.context.?.preedit.len < 6);
    _ = try event(a, first.object, 0x35, "", 0, 10);
    try require(first.marked.len == 0 and !state(a).model.visible());
    try require(!try event(a, first.object, 0x24, "", 0, 10));

    try compose(a, first.object, "nihao");
    const before = first.commits;
    activate(b, second.object);
    try require(first.commits == before + 1 and second.commits == 0 and !state(a).model.visible());
    try compose(b, second.object, "zhongguo");
    _ = try event(b, second.object, 0x31, " ", 0, 10);
    try require(second.commits == 1 and first.commits == before + 1);
    state(a).model.perform(.{ .compose = "nihao" });
    try require(!state(a).model.visible());
    activate(a, first.object);

    try compose(a, first.object, "nihao");
    sensitive = true;
    const secure_commits = first.commits;
    const processed = state(a).processed_keys;
    state(a).model.perform(.{ .select = 0 });
    try require(first.commits == secure_commits and !state(a).model.visible());
    try require(!try event(a, first.object, 0, "x", 0, 10));
    try require(state(a).processed_keys == processed and first.marked.len == 0);
    sensitive = false;
    try compose(a, first.object, "nihao");
    try require(!try event(a, first.object, 0, "a", imk.key.Flags.command, 10));
    try require(!state(a).model.visible());
    try require(!try event(a, first.object, 0, "a", imk.key.Flags.option, 10));
    _ = try event(a, first.object, 0x38, "", imk.key.Flags.shift | 2, 12);
    _ = try event(a, first.object, 0x38, "", 0, 12);
    try state(a).app.setAsciiMode(false);

    // A remote Objective-C exception is caught entirely by the native boundary.
    try require(inkora_test_make_faulty(first.object));
    _ = try event(a, first.object, 0, "a", 0, 10);
    try require(state(a).failed_client and !state(a).model.visible());
    try require(runtime.errors == 1);
    activate(b, second.object);
    try compose(b, second.object, "nihao");
    state(b).model.perform(.{ .select = 0 });
    try require(second.commits == 2);
    objc.msg(void, b, "deactivateServer:", .{second.object});

    for (0..32) |id| {
        var fixture: Fixture = undefined;
        fixture.init(allocator, id + 10);
        defer fixture.deinit();
        const controller = try create(&runtime, fixture.object);
        destroy(controller);
    }
    try require(runtime.controllers.items.len == 2);
    var reentrant: Fixture = undefined;
    reentrant.init(allocator, 100);
    defer reentrant.deinit();
    const closing = try create(&runtime, reentrant.object);
    defer objc.release(closing);
    activate(closing, reentrant.object);
    reentrant.close_on_mark = closing;
    _ = try event(closing, reentrant.object, 0, "a", 0, 10);
    try require(objc.getZig(imk.Controller, closing) == null and runtime.controllers.items.len == 2);
    try require(reentrant.marked.len == 0);
    {
        // Switching clients finishes the old composition. Its insert callback
        // can close the old controller before the outer activation returns.
        var old: Fixture = undefined;
        old.init(allocator, 101);
        defer old.deinit();
        const controller = try create(&runtime, old.object);
        defer objc.release(controller);
        activate(controller, old.object);
        try compose(controller, old.object, "nihao");
        old.close_on_insert = controller;
        activate(b, second.object);
        try require(old.commits == 1 and old.marked.len == 0);
        try require(objc.getZig(imk.Controller, controller) == null);
        try require(runtime.active == state(b) and runtime.controllers.items.len == 2);
    }
    {
        // A newer activation delivered inside the old client's commit wins
        // over both the old deactivation and the enclosing activation.
        var old: Fixture = undefined;
        old.init(allocator, 102);
        defer old.deinit();
        var newer: Fixture = undefined;
        newer.init(allocator, 103);
        defer newer.deinit();
        const old_controller = try create(&runtime, old.object);
        defer destroy(old_controller);
        const new_controller = try create(&runtime, newer.object);
        defer destroy(new_controller);
        activate(old_controller, old.object);
        try compose(old_controller, old.object, "nihao");
        old.activate_on_insert = new_controller;
        activate(b, second.object);
        try require(runtime.active == state(new_controller));
        try require(old.commits == 1 and !state(old_controller).model.visible());
        try compose(new_controller, newer.object, "zhongguo");
        _ = try event(new_controller, newer.object, 0x35, "", 0, 10);
    }
    try require(runtime.controllers.items.len == 2);
    try verifyNativeUnicode(&runtime);
    try require(runtime.controllers.items.len == 2);
    const reversed = imk.caretRect(.{ .origin = .{ .x = -50, .y = 10 }, .size = .{ .width = -2, .height = -20 } }, 1000).?;
    try require(reversed.x == -52 and reversed.y == 990 and reversed.height == 20);
    try require(imk.caretRect(.{}, 1000) == null);
    try require(runtime.panel.?.isNonActivating());
    nanoui.runFor(0.05);
    var output_buffer: [1024]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    try output.interface.writeAll("PASS: isolated IMKServer endpoint owned by this process; duplicate startup rejected; production Zig controller state/callbacks with in-process fixture carriers; real Rime; Shift mode status, renewed expiry, uppercase chord, secure/focus dismissal and delayed-close safety; marked text/commit/caret; session isolation; editing/paging/selection; l/ll/backspace geometry; capture chord preservation in both modifier orders; shortcut/secure-input bypass; client-exception containment; 32 state lifecycles; reentrant close/focus cleanup; real NSTextView Unicode replacement/commit/cancel, UTF-16 selections and invalid-text preservation.\nCross-process IMK client transport is not asserted by this fixture. Use imk-client-probe with the installed source for transport checks. No input source installed or registered.\n");
    try output.interface.flush();
}

/// A separate mode exercises configured Ice defaults through production
/// Controller.attach and core, using only local fixed-text fixture carriers.
fn checkConfigured(init: std.process.Init, path: []const u8) !void {
    try imk.requireEndpointAvailable(imk.probe_server);
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer if (debug.deinit() == .leak) @panic("Configured IMK probe leaked Zig-owned memory");
    const allocator = debug.allocator();
    var app_init = init;
    app_init.gpa = allocator;
    const pool = objc.Pool.push();
    defer pool.pop();
    var parsed = try inkora.ime_config.Config.load(allocator, init.io, path) orelse return error.ConfigurationUnavailable;
    defer parsed.deinit();
    if (parsed.value.profile != .ice) return error.IceConfigurationRequired;
    var bootstrap = try inkora.cli.Paths.init(app_init, .{}, true);
    defer bootstrap.deinit();
    const packages = try std.fs.path.join(allocator, &.{ std.fs.path.dirname(path).?, "dictionaries" });
    defer allocator.free(packages);
    var started = try inkora.Started.openWithPackages(app_init, parsed.value, bootstrap.shared, true, null, true, packages);
    defer started.deinit();
    if (started.fallback_reason != null) return error.UnexpectedFallback;
    var runtime: imk.Runtime = undefined;
    const app = try nanoui.App.create(app_init, .{ .name = "Inkora Configured IMK Probe", .activation = .accessory, .ctx = &runtime, .quit_on_last_window_closed = false });
    defer app.destroy();
    try runtime.init(app, &started.engine, started.selected.schemaId(), init.io);
    defer runtime.deinit();
    runtime.session_defaults = started.selected.defaults;
    runtime.app_modes = started.selected.app_modes;
    runtime.candidate_settings = started.selected.candidate;
    var sensitive = false;
    runtime.security = .{ .ctx = &sensitive, .query = secure };
    const server = try runtime.createServer(imk.probe_server);
    defer objc.release(server);
    var first: Fixture = undefined;
    first.init(allocator, 1);
    defer first.deinit();
    var second: Fixture = undefined;
    second.init(allocator, 2);
    defer second.deinit();
    const a = try create(&runtime, first.object);
    defer destroy(a);
    const b = try create(&runtime, second.object);
    defer destroy(b);
    try require(state(a).app.session != state(b).app.session);
    activate(a, first.object);
    if (started.selected.defaults.ascii) {
        try require(!try event(a, first.object, 0x00, "a", 0, 10));
        try require(first.marked.len == 0 and !state(a).model.visible());
        try state(a).app.setAsciiMode(false);
        try state(b).app.setAsciiMode(false);
    }
    // Retain pinned Ice bindings: left Shift toggles, right Shift is noop.
    for ([_]u16{ 0x38, 0x38, 0x3c }) |code| {
        const flags = imk.key.Flags.shift | @as(u64, if (code == 0x38) 2 else 4);
        const before = try state(a).app.isAsciiMode();
        const expected_mode = if (code == 0x38) !before else before;
        _ = try event(a, first.object, code, "", flags, 12);
        _ = try event(a, first.object, code, "", flags, 12);
        nanoui.runFor(0.65);
        _ = try event(a, first.object, code, "", flags, 12);
        _ = try event(a, first.object, code, "", 0, 12);
        try require(try state(a).app.isAsciiMode() == expected_mode);
        _ = try event(a, first.object, code, "", 0, 12);
        try require(try state(a).app.isAsciiMode() == expected_mode);
        try require(first.marked.len == 0 and first.commits == 0);
    }
    const flypy = std.mem.eql(u8, started.selected.schemaId(), "double_pinyin_flypy");
    if (!flypy and started.selected.fuzzy.n_to_l) {
        try compose(a, first.object, "lihao");
        var found = false;
        for (0..30) |_| {
            for (state(a).model.context.?.candidates) |candidate| if (std.mem.eql(u8, candidate.text, "你好")) {
                found = true;
                break;
            };
            if (found or state(a).model.context.?.is_last_page) break;
            try require(try event(a, first.object, 0x18, "=", 0, 10));
        }
        try require(found and first.commits == 0);
        try require(try event(a, first.object, 0x35, "", 0, 10));
    }
    const keys: []const u8 = if (flypy) "vsgo" else "zhongguo";
    const expected: []const u8 = if (started.selected.defaults.traditional) "中國" else "中国";
    try compose(a, first.object, if (flypy) "nihc" else "nihao");
    var has_emoji = false;
    for (state(a).model.context.?.candidates) |candidate| {
        if (std.mem.eql(u8, candidate.text, "👋")) has_emoji = true;
    }
    try require(has_emoji == started.selected.defaults.emoji);
    try require(try event(a, first.object, 0x35, "", 0, 10));
    try require(first.marked.len == 0);
    try compose(a, first.object, keys);
    try require(state(a).model.visible() and first.marked.len > 0);
    nanoui.runFor(0.06);
    const rendered = state(a).view.settings;
    const configured = started.selected.candidate;
    try require(rendered.layout == configured.layout and rendered.appearance == configured.appearance);
    try require(rendered.color_scheme == configured.color_scheme);
    try require(rendered.font_size == configured.font_size and rendered.radius == configured.radius and rendered.padding == configured.padding and rendered.opacity == configured.opacity);
    try require(std.mem.eql(u8, rendered.font_family orelse "", configured.font_family orelse ""));
    const menu = objc.msg(objc.Object, a, "menu", .{});
    try require(objc.msg(usize, menu, "numberOfItems", .{}) == 1);
    const menu_item = objc.msg(objc.Object, menu, "itemAtIndex:", .{@as(usize, 0)});
    try require(objc.msg(objc.SEL, menu_item, "action", .{}) == objc.sel("showPreferences:"));
    try require(std.mem.eql(u8, state(a).model.context.?.candidates[0].text, expected));
    try require(try event(a, first.object, 0x31, " ", 0, 10));
    try require(std.mem.eql(u8, first.committed, expected));
    // A per-client change cannot alter another client's configured defaults.
    try state(a).app.setOption("traditionalization", !started.selected.defaults.traditional);
    activate(b, second.object);
    try compose(b, second.object, keys);
    try require(std.mem.eql(u8, state(b).model.context.?.candidates[0].text, expected));
    try require(try event(b, second.object, 0x31, " ", 0, 10));
    try require(std.mem.eql(u8, second.committed, expected));
    activate(a, first.object);
    var defaults = started.selected.defaults;
    defaults.ascii = false;
    try state(a).app.configure(defaults);
    try checkSwitcher(a, b, &first, &second, flypy, expected, &sensitive);
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try out.interface.print("PASS: configured IMK schema={s}; startup defaults, marked text/panel/commit, Emoji/ASCII defaults, F4/Control+grave schema menu, keyboard/candidate-action full/Flypy switching, traditional hotkey, cancellation, secure recovery and per-client isolation. No input source installed or registered.\n", .{started.selected.schemaId()});
    try out.interface.flush();
}

fn schemaMenuIndex(controller: objc.Object, label: []const u8) !usize {
    const context = state(controller).model.context orelse return error.SchemaMenuMissing;
    for (context.candidates, 0..) |candidate, index| {
        if (std.mem.eql(u8, candidate.text, label)) return index;
    }
    return error.SchemaMenuCandidateMissing;
}

fn expectNativeCommit(controller: objc.Object, fixture: *Fixture, input: []const u8, expected: []const u8) !void {
    const before = fixture.commits;
    try compose(controller, fixture.object, input);
    try require(state(controller).model.visible());
    try require(std.mem.eql(u8, state(controller).model.context.?.candidates[0].text, expected));
    try require(try event(controller, fixture.object, 0x31, " ", 0, 10));
    try require(fixture.commits == before + 1 and std.mem.eql(u8, fixture.committed, expected));
    try require(fixture.marked.len == 0 and !state(controller).model.visible());
}

fn checkSwitcher(a: objc.Object, b: objc.Object, first: *Fixture, second: *Fixture, flypy: bool, original_expected: []const u8, sensitive: *bool) !void {
    const original_label = if (flypy) "小鹤双拼" else "雾凇拼音";
    const other_label = if (flypy) "雾凇拼音" else "小鹤双拼";
    const original_keys = if (flypy) "vsgo" else "zhongguo";
    const other_keys = if (flypy) "zhongguo" else "vsgo";
    const before = first.commits;
    try state(a).app.setAsciiMode(true);
    try require(try event(a, first.object, 0x76, "\u{f707}", 0, 10));
    _ = try schemaMenuIndex(a, other_label);
    try require(try event(a, first.object, 0x35, "", 0, 10));
    try require(!state(a).model.visible() and first.commits == before);
    try require(!try event(a, first.object, 0x00, "a", 0, 10));
    try state(a).app.setAsciiMode(false);
    // AppKit represents F4 with a private-use character rather than ASCII.
    try require(try event(a, first.object, 0x76, "\u{f707}", 0, 10));
    const other = try schemaMenuIndex(a, other_label);
    _ = try candidateFrame(a);
    try require(!objc.msg(bool, state(a).runtime.panel.?.window.nswindow, "isKeyWindow", .{}));
    const digit_codes = [_]u16{ 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1a, 0x1c, 0x19 };
    try require(other < digit_codes.len);
    try require(try event(a, first.object, digit_codes[other], &.{@as(u8, @intCast(other)) + '1'}, 0, 10));
    try require(!state(a).model.visible() and first.commits == before);
    try state(a).app.setOption("traditionalization", false);
    try expectNativeCommit(a, first, other_keys, "中国");

    const toggle = imk.key.Flags.control | imk.key.Flags.shift;
    try require(try event(a, first.object, 0x15, "4", toggle, 10));
    try expectNativeCommit(a, first, other_keys, "中國");
    try require(try event(a, first.object, 0x15, "$", toggle, 10));
    try expectNativeCommit(a, first, other_keys, "中国");

    // Select by label through the same guarded action used by candidate clicks.
    try require(try event(a, first.object, 0x32, "`", imk.key.Flags.control, 10));
    const original = try schemaMenuIndex(a, original_label);
    const selected = first.commits;
    state(a).model.perform(.{ .select = original });
    try require(state(a).model.error_name == null);
    try require(!state(a).model.visible() and first.commits == selected);
    try state(a).app.setOption("traditionalization", false);
    try expectNativeCommit(a, first, original_keys, "中国");

    // Cancelling the menu restores the existing composition without committing it.
    try compose(a, first.object, original_keys);
    const cancelled = first.commits;
    try require(try event(a, first.object, 0x76, "\u{f707}", 0, 10));
    _ = try schemaMenuIndex(a, other_label);
    try require(try event(a, first.object, 0x35, "", 0, 10));
    try require(first.commits == cancelled);
    try require(std.mem.eql(u8, state(a).model.context.?.candidates[0].text, "中国"));
    try require(try event(a, first.object, 0x31, " ", 0, 10));
    try require(first.commits == cancelled + 1 and std.mem.eql(u8, first.committed, "中国"));

    // A protected-input transition must dismiss the switcher and discard the
    // prior composition before any queued candidate action can change schema.
    try compose(a, first.object, original_keys);
    try require(try event(a, first.object, 0x76, "\u{f707}", 0, 10));
    const suppressed = try schemaMenuIndex(a, other_label);
    const secure_commits = first.commits;
    const processed = state(a).processed_keys;
    sensitive.* = true;
    state(a).model.perform(.{ .select = suppressed });
    try require(first.commits == secure_commits and first.marked.len == 0);
    try require(!state(a).model.visible());
    try require(!try event(a, first.object, 0x76, "\u{f707}", 0, 10));
    try require(state(a).processed_keys == processed);
    sensitive.* = false;
    try expectNativeCommit(a, first, original_keys, "中国");

    const inactive_commits = first.commits;
    try require(try event(a, first.object, 0x76, "\u{f707}", 0, 10));
    activate(b, second.object);
    try require(!state(a).model.visible() and first.marked.len == 0);
    try require(first.commits == inactive_commits);
    try expectNativeCommit(b, second, original_keys, original_expected);
}
