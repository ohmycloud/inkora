const std = @import("std");

pub const State = enum { missing, stopped, duplicate_processes, endpoint_unavailable, configuration_incompatible, different_copy, compatibility_unknown, ready };
pub const Copy = struct {
    path: []const u8,
    build: ?[]const u8 = null,
    settings_build: ?[]const u8 = null,
    configuration_version: ?u32 = null,
    executable_sha256: ?[]const u8 = null,
};
pub const Process = struct { pid: i32, path: []const u8 };
/// Borrows strings/storage from the collector. Describes disk metadata, never
/// claims a replaced executable's bytes are those loaded in an existing PID.
pub const Report = struct {
    format: u32 = 1,
    copies: []const Copy,
    processes: []const Process,
    endpoint_present: bool,
    configuration_version: ?u32,
    profile: ?[]const u8,
    state: State,
};

pub fn classify(copies: []const Copy, processes: []const Process, endpoint: bool, version: ?u32) State {
    if (copies.len == 0) return .missing;
    if (processes.len == 0) return .stopped;
    if (processes.len > 1) return .duplicate_processes;
    if (!endpoint) return .endpoint_unavailable;
    var running: ?Copy = null;
    for (copies) |copy| if (std.mem.eql(u8, copy.path, processes[0].path)) {
        running = copy;
        break;
    };
    const active = running orelse return .different_copy;
    if (version) |required| if (active.configuration_version) |supported| {
        if (required > supported) return .configuration_incompatible;
    };
    for (copies) |copy| if (copy.executable_sha256) |hash| {
        if (active.executable_sha256) |current| if (!std.mem.eql(u8, hash, current)) return .different_copy;
    };
    if (version != null and active.configuration_version == null) return .compatibility_unknown;
    return .ready;
}

test "health distinguishes copy mismatch, unsupported config, endpoint and duplicate processes" {
    const t = std.testing;
    const copies = [_]Copy{
        .{ .path = "/installed", .configuration_version = 4, .executable_sha256 = "old" },
        .{ .path = "/Applications", .configuration_version = 5, .executable_sha256 = "new" },
    };
    const running = [_]Process{.{ .pid = 123, .path = "/installed" }};
    try t.expectEqual(State.missing, classify(&.{}, &.{}, false, null));
    try t.expectEqual(State.stopped, classify(&copies, &.{}, false, 4));
    try t.expectEqual(State.endpoint_unavailable, classify(&copies, &running, false, 4));
    try t.expectEqual(State.configuration_incompatible, classify(&copies, &running, true, 5));
    try t.expectEqual(State.different_copy, classify(&copies, &running, true, 4));
    try t.expectEqual(State.ready, classify(copies[0..1], &running, true, 4));
    try t.expectEqual(State.compatibility_unknown, classify(&.{.{ .path = "/installed" }}, &running, true, 4));
    try t.expectEqual(State.duplicate_processes, classify(&copies, &.{ running[0], running[0] }, true, 4));
}
