//! Pure editor scheduling. No platform objects, disk access or engine lifetime.
const std = @import("std");
pub const Digest = [32]u8;
pub const Phase = enum(u8) { idle, waiting, saving, applying, applied, failed };

pub const State = struct {
    phase: Phase = .idle,
    observed: ?Digest = null,
    active: ?Digest = null,
    changed_at: i64 = 0,
    pub const debounce_ms = 450;

    pub fn observe(self: *State, digest: Digest, dirty: bool, now: i64) bool {
        if (self.observed) |old| if (std.mem.eql(u8, &old, &digest)) return false;
        self.observed = digest;
        self.changed_at = now;
        if (self.active == null) self.phase = if (dirty) .waiting else .idle;
        return true;
    }

    pub fn begin(self: *State, now: i64, manual: bool) bool {
        if (self.active != null or self.observed == null) return false;
        if (!manual and (self.phase != .waiting or now - self.changed_at < debounce_ms)) return false;
        self.active = self.observed;
        self.phase = .saving;
        return true;
    }

    pub fn finish(self: *State, success: bool) void {
        const active = self.active orelse return;
        self.active = null;
        self.phase = if (!std.mem.eql(u8, &active, &self.observed.?)) .waiting else if (success) .applied else .failed;
    }
};

pub fn fingerprint(allocator: std.mem.Allocator, config: @import("ime_config.zig").Config) !Digest {
    var normalized = config;
    normalized.version = @import("ime_config.zig").current_version;
    const bytes = try std.json.Stringify.valueAlloc(allocator, normalized, .{});
    defer allocator.free(bytes);
    return hash(bytes);
}

pub fn hash(bytes: []const u8) Digest {
    var digest: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return digest;
}

/// A startup acknowledgement contains no input, phrases or configuration text.
/// Its digest identifies the exact bytes loaded, not a later disk reread.
pub const Receipt = struct { digest: Digest, pid: i32, fallback: bool };

fn receiptPath(a: std.mem.Allocator, config: []const u8) ![]u8 {
    return std.fmt.allocPrint(a, "{s}.applied.json", .{config});
}

pub fn publish(a: std.mem.Allocator, io: std.Io, config: []const u8, receipt: Receipt) !void {
    const destination = try receiptPath(a, config);
    defer a.free(destination);
    const bytes = try std.json.Stringify.valueAlloc(a, receipt, .{});
    defer a.free(bytes);
    var random: [8]u8 = undefined;
    io.random(&random);
    const temporary = try std.fmt.allocPrint(a, "{s}.{s}.tmp", .{ destination, std.fmt.bytesToHex(random, .lower) });
    defer a.free(temporary);
    const file = try std.Io.Dir.cwd().createFile(io, temporary, .{ .exclusive = true, .permissions = .fromMode(0o600) });
    defer file.close(io);
    errdefer std.Io.Dir.cwd().deleteFile(io, temporary) catch {};
    try file.writePositionalAll(io, bytes, 0);
    try file.sync(io);
    try std.Io.Dir.cwd().rename(temporary, .cwd(), destination, io);
}

pub fn confirmed(a: std.mem.Allocator, io: std.Io, config: []const u8, digest: Digest, pid: i32) !bool {
    const path = try receiptPath(a, config);
    defer a.free(path);
    const bytes = try @import("ime_config.zig").Config.readBytes(a, io, path) orelse return false;
    defer a.free(bytes);
    var parsed = try std.json.parseFromSlice(Receipt, a, bytes, .{});
    defer parsed.deinit();
    return !parsed.value.fallback and parsed.value.pid == pid and std.mem.eql(u8, &parsed.value.digest, &digest);
}

test "auto apply coalesces edits, serializes workers and never confirms stale or failed generations" {
    const t = std.testing;
    var state: State = .{};
    const a = hash("a");
    const b = hash("b");
    const c = hash("c");
    try t.expect(state.observe(a, false, 0));
    try t.expect(!state.begin(1000, false));
    try t.expect(state.observe(b, true, 1001));
    try t.expect(!state.begin(1400, false));
    try t.expect(state.observe(c, true, 1401));
    try t.expect(!state.begin(1800, false));
    try t.expect(state.begin(1851, false));
    try t.expect(!state.begin(2000, true));
    try t.expect(state.observe(b, true, 2001));
    state.finish(true);
    try t.expectEqual(Phase.waiting, state.phase);
    try t.expect(state.begin(2451, false));
    state.finish(false);
    try t.expectEqual(Phase.failed, state.phase);
    try t.expect(!state.observe(b, false, 3000));
    try t.expect(!state.begin(4000, false)); // No infinite failure retry loop.
    try t.expect(state.begin(4000, true));
    state.finish(true);
    try t.expectEqual(Phase.applied, state.phase);
}

test "startup receipts reject a stale PID, changed configuration and fallback runtime" {
    const t = std.testing;
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(root);
    const config = try std.fs.path.join(t.allocator, &.{ root, "ime.json" });
    defer t.allocator.free(config);
    const digest = hash("config");
    try t.expect(!try confirmed(t.allocator, t.io, config, digest, 123));
    try publish(t.allocator, t.io, config, .{ .digest = digest, .pid = 123, .fallback = false });
    try t.expect(try confirmed(t.allocator, t.io, config, digest, 123));
    try t.expect(!try confirmed(t.allocator, t.io, config, digest, 124));
    try t.expect(!try confirmed(t.allocator, t.io, config, hash("other"), 123));
    try publish(t.allocator, t.io, config, .{ .digest = digest, .pid = 123, .fallback = true });
    try t.expect(!try confirmed(t.allocator, t.io, config, digest, 123));
}
