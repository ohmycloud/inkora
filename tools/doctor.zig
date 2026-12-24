const std = @import("std");
const health = @import("mac_health.zig");
pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var json = false;
    var config: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--json")) json = true else if (std.mem.eql(u8, args[i], "--config")) {
            i += 1;
            if (i == args.len or !std.fs.path.isAbsolute(args[i])) return error.InvalidArguments;
            config = args[i];
        } else return error.InvalidArguments;
    }
    const path = config orelse try std.fs.path.join(init.arena.allocator(), &.{ init.environ_map.get("HOME") orelse return error.HomeDirectoryMissing, "Library/Application Support/Inkora/ime.json" });
    var owned = try health.collect(init, path);
    defer owned.deinit();
    const bytes = if (json) try std.json.Stringify.valueAlloc(init.gpa, owned.report, .{}) else try health.summary(init.gpa, owned.report);
    defer init.gpa.free(bytes);
    var buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &buffer);
    try output.interface.writeAll(bytes);
    try output.interface.writeByte('\n');
    try output.interface.flush();
}
