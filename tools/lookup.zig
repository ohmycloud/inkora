//! Explicit offline queries in a fresh workspace. No installed session, learning
//! database, host input, network service or personal configuration is consulted.
const std = @import("std");
const inkora = @import("inkora");
pub const Options = struct {
    config: ?[]const u8 = null,
    profile: inkora.cli.Profile = .bootstrap,
    schema: ?inkora.ime_config.Schema = null,
    queries: [64][]const u8 = undefined,
    count: usize = 0,
    help: bool = false,

    pub fn parse(args: []const [:0]const u8) !Options {
        var result: Options = .{};
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--help")) {
                result.help = true;
                continue;
            }
            i += 1;
            if (i == args.len) return error.InvalidArguments;
            const value = args[i];
            if (std.mem.eql(u8, arg, "--input")) {
                try validateQuery(value);
                if (result.count == result.queries.len) return error.TooManyQueries;
                result.queries[result.count] = value;
                result.count += 1;
            } else if (std.mem.eql(u8, arg, "--config")) {
                if (result.config != null or !std.fs.path.isAbsolute(value)) return error.InvalidArguments;
                result.config = value;
            } else if (std.mem.eql(u8, arg, "--profile")) {
                result.profile = std.meta.stringToEnum(inkora.cli.Profile, value) orelse return error.InvalidArguments;
            } else if (std.mem.eql(u8, arg, "--schema")) {
                result.schema = std.meta.stringToEnum(inkora.ime_config.Schema, value) orelse return error.InvalidArguments;
            } else return error.InvalidArguments;
        }
        if (result.config != null and (result.profile != .bootstrap or result.schema != null)) return error.InvalidArguments;
        try (inkora.ime_config.Config{ .profile = result.profile, .schema = result.schema }).validate();
        return result;
    }
};

pub fn validateQuery(value: []const u8) !void {
    if (value.len == 0 or value.len > 128) return error.InvalidQuery;
    for (value) |byte| if (!std.ascii.isAlphabetic(byte) and byte != '\'') return error.InvalidQuery;
}

pub const Runtime = struct {
    bootstrap: inkora.cli.Paths,
    started: inkora.Started,
    pub fn open(init: std.process.Init, options: Options) !Runtime {
        var bootstrap = try inkora.cli.Paths.init(init, .{}, true);
        errdefer bootstrap.deinit();
        var config: inkora.ime_config.Config = .{ .profile = options.profile, .schema = options.schema, .fallback_to_bootstrap = false };
        var parsed: ?std.json.Parsed(inkora.ime_config.Config) = null;
        defer if (parsed) |*value| value.deinit();
        if (options.config) |path| {
            parsed = try inkora.ime_config.Config.load(init.gpa, init.io, path) orelse return error.ConfigurationUnavailable;
            config = parsed.?.value;
            config.fallback_to_bootstrap = false;
        }
        const packages = if (options.config) |path| try std.fs.path.join(init.gpa, &.{ std.fs.path.dirname(path).?, "dictionaries" }) else null;
        defer if (packages) |path| init.gpa.free(path);
        const started = try inkora.Started.openWithPackages(init, config, bootstrap.shared, true, null, true, packages);
        return .{ .bootstrap = bootstrap, .started = started };
    }
    pub fn deinit(self: *Runtime) void {
        // Engine finalization precedes paths/guard teardown.
        self.started.deinit();
        self.bootstrap.deinit();
    }
};

pub const Response = struct {
    format: u32 = 1,
    query_index: usize,
    profile: inkora.cli.Profile,
    schema: []const u8,
    isolated_workspace: bool = true,
    ascii_mode: bool,
    page: usize,
    page_size: usize,
    is_last_page: bool,
    highlighted: usize,
    candidates: []const inkora.engine.Candidate,
};

pub fn typeQuery(client: *inkora.App(inkora.RimeEngine), query: []const u8) !void {
    try validateQuery(query);
    for (query) |byte| _ = try client.processKey(.{ .code = byte });
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const options = try Options.parse(args[1..]);
    var buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &buffer);
    if (options.help) {
        try output.interface.writeAll("Inkora isolated offline candidate lookup (JSONL)\n--input SPELLING (repeat up to 64) --profile bootstrap|ice --schema ID\n--config ABSOLUTE_PATH: explicit configuration in a fresh workspace, never personal learning\nIndexes are zero-based and page-relative. Only the first page is returned.\nNo input is committed and no installed service is used.\n");
        return output.interface.flush();
    }
    if (options.count == 0) return error.InputRequired;
    var runtime = try Runtime.open(init, options);
    defer runtime.deinit();
    for (options.queries[0..options.count], 0..) |query, index| {
        var client = try inkora.App(inkora.RimeEngine).init(&runtime.started.engine, runtime.started.selected.schemaId());
        defer client.deinit();
        try client.configure(runtime.started.selected.defaults);
        try typeQuery(&client, query);
        var context = try client.context();
        defer context.deinit();
        const response: Response = .{
            .query_index = index,
            .profile = runtime.started.selected.profile,
            .schema = runtime.started.selected.schemaId(),
            .ascii_mode = try client.isAsciiMode(),
            .page = context.page,
            .page_size = context.page_size,
            .is_last_page = context.is_last_page,
            .highlighted = context.highlighted,
            .candidates = context.candidates,
        };
        const bytes = try std.json.Stringify.valueAlloc(init.gpa, response, .{});
        defer init.gpa.free(bytes);
        try output.interface.writeAll(bytes);
        try output.interface.writeByte('\n');
        try output.interface.flush();
    }
}

test "lookup rejects unsafe operations and malformed queries before opening a runtime" {
    const t = std.testing;
    try t.expectError(error.InvalidArguments, Options.parse(&.{ "--user-data", "/personal" }));
    try t.expectError(error.InvalidQuery, Options.parse(&.{ "--input", "nihao\n:select 1" }));
    try t.expectError(error.InvalidQuery, Options.parse(&.{ "--input", "" }));
    try t.expectError(error.InvalidArguments, Options.parse(&.{ "--config", "relative" }));
    const opts = try Options.parse(&.{ "--input", "nihao", "--input", "zhongguo", "--profile", "ice" });
    try t.expectEqual(@as(usize, 2), opts.count);
    try t.expectEqual(inkora.cli.Profile.ice, opts.profile);
}
