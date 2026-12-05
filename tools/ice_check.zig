const std = @import("std");
const inkora = @import("inkora");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var shared: ?[]const u8 = null;
    var output: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const key = args[i];
        if (std.mem.eql(u8, key, "--help")) {
            var buffer: [1024]u8 = undefined;
            var out = std.Io.File.stdout().writer(init.io, &buffer);
            try out.interface.writeAll("zig build check-ice -- [--shared-data PATH] [--output NEW-REPORT.json]\nDeploys only a fresh isolated Inkora fixture and checks both Ice schemas/plugins.\nReports check identifiers and error names, never candidate/input text.\nNo personal configuration, installed service or input source is changed.\n");
            return out.interface.flush();
        }
        i += 1;
        if (i == args.len or args[i].len == 0) return error.InvalidArguments;
        if (std.mem.eql(u8, key, "--shared-data") and shared == null) {
            shared = args[i];
        } else if (std.mem.eql(u8, key, "--output") and output == null) {
            output = args[i];
        } else return error.InvalidArguments;
    }
    var paths = try inkora.cli.Paths.init(init, .{ .profile = .ice, .shared_data = shared }, true);
    defer paths.deinit();
    var engine = try inkora.RimeEngine.initialize(init.gpa, .{ .io = init.io, .shared_data_dir = paths.shared, .user_data_dir = paths.user, .required_modules = inkora.ice.required_modules });
    defer engine.deinitialize();
    try engine.deploy();
    const report = try inkora.ice_checks.run(&engine);
    const json = try std.json.Stringify.valueAlloc(init.gpa, report, .{ .whitespace = .indent_2 });
    defer init.gpa.free(json);
    if (output) |path| try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = json, .flags = .{ .exclusive = true, .permissions = .fromMode(0o600) } });
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try out.interface.print("Ice checks: {d}/{d} passed. Isolated workspace: {s}\n", .{ report.passed, inkora.ice_checks.count, paths.user });
    for (report.checks) |result| if (!result.passed) try out.interface.print("FAIL {s}/{s}: {s}\n", .{ result.schema, result.check, result.failure.? });
    try out.interface.flush();
    if (report.failed != 0) return error.IceCompatibilityCheckFailed;
}
