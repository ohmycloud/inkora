const std = @import("std");
const inkora = @import("inkora");
const wire = @import("wire.zig");
const App = inkora.App(inkora.RimeEngine);
const allocator = std.heap.c_allocator;

const Status = enum(c_int) { ok, invalid_argument, invalid_handle, wrong_thread, already_open, workspace_busy, engine_error, out_of_memory };
const Client = struct { app: App, nine_key: bool = false };

/// One stable allocation owns its I/O backend, Rime runtime, guard and clients.
/// All entry points except buffer_free are confined to this runtime's thread.
const Runtime = struct {
    id: u64,
    thread: std.Thread.Id,
    io: std.Io.Threaded = .init_single_threaded,
    engine: inkora.RimeEngine = undefined,
    clients: std.AutoHashMapUnmanaged(u64, *Client) = .empty,
};

var current: ?*Runtime = null;
var sequence: u64 = 0;
var gate: std.atomic.Mutex = .unlocked;

fn nextId() !u64 {
    sequence = std.math.add(u64, sequence, 1) catch return error.IdExhausted;
    return sequence;
}

fn status(err: anyerror) c_int {
    return @backingInt(switch (err) {
        error.OutOfMemory => Status.out_of_memory,
        error.InvalidArgument, error.InvalidPath, error.InvalidFrame => .invalid_argument,
        error.InvalidHandle => .invalid_handle,
        error.WrongThread => .wrong_thread,
        error.AlreadyInitialized => .already_open,
        error.WorkspaceInUse => .workspace_busy,
        else => .engine_error,
    });
}

fn runtime(id: u64) !*Runtime {
    const value = current orelse return error.InvalidHandle;
    if (value.id != id) return error.InvalidHandle;
    if (value.thread != std.Thread.getCurrentId()) return error.WrongThread;
    return value;
}

fn path(bytes: ?[*]const u8, size: usize) ![:0]u8 {
    if (bytes == null or size == 0 or size > 4096) return error.InvalidPath;
    const text = bytes.?[0..size];
    if (!std.fs.path.isAbsolute(text) or !std.unicode.utf8ValidateSlice(text) or std.mem.indexOfScalar(u8, text, 0) != null) return error.InvalidPath;
    return allocator.dupeSentinel(u8, text, 0);
}

pub export fn inkora_mobile_open(shared_bytes: ?[*]const u8, shared_size: usize, user_bytes: ?[*]const u8, user_size: usize, prepare: c_int, out: ?*u64) c_int {
    if (!gate.tryLock()) return @backingInt(Status.wrong_thread);
    defer gate.unlock();
    const output = out orelse return @backingInt(Status.invalid_argument);
    output.* = 0;
    if (prepare != 0 and prepare != 1) return @backingInt(Status.invalid_argument);
    if (current != null) return @backingInt(Status.already_open);
    open(shared_bytes, shared_size, user_bytes, user_size, prepare == 1, output) catch |err| return status(err);
    return 0;
}

fn open(shared_bytes: ?[*]const u8, shared_size: usize, user_bytes: ?[*]const u8, user_size: usize, prepare: bool, output: *u64) !void {
    const shared = try path(shared_bytes, shared_size);
    defer allocator.free(shared);
    const user = try path(user_bytes, user_size);
    defer allocator.free(user);
    const value = try allocator.create(Runtime);
    errdefer allocator.destroy(value);
    value.* = .{ .id = try nextId(), .thread = std.Thread.getCurrentId() };
    errdefer value.io.deinit();
    // The embedded single-threaded I/O backend installs no process signal handlers.
    value.engine = try inkora.RimeEngine.initialize(allocator, .{ .io = value.io.io(), .shared_data_dir = shared, .user_data_dir = user });
    errdefer value.engine.deinitialize();
    if (prepare) try value.engine.deploy();
    // Validate only schema availability. Startup never types a diagnostic fixture.
    var validation = try App.init(&value.engine, "inkora_pinyin");
    validation.deinit();
    current = value;
    output.* = value.id;
}

pub export fn inkora_mobile_close(id: u64) c_int {
    if (!gate.tryLock()) return @backingInt(Status.wrong_thread);
    defer gate.unlock();
    const value = runtime(id) catch |err| return status(err);
    var clients = value.clients.valueIterator();
    while (clients.next()) |client| {
        client.*.app.clear() catch {};
        client.*.app.deinit();
        allocator.destroy(client.*);
    }
    value.clients.deinit(allocator);
    value.engine.deinitialize(); // Finalize before releasing the private guard.
    value.io.deinit();
    allocator.destroy(value);
    current = null;
    return 0;
}

pub export fn inkora_mobile_client_open(id: u64, out: ?*u64) c_int {
    if (!gate.tryLock()) return @backingInt(Status.wrong_thread);
    defer gate.unlock();
    const output = out orelse return @backingInt(Status.invalid_argument);
    output.* = 0;
    const value = runtime(id) catch |err| return status(err);
    openClient(value, output) catch |err| return status(err);
    return 0;
}

fn openClient(value: *Runtime, output: *u64) !void {
    const client = try allocator.create(Client);
    errdefer allocator.destroy(client);
    client.* = .{ .app = try App.init(&value.engine, "inkora_pinyin") };
    errdefer client.app.deinit();
    const id = try nextId();
    try value.clients.put(allocator, id, client);
    output.* = id;
}

pub export fn inkora_mobile_client_close(id: u64, client_id: u64) c_int {
    if (!gate.tryLock()) return @backingInt(Status.wrong_thread);
    defer gate.unlock();
    const value = runtime(id) catch |err| return status(err);
    const removed = value.clients.fetchRemove(client_id) orelse return @backingInt(Status.invalid_handle);
    defer allocator.destroy(removed.value);
    defer removed.value.app.deinit();
    removed.value.app.clear() catch |err| return status(err);
    return 0;
}

pub export fn inkora_mobile_apply(id: u64, client_id: u64, action: u32, input: i32, bytes: ?*?[*]u8, size: ?*usize) c_int {
    if (!gate.tryLock()) return @backingInt(Status.wrong_thread);
    defer gate.unlock();
    const output_bytes = bytes orelse return @backingInt(Status.invalid_argument);
    const output_size = size orelse return @backingInt(Status.invalid_argument);
    output_bytes.* = null;
    output_size.* = 0;
    const value = runtime(id) catch |err| return status(err);
    const client = value.clients.get(client_id) orelse return @backingInt(Status.invalid_handle);
    const frame = apply(client, action, input) catch |err| return status(err);
    output_bytes.* = frame.ptr;
    output_size.* = frame.len;
    return 0;
}

fn apply(client: *Client, action: u32, input: i32) ![]u8 {
    var handled = true;
    switch (action) {
        1 => {
            if (!validKey(input)) return error.InvalidArgument;
            handled = try client.app.processKey(.{ .code = input });
        },
        2 => {
            if (input < 0 or input >= wire.max_candidates) return error.InvalidArgument;
            try client.app.selectCandidate(@intCast(input));
        },
        3 => {
            if (input != -1 and input != 1) return error.InvalidArgument;
            _ = try client.app.changePage(if (input == -1) .previous else .next);
        },
        4 => {
            if (input != 0) return error.InvalidArgument;
            try client.app.clear();
        },
        5 => {
            if (input != 0 and input != 1) return error.InvalidArgument;
            try client.app.clear();
            try client.app.setAsciiMode(input == 1);
        },
        6 => if (input != 0) return error.InvalidArgument,
        7 => {
            // Core validates the destination before discarding any composition.
            const schema: [:0]const u8 = switch (input) {
                0 => "inkora_pinyin",
                1 => "inkora_t9",
                else => return error.InvalidArgument,
            };
            try client.app.selectSchema(schema);
            try client.app.setAsciiMode(false);
            client.nine_key = input == 1;
        },
        8 => {
            if (!client.nine_key or input < 0 or try client.app.isAsciiMode()) return error.InvalidArgument;
            const original = try client.app.backend.getInput(client.app.session);
            defer allocator.free(original);
            const replacement = try inkora.nine_key.refine(allocator, original, @intCast(input));
            defer allocator.free(replacement);
            try client.app.clear();
            for (replacement) |ch| if (!try client.app.processKey(.{ .code = ch })) return error.InvalidArgument;
        },
        else => return error.InvalidArgument,
    }
    var context = try client.app.context();
    defer context.deinit();
    const commit = try client.app.takeCommit();
    defer if (commit) |text| allocator.free(text);
    return wire.encode(allocator, &context, commit orelse "", handled, try client.app.isAsciiMode());
}

fn validKey(input: i32) bool {
    if (input >= 0x20 and input <= 0x7e) return true;
    return switch (input) {
        0xff08, 0xff0d, 0xff1b, 0xff51...0xff56 => true,
        else => false,
    };
}

pub export fn inkora_mobile_buffer_free(bytes: ?[*]u8, size: usize) void {
    if (bytes) |data| allocator.free(data[0..size]);
}

/// Read-only static public spelling data. Borrowed for the library lifetime;
/// valid concurrently and independent of any runtime or client handle.
pub export fn inkora_mobile_syllable_count() u32 {
    return inkora.nine_key.count;
}
pub export fn inkora_mobile_syllable(index: u32, text: ?*?[*]const u8, length: ?*usize) c_int {
    const out = text orelse return @backingInt(Status.invalid_argument);
    const size = length orelse return @backingInt(Status.invalid_argument);
    out.* = null;
    size.* = 0;
    const word = inkora.nine_key.syllable(index) orelse return @backingInt(Status.invalid_argument);
    out.* = word.ptr;
    size.* = word.len;
    return 0;
}
