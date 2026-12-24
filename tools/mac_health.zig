//! Read-only native collection. All returned strings belong to Owned.arena.
const std = @import("std");
const objc = @import("nanoui").objc;
const inkora = @import("inkora");
const imk = @import("inkora_imk");
const health = inkora.health;
pub const Owned = struct {
    arena: std.heap.ArenaAllocator,
    report: health.Report,
    pub fn deinit(self: *Owned) void {
        self.arena.deinit();
    }
};

pub fn collect(init: std.process.Init, config: []const u8) !Owned {
    var arena = std.heap.ArenaAllocator.init(init.gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const pool = objc.Pool.push();
    defer pool.pop();
    const home_dir = init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing;
    const locations = [_][]const u8{
        try std.fs.path.join(a, &.{ home_dir, "Library/Input Methods/Inkora.app" }),
        "/Library/Input Methods/Inkora.app",
        "/Applications/Inkora.app",
        try std.fs.path.join(a, &.{ home_dir, "Applications/Inkora.app" }),
    };
    var copies: std.ArrayList(health.Copy) = .empty;
    for (locations) |path| {
        std.Io.Dir.cwd().access(init.io, path, .{}) catch continue;
        const bundle = objc.msg(?objc.Object, objc.class("NSBundle"), "bundleWithPath:", .{objc.nsString(path)}) orelse continue;
        if (!std.mem.eql(u8, field(bundle, "CFBundleIdentifier"), imk.bundle_id)) continue;
        const settings_path = try std.fs.path.join(a, &.{ path, "Contents/Applications/Inkora Settings.app" });
        const settings = objc.msg(?objc.Object, objc.class("NSBundle"), "bundleWithPath:", .{objc.nsString(settings_path)});
        const exe = try std.fs.path.join(a, &.{ path, "Contents/MacOS/Inkora" });
        const bytes = try inkora.dictionaries.regularBytes(a, init.io, .cwd(), exe, 128 * 1024 * 1024);
        defer a.free(bytes);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        try copies.append(a, .{
            .path = try a.dupe(u8, path),
            .build = try a.dupe(u8, field(bundle, "CFBundleVersion")),
            .settings_build = if (settings) |value| try a.dupe(u8, field(value, "CFBundleVersion")) else null,
            .configuration_version = std.fmt.parseInt(u32, field(bundle, "InkoraConfigurationVersion"), 10) catch null,
            .executable_sha256 = try a.dupe(u8, &std.fmt.bytesToHex(digest, .lower)),
        });
    }
    var processes: std.ArrayList(health.Process) = .empty;
    const apps = objc.msg(objc.Object, objc.class("NSRunningApplication"), "runningApplicationsWithBundleIdentifier:", .{objc.nsString(imk.bundle_id)});
    const count = objc.msg(usize, apps, "count", .{});
    if (count > 32) return error.TooManyInkoraProcesses;
    for (0..count) |i| {
        const app = objc.msg(objc.Object, apps, "objectAtIndex:", .{i});
        if (objc.msg(bool, app, "isTerminated", .{})) continue;
        const url = objc.msg(?objc.Object, app, "bundleURL", .{}) orelse continue;
        const path = objc.fromNSString(objc.msg(?objc.Object, url, "path", .{}));
        try processes.append(a, .{ .pid = objc.msg(i32, app, "processIdentifier", .{}), .path = try a.dupe(u8, path) });
    }
    var version: ?u32 = null;
    var profile: ?[]const u8 = null;
    // Read only bounded configuration metadata; never print the JSON or phrases.
    if (try inkora.ime_config.Config.readBytes(a, init.io, config)) |bytes| {
        const parsed: ?std.json.Parsed(std.json.Value) = std.json.parseFromSlice(std.json.Value, a, bytes, .{}) catch return error.InvalidConfigurationFile;
        if (parsed) |value| if (value.value == .object) {
            if (value.value.object.get("version")) |v| if (v == .integer and v.integer >= 0 and v.integer <= std.math.maxInt(u32)) {
                version = @intCast(v.integer);
            };
            if (value.value.object.get("profile")) |p| if (p == .string) {
                if (std.mem.eql(u8, p.string, "ice") or std.mem.eql(u8, p.string, "bootstrap")) profile = p.string;
            };
        };
    }
    if (version == null or version.? <= (inkora.ime_config.Config{}).version) {
        if (try inkora.ime_config.Config.readBytes(a, init.io, config)) |bytes| {
            var validated = inkora.ime_config.Config.parse(a, bytes) catch return error.InvalidConfigurationFile;
            validated.deinit();
        }
    }
    const endpoint = blk: {
        imk.requireEndpointAvailable(imk.production_server) catch |err| switch (err) {
            error.ServerEndpointOccupied => break :blk true,
            else => return err,
        };
        break :blk false;
    };
    return .{ .arena = arena, .report = .{ .copies = copies.items, .processes = processes.items, .endpoint_present = endpoint, .configuration_version = version, .profile = profile, .state = health.classify(copies.items, processes.items, endpoint, version) } };
}

fn field(bundle: objc.Object, name: []const u8) []const u8 {
    return objc.fromNSString(objc.msg(?objc.Object, bundle, "objectForInfoDictionaryKey:", .{objc.nsString(name)}));
}

pub fn summary(a: std.mem.Allocator, report: health.Report) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    errdefer out.deinit();
    const label = switch (report.state) {
        .missing => "尚未安装",
        .stopped => "服务未运行",
        .duplicate_processes => "检测到多个服务",
        .endpoint_unavailable => "服务连接不可用",
        .configuration_incompatible => "运行副本不支持当前配置",
        .different_copy => "存在不同版本的副本，请检查安装目录",
        .compatibility_unknown => "服务可用，旧包未声明配置兼容版本",
        .ready => "服务与连接可用",
    };
    try out.writer.print("{s}\n", .{label});
    for (report.processes) |process| try out.writer.print("运行位置：{s} · PID {d}\n", .{ process.path, process.pid });
    for (report.copies) |copy| try out.writer.print("{s}\n主程序 {s} · 设置 {s}\n", .{ copy.path, copy.build orelse "未知", copy.settings_build orelse "未知" });
    try out.writer.writeAll("构建号来自磁盘包；刚替换的程序需重启后确认生效。\n");
    return out.toOwnedSlice();
}
