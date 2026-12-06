const std = @import("std");
const c = @import("memory_abi");

/// Owns fixed snapshot storage; native queries never allocate report storage.
pub const Snapshot = struct {
    stage: []const u8 = "",
    counters: c.InkoraMemoryCounters = std.mem.zeroes(c.InkoraMemoryCounters),
    regions: c.InkoraMemoryRegions = std.mem.zeroes(c.InkoraMemoryRegions),
    include_regions: bool = false,
    query_duration_ns: u64 = 0,

    pub fn read(self: *Snapshot, io: std.Io, stage: []const u8, include_regions: bool) !void {
        const start = std.Io.Clock.Timestamp.now(io, .awake);
        self.stage = stage;
        self.include_regions = include_regions;
        // Counters precede the non-atomic mapping walk. Neither is a heap census.
        if (c.inkora_benchmark_memory(&self.counters) != 1) return error.MemoryQueryFailed;
        if (include_regions and c.inkora_benchmark_regions(&self.regions) != 1) return error.MemoryRegionQueryFailed;
        self.query_duration_ns = @intCast(start.durationTo(.now(io, .awake)).raw.toNanoseconds());
    }

    pub fn jsonStringify(self: *const Snapshot, writer: *std.json.Stringify) std.json.Stringify.Error!void {
        try writer.beginObject();
        try writer.objectField("stage");
        try writer.write(self.stage);
        // Retain the previous three counter names alongside new task counters.
        inline for (@typeInfo(c.InkoraMemoryCounters).@"struct".field_names) |field| {
            try writer.objectField(field);
            try writer.write(@field(self.counters, field));
        }
        try writer.objectField("query_duration_ns");
        try writer.write(self.query_duration_ns);
        try writer.objectField("regions");
        if (self.include_regions) {
            try writer.beginObject();
            inline for (.{ "page_size", "traversal_calls", "submaps_entered", "totals", "external_pager" }) |field| {
                try writer.objectField(field);
                try writer.write(@field(self.regions, field));
            }
            try writer.objectField("by_tag");
            try writer.beginArray();
            for (&self.regions.by_tag, 0..) |*usage, tag| {
                if (usage.regions == 0) continue;
                const name = std.mem.span(c.inkora_benchmark_tag_name(@intCast(tag)));
                try writer.write(.{ .tag = if (tag < 256) @as(?usize, tag) else null, .name = name, .usage = usage.* });
            }
            try writer.endArray();
            try writer.endObject();
        } else try writer.write(null);
        try writer.endObject();
    }
};

extern fn inkora_test_memory_regions() c_int;

test "own-task region census accounts for touched tagged and external mappings" {
    try std.testing.expectEqual(@as(c_int, 1), inkora_test_memory_regions());
    try std.testing.expectEqual(@as(c_int, 0), c.inkora_benchmark_memory(null));
    try std.testing.expectEqual(@as(c_int, 0), c.inkora_benchmark_regions(null));
}

test "memory report preserves numeric unknown tags and optional region boundary" {
    var snapshot: Snapshot = .{ .include_regions = true };
    snapshot.regions.by_tag[250].regions = 1;
    snapshot.regions.by_tag[256].regions = 2;
    const json = try std.json.Stringify.valueAlloc(std.testing.allocator, &snapshot, .{});
    defer std.testing.allocator.free(json);
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
    defer parsed.deinit();
    const tags = parsed.value.object.get("regions").?.object.get("by_tag").?.array.items;
    try std.testing.expectEqual(@as(usize, 2), tags.len);
    try std.testing.expectEqual(@as(i64, 250), tags[0].object.get("tag").?.integer);
    try std.testing.expectEqualStrings("UNCLASSIFIED", tags[0].object.get("name").?.string);
    try std.testing.expectEqual(std.json.Value.null, tags[1].object.get("tag").?);
    snapshot.include_regions = false;
    const counters = try std.json.Stringify.valueAlloc(std.testing.allocator, &snapshot, .{});
    defer std.testing.allocator.free(counters);
    try std.testing.expect(std.mem.indexOf(u8, counters, "\"regions\":null") != null);
}
