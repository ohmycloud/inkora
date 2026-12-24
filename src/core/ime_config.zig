const std = @import("std");

pub const Profile = enum { bootstrap, ice };
pub const Schema = enum { inkora_pinyin, rime_ice, double_pinyin_flypy };
pub const Layout = enum { horizontal, vertical };
pub const Appearance = enum { system, light, dark };
pub const current_version: u32 = 7;
pub const CandidateSettings = struct {
    color_scheme: @import("candidate_theme.zig").Scheme = .inkora,
    background_swatch: @import("candidate_theme.zig").Swatch = .second,
    layout: Layout = .vertical,
    appearance: Appearance = .system,
    font_family: ?[]const u8 = null,
    font_size: f32 = 18,
    radius: f32 = 10,
    padding: f32 = 8,
    opacity: f32 = 0.98,
    max_width: f32 = 640,
    max_height: f32 = 800,

    pub fn validate(self: CandidateSettings) !void {
        const values = [_][3]f32{ .{ self.font_size, 12, 36 }, .{ self.radius, 0, 24 }, .{ self.padding, 4, 24 }, .{ self.opacity, 0.5, 1 }, .{ self.max_width, 160, 4096 }, .{ self.max_height, 100, 4096 } };
        for (values) |value| if (!std.math.isFinite(value[0]) or value[0] < value[1] or value[0] > value[2]) return error.InvalidCandidateSettings;
        if (self.font_family) |name| {
            if (name.len == 0 or name.len > 256 or !std.unicode.utf8ValidateSlice(name)) return error.InvalidCandidateSettings;
            for (name) |byte| if (byte < 0x20 or byte == 0x7f) return error.InvalidCandidateSettings;
        }
    }
};
pub const SessionDefaults = struct {
    traditional: bool = false,
    emoji: bool = true,
    ascii: bool = false,
    offline_glosses: bool = false,
};

/// Versioned startup configuration. Parsed strings belong to std.json.Parsed;
/// resolved paths are copied by startup before the parsed configuration expires.
pub const Config = struct {
    version: u32 = current_version,
    profile: Profile = .bootstrap,
    schema: ?Schema = null,
    shared_data: ?[]const u8 = null,
    defaults: SessionDefaults = .{},
    fallback_to_bootstrap: bool = true,
    candidate: CandidateSettings = .{},
    fuzzy: @import("fuzzy.zig").Settings = .{},
    dictionaries: @import("../data/dictionaries.zig").Selection = .{},

    english: @import("typing.zig").English = .{},
    typos: @import("typing.zig").Typos = .{},
    app_modes: @import("typing.zig").AppModes = @import("typing.zig").no_apps,

    pub fn schemaId(self: Config) [:0]const u8 {
        const selected: Schema = self.schema orelse if (self.profile == .ice) .rime_ice else .inkora_pinyin;
        return @tagName(selected);
    }

    pub fn validate(self: Config) !void {
        if (self.version < 1 or self.version > current_version) return error.UnsupportedConfigurationVersion;
        try self.candidate.validate();
        try @import("typing.zig").validateApps(self.app_modes);
        const schema = self.schemaId();
        switch (self.profile) {
            .bootstrap => {
                if (!std.mem.eql(u8, schema, "inkora_pinyin") or self.shared_data != null)
                    return error.InvalidProfileConfiguration;
                if (self.defaults.traditional) return error.InvalidProfileConfiguration;
            },
            .ice => {
                if (std.mem.eql(u8, schema, "inkora_pinyin")) return error.InvalidProfileConfiguration;
                // Null selects verified data inside the application bundle.
                if (self.shared_data) |path| if (!std.fs.path.isAbsolute(path) or std.mem.indexOfScalar(u8, path, 0) != null)
                    return error.InvalidPath;
            },
        }
    }

    /// Missing files return null. Other errors are explicit to the caller,
    /// which can report fallback without exposing the JSON or any input text.
    pub fn load(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !?std.json.Parsed(Config) {
        const bytes = try readBytes(allocator, io, path) orelse return null;
        defer allocator.free(bytes);
        return try parse(allocator, bytes);
    }

    pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !std.json.Parsed(Config) {
        var parsed = try std.json.parseFromSlice(Config, allocator, bytes, .{ .allocate = .alloc_always });
        errdefer parsed.deinit();
        try parsed.value.validate();
        return parsed;
    }

    /// Caller owns exact bytes, suitable for conflict detection and backups.
    pub fn readBytes(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !?[]u8 {
        const before = std.Io.Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch |err| {
            if (err == error.FileNotFound) return null;
            return err;
        };
        if (before.kind != .file) return error.InvalidConfigurationFile;
        const file = std.Io.Dir.cwd().openFile(io, path, .{ .follow_symlinks = false, .allow_directory = false }) catch |err| {
            if (err == error.FileNotFound) return null;
            return err;
        };
        defer file.close(io);
        const stat = try file.stat(io);
        if (stat.kind != .file or stat.size > 16 * 1024) return error.InvalidConfigurationFile;
        var buffer: [16 * 1024 + 1]u8 = undefined;
        const size = try file.readPositionalAll(io, &buffer, 0);
        if (size > 16 * 1024 or size != stat.size) return error.InvalidConfigurationFile;
        return try allocator.dupe(u8, buffer[0..size]);
    }
};

test "IME configuration validates profiles, schema identity, versions and paths" {
    const testing = std.testing;
    try (Config{}).validate();
    try testing.expectEqualStrings("inkora_pinyin", (Config{}).schemaId());
    try testing.expectEqualStrings("rime_ice", (Config{ .profile = .ice }).schemaId());
    var legacy = try Config.parse(testing.allocator, "{\"version\":5,\"profile\":\"ice\"}");
    defer legacy.deinit();
    try testing.expect(!legacy.value.dictionaries.wanxiang);
    var primary = try Config.parse(testing.allocator, "{\"version\":6,\"profile\":\"ice\",\"dictionaries\":{\"wanxiang\":true}}");
    defer primary.deinit();
    try testing.expect(primary.value.dictionaries.wanxiang);
    try (Config{ .profile = .ice, .shared_data = "/private/inkora", .schema = .double_pinyin_flypy }).validate();
    try testing.expectError(error.UnsupportedConfigurationVersion, (Config{ .version = current_version + 1 }).validate());
    try testing.expectError(error.InvalidProfileConfiguration, (Config{ .schema = .rime_ice }).validate());
    try testing.expectError(error.InvalidProfileConfiguration, (Config{ .defaults = .{ .traditional = true } }).validate());
    try testing.expectError(error.InvalidProfileConfiguration, (Config{ .profile = .ice, .schema = .inkora_pinyin }).validate());
    try (Config{ .profile = .ice }).validate();
    try testing.expectError(error.InvalidPath, (Config{ .profile = .ice, .shared_data = "relative" }).validate());
}

test "IME configuration owns parsed paths and rejects unknown and oversized input" {
    const testing = std.testing;
    var temp = testing.tmpDir(.{});
    defer temp.cleanup();
    const path = try temp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    const file = try std.fs.path.join(testing.allocator, &.{ path, "ime.json" });
    defer testing.allocator.free(file);
    try testing.expect((try Config.load(testing.allocator, testing.io, file)) == null);
    try temp.dir.writeFile(testing.io, .{ .sub_path = "ime.json", .data = "{\"profile\":\"ice\",\"shared_data\":\"/private/inkora\",\"defaults\":{\"traditional\":true}}" });
    var parsed = (try Config.load(testing.allocator, testing.io, file)).?;
    defer parsed.deinit();
    try testing.expectEqualStrings("/private/inkora", parsed.value.shared_data.?);
    try testing.expect(parsed.value.defaults.traditional);
    try temp.dir.writeFile(testing.io, .{ .sub_path = "ime.json", .data = "{\"telemetry\":true}" });
    try testing.expectError(error.UnknownField, Config.load(testing.allocator, testing.io, file));
    try temp.dir.writeFile(testing.io, .{ .sub_path = "ime.json", .data = "{\"profile\":\"ice\",\"profile\":\"bootstrap\"}" });
    try testing.expectError(error.DuplicateField, Config.load(testing.allocator, testing.io, file));
    var legacy = try Config.parse(testing.allocator, "{\"version\":1}");
    defer legacy.deinit();
    try testing.expectEqual(@import("candidate_theme.zig").Scheme.inkora, legacy.value.candidate.color_scheme);
    var previous = try Config.parse(testing.allocator, "{\"version\":2,\"candidate\":{\"appearance\":\"dark\"}}");
    defer previous.deinit();
    try testing.expectEqual(@import("candidate_theme.zig").Scheme.inkora, previous.value.candidate.color_scheme);
    try testing.expectEqual(Appearance.dark, previous.value.candidate.appearance);
    try testing.expectError(error.InvalidEnumTag, Config.parse(testing.allocator, "{\"candidate\":{\"color_scheme\":\"unknown\"}}"));
    var solid = try Config.parse(testing.allocator, "{\"version\":7,\"candidate\":{\"color_scheme\":\"sea_salt_rose_gradient\",\"background_swatch\":\"fourth\"}}");
    defer solid.deinit();
    try testing.expectEqual(@import("candidate_theme.zig").Swatch.fourth, solid.value.candidate.background_swatch);
    try testing.expectEqual(@import("candidate_theme.zig").Swatch.second, previous.value.candidate.background_swatch);
    try testing.expectError(error.InvalidEnumTag, Config.parse(testing.allocator, "{\"candidate\":{\"background_swatch\":\"fifth\"}}"));
    var huge: [16 * 1024 + 1]u8 = undefined;
    @memset(&huge, ' ');
    try temp.dir.writeFile(testing.io, .{ .sub_path = "ime.json", .data = &huge });
    try testing.expectError(error.InvalidConfigurationFile, Config.load(testing.allocator, testing.io, file));
}
