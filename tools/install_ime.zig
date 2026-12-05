//! Explicit opt-in installer. Never overwrite an existing input method bundle.
const std = @import("std");
const objc = @import("nanoui").objc;
const imk = @import("inkora_imk");
extern "c" fn TISRegisterInputSource(objc.Object) i32;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var source: ?[]const u8 = null;
    var confirmed = false;
    var dry_run = false;
    var register_existing = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--bundle")) {
            i += 1;
            if (i == args.len) return error.InvalidArguments;
            source = args[i];
        } else if (std.mem.eql(u8, args[i], "--confirm-install")) confirmed = true else if (std.mem.eql(u8, args[i], "--dry-run")) dry_run = true else if (std.mem.eql(u8, args[i], "--register-existing")) register_existing = true else if (std.mem.eql(u8, args[i], "--help")) {
            return output(init.io, "Inkora developer installer\n--bundle PATH --dry-run: validate/preview only.\n--bundle PATH --confirm-install: copy and register Inkora.app for this user.\n--register-existing --confirm-install: retry registration of the existing Inkora.app.\nExisting bundles are never overwritten. The installer never calls enable/select APIs.\n", .{});
        } else return error.InvalidArguments;
    }
    if (dry_run and confirmed) return error.InvalidArguments;
    if (!dry_run and !confirmed) return error.InstallationRequiresExplicitOptIn;
    const home_dir = init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing;
    const parent = try std.fs.path.join(init.gpa, &.{ home_dir, "Library", "Input Methods" });
    defer init.gpa.free(parent);
    const destination = try std.fs.path.join(init.gpa, &.{ parent, "Inkora.app" });
    defer init.gpa.free(destination);
    const pool = objc.Pool.push();
    defer pool.pop();
    const manager = objc.msg(objc.Object, objc.class("NSFileManager"), "defaultManager", .{});
    const destination_exists = objc.msg(bool, manager, "fileExistsAtPath:", .{objc.nsString(destination)});
    if (register_existing and !destination_exists) return error.DestinationMissing;
    if (!register_existing and destination_exists) return error.DestinationAlreadyExists;
    const bundle_path = if (register_existing) destination else source orelse return error.BundlePathMissing;
    try validate(manager, bundle_path);
    if (dry_run) return output(init.io, "DRY RUN: {s}\nDestination: {s}\nNo files copied, no input source registered/enabled/selected.\n", .{ bundle_path, destination });
    if (!register_existing) {
        var native_error: ?objc.Object = null;
        if (!objc.msg(bool, manager, "createDirectoryAtPath:withIntermediateDirectories:attributes:error:", .{ objc.nsString(parent), true, @as(?objc.Object, null), &native_error })) return error.DirectoryCreationFailed;
        if (!objc.msg(bool, manager, "copyItemAtPath:toPath:error:", .{ objc.nsString(bundle_path), objc.nsString(destination), &native_error })) return error.BundleCopyFailed;
    }
    const url = objc.msg(objc.Object, objc.class("NSURL"), "fileURLWithPath:", .{objc.nsString(destination)});
    const status = TISRegisterInputSource(url);
    if (status != 0) {
        try output(init.io, "Registration failed (OSStatus {d}). The copied bundle is retained at {s}. Use --register-existing for a retry; no files were removed.\n", .{ status, destination });
        return error.InputSourceRegistrationFailed;
    }
    try output(init.io, "Registered: {s}\nAdd Inkora in System Settings > Keyboard > Text Input > Edit. The installer did not call enable/select APIs; macOS manages default input-mode flags.\n", .{destination});
}

fn validate(manager: objc.Object, path: []const u8) !void {
    const bundle = objc.msg(?objc.Object, objc.class("NSBundle"), "bundleWithPath:", .{objc.nsString(path)}) orelse return error.InvalidBundle;
    const identifier = objc.fromNSString(objc.msg(?objc.Object, bundle, "bundleIdentifier", .{}));
    if (!std.mem.eql(u8, identifier, imk.bundle_id)) return error.InvalidBundle;
    const executable = objc.msg(?objc.Object, bundle, "executablePath", .{}) orelse return error.InvalidBundle;
    if (!objc.msg(bool, manager, "isExecutableFileAtPath:", .{executable})) return error.InvalidBundle;
    const resources = objc.msg(?objc.Object, bundle, "resourcePath", .{}) orelse return error.InvalidBundle;
    const schema = objc.msg(objc.Object, resources, "stringByAppendingPathComponent:", .{objc.nsString("schemas/inkora_pinyin.schema.yaml")});
    if (!objc.msg(bool, manager, "fileExistsAtPath:", .{schema})) return error.InvalidBundle;
}

fn output(io: std.Io, comptime format: []const u8, args: anytype) !void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print(format, args);
    try out.interface.flush();
}
