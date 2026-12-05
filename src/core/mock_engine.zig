//! Deterministic UI fixtures. These are explicitly simulated, never Rime results.
const std = @import("std");
const engine = @import("engine.zig");

const fixtures = [_]engine.Candidate{
    .{ .text = "你好", .comment = "问候" },
    .{ .text = "拟好", .comment = "准备妥当" },
    .{ .text = "你号", .comment = "示例" },
    .{ .text = "Hello", .comment = "English" },
    .{ .text = "你好 👋", .comment = "Emoji" },
    .{ .text = "持光", .comment = "Inkora" },
    .{ .text = "中文输入", .comment = "长候选" },
    .{ .text = "世界", .comment = "world" },
    .{ .text = "🙂", .comment = "微笑" },
    .{ .text = "Inkora", .comment = "Local first" },
};

pub const MockEngine = struct {
    allocator: std.mem.Allocator,
    active: bool = true,
    session: ?engine.SessionId = null,
    next_id: usize = 1,
    input: [128]u8 = undefined,
    length: usize = 0,
    page: usize = 0,
    highlighted: usize = 0,
    ascii: bool = false,
    pending_commit: ?[]u8 = null,

    pub fn initialize(allocator: std.mem.Allocator) MockEngine {
        return .{ .allocator = allocator };
    }

    pub fn deinitialize(self: *MockEngine) void {
        if (self.pending_commit) |commit| self.allocator.free(commit);
        self.pending_commit = null;
        self.session = null;
        self.active = false;
    }

    pub fn createSession(self: *MockEngine) engine.Error!engine.SessionId {
        if (!self.active) return error.NotInitialized;
        if (self.session != null) return error.SessionCreationFailed;
        const id: engine.SessionId = @fromBackingInt(self.next_id);
        self.next_id += 1;
        self.session = id;
        return id;
    }

    pub fn destroySession(self: *MockEngine, id: engine.SessionId) engine.Error!void {
        try self.check(id);
        try self.clearComposition(id);
        if (self.pending_commit) |commit| self.allocator.free(commit);
        self.pending_commit = null;
        self.session = null;
    }

    pub fn processKey(self: *MockEngine, id: engine.SessionId, key: engine.Key) engine.Error!bool {
        try self.check(id);
        if (self.ascii) return false;
        switch (key.code) {
            0xff1b => try self.clearComposition(id),
            0xff08 => if (self.length > 0) {
                self.length -= 1;
            },
            0x20, 0xff0d => {
                if (self.length == 0) return false;
                try self.selectCandidate(id, self.highlighted);
            },
            0xff55 => return self.changePage(id, .previous),
            0xff56 => return self.changePage(id, .next),
            0xff52 => self.highlighted = (self.highlighted + 4) % 5,
            0xff54 => self.highlighted = (self.highlighted + 1) % 5,
            'a'...'z', '\'' => {
                if (self.length == self.input.len) return false;
                self.input[self.length] = @intCast(key.code);
                self.length += 1;
                self.page = 0;
            },
            else => return false,
        }
        return true;
    }

    pub fn getContext(self: *MockEngine, id: engine.SessionId) engine.Error!engine.Context {
        try self.check(id);
        const input = if (std.mem.eql(u8, self.input[0..self.length], "nihao")) "ni hao" else self.input[0..self.length];
        const preedit = try self.allocator.dupe(u8, input);
        errdefer self.allocator.free(preedit);
        const count: usize = if (self.length > 0) 5 else 0;
        const candidates = try self.allocator.alloc(engine.Candidate, count);
        var copied: usize = 0;
        errdefer {
            for (candidates[0..copied]) |item| {
                self.allocator.free(item.text);
                self.allocator.free(item.comment);
            }
            self.allocator.free(candidates);
        }
        for (candidates, 0..) |*item, i| {
            const fixture = fixtures[self.page * 5 + i];
            const text = try self.allocator.dupe(u8, fixture.text);
            errdefer self.allocator.free(text);
            const comment = try self.allocator.dupe(u8, fixture.comment);
            item.* = .{ .text = text, .comment = comment };
            copied += 1;
        }
        return .{ .allocator = self.allocator, .preedit = preedit, .cursor = preedit.len, .selection_start = 0, .selection_end = preedit.len, .candidates = candidates, .page = self.page, .page_size = 5, .is_last_page = self.page == 1, .highlighted = self.highlighted };
    }

    pub fn getCandidates(self: *MockEngine, id: engine.SessionId) engine.Error!engine.Context {
        return self.getContext(id);
    }

    pub fn selectCandidate(self: *MockEngine, id: engine.SessionId, index: usize) engine.Error!void {
        try self.check(id);
        if (self.length == 0 or index >= 5) return error.CandidateOutOfRange;
        const commit = try self.allocator.dupe(u8, fixtures[self.page * 5 + index].text);
        if (self.pending_commit) |old| self.allocator.free(old);
        self.pending_commit = commit;
        try self.clearComposition(id);
    }

    pub fn changePage(self: *MockEngine, id: engine.SessionId, direction: engine.PageDirection) engine.Error!bool {
        try self.check(id);
        if (self.length == 0) return false;
        const next: usize = if (direction == .next) 1 else 0;
        if (next == self.page) return false;
        self.page = next;
        self.highlighted = 0;
        return true;
    }

    pub fn getCommit(self: *MockEngine, id: engine.SessionId) engine.Error!?[]u8 {
        try self.check(id);
        const commit = self.pending_commit;
        self.pending_commit = null;
        return commit;
    }

    pub fn commitComposition(self: *MockEngine, id: engine.SessionId) engine.Error!bool {
        try self.check(id);
        if (self.length == 0) return false;
        try self.selectCandidate(id, self.highlighted);
        return true;
    }

    pub fn clearComposition(self: *MockEngine, id: engine.SessionId) engine.Error!void {
        try self.check(id);
        self.length = 0;
        self.page = 0;
        self.highlighted = 0;
    }

    pub fn selectSchema(self: *MockEngine, id: engine.SessionId, schema: [:0]const u8) engine.Error!void {
        try self.check(id);
        if (!std.mem.eql(u8, schema, "mock_pinyin")) return error.SchemaUnavailable;
    }

    pub fn setOption(self: *MockEngine, id: engine.SessionId, option: [:0]const u8, value: bool) engine.Error!void {
        try self.check(id);
        if (!std.mem.eql(u8, option, "ascii_mode")) return error.UnsupportedApi;
        self.ascii = value;
    }

    pub fn getOption(self: *MockEngine, id: engine.SessionId, option: [:0]const u8) engine.Error!bool {
        try self.check(id);
        if (!std.mem.eql(u8, option, "ascii_mode")) return error.UnsupportedApi;
        return self.ascii;
    }

    fn check(self: *MockEngine, id: engine.SessionId) engine.Error!void {
        if (!self.active) return error.NotInitialized;
        if (self.session == null or self.session.? != id) return error.InvalidSession;
    }
};

comptime {
    engine.validate(MockEngine);
}
