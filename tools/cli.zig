const std = @import("std");
const inkora = @import("inkora");
const Client = inkora.App(inkora.RimeEngine);

pub fn main(init: std.process.Init) !void {
    var output_buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    const writer = &output.interface;
    defer writer.flush() catch {};
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const options = inkora.cli.Options.parse(args[1..]) catch {
        try writer.writeAll(inkora.cli.usage);
        return error.InvalidArguments;
    };
    if (options.help) return writer.writeAll(inkora.cli.usage);

    var paths = try inkora.cli.Paths.init(init, options, false);
    defer paths.deinit();
    var engine = try inkora.RimeEngine.initialize(init.gpa, .{ .io = init.io, .shared_data_dir = paths.shared, .user_data_dir = paths.user, .required_modules = options.requiredModules() });
    defer engine.deinitialize();
    try writer.print("Inkora / librime {s}\nUser data: {s}\n", .{ try engine.version(), paths.user });
    if (options.deploy) {
        try writer.writeAll("Deploying schemas before accepting input...\n");
        try writer.flush();
        try engine.deploy();
    }
    var app = try Client.init(&engine, options.schema);
    defer app.deinit();
    if (options.input) |input| {
        try app.typePinyin(input);
        try show(writer, &app, init.gpa);
        try app.selectCandidate(options.selection - 1);
        return show(writer, &app, init.gpa);
    }
    try writer.writeAll("Type pinyin, a candidate number, or :quit. :help shows commands.\n");
    var input_buffer: [4096]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    while (true) {
        try writer.writeAll("Input: ");
        try writer.flush();
        const raw = try input.interface.takeDelimiter('\n') orelse break;
        const line = std.mem.trim(u8, raw, "\r \t");
        if (std.mem.eql(u8, line, ":quit")) break;
        if (std.mem.eql(u8, line, ":help")) {
            try writer.writeAll(inkora.cli.usage);
            continue;
        }
        handle(&app, line, init.gpa) catch |err| {
            try writer.print("Error: {s}\n", .{@errorName(err)});
        };
        try show(writer, &app, init.gpa);
    }
}

fn handle(app: *Client, line: []const u8, allocator: std.mem.Allocator) !void {
    if (line.len == 0 or std.mem.eql(u8, line, ":space")) {
        _ = try app.processKey(inkora.engine.Key.space);
    } else if (std.mem.eql(u8, line, ":clear")) {
        try app.clear();
    } else if (std.mem.startsWith(u8, line, ":schema ")) {
        // selectSchema borrows this name for the call only.
        const name = try allocator.dupeSentinel(u8, line[8..], 0);
        defer allocator.free(name);
        try app.selectSchema(name);
    } else if (std.mem.eql(u8, line, ":traditional on")) {
        try app.setOption("traditionalization", true);
    } else if (std.mem.eql(u8, line, ":traditional off")) {
        try app.setOption("traditionalization", false);
    } else if (std.mem.eql(u8, line, ":next")) {
        _ = try app.changePage(.next);
    } else if (std.mem.eql(u8, line, ":prev")) {
        _ = try app.changePage(.previous);
    } else if (std.mem.eql(u8, line, ":backspace")) {
        _ = try app.processKey(inkora.engine.Key.backspace);
    } else if (std.mem.eql(u8, line, ":enter")) {
        _ = try app.processKey(inkora.engine.Key.enter);
    } else if (std.mem.eql(u8, line, ":esc")) {
        _ = try app.processKey(inkora.engine.Key.escape);
    } else if (std.mem.eql(u8, line, ":left")) {
        _ = try app.processKey(inkora.engine.Key.left);
    } else if (std.mem.eql(u8, line, ":right")) {
        _ = try app.processKey(inkora.engine.Key.right);
    } else if (std.mem.eql(u8, line, ":up")) {
        _ = try app.processKey(inkora.engine.Key.up);
    } else if (std.mem.eql(u8, line, ":down")) {
        _ = try app.processKey(inkora.engine.Key.down);
    } else if (std.mem.startsWith(u8, line, ":select ")) {
        const n = try std.fmt.parseInt(usize, line[8..], 10);
        if (n == 0) return error.CandidateOutOfRange;
        try app.selectCandidate(n - 1);
    } else if (line[0] >= '0' and line[0] <= '9') {
        const n = try std.fmt.parseInt(usize, line, 10);
        if (n == 0) return error.CandidateOutOfRange;
        try app.selectCandidate(n - 1);
    } else {
        try app.typePinyin(line);
    }
}

fn show(writer: *std.Io.Writer, app: *Client, allocator: std.mem.Allocator) !void {
    if (try app.takeCommit()) |commit| {
        defer allocator.free(commit);
        try writer.print("Commit: {s}\n", .{commit});
    }
    var ctx = try app.context();
    defer ctx.deinit();
    try inkora.cli.printContext(writer, ctx);
}
