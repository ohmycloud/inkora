const std = @import("std");
pub const c = @import("rime_c");

/// RIME_STRUCT_INIT excludes only the data_size field, including ABI padding.
pub fn initStruct(comptime T: type) T {
    var value = std.mem.zeroes(T);
    value.data_size = @intCast(@sizeOf(T) - @sizeOf(c_int));
    return value;
}

/// Check the table's extent before reading a possibly absent function pointer.
pub fn available(api: anytype, comptime name: []const u8) bool {
    const Api = @TypeOf(api.*);
    if (api.data_size < 0) return false;
    const extent = @as(usize, @intCast(api.data_size)) + @sizeOf(c_int);
    const field_end = @offsetOf(Api, name) + @sizeOf(@FieldType(Api, name));
    return extent >= field_end and @field(api, name) != null;
}

pub fn require(api: anytype, comptime name: []const u8) error{UnsupportedApi}!std.meta.Child(@FieldType(@TypeOf(api.*), name)) {
    if (!available(api, name)) return error.UnsupportedApi;
    return @field(api, name).?;
}

pub fn string(ptr: [*c]const u8) []const u8 {
    return if (ptr == null) "" else std.mem.span(ptr);
}

/// Borrows foreign bytes only until their librime owner is released. Reject
/// malformed UTF-8 before snapshots or native text conversion can consume it.
pub fn utf8String(ptr: [*c]const u8) error{InvalidContext}![]const u8 {
    const bytes = string(ptr);
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidContext;
    return bytes;
}

test "foreign text rejects surrogates, overlong sequences and incomplete UTF-8" {
    try std.testing.expectEqualStrings("", try utf8String(null));
    try std.testing.expectEqualStrings("你好😀", try utf8String("你好😀"));
    for ([_][:0]const u8{ "\xed\xa0\x80", "\xc0\x80", "\xf0\x9f", "\xff" }) |bytes| {
        try std.testing.expectError(error.InvalidContext, utf8String(bytes));
    }
}

test "versioned structures include padding and start zeroed" {
    const ctx = initStruct(c.RimeContext);
    try std.testing.expectEqual(@sizeOf(c.RimeContext) - @sizeOf(c_int), ctx.data_size);
    try std.testing.expect(ctx.composition.preedit == null);
}

test "truncated API table never reads later function pointers" {
    var api = std.mem.zeroes(c.RimeApi);
    api.data_size = @intCast(@offsetOf(c.RimeApi, "get_version") - @sizeOf(c_int));
    try std.testing.expect(!available(&api, "get_version"));
    api.data_size = -1;
    try std.testing.expectError(error.UnsupportedApi, require(&api, "setup"));
    api.data_size = @intCast(@sizeOf(c.RimeApi) - @sizeOf(c_int));
    try std.testing.expectError(error.UnsupportedApi, require(&api, "get_version"));
}

fn testVersion() callconv(.c) [*c]const u8 {
    return "test";
}

test "function pointers require their complete field inside data_size" {
    var api = initStruct(c.RimeApi);
    api.get_version = &testVersion;
    const end = @offsetOf(c.RimeApi, "get_version") + @sizeOf(@FieldType(c.RimeApi, "get_version"));
    api.data_size = @intCast(end - @sizeOf(c_int) - 1);
    try std.testing.expect(!available(&api, "get_version"));
    api.data_size += 1;
    try std.testing.expect(available(&api, "get_version"));
    const get = try require(&api, "get_version");
    try std.testing.expectEqualStrings("test", string(get()));
}

fn testExport(_: [*c]const u8, _: [*c]const u8) callconv(.c) c_int {
    return 0;
}

test "custom module API functions use their own versioned table extent" {
    var api = initStruct(c.RimeLeversApi);
    api.export_user_dict = &testExport;
    const end = @offsetOf(c.RimeLeversApi, "export_user_dict") + @sizeOf(@FieldType(c.RimeLeversApi, "export_user_dict"));
    api.data_size = @intCast(end - @sizeOf(c_int) - 1);
    try std.testing.expectError(error.UnsupportedApi, require(&api, "export_user_dict"));
    api.data_size += 1;
    const export_dict = try require(&api, "export_user_dict");
    try std.testing.expectEqual(@as(c_int, 0), export_dict("fixture", "fixture.tsv"));
}
