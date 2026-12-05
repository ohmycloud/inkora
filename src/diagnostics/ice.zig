const std = @import("std");
const Engine = @import("../engines/rime/engine.zig").RimeEngine;
const Client = @import("../core/app.zig").App(Engine);

// Fixed diagnostic fixtures only. This module is never called by IME startup
// or key handling. Reports contain identifiers and error names, not input text.
const Case = struct { name: []const u8, keys: []const u8, expected: []const u8 = "", shape: enum { exact, uuid, date } = .exact, commit_key: ?u8 = null };
const cases = [_]Case{
    .{ .name = "english", .keys = "hello", .expected = "hello" },
    .{ .name = "english_title_case", .keys = "Hello", .expected = "Hello" },
    .{ .name = "english_upper_case", .keys = "HEllo", .expected = "HELLO" },
    .{ .name = "mixed_language", .keys = "qqhao", .expected = "QQ号" },
    .{ .name = "radical_lookup", .keys = "uUbaishao", .expected = "的" },
    .{ .name = "first_character", .keys = "nihao", .expected = "你", .commit_key = '[' },
    .{ .name = "last_character", .keys = "nihao", .expected = "好", .commit_key = ']' },
    .{ .name = "unicode_bmp", .keys = "U62fc", .expected = "拼" },
    .{ .name = "unicode_supplementary", .keys = "U1f600", .expected = "😀" },
    .{ .name = "unicode_preview_boundary", .keys = "Ud80", .expected = "\u{d80}" },
    .{ .name = "unicode_surrogate", .keys = "Ud800", .expected = "无效码点" },
    .{ .name = "unicode_nul", .keys = "U0000", .expected = "无效码点" },
    .{ .name = "unicode_out_of_range", .keys = "U110000", .expected = "数值超限！" },
    .{ .name = "number", .keys = "R123", .expected = "一百二十三" },
    .{ .name = "money", .keys = "R123.45", .expected = "壹佰贰拾叁元肆角伍分" },
    .{ .name = "lunar_database", .keys = "N20240210", .expected = "甲辰龙年正月初一" },
    .{ .name = "lunar_invalid_date", .keys = "N18000101", .expected = "错误" },
    .{ .name = "uuid_v4", .keys = "uuid", .shape = .uuid },
    .{ .name = "date", .keys = "rq", .shape = .date },
    .{ .name = "calculator", .keys = "cC1+2", .expected = "3" },
    .{ .name = "calculator_percent", .keys = "cC50%*2", .expected = "1.0" },
    .{ .name = "calculator_factorial", .keys = "cC5!", .expected = "120" },
    .{ .name = "calculator_sinh", .keys = "cCsinh(0)", .expected = "0.0" },
    .{ .name = "calculator_cosh", .keys = "cCcosh(0)", .expected = "1.0" },
    .{ .name = "calculator_tanh", .keys = "cCtanh(0)", .expected = "0.0" },
    .{ .name = "calculator_atan2", .keys = "cCatan2(0,1)", .expected = "0.0" },
    .{ .name = "calculator_log10", .keys = "cClog10(100)", .expected = "2.0" },
    .{ .name = "calculator_frexp", .keys = "cCfrexp(8)", .expected = "0.5 * 2^4" },
    .{ .name = "calculator_ldexp", .keys = "cCldexp(1,3)", .expected = "8.0" },
    .{ .name = "calculator_invalid", .keys = "cC1+", .expected = "1+" },
};
const schemas = [_][:0]const u8{ "rime_ice", "double_pinyin_flypy" };
pub const count = cases.len * schemas.len;
pub const Result = struct { schema: []const u8, check: []const u8, passed: bool, failure: ?[]const u8 = null };
pub const Report = struct {
    format: u32 = 1,
    profile_revision: []const u8 = @import("../data/ice.zig").revision,
    profile_version: u32 = @import("../data/ice.zig").profile_version,
    isolated_fixture: bool = true,
    checks: [count]Result,
    passed: usize = 0,
    failed: usize = 0,
};

/// Borrows a deployed runtime dedicated to this diagnostic. Clients and every
/// owned context/commit are released before returning. Result strings are static.
pub fn run(engine: *Engine) !Report {
    var report: Report = .{ .checks = undefined };
    for (schemas, 0..) |schema, s| {
        var client = try Client.init(engine, schema);
        defer client.deinit();
        try client.configure(.{ .emoji = false });
        for (cases, 0..) |fixture, i| {
            var result: Result = .{ .schema = schema, .check = fixture.name, .passed = true };
            var adjusted = fixture;
            if (s == 1 and fixture.shape == .date) adjusted.keys = "date";
            if (s == 1 and fixture.commit_key != null) adjusted.keys = "nihc";
            if (s == 1 and std.mem.eql(u8, fixture.name, "mixed_language")) adjusted.keys = "qqhc";
            check(&client, adjusted) catch |err| {
                result.passed = false;
                result.failure = @errorName(err);
            };
            report.checks[s * cases.len + i] = result;
            if (result.passed) report.passed += 1 else report.failed += 1;
        }
    }
    return report;
}

fn check(client: *Client, fixture: Case) !void {
    try client.clear();
    for (fixture.keys) |key| if (!try client.processKey(.{ .code = key })) return error.UnhandledFixtureKey;
    if (fixture.commit_key) |key| {
        if (!try client.processKey(.{ .code = key })) return error.UnhandledFixtureKey;
        return expectCommit(client, fixture.expected);
    }
    for (0..16) |_| {
        var context = try client.context();
        defer context.deinit();
        if (!std.unicode.utf8ValidateSlice(context.preedit)) return error.InvalidFixtureUtf8;
        for (context.candidates) |candidate| {
            if (!std.unicode.utf8ValidateSlice(candidate.text) or !std.unicode.utf8ValidateSlice(candidate.comment)) return error.InvalidFixtureUtf8;
        }
        for (context.candidates, 0..) |candidate, i| {
            if (!matches(fixture, candidate.text)) continue;
            try client.selectCandidate(i);
            return expectCommit(client, candidate.text);
        }
        if (context.is_last_page or !try client.changePage(.next)) break;
    }
    return error.ExpectedFixtureCandidateMissing;
}

fn expectCommit(client: *Client, expected: []const u8) !void {
    const commit = try client.takeCommit() orelse return error.MissingFixtureCommit;
    defer client.backend.allocator.free(commit);
    if (!std.mem.eql(u8, expected, commit)) return error.FixtureCommitMismatch;
    if (try client.takeCommit()) |extra| {
        client.backend.allocator.free(extra);
        return error.DuplicateFixtureCommit;
    }
}

fn matches(fixture: Case, text: []const u8) bool {
    switch (fixture.shape) {
        .exact => return std.mem.eql(u8, fixture.expected, text),
        .uuid => {
            if (text.len != 36 or text[14] != '4' or std.mem.indexOfScalar(u8, "89ab", text[19]) == null) return false;
            for (text, 0..) |byte, i| {
                if (i == 8 or i == 13 or i == 18 or i == 23) {
                    if (byte != '-') return false;
                } else if (!std.ascii.isHex(byte)) return false;
            }
            return true;
        },
        .date => {
            if (text.len != 10 or text[4] != '-' or text[7] != '-') return false;
            for (text, 0..) |byte, i| if (i != 4 and i != 7 and !std.ascii.isDigit(byte)) return false;
            return true;
        },
    }
}
