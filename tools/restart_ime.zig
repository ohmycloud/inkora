//! Restart a known installed service location. Never install, register or select.
const std = @import("std");
const objc = @import("nanoui").objc;
const imk = @import("inkora_imk");
const inkora = @import("inkora");
const Stamp = std.Io.Clock.Timestamp;

const Running = struct { pid: i32, app: objc.Object, target: bool };
const Snapshot = struct {
    items: [32]Running = undefined,
    len: usize = 0,

    fn slice(self: *const Snapshot) []const Running {
        return self.items[0..self.len];
    }
    fn contains(self: *const Snapshot, pid: i32) bool {
        for (self.slice()) |item| if (item.pid == pid) return true;
        return false;
    }
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var dry_run = false;
    var requested_bundle: ?[]const u8 = null;
    var timeout: u16 = 60;
    var update_source: ?[]const u8 = null;
    var confirm_update = false;
    var apply_config: ?[]const u8 = null;
    var expected_digest: ?inkora.preferences_apply.Digest = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--bundle")) {
            i += 1;
            if (i == args.len or requested_bundle != null or !std.fs.path.isAbsolute(args[i])) return error.InvalidArguments;
            requested_bundle = args[i];
        } else if (std.mem.eql(u8, args[i], "--update-from")) {
            i += 1;
            if (i == args.len or update_source != null) return error.InvalidArguments;
            update_source = args[i];
        } else if (std.mem.eql(u8, args[i], "--apply-config")) {
            i += 1;
            if (i == args.len or apply_config != null) return error.InvalidArguments;
            apply_config = args[i];
        } else if (std.mem.eql(u8, args[i], "--expect-digest")) {
            i += 1;
            if (i == args.len or expected_digest != null) return error.InvalidArguments;
            var digest: inkora.preferences_apply.Digest = undefined;
            const decoded = std.fmt.hexToBytes(&digest, args[i]) catch return error.InvalidArguments;
            if (decoded.len != digest.len) return error.InvalidArguments;
            expected_digest = digest;
        } else if (std.mem.eql(u8, args[i], "--confirm-update")) confirm_update = true else if (std.mem.eql(u8, args[i], "--dry-run")) dry_run = true else if (std.mem.eql(u8, args[i], "--timeout")) {
            i += 1;
            if (i == args.len) return error.InvalidArguments;
            timeout = std.fmt.parseInt(u16, args[i], 10) catch return error.InvalidArguments;
            if (timeout == 0 or timeout > 300) return error.InvalidArguments;
        } else if (std.mem.eql(u8, args[i], "--help")) {
            return output(init.io, "Inkora installed-service restart\n--bundle PATH: explicitly choose Inkora.app in a standard Input Methods or Applications directory.\nDefault: follow the single running installed copy, otherwise use ~/Library/Input Methods/Inkora.app.\n--dry-run: validate and report only; never quits or launches.\n--timeout SECONDS: bounded restart wait (1..300, default 60).\nKnown installed copies sharing the production bundle ID quit normally; development paths are refused.\n--update-from PATH --confirm-update: validate/stage a signed package, preserve the previous bundle and restart under the maintenance lock.\n--update-from PATH --dry-run: validate compatibility and preview only.\nNo registration, input-source selection, configuration writes or forced termination.\n");
        } else return error.InvalidArguments;
    }
    if (confirm_update and (dry_run or update_source == null)) return error.InvalidArguments;
    if (update_source != null and !dry_run and !confirm_update) return error.UpdateRequiresExplicitOptIn;
    if ((apply_config == null) != (expected_digest == null) or (apply_config != null and (dry_run or update_source != null))) return error.InvalidArguments;
    const pool = objc.Pool.push();
    defer pool.pop();
    const allocator = init.arena.allocator();
    if (update_source) |source| if (!std.fs.path.isAbsolute(source)) {
        const current = try std.Io.Dir.cwd().realPathFileAlloc(init.io, ".", allocator);
        update_source = try std.fs.path.join(allocator, &.{ current, source });
    };
    const home_dir = init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing;
    if (apply_config) |path| {
        const normal = try std.fs.path.join(allocator, &.{ home_dir, "Library", "Application Support", "Inkora", "ime.json" });
        if (!std.mem.eql(u8, path, normal)) return error.ApplyRequiresProductionConfiguration;
        try checkDigest(init, path, expected_digest.?);
    }
    const locations = [_][]const u8{
        try std.fs.path.join(allocator, &.{ home_dir, "Library", "Input Methods", "Inkora.app" }),
        "/Library/Input Methods/Inkora.app",
        "/Applications/Inkora.app",
        try std.fs.path.join(allocator, &.{ home_dir, "Applications", "Inkora.app" }),
    };
    const bundle_path = requested_bundle orelse if (update_source != null) locations[0] else try defaultBundle(locations[0]);
    var allowed = false;
    for (locations) |location| if (std.mem.eql(u8, location, bundle_path)) {
        allowed = true;
        break;
    };
    if (!allowed) return error.BundleOutsideKnownInstallLocations;
    const executable = try validate(init, bundle_path);
    if (update_source) |source| {
        const incoming_exe = try validate(init, source);
        if (std.mem.eql(u8, incoming_exe, executable)) return error.UpdateSourceIsDestination;
        try checkConfiguration(init, source);
    }
    var installed: std.ArrayList([]const u8) = .empty;
    for (locations) |location| {
        std.Io.Dir.cwd().access(init.io, location, .{}) catch |err| {
            if (err == error.FileNotFound) continue;
            return err;
        };
        try installed.append(allocator, if (std.mem.eql(u8, location, bundle_path)) executable else try validate(init, location));
    }
    const before = try snapshot(init, executable, installed.items);
    const occupied = try endpointPresent();
    if (before.len == 0 and occupied) return error.EndpointOwnedByUnidentifiedProcess;
    var buffer: [2048]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try out.interface.print("Target bundle: {s}\nPrevious PID(s):", .{bundle_path});
    for (before.slice()) |item| try out.interface.print(" {d}", .{item.pid});
    if (before.len == 0) try out.interface.writeAll(" none");
    try out.interface.writeByte('\n');
    try out.interface.flush();
    if (dry_run) {
        try out.interface.print("DRY RUN: endpoint {s}; normal quit, {s}, then background launch and readiness checks. No changes made.\n", .{ if (occupied) "present" else "absent", if (update_source != null) "stage verified update and preserve the full previous package" else "keep the installed package" });
        return out.interface.flush();
    }
    const lock_root = try std.fs.path.join(allocator, &.{ home_dir, "Library", "Application Support", "Inkora" });
    try std.Io.Dir.cwd().createDirPath(init.io, lock_root);
    var dir = try std.Io.Dir.cwd().openDir(init.io, lock_root, .{ .follow_symlinks = false });
    defer dir.close(init.io);
    const lock = dir.openFile(init.io, ".restart.lock", .{ .mode = .read_write, .follow_symlinks = false, .allow_directory = false, .lock = .exclusive, .lock_nonblocking = true }) catch |err| switch (err) {
        error.FileNotFound => try dir.createFile(init.io, ".restart.lock", .{ .exclusive = true, .lock = .exclusive, .lock_nonblocking = true, .permissions = .fromMode(0o600) }),
        else => return err,
    };
    defer lock.close(init.io);
    if ((try lock.stat(init.io)).kind != .file) return error.InvalidRestartLock;
    if (apply_config) |path| try checkDigest(init, path, expected_digest.?);
    // Revalidate after acquiring the maintenance lock, before any quit request.
    const original = try snapshot(init, executable, installed.items);
    if (original.len == 0 and try endpointPresent()) return error.EndpointOwnedByUnidentifiedProcess;
    var incoming_path: ?[]const u8 = null;
    var backup_path: ?[]const u8 = null;
    if (update_source) |source| {
        var random: [16]u8 = undefined;
        init.io.random(&random);
        const id = std.fmt.bytesToHex(random, .lower);
        const update_root = try std.fs.path.join(allocator, &.{ lock_root, "updates", &id });
        const updates = try std.fs.path.join(allocator, &.{ lock_root, "updates" });
        try std.Io.Dir.cwd().createDirPath(init.io, updates);
        var updates_dir = try std.Io.Dir.cwd().openDir(init.io, updates, .{ .follow_symlinks = false });
        defer updates_dir.close(init.io);
        try updates_dir.createDir(init.io, &id, .fromMode(0o700));
        incoming_path = try std.fs.path.join(allocator, &.{ update_root, "incoming.app" });
        backup_path = try std.fs.path.join(allocator, &.{ update_root, "previous.app" });
        try command(init, &.{ "/usr/bin/ditto", source, incoming_path.? });
        _ = try validate(init, incoming_path.?);
        try checkConfiguration(init, incoming_path.?);
        try out.interface.print("Verified incoming package; previous package will be retained at {s}\n", .{backup_path.?});
        try out.interface.flush();
    }
    const start: Stamp = .now(init.io, .awake);
    for (original.slice()) |item| {
        if (!objc.msg(bool, item.app, "terminate", .{})) return error.GracefulQuitRefused;
    }
    var launched = false;
    var ready_pid: ?i32 = null;
    var ready_since: Stamp = start;
    var published = false;
    while (elapsed(start, init.io) < @as(i96, timeout) * std.time.ns_per_s) {
        pump();
        const current = try snapshot(init, executable, installed.items);
        var original_alive = false;
        for (current.slice()) |item| if (original.contains(item.pid)) {
            original_alive = true;
            break;
        };
        if (original_alive) continue;
        const present = try endpointPresent();
        if (incoming_path != null and !published) {
            if (current.len == 0 and !present) {
                try inkora.bundle_update.publish(init.io, .cwd(), bundle_path, incoming_path.?, backup_path.?);
                published = true;
                try out.interface.print("Updated package; complete previous bundle retained: {s}\n", .{backup_path.?});
                try out.interface.flush();
            } else {
                // A system relaunch must exit normally before changing its files.
                for (current.slice()) |item| if (!objc.msg(bool, item.app, "terminate", .{})) return error.GracefulQuitRefused;
            }
            continue;
        }
        // macOS may relaunch the installed service itself. Reuse that new PID.
        if (current.len == 1 and !current.items[0].target) return error.OtherInstalledCopyRelaunched;
        if (current.len == 1 and current.items[0].target and present) {
            const pid = current.items[0].pid;
            if (ready_pid == pid) {
                if (elapsed(ready_since, init.io) >= 500 * std.time.ns_per_ms) {
                    if (apply_config) |path| {
                        try checkDigest(init, path, expected_digest.?);
                        if (!try inkora.preferences_apply.confirmed(allocator, init.io, path, expected_digest.?, pid)) return error.ConfigurationNotApplied;
                    }
                    try out.interface.print("Restarted PID: {d}\nREADY: installed Inkora process and {s} remained present. No input source or preferences changed.\n", .{ pid, imk.production_server.endpoint });
                    return out.interface.flush();
                }
            } else {
                ready_pid = pid;
                ready_since = .now(init.io, .awake);
            }
        } else {
            ready_pid = null;
            // Allow the old port to disappear after native process tracking
            // reports termination; never launch against an occupied endpoint.
            if (current.len == 0 and !present and !launched) {
                try command(init, &.{ "/usr/bin/open", "-g", bundle_path });
                launched = true;
            }
        }
    }
    return error.RestartTimedOut;
}

fn validate(init: std.process.Init, path: []const u8) ![]const u8 {
    var dir = try std.Io.Dir.cwd().openDir(init.io, path, .{ .follow_symlinks = false });
    defer dir.close(init.io);
    const bundle = objc.msg(?objc.Object, objc.class("NSBundle"), "bundleWithPath:", .{objc.nsString(path)}) orelse return error.InvalidInstalledBundle;
    const identifier = objc.fromNSString(objc.msg(?objc.Object, bundle, "bundleIdentifier", .{}));
    const name = objc.fromNSString(objc.msg(?objc.Object, bundle, "objectForInfoDictionaryKey:", .{objc.nsString("CFBundleExecutable")}));
    const connection = objc.fromNSString(objc.msg(?objc.Object, bundle, "objectForInfoDictionaryKey:", .{objc.nsString("InputMethodConnectionName")}));
    if (!std.mem.eql(u8, identifier, imk.bundle_id) or !std.mem.eql(u8, name, "Inkora") or !std.mem.eql(u8, connection, imk.connection_name)) return error.InvalidInstalledBundle;
    const exe = try std.fs.path.join(init.arena.allocator(), &.{ path, "Contents", "MacOS", "Inkora" });
    const manager = objc.msg(objc.Object, objc.class("NSFileManager"), "defaultManager", .{});
    if (!objc.msg(bool, manager, "isExecutableFileAtPath:", .{objc.nsString(exe)})) return error.InvalidInstalledBundle;
    try command(init, &.{ "/usr/bin/codesign", "--verify", "--deep", "--strict", path });
    return std.Io.Dir.cwd().realPathFileAlloc(init.io, exe, init.arena.allocator());
}

fn checkConfiguration(init: std.process.Init, source: []const u8) !void {
    const bundle = objc.msg(?objc.Object, objc.class("NSBundle"), "bundleWithPath:", .{objc.nsString(source)}) orelse return error.InvalidInstalledBundle;
    const text = objc.fromNSString(objc.msg(?objc.Object, bundle, "objectForInfoDictionaryKey:", .{objc.nsString("InkoraConfigurationVersion")}));
    const supported = std.fmt.parseInt(u32, text, 10) catch return error.ConfigurationCompatibilityUnknown;
    const path = try std.fs.path.join(init.arena.allocator(), &.{ init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing, "Library/Application Support/Inkora/ime.json" });
    const bytes = try inkora.ime_config.Config.readBytes(init.arena.allocator(), init.io, path) orelse return;
    const parsed = try std.json.parseFromSlice(std.json.Value, init.arena.allocator(), bytes, .{});
    if (parsed.value != .object) return error.InvalidConfigurationFile;
    if (parsed.value.object.get("version")) |version| {
        if (version != .integer or version.integer < 1 or version.integer > supported) return error.ConfigurationIncompatibleWithUpdate;
    }
}

/// Objects are borrowed from the caller's autorelease pool; no native ownership
/// crosses that pool. Validate every matching app before requesting any quit.
fn snapshot(init: std.process.Init, executable: []const u8, installed: []const []const u8) !Snapshot {
    const apps = objc.msg(objc.Object, objc.class("NSRunningApplication"), "runningApplicationsWithBundleIdentifier:", .{objc.nsString(imk.bundle_id)});
    const count = objc.msg(usize, apps, "count", .{});
    if (count > 32) return error.TooManyInkoraProcesses;
    var result: Snapshot = .{};
    for (0..count) |index| {
        const app = objc.msg(objc.Object, apps, "objectAtIndex:", .{index});
        if (objc.msg(bool, app, "isTerminated", .{})) continue;
        const url = objc.msg(?objc.Object, app, "executableURL", .{}) orelse return error.CannotIdentifyRunningInkora;
        const path = objc.fromNSString(objc.msg(?objc.Object, url, "path", .{}));
        const resolved = try std.Io.Dir.cwd().realPathFileAlloc(init.io, path, init.gpa);
        defer init.gpa.free(resolved);
        var known = false;
        for (installed) |candidate| if (std.mem.eql(u8, resolved, candidate)) {
            known = true;
            break;
        };
        if (!known) return error.DifferentInkoraCopyRunning;
        const pid = objc.msg(i32, app, "processIdentifier", .{});
        if (pid <= 0) return error.CannotIdentifyRunningInkora;
        result.items[result.len] = .{ .pid = pid, .app = app, .target = std.mem.eql(u8, resolved, executable) };
        result.len += 1;
    }
    return result;
}

/// Borrowed NSString bytes remain valid in main's autorelease pool. Validation
/// against the fixed location list occurs before any process can be stopped.
fn defaultBundle(fallback: []const u8) ![]const u8 {
    const apps = objc.msg(objc.Object, objc.class("NSRunningApplication"), "runningApplicationsWithBundleIdentifier:", .{objc.nsString(imk.bundle_id)});
    const count = objc.msg(usize, apps, "count", .{});
    if (count == 0) return fallback;
    if (count != 1) return error.ExplicitBundleRequired;
    const app = objc.msg(objc.Object, apps, "objectAtIndex:", .{@as(usize, 0)});
    const url = objc.msg(?objc.Object, app, "bundleURL", .{}) orelse return error.CannotIdentifyRunningInkora;
    return objc.fromNSString(objc.msg(?objc.Object, url, "path", .{}));
}

fn endpointPresent() !bool {
    imk.requireEndpointAvailable(imk.production_server) catch |err| switch (err) {
        error.ServerEndpointOccupied => return true,
        else => return err,
    };
    return false;
}

fn elapsed(start: Stamp, io: std.Io) i96 {
    return start.durationTo(.now(io, .awake)).raw.toNanoseconds();
}

fn pump() void {
    const loop = objc.msg(objc.Object, objc.class("NSRunLoop"), "currentRunLoop", .{});
    const until = objc.msg(objc.Object, objc.class("NSDate"), "dateWithTimeIntervalSinceNow:", .{@as(f64, 0.05)});
    objc.msg(void, loop, "runUntilDate:", .{until});
}

fn command(init: std.process.Init, argv: []const []const u8) !void {
    const result = try std.process.run(init.gpa, init.io, .{ .argv = argv, .stdout_limit = .limited(4096), .stderr_limit = .limited(8192), .timeout = (std.Io.Timeout{ .duration = .{ .clock = .awake, .raw = .fromSeconds(10) } }).toDeadline(init.io) });
    defer init.gpa.free(result.stdout);
    defer init.gpa.free(result.stderr);
    if (!result.term.success()) return error.NativeCommandFailed;
}

fn checkDigest(init: std.process.Init, path: []const u8, expected: inkora.preferences_apply.Digest) !void {
    const bytes = try inkora.ime_config.Config.readBytes(init.gpa, init.io, path) orelse return error.ConfigurationUnavailable;
    defer init.gpa.free(bytes);
    const digest = inkora.preferences_apply.hash(bytes);
    if (!std.mem.eql(u8, &digest, &expected)) return error.ConfigurationChanged;
}

fn output(io: std.Io, text: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.writeAll(text);
    try out.interface.flush();
}
