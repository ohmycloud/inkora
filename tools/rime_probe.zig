const std = @import("std");
const inkora = @import("inkora");

/// A diagnostic using an isolated workspace; never borrows Squirrel's data.
pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const options = try inkora.cli.Options.parse(args[1..]);
    var buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &output.interface;
    defer writer.flush() catch {};
    if (options.help) return writer.writeAll(inkora.cli.usage);
    var paths = try inkora.cli.Paths.init(init, options, true);
    defer paths.deinit();
    var engine = try inkora.RimeEngine.initialize(init.gpa, .{ .io = init.io, .shared_data_dir = paths.shared, .user_data_dir = paths.user, .required_modules = options.requiredModules() });
    defer engine.deinitialize();
    try writer.print("librime: {s}\nPrivate workspace: {s}\n", .{ try engine.version(), paths.user });
    try writer.flush();
    if (options.deploy) try engine.deploy();
    for (0..options.repeat) |i| {
        var app = try inkora.App(inkora.RimeEngine).init(&engine, options.schema);
        defer app.deinit();
        const samples: [3][]const u8 = if (std.mem.eql(u8, options.schema, "double_pinyin_flypy"))
            .{ "nihc", "vsgo", "uijp" }
        else
            .{ "nihao", "zhongguo", "shijie" };
        const text = options.input orelse samples[i % samples.len];
        try app.typePinyin(text);
        var ctx = try app.context();
        defer ctx.deinit();
        if (ctx.candidates.len == 0) return error.NoCandidates;
        if (i == 0) try inkora.cli.printContext(writer, ctx);
        const index = options.selection - 1;
        if (index >= ctx.candidates.len) return error.CandidateOutOfRange;
        const expected = try init.gpa.dupe(u8, ctx.candidates[index].text);
        defer init.gpa.free(expected);
        try app.selectCandidate(index);
        const commit = try app.takeCommit() orelse return error.NoCommit;
        defer init.gpa.free(commit);
        if (!std.mem.eql(u8, expected, commit)) return error.CommitMismatch;
        if (!std.unicode.utf8ValidateSlice(commit)) return error.InvalidUtf8;
        if (try app.takeCommit()) |unexpected| {
            init.gpa.free(unexpected);
            return error.DuplicateCommit;
        }
        if (i < 3) try writer.print("Commit: {s}\n", .{commit});
    }
    try writer.print("PASS: {d} real conversions, exact candidate/commit matches, session cleanup.\n", .{options.repeat});
}
