const std = @import("std");
const engine = @import("engine.zig");
const App = @import("app.zig").App;
pub const Error = engine.Error || error{ InvalidPinyin, UnhandledKey, InputSuppressed };

pub const Action = union(enum) {
    select: usize,
    page: engine.PageDirection,
    key: engine.Key,
    compose: []const u8,
    clear,
    commit,
};

/// The UI receives snapshots and actions through core, never engine internals.
pub const Driver = struct {
    ptr: *anyopaque,
    read: *const fn (*anyopaque) engine.Error!engine.Context,
    perform: *const fn (*anyopaque, Action) Error!void,
    commit: *const fn (*anyopaque) engine.Error!?[]u8,

    pub fn fromApp(comptime Backend: type, app: *App(Backend)) Driver {
        const Adapter = struct {
            fn client(ptr: *anyopaque) *App(Backend) {
                return @ptrCast(@alignCast(ptr));
            }
            fn read(ptr: *anyopaque) engine.Error!engine.Context {
                return client(ptr).context();
            }
            fn perform(ptr: *anyopaque, action: Action) Error!void {
                const target = client(ptr);
                switch (action) {
                    .select => |index| try target.selectCandidate(index),
                    .page => |direction| _ = try target.changePage(direction),
                    .key => |key| _ = try target.processKey(key),
                    .clear => try target.clear(),
                    .commit => _ = try target.commitComposition(),
                    .compose => |input| {
                        // Reject invalid input before clearing a live composition.
                        for (input) |ch| if (!(ch >= 'a' and ch <= 'z') and ch != '\'') return error.InvalidPinyin;
                        try target.clear();
                        try target.typePinyin(input);
                    },
                }
            }
            fn commit(ptr: *anyopaque) engine.Error!?[]u8 {
                return client(ptr).takeCommit();
            }
        };
        return .{ .ptr = app, .read = Adapter.read, .perform = Adapter.perform, .commit = Adapter.commit };
    }
};

pub const Model = struct {
    /// Must match the backend's commit allocator. Contexts carry their own allocator.
    allocator: std.mem.Allocator,
    driver: Driver,
    context: ?engine.Context = null,
    error_name: ?[]const u8 = null,
    commits: usize = 0,
    revision: usize = 0,
    /// A commit is borrowed only for this call and immediately released afterwards.
    on_commit: ?struct { ptr: *anyopaque, call: *const fn (*anyopaque, []const u8) void } = null,
    on_change: ?struct { ptr: *anyopaque, call: *const fn (*anyopaque) void } = null,

    pub fn init(allocator: std.mem.Allocator, driver: Driver) engine.Error!Model {
        var model: Model = .{ .allocator = allocator, .driver = driver };
        try model.refresh();
        return model;
    }

    pub fn deinit(self: *Model) void {
        if (self.context) |*ctx| ctx.deinit();
        self.* = undefined;
    }

    pub fn refresh(self: *Model) engine.Error!void {
        var next = try self.driver.read(self.driver.ptr);
        errdefer next.deinit();
        if (try self.driver.commit(self.driver.ptr)) |commit| {
            defer self.allocator.free(commit);
            self.commits += 1;
            if (self.on_commit) |sink| sink.call(sink.ptr, commit);
        }
        if (self.context) |*old| old.deinit();
        self.context = next;
        self.error_name = null;
        self.revision +%= 1;
    }

    pub fn perform(self: *Model, action: Action) void {
        self.driver.perform(self.driver.ptr, action) catch |err| {
            self.error_name = @errorName(err);
            if (self.on_change) |hook| hook.call(hook.ptr);
            return;
        };
        self.refresh() catch |err| {
            self.error_name = @errorName(err);
        };
        if (self.on_change) |hook| hook.call(hook.ptr);
    }

    pub fn visible(self: *const Model) bool {
        const ctx = self.context orelse return false;
        return ctx.preedit.len != 0 or ctx.candidates.len != 0;
    }
};
