const engine = @import("engine.zig");

/// One application client owns one session. Backend/runtime outlives this value.
/// The UI/platform adapter exchanges keys and owned snapshots only through core.
pub fn App(comptime Backend: type) type {
    comptime engine.validate(Backend);
    return struct {
        backend: *Backend,
        session: engine.SessionId,
        active: bool = true,

        const Self = @This();

        pub fn init(backend: *Backend, schema: [:0]const u8) engine.Error!Self {
            const session = try backend.createSession();
            errdefer backend.destroySession(session) catch {};
            try backend.selectSchema(session, schema);
            return .{ .backend = backend, .session = session };
        }

        pub fn deinit(self: *Self) void {
            if (!self.active) return;
            self.backend.destroySession(self.session) catch {};
            self.active = false;
        }

        pub fn processKey(self: *Self, key: engine.Key) engine.Error!bool {
            try self.ensureActive();
            // Allow Shift/Caps for alternate layouts. Leave shortcuts and
            // release events to the backend; empty/ASCII input keeps its symbols.
            if ((key.code == '=' or key.code == '-') and key.modifiers & ~@as(c_int, 3) == 0 and
                !try self.backend.getOption(self.session, "ascii_mode"))
            {
                // This owned snapshot is needed only for the two paging keys.
                var snapshot = try self.backend.getContext(self.session);
                defer snapshot.deinit();
                if (snapshot.candidates.len != 0) {
                    // Route through the ordinary key pipeline so Rime observes
                    // a non-modifier key and disarms a pending Shift tap toggle.
                    _ = try self.backend.processKey(self.session, if (key.code == '=') engine.Key.page_down else engine.Key.page_up);
                    return true; // Consume boundary presses without inserting text.
                }
            }
            return self.backend.processKey(self.session, key);
        }

        /// CLI convenience only. Each character still goes through processKey.
        pub fn typePinyin(self: *Self, text: []const u8) (engine.Error || error{ InvalidPinyin, UnhandledKey })!void {
            // Validate the entire line before mutating composition.
            for (text) |byte| if (!(byte >= 'a' and byte <= 'z') and byte != '\'') return error.InvalidPinyin;
            for (text) |byte| if (!try self.processKey(.{ .code = byte })) return error.UnhandledKey;
        }

        pub fn context(self: *Self) engine.Error!engine.Context {
            try self.ensureActive();
            return self.backend.getContext(self.session);
        }

        pub fn selectCandidate(self: *Self, index: usize) engine.Error!void {
            try self.ensureActive();
            try self.backend.selectCandidate(self.session, index);
        }

        pub fn changePage(self: *Self, direction: engine.PageDirection) engine.Error!bool {
            try self.ensureActive();
            return self.backend.changePage(self.session, direction);
        }

        pub fn takeCommit(self: *Self) engine.Error!?[]u8 {
            try self.ensureActive();
            return self.backend.getCommit(self.session);
        }

        pub fn commitComposition(self: *Self) engine.Error!bool {
            try self.ensureActive();
            return self.backend.commitComposition(self.session);
        }

        pub fn clear(self: *Self) engine.Error!void {
            try self.ensureActive();
            try self.backend.clearComposition(self.session);
        }

        pub fn setAsciiMode(self: *Self, enabled: bool) engine.Error!void {
            try self.setOption("ascii_mode", enabled);
        }

        pub fn isAsciiMode(self: *Self) engine.Error!bool {
            try self.ensureActive();
            return self.backend.getOption(self.session, "ascii_mode");
        }

        pub fn configure(self: *Self, defaults: @import("ime_config.zig").SessionDefaults) engine.Error!void {
            try self.setOption("traditionalization", defaults.traditional);
            try self.setOption("emoji", defaults.emoji);
            try self.setAsciiMode(defaults.ascii);
        }

        pub fn setOption(self: *Self, name: [:0]const u8, enabled: bool) engine.Error!void {
            try self.ensureActive();
            try self.backend.setOption(self.session, name, enabled);
        }

        pub fn selectSchema(self: *Self, schema: [:0]const u8) engine.Error!void {
            try self.ensureActive();
            try self.backend.selectSchema(self.session, schema);
        }

        fn ensureActive(self: *Self) engine.Error!void {
            if (!self.active) return error.InvalidSession;
        }
    };
}

test "equals and minus page Chinese candidates without swallowing symbols or shortcuts" {
    const testing = @import("std").testing;
    const MockEngine = @import("mock_engine.zig").MockEngine;
    var backend = MockEngine.initialize(testing.allocator);
    defer backend.deinitialize();
    var client = try App(MockEngine).init(&backend, "mock_pinyin");
    defer client.deinit();
    for ("=+-") |symbol| try testing.expect(!try client.processKey(.{ .code = symbol }));
    try client.typePinyin("nihao");
    try testing.expect(try client.processKey(.{ .code = '-' }));
    try testing.expectEqual(@as(usize, 0), backend.page);
    try testing.expect(try client.processKey(.{ .code = '=' }));
    try testing.expectEqual(@as(usize, 1), backend.page);
    try testing.expect(try client.processKey(.{ .code = '=' }));
    try testing.expectEqual(@as(usize, 1), backend.page);
    for ([_]c_int{ 4, 8, 1 << 26, 1 << 30 }) |modifiers| {
        try testing.expect(!try client.processKey(.{ .code = '-', .modifiers = modifiers }));
        try testing.expectEqual(@as(usize, 1), backend.page);
    }
    try testing.expect(!try client.processKey(.{ .code = '+', .modifiers = 1 }));
    try testing.expectEqual(@as(usize, 1), backend.page);
    try client.setAsciiMode(true);
    try testing.expect(!try client.processKey(.{ .code = '=' }));
    try testing.expect(!try client.processKey(.{ .code = '-' }));
    try testing.expectEqual(@as(usize, 1), backend.page);
    try client.setAsciiMode(false);
    try testing.expect(try client.processKey(.{ .code = '-' }));
    try testing.expectEqual(@as(usize, 0), backend.page);
    try testing.expectEqualStrings("nihao", backend.input[0..backend.length]);
    try testing.expect((try client.takeCommit()) == null);
}
