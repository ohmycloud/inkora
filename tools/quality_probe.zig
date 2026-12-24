//! Synthetic fixture quality measurements. Reports contain identifiers and
//! counters, never query/candidate/commit text or personal learning.
const std = @import("std");
const inkora = @import("inkora");
const lookup = @import("lookup.zig");
const Case = struct { id: []const u8, category: []const u8, full: []const u8, flypy: ?[]const u8 = null, expected: []const u8 };
const cases = [_]Case{
    .{ .id = "greeting", .category = "standard", .full = "nihao", .flypy = "nihc", .expected = "你好" },
    .{ .id = "country", .category = "standard", .full = "zhongguo", .flypy = "vsgo", .expected = "中国" },
    .{ .id = "world", .category = "standard", .full = "shijie", .flypy = "uijp", .expected = "世界" },
    .{ .id = "english", .category = "english", .full = "hello", .expected = "hello" },
    .{ .id = "english_case", .category = "english", .full = "Hello", .expected = "Hello" },
    .{ .id = "mixed_term", .category = "mixed", .full = "qqhao", .expected = "QQ号" },
    .{ .id = "transposition", .category = "typo", .full = "shagn", .expected = "上" },
    .{ .id = "neighbor_key", .category = "typo", .full = "shabg", .expected = "上" },
    .{ .id = "missing_letter", .category = "typo", .full = "shng", .expected = "上" },
    .{ .id = "extra_letter", .category = "typo", .full = "sjhang", .expected = "上" },
};
const Result = struct { id: []const u8, category: []const u8, top1: bool, top5: bool, in_first_page: bool, in_pool: bool, query_ns: i96 };

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const options = try lookup.Options.parse(args[1..]);
    if (options.count != 0) return error.FixedFixturesOnly;
    var runtime = try lookup.Runtime.open(init, options);
    defer runtime.deinit();
    const flypy = std.mem.eql(u8, runtime.started.selected.schemaId(), "double_pinyin_flypy");
    var results: std.ArrayList(Result) = .empty;
    defer results.deinit(init.gpa);
    var top1: usize = 0;
    var top5: usize = 0;
    for (cases) |fixture| {
        const query = if (flypy) fixture.flypy orelse continue else fixture.full;
        var client = try inkora.App(inkora.RimeEngine).init(&runtime.started.engine, runtime.started.selected.schemaId());
        defer client.deinit();
        try client.configure(.{ .emoji = false });
        const start = std.Io.Clock.Timestamp.now(init.io, .awake);
        try lookup.typeQuery(&client, query);
        var context = try client.context();
        defer context.deinit();
        const elapsed = start.durationTo(.now(init.io, .awake)).raw.toNanoseconds();
        var rank: ?usize = null;
        for (context.candidates, 0..) |candidate, i| if (std.mem.eql(u8, candidate.text, fixture.expected)) {
            rank = i;
            break;
        };
        const first = rank != null and rank.? == 0;
        const five = rank != null and rank.? < 5;
        top1 += @intFromBool(first);
        top5 += @intFromBool(five);
        var found = rank != null;
        for (0..39) |_| {
            if (found or context.is_last_page or !try client.changePage(.next)) break;
            var later = try client.context();
            defer later.deinit();
            for (later.candidates) |candidate| if (std.mem.eql(u8, candidate.text, fixture.expected)) {
                found = true;
                break;
            };
            if (later.is_last_page) break;
        }
        try results.append(init.gpa, .{ .id = fixture.id, .category = fixture.category, .top1 = first, .top5 = five, .in_first_page = rank != null, .in_pool = found, .query_ns = elapsed });
    }
    const bytes = try std.json.Stringify.valueAlloc(init.gpa, .{
        .format = 1,
        .fixture_set = "inkora-synthetic-v1",
        .schema = runtime.started.selected.schemaId(),
        .isolated_workspace = true,
        .personal_learning = false,
        .commits_performed = false,
        .engine_version = try runtime.started.engine.version(),
        .total = results.items.len,
        .top1 = top1,
        .top5 = top5,
        .cases = results.items,
        .scope = "top1/top5 and bounded 40-page synthetic pool recall; query timing excludes deployment and recall scanning; not model or installed acceptance",
    }, .{});
    defer init.gpa.free(bytes);
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try out.interface.writeAll(bytes);
    try out.interface.writeByte('\n');
    try out.interface.flush();
}
