//! A real Cocoa text client. The user selects Inkora; no source is enabled or
//! selected by this tool. A user or native UI driver types the fixed composition
//! in this disposable window. This tool never synthesizes events.
const std = @import("std");
const nanoui = @import("nanoui");
const objc = nanoui.objc;
const Keyboard = @import("imk_keyboard_protocol.zig");
const Range = @import("inkora").cocoa_text.Range;

extern "c" fn CGWindowListCopyWindowInfo(u32, u32) ?objc.Object;
extern "c" fn CFRelease(objc.Object) void;
extern "c" fn CGRectMakeWithDictionaryRepresentation(objc.Object, *objc.CGRect) bool;
extern "c" var kCGWindowOwnerPID: objc.Object;
extern "c" var kCGWindowLayer: objc.Object;
extern "c" var kCGWindowAlpha: objc.Object;
extern "c" var kCGWindowBounds: objc.Object;
extern "c" fn IsSecureEventInputEnabled() u8;

const Mode = enum { basic, click_and_continue, switch_clients, secure_input, keyboard, switch_apps };

const Target = struct {
    argument: []const u8,
    name: []const u8,
    bundle_id: []const u8,
    destination: []const u8,
};

// Static, borrowed metadata only; each target requires its own operator run.
const app_targets = [_]Target{
    .{ .argument = "textedit", .name = "TextEdit", .bundle_id = "com.apple.TextEdit", .destination = "the disposable Inkora-App-Switch.txt in TextEdit" },
    .{ .argument = "notes", .name = "Notes", .bundle_id = "com.apple.Notes", .destination = "your new disposable note in Notes" },
    .{ .argument = "safari", .name = "Safari", .bundle_id = "com.apple.Safari", .destination = "field A of the local Inkora test page in Safari" },
    .{ .argument = "terminal", .name = "Terminal", .bundle_id = "com.apple.Terminal", .destination = "the disposable text-reading prompt in Terminal" },
    .{ .argument = "zed", .name = "Zed", .bundle_id = "dev.zed.Zed", .destination = "a new empty buffer in Zed" },
    .{ .argument = "vscode", .name = "VS Code", .bundle_id = "com.microsoft.VSCode", .destination = "a new empty buffer in VS Code" },
};

fn parseTarget(argument: []const u8) !Target {
    for (app_targets) |target| {
        if (std.mem.eql(u8, argument, target.argument)) return target;
    }
    return error.UnsupportedTargetApplication;
}

const Probe = struct {
    app: *nanoui.App,
    window: objc.Object,
    text: objc.Object,
    other_text: ?objc.Object = null,
    secure_field: ?objc.Object = null,
    /// Borrowed from the window's content view; no input is stored in this label.
    instruction_label: ?objc.Object = null,
    keyboard_step: usize = 0,
    app_stage: enum { first, departure, external, returning } = .first,
    external_panel: bool = false,
    deadline: f64,
    mode: Mode = .basic,
    target: Target = app_targets[0],
    stage: enum { first, continuation, client_b, client_a, protected, recovery } = .first,
    secure_observed: bool = false,
    normal_committed: ?bool = null,
    initial_panel_y: f64 = 0,
    panel_moved: bool = false,
    panel_returned: bool = false,
    guard_focus: bool = false,
    marked: bool = false,
    panel: bool = false,
    finished: bool = false,
    failure: ?anyerror = null,

    fn tick(ptr: ?*anyopaque) callconv(.c) void {
        const self: *Probe = @ptrCast(@alignCast(ptr.?));
        if (self.finished) return;
        self.advance() catch |err| {
            self.failure = err;
            self.finished = true;
        };
        if (self.finished) self.app.quit() else objc.dispatchAfter(200_000_000, self, tick);
    }

    fn advance(self: *Probe) !void {
        if (nanoui.ui.clock.now() >= self.deadline) return error.ProbeTimedOut;
        if (!objc.msg(bool, self.window, "isVisible", .{})) return error.TestWindowClosed;
        if (self.mode == .switch_clients) return self.advanceSwitch();
        if (self.mode == .secure_input) return self.advanceSecure();
        if (self.mode == .keyboard) return self.advanceKeyboard();
        if (self.mode == .switch_apps) return self.advanceApps();
        const inkora = try usesInkora(self.text);
        const has_focus = self.focused(self.text);
        // The click protocol becomes strict once composition starts: clicking
        // a candidate must preserve both client activation and its text focus.
        if (self.guard_focus and !has_focus) return error.ClientFocusLost;
        if (self.guard_focus and !inkora) return error.InputSourceChanged;
        // Selecting the source or inspecting its window can temporarily move
        // focus. Pause observation instead of terminating this manual probe.
        if (!inkora or !has_focus) return;
        const marked = objc.msg(bool, self.text, "hasMarkedText", .{});
        _ = self.observe(self.text);
        if (self.mode == .click_and_continue and marked) self.guard_focus = true;
        const value = objc.fromNSString(objc.msg(objc.Object, self.text, "string", .{}));
        const expected = if (self.stage == .first) "你好" else "你好中国";
        if (std.mem.eql(u8, value, expected) and !marked) {
            try self.requireComposition();
            if (self.mode == .click_and_continue and self.stage == .first) {
                self.stage = .continuation;
                self.marked = false;
                self.panel = false;
                objc.msg(void, self.window, "setTitle:", .{objc.nsString("Click test 2/2: without refocusing, type zhongguo then Space")});
            } else self.finished = true;
        }
    }

    fn focused(self: *const Probe, text: objc.Object) bool {
        return objc.msg(bool, self.app.nsapp, "isActive", .{}) and
            objc.msg(bool, self.window, "isKeyWindow", .{}) and
            objc.msg(?objc.Object, self.window, "firstResponder", .{}) == text;
    }

    fn observe(self: *Probe, text: objc.Object) ?objc.CGRect {
        const marked = objc.msg(bool, text, "hasMarkedText", .{});
        self.marked = self.marked or marked;
        if (!marked) return null;
        const bounds = candidateBounds() orelse return null;
        self.panel = true;
        return bounds;
    }

    fn requireComposition(self: *const Probe) !void {
        if (!self.marked) return error.CompositionNotObserved;
        if (!self.panel) return error.CandidatePanelNotVisible;
    }

    fn showAppStage(self: *Probe, stage: u8, instruction: []const u8) void {
        var buffer: [256]u8 = undefined;
        const title = std.fmt.bufPrint(&buffer, "Apps {d}/3 ({s}): {s}", .{ stage, self.target.name, instruction }) catch unreachable;
        objc.msg(void, self.window, "setTitle:", .{objc.nsString(title)});
    }

    fn advanceApps(self: *Probe) !void {
        const own_focus = self.focused(self.text);
        const external = targetIsFrontmost(self.target);
        if (!own_focus and !external) return;
        if (IsSecureEventInputEnabled() != 0) return error.SystemProtectionInterfering;
        switch (self.app_stage) {
            .first => {
                if (!own_focus or !try usesInkora(self.text)) return;
                const bounds = self.observe(self.text);
                if (!std.mem.eql(u8, content(self.text), "ni hao") or !objc.msg(bool, self.text, "hasMarkedText", .{})) return;
                if (bounds == null) return;
                try self.requireComposition();
                self.app_stage = .departure;
                self.showAppStage(2, "switch to the target app; pause 2 seconds before typing");
            },
            .departure => {
                if (!external) return;
                // Observe only our own view. The target's text is never read.
                // Allow the IMK deactivation callback to finish before sampling.
                if (objc.msg(bool, self.text, "hasMarkedText", .{})) return;
                if (!committed(self.text, "你好")) return error.InactiveClientCommitMismatch;
                if (candidateBounds() != null) return;
                self.marked = false;
                self.panel = false;
                self.app_stage = .external;
                std.debug.print("App-switch ({s}) checkpoint 1/3 passed.\n", .{self.target.name});
                self.showAppStage(2, "in the target type zhongguo; pause, then Space and pause");
            },
            .external => {
                if (!committed(self.text, "你好")) return error.InactiveClientChanged;
                if (!external) return;
                const visible = candidateBounds() != null;
                self.external_panel = self.external_panel or visible;
                if (!self.external_panel or visible) return;
                self.app_stage = .returning;
                std.debug.print("App-switch ({s}) checkpoint 2/3 passed.\n", .{self.target.name});
                self.showAppStage(3, "return here, click at the end; type shijie then Space");
            },
            .returning => {
                if (external) {
                    if (!committed(self.text, "你好")) return error.InactiveClientChanged;
                    return;
                }
                if (!own_focus or !try usesInkora(self.text)) return;
                _ = self.observe(self.text);
                if (!committed(self.text, "你好世界")) return;
                try self.requireComposition();
                if (candidateBounds() != null) return;
                std.debug.print("App-switch ({s}) checkpoint 3/3 passed.\n", .{self.target.name});
                self.finished = true;
            },
        }
    }

    fn advanceSwitch(self: *Probe) !void {
        const a = self.text;
        const b = self.other_text.?;
        const current = if (self.stage == .client_b) b else a;
        if (!self.focused(current) or !try usesInkora(current)) return;
        const bounds = self.observe(current);
        switch (self.stage) {
            .first => {
                if (content(b).len != 0) return error.InactiveClientChanged;
                // Wait for the complete fixed preedit, not just its first key.
                if (!std.mem.eql(u8, content(a), "ni hao") or !objc.msg(bool, a, "hasMarkedText", .{})) return;
                const panel = bounds orelse return;
                try self.requireComposition();
                self.initial_panel_y = panel.origin.y;
                self.stage = .client_b;
                self.marked = false;
                self.panel = false;
                objc.msg(void, self.window, "setTitle:", .{objc.nsString("Switch 2/3: click lower B, type zhongguo then Space")});
            },
            .client_b => {
                if (bounds) |panel| if (@abs(panel.origin.y - self.initial_panel_y) > 40) {
                    self.panel_moved = true;
                };
                if (!committed(b, "中国")) return;
                try self.requireComposition();
                if (!committed(a, "你好")) return error.InactiveClientCommitMismatch;
                if (!self.panel_moved) return error.CandidatePanelDidNotFollowClient;
                self.stage = .client_a;
                self.marked = false;
                self.panel = false;
                objc.msg(void, self.window, "setTitle:", .{objc.nsString("Switch 3/3: click upper A, type shijie then Space")});
            },
            .client_a => {
                if (bounds) |panel| if (@abs(panel.origin.y - self.initial_panel_y) < 20) {
                    self.panel_returned = true;
                };
                if (!committed(a, "你好世界")) return;
                try self.requireComposition();
                if (!committed(b, "中国")) return error.InactiveClientChanged;
                if (!self.panel_returned) return error.CandidatePanelDidNotFollowClient;
                self.finished = true;
            },
            .continuation, .protected, .recovery => unreachable,
        }
    }

    fn checkProtected(self: *Probe, editor: objc.Object) !void {
        if (IsSecureEventInputEnabled() == 0) return error.SystemProtectionNotObserved;
        self.secure_observed = true;
        if (candidateBounds() != null) return error.CandidatesVisibleDuringSecureInput;
        if (objc.msg(bool, self.text, "hasMarkedText", .{}) or objc.msg(bool, editor, "hasMarkedText", .{})) return error.MarkedTextDuringSecureInput;
        // IMK may finish the old normal client before AppKit enables protection,
        // or cancel it after protection is enabled. Neither may reach the field.
        const normal = content(self.text);
        const was_committed = std.mem.eql(u8, normal, "你好");
        if (normal.len != 0 and !was_committed) return error.UnresolvedNormalComposition;
        if (self.normal_committed) |baseline| {
            if (baseline != was_committed) return error.InactiveClientChanged;
        } else self.normal_committed = was_committed;
    }

    fn advanceSecure(self: *Probe) !void {
        const field = self.secure_field.?;
        const editor = objc.msg(?objc.Object, field, "currentEditor", .{});
        switch (self.stage) {
            .first => {
                if (!self.focused(self.text) or !try usesInkora(self.text)) return;
                if (IsSecureEventInputEnabled() != 0) return error.SecureInputAlreadyEnabled;
                _ = self.observe(self.text);
                if (!std.mem.eql(u8, content(self.text), "ni hao") or !objc.msg(bool, self.text, "hasMarkedText", .{})) return;
                if (!self.panel) return;
                try self.requireComposition();
                self.stage = .protected;
                self.marked = false;
                self.panel = false;
                objc.msg(void, self.window, "setTitle:", .{objc.nsString("Secure 2/3: click protected field; type only the test text nihao")});
            },
            .protected => {
                const current = editor orelse return;
                if (!self.focused(current)) return;
                try self.checkProtected(current);
                // Only this probe-owned field is read, never another client's
                // protected text. The value is compared synchronously, not saved.
                if (!std.mem.eql(u8, content(current), "nihao")) return;
                self.stage = .recovery;
                objc.msg(void, self.window, "setTitle:", .{objc.nsString("Secure 3/3: click end of upper text; type shijie then Space")});
            },
            .recovery => {
                if (editor) |current| if (self.focused(current)) {
                    try self.checkProtected(current);
                    return;
                };
                if (!self.focused(self.text)) return;
                if (IsSecureEventInputEnabled() != 0) return error.SystemProtectionNotReleased;
                if (!try usesInkora(self.text)) return error.InputSourceNotRestored;
                _ = self.observe(self.text);
                const expected = if (self.normal_committed.?) "你好世界" else "世界";
                if (!committed(self.text, expected)) return;
                try self.requireComposition();
                if (!self.secure_observed) return error.SystemProtectionNotObserved;
                const protected_value = objc.fromNSString(objc.msg(objc.Object, field, "stringValue", .{}));
                if (!std.mem.eql(u8, protected_value, "nihao")) return error.ProtectedTestValueChanged;
                self.finished = true;
            },
            .continuation, .client_b, .client_a => unreachable,
        }
    }

    fn showKeyboardStep(self: *Probe) void {
        var buffer: [80]u8 = undefined;
        const title = std.fmt.bufPrint(&buffer, "Keyboard {d}/{d}: follow the instruction above the text area", .{ self.keyboard_step + 1, Keyboard.steps.len }) catch unreachable;
        objc.msg(void, self.window, "setTitle:", .{objc.nsString(title)});
        objc.msg(void, self.instruction_label.?, "setStringValue:", .{objc.nsString(Keyboard.steps[self.keyboard_step].instruction)});
    }

    fn advanceKeyboard(self: *Probe) !void {
        if (!self.focused(self.text) or !try usesInkora(self.text)) return;
        if (IsSecureEventInputEnabled() != 0) return error.SystemProtectionInterfering;
        _ = self.observe(self.text);
        const selection = objc.msg(Range, self.text, "selectedRange", .{});
        const step = Keyboard.steps[self.keyboard_step];
        if (!step.matches(.{
            .text = content(self.text),
            .marked = objc.msg(bool, self.text, "hasMarkedText", .{}),
            .panel = candidateBounds() != null,
            .observed_composition = self.marked and self.panel,
            .selection = .{ .location = selection.location, .length = selection.length },
        })) return;
        if (step.clear_after) {
            // Clear only resolved, disposable test text, never live preedit.
            objc.msg(void, self.text, "setString:", .{objc.nsString("")});
            objc.msg(void, self.text, "setSelectedRange:", .{Range{ .location = 0, .length = 0 }});
            self.marked = false;
            self.panel = false;
        }
        // Checkpoint identifiers only, never keys, observed text or selections.
        std.debug.print("Keyboard checkpoint {d}/{d} passed.\n", .{ self.keyboard_step + 1, Keyboard.steps.len });
        self.keyboard_step += 1;
        if (self.keyboard_step == Keyboard.steps.len) {
            self.finished = true;
        } else self.showKeyboardStep();
    }
};

fn usesInkora(text: objc.Object) !bool {
    const context = objc.msg(?objc.Object, text, "inputContext", .{}) orelse return error.InputContextUnavailable;
    const selected = objc.fromNSString(objc.msg(?objc.Object, context, "selectedKeyboardInputSource", .{}));
    return std.mem.eql(u8, selected, "org.inkora.inputmethod.Inkora") or std.mem.startsWith(u8, selected, "org.inkora.inputmethod.Inkora.");
}

fn content(text: objc.Object) []const u8 {
    return objc.fromNSString(objc.msg(objc.Object, text, "string", .{}));
}

fn committed(text: objc.Object, expected: []const u8) bool {
    return !objc.msg(bool, text, "hasMarkedText", .{}) and std.mem.eql(u8, content(text), expected);
}

fn targetIsFrontmost(target: Target) bool {
    const workspace = objc.msg(objc.Object, objc.class("NSWorkspace"), "sharedWorkspace", .{});
    const front = objc.msg(?objc.Object, workspace, "frontmostApplication", .{}) orelse return false;
    // Borrowed metadata from public AppKit APIs, never another client's text.
    const identifier = objc.fromNSString(objc.msg(?objc.Object, front, "bundleIdentifier", .{}));
    return std.mem.eql(u8, identifier, target.bundle_id);
}

fn candidateBounds() ?objc.CGRect {
    // Window metadata only, filtered to Inkora process IDs. No screen pixels,
    // Accessibility data, window titles or other clients' text are read.
    const owners = objc.msg(objc.Object, objc.class("NSRunningApplication"), "runningApplicationsWithBundleIdentifier:", .{objc.nsString("org.inkora.inputmethod.Inkora")});
    const windows = CGWindowListCopyWindowInfo(1 | 16, 0) orelse return null;
    defer CFRelease(windows);
    for (0..objc.msg(usize, windows, "count", .{})) |i| {
        const window = objc.msg(objc.Object, windows, "objectAtIndex:", .{i});
        const owner = objc.msg(?objc.Object, window, "objectForKey:", .{kCGWindowOwnerPID}) orelse continue;
        const layer = objc.msg(?objc.Object, window, "objectForKey:", .{kCGWindowLayer}) orelse continue;
        const alpha = objc.msg(?objc.Object, window, "objectForKey:", .{kCGWindowAlpha}) orelse continue;
        if (objc.msg(i32, layer, "intValue", .{}) < 101 or objc.msg(f64, alpha, "doubleValue", .{}) <= 0) continue;
        for (0..objc.msg(usize, owners, "count", .{})) |j| {
            const app = objc.msg(objc.Object, owners, "objectAtIndex:", .{j});
            if (objc.msg(i32, app, "processIdentifier", .{}) != objc.msg(i32, owner, "intValue", .{})) continue;
            const dictionary = objc.msg(?objc.Object, window, "objectForKey:", .{kCGWindowBounds}) orelse continue;
            var rect: objc.CGRect = .{};
            if (CGRectMakeWithDictionaryRepresentation(dictionary, &rect) and
                std.math.isFinite(rect.origin.y) and rect.size.width > 0 and rect.size.height > 0) return rect;
        }
    }
    return null;
}

pub fn main(init: std.process.Init) !void {
    var timeout: u32 = 180;
    var mode: Mode = .basic;
    var target = app_targets[0];
    var explicit_target = false;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        if (std.mem.eql(u8, args[index], "--help")) return output(init.io, "Select Inkora manually, type nihao, then Space in the disposable Cocoa window.\n--click-and-continue: first-candidate click and continued Chinese input.\n--switch-clients: guided switching between two independent text clients.\n--secure-input: native protected-field fixed-text test and Chinese recovery.\n--keyboard: 17 guided steps for editing, selection, shortcuts, Shift and paging.\n--switch-apps: Cocoa/target/Cocoa; external text requires operator confirmation.\n--target-app textedit|notes|safari|terminal|zed|vscode: requires --switch-apps; default textedit. Prepare a disposable target first.\nModes are mutually exclusive. --timeout SECONDS (1..600, default 180). No enable/select API or synthesized events.\n", .{}) else if (std.mem.eql(u8, args[index], "--click-and-continue") or std.mem.eql(u8, args[index], "--switch-clients") or std.mem.eql(u8, args[index], "--secure-input") or std.mem.eql(u8, args[index], "--keyboard") or std.mem.eql(u8, args[index], "--switch-apps")) {
            if (mode != .basic) return error.ConflictingModes;
            mode = if (std.mem.eql(u8, args[index], "--switch-clients")) .switch_clients else if (std.mem.eql(u8, args[index], "--secure-input")) .secure_input else if (std.mem.eql(u8, args[index], "--keyboard")) .keyboard else if (std.mem.eql(u8, args[index], "--switch-apps")) .switch_apps else .click_and_continue;
        } else if (std.mem.eql(u8, args[index], "--target-app")) {
            index += 1;
            if (index == args.len or explicit_target) return error.InvalidArguments;
            target = try parseTarget(args[index]);
            explicit_target = true;
        } else if (std.mem.eql(u8, args[index], "--timeout")) {
            index += 1;
            if (index == args.len) return error.InvalidArguments;
            timeout = try std.fmt.parseInt(u32, args[index], 10);
            if (timeout == 0 or timeout > 600) return error.InvalidArguments;
        } else return error.InvalidArguments;
    }
    if (explicit_target and mode != .switch_apps) return error.TargetApplicationRequiresSwitchApps;
    // One arena-owned instruction string for the window lifetime; native labels
    // copy it. No target text or per-tick instruction allocation is involved.
    const apps_instruction = if (mode == .switch_apps) try std.fmt.allocPrint(init.arena.allocator(), "1. Here: select Inkora, type nihao without committing, then pause. 2. Switch to {s}. Pause for 2 seconds before typing. Select Inkora if needed; type zhongguo, pause with candidates visible, then Space. Verify 中国 is committed and pause for 2 seconds. 3. Return here, click after the committed text, type shijie then Space. Expected: here 你好世界; {s} 中国. Confirm the target text manually.", .{ target.destination, target.name }) else "";
    const pool = objc.Pool.push();
    defer pool.pop();
    const workspace = objc.msg(objc.Object, objc.class("NSWorkspace"), "sharedWorkspace", .{});
    const previous = objc.msg(?objc.Object, workspace, "frontmostApplication", .{});
    if (previous) |front| _ = objc.retain(front);
    defer if (previous) |front| {
        if (objc.msg(bool, objc.msg(objc.Object, objc.class("NSApplication"), "sharedApplication", .{}), "isActive", .{})) _ = objc.msg(bool, front, "activateWithOptions:", .{@as(usize, 0)});
        objc.release(front);
    };
    const app = try nanoui.App.create(init, .{ .name = "Inkora Client Probe", .quit_on_last_window_closed = false });
    defer app.destroy();
    const split = mode == .switch_clients or mode == .secure_input;
    const instructions = mode == .keyboard or mode == .switch_apps;
    const rect = objc.CGRect{ .origin = .{ .x = 240, .y = 320 }, .size = .{ .width = 720, .height = if (split or instructions) 440 else 240 } };
    const window = objc.msg(objc.Object, objc.alloc("NSWindow"), "initWithContentRect:styleMask:backing:defer:", .{ rect, @as(usize, 3), @as(usize, 2), false });
    defer objc.release(window);
    objc.msg(void, window, "setReleasedWhenClosed:", .{false});
    defer objc.msg(void, window, "close", .{});
    objc.msg(void, window, "setTitle:", .{objc.nsString(switch (mode) {
        .basic => "Inkora test: select Inkora, type nihao, then Space",
        .click_and_continue => "Click test 1/2: select Inkora, type nihao, click first candidate",
        .switch_clients => "Switch 1/3: upper A, select Inkora, type nihao; do not commit",
        .secure_input => "Secure 1/3: upper text, select Inkora, type nihao; do not commit",
        .keyboard => "Keyboard 1/17: select Inkora, follow the instruction above the text area",
        .switch_apps => "Apps 1/3: select Inkora, type nihao; do not commit, then pause",
    })});
    const text = objc.msg(objc.Object, objc.alloc("NSTextView"), "initWithFrame:", .{if (instructions) objc.CGRect{ .origin = .{ .x = 10, .y = 10 }, .size = .{ .width = 700, .height = 280 } } else if (split) objc.CGRect{ .origin = .{ .x = 10, .y = 240 }, .size = .{ .width = 700, .height = 180 } } else objc.CGRect{ .size = rect.size }});
    defer objc.release(text);
    var other_text: ?objc.Object = null;
    defer if (other_text) |other| objc.release(other);
    var secure_field: ?objc.Object = null;
    defer if (secure_field) |field| objc.release(field);
    var instruction_label: ?objc.Object = null;
    if (split) {
        const root = objc.msg(objc.Object, objc.alloc("NSView"), "initWithFrame:", .{objc.CGRect{ .size = rect.size }});
        defer objc.release(root);
        objc.msg(void, window, "setContentView:", .{root});
        objc.msg(void, root, "addSubview:", .{text});
        objc.msg(void, text, "setAccessibilityLabel:", .{objc.nsString(if (mode == .secure_input) "Normal text (upper)" else "Client A (upper)")});
        if (mode == .switch_clients) {
            const other = objc.msg(objc.Object, objc.alloc("NSTextView"), "initWithFrame:", .{objc.CGRect{ .origin = .{ .x = 10, .y = 20 }, .size = .{ .width = 700, .height = 180 } }});
            other_text = other;
            objc.msg(void, root, "addSubview:", .{other});
            objc.msg(void, other, "setAccessibilityLabel:", .{objc.nsString("Client B (lower)")});
            const first_context = objc.msg(?objc.Object, text, "inputContext", .{}) orelse return error.InputContextUnavailable;
            const second_context = objc.msg(?objc.Object, other, "inputContext", .{}) orelse return error.InputContextUnavailable;
            if (first_context == second_context) return error.SharedInputContexts;
        } else {
            // AppKit owns activation/release of secure input for this native
            // field. The probe never changes system protection or source state.
            const field = objc.msg(objc.Object, objc.alloc("NSSecureTextField"), "initWithFrame:", .{objc.CGRect{ .origin = .{ .x = 10, .y = 140 }, .size = .{ .width = 700, .height = 28 } }});
            secure_field = field;
            objc.msg(void, field, "setAccessibilityLabel:", .{objc.nsString("Protected test field: type only nihao")});
            objc.msg(void, root, "addSubview:", .{field});
        }
        for ([_]struct { label: []const u8, y: f64 }{ .{ .label = if (mode == .secure_input) "Normal text (upper)" else "Client A (upper)", .y = 420 }, .{ .label = if (mode == .secure_input) "Protected test field: type only nihao (no credentials)" else "Client B (lower)", .y = if (mode == .secure_input) 180 else 200 } }) |item| {
            // labelWithString is autoreleased; root retains each label. The
            // window owns root, which retains both independently owned views.
            const label = objc.msg(objc.Object, objc.class("NSTextField"), "labelWithString:", .{objc.nsString(item.label)});
            objc.msg(void, label, "setFrame:", .{objc.CGRect{ .origin = .{ .x = 10, .y = item.y }, .size = .{ .width = 700, .height = 20 } }});
            objc.msg(void, root, "addSubview:", .{label});
        }
    } else if (instructions) {
        const root = objc.msg(objc.Object, objc.alloc("NSView"), "initWithFrame:", .{objc.CGRect{ .size = rect.size }});
        defer objc.release(root);
        objc.msg(void, window, "setContentView:", .{root});
        objc.msg(void, root, "addSubview:", .{text});
        const label = objc.msg(objc.Object, objc.class("NSTextField"), "wrappingLabelWithString:", .{objc.nsString(if (mode == .keyboard) Keyboard.steps[0].instruction else apps_instruction)});
        // The label is autoreleased and retained by root; Probe only borrows it.
        instruction_label = label;
        objc.msg(void, label, "setSelectable:", .{false});
        objc.msg(void, label, "setFrame:", .{objc.CGRect{ .origin = .{ .x = 10, .y = 310 }, .size = .{ .width = 700, .height = 120 } }});
        objc.msg(void, root, "addSubview:", .{label});
    } else objc.msg(void, window, "setContentView:", .{text});
    _ = objc.msg(bool, window, "makeFirstResponder:", .{text});
    objc.msg(void, app.nsapp, "finishLaunching", .{});
    objc.msg(void, window, "makeKeyAndOrderFront:", .{@as(?objc.Object, null)});
    objc.msg(void, app.nsapp, "activateIgnoringOtherApps:", .{true});
    var probe: Probe = .{ .app = app, .window = window, .text = text, .other_text = other_text, .secure_field = secure_field, .instruction_label = instruction_label, .mode = mode, .target = target, .deadline = nanoui.ui.clock.now() + @as(f64, @floatFromInt(timeout)) };
    if (mode == .switch_apps) probe.showAppStage(1, "select Inkora, type nihao; do not commit, then pause");
    try output(init.io, "Select Inkora manually. {s} No enable/select API or synthesized events are used.\n", .{switch (mode) {
        .basic => "Type nihao, then Space in the disposable Cocoa window.",
        .click_and_continue => "Type nihao, click its first candidate, then type zhongguo and Space without refocusing the client.",
        .switch_clients => "In upper A type nihao without committing; click lower B and type zhongguo then Space; return to A and type shijie then Space.",
        .secure_input => "In upper normal text type nihao without committing; click the protected field and type only nihao; return to the end of normal text and type shijie then Space. No credentials are involved.",
        .keyboard => "Follow the 17 instructions above the text area. Paging and highlight changes need visual operator confirmation; the probe checks text, marked state, panel visibility and selections.",
        .switch_apps => apps_instruction,
    }});
    objc.dispatchAfter(200_000_000, &probe, Probe.tick);
    try app.run();
    if (probe.failure) |err| {
        try output(init.io, "FAIL: {s}; stage={s}; app_stage={s}; keyboard_step={d}; marked={}; candidate_window={}. No client text recorded.\n", .{ @errorName(err), @tagName(probe.stage), @tagName(probe.app_stage), probe.keyboard_step + 1, probe.marked, probe.panel });
        return err;
    }
    if (!probe.finished) return error.ProbeInterrupted;
    if (mode == .switch_apps) return output(init.io, "PASS ({s}): Cocoa composition resolved on target activation; own inactive text stayed stable; external candidate visibility cycle observed; Cocoa Chinese input recovered. Target text requires operator confirmation. No keys or client text recorded.\n", .{target.name});
    try output(init.io, "PASS: {s}\n", .{switch (mode) {
        .basic => "real Cocoa/IMK composition, visible candidate window, and exact Rime commit.",
        .click_and_continue => "two real Cocoa/IMK compositions, visible candidates, exact commits, and sampled client/text focus retention. Selection-device use requires operator confirmation.",
        .switch_clients => "distinct Cocoa input contexts; focus-change commit to A; isolated B commit; return-to-A continuation; candidate panel moved between clients and returned. No client text recorded.",
        .secure_input => "native protected field enabled system secure input; no marked text/candidate window while protected; exact fixed ASCII test value; protection released and Chinese composition recovered. Sampled observations; no client text recorded.",
        .keyboard => "17 real-client keyboard text/selection checkpoints completed. Page/highlight changes require operator confirmation. No keys or client text recorded.",
        .switch_apps => unreachable,
    }});
}

fn output(io: std.Io, comptime format: []const u8, args: anytype) !void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print(format, args);
    try out.interface.flush();
}
