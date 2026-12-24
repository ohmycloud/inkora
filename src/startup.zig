const std = @import("std");
const cli = @import("cli.zig");
const config = @import("core/ime_config.zig");
const RimeEngine = @import("engines/rime/engine.zig").RimeEngine;
const App = @import("core/app.zig").App(RimeEngine);

/// Owns one runtime and canonical paths. Move into its final location before
/// handing out engine pointers. IO and host Init outlive this owner.
pub const Started = struct {
    paths: cli.Paths,
    engine: RimeEngine,
    selected: config.Config,
    owned_font: ?[]u8 = null,
    owned_modes: [8]?[]u8 = @splat(null),
    fallback_reason: ?anyerror = null,

    pub fn open(init: std.process.Init, requested: config.Config, bootstrap_shared: []const u8, temporary: bool, user_override: ?[]const u8, deploy: bool) !Started {
        return openWithPackages(init, requested, bootstrap_shared, temporary, user_override, deploy, null);
    }

    pub fn openWithPackages(init: std.process.Init, requested: config.Config, bootstrap_shared: []const u8, temporary: bool, user_override: ?[]const u8, deploy: bool, downloads: ?[]const u8) !Started {
        try requested.validate();
        return openProfile(init, requested, bootstrap_shared, temporary, user_override, deploy, downloads) catch |err| {
            if (requested.profile != .ice or !requested.fallback_to_bootstrap) return err;
            // Recovery uses a separate bootstrap workspace, never failed Ice data.
            var recovered = try openProfile(init, .{ .candidate = requested.candidate, .fuzzy = requested.fuzzy, .typos = requested.typos, .app_modes = requested.app_modes, .defaults = .{ .ascii = requested.defaults.ascii, .emoji = requested.defaults.emoji, .offline_glosses = requested.defaults.offline_glosses } }, bootstrap_shared, temporary, null, true, null);
            recovered.fallback_reason = err;
            return recovered;
        };
    }

    fn openProfile(init: std.process.Init, selected: config.Config, bootstrap_shared: []const u8, temporary: bool, user_override: ?[]const u8, deploy: bool, downloads: ?[]const u8) !Started {
        const bundled_ice = if (selected.profile == .ice and selected.shared_data == null) try std.fs.path.join(init.gpa, &.{ std.fs.path.dirname(bootstrap_shared).?, "ice" }) else null;
        defer if (bundled_ice) |path| init.gpa.free(path);
        const ice_source = if (bundled_ice) |path| blk: {
            std.Io.Dir.cwd().access(init.io, path, .{}) catch break :blk @import("data/ice.zig").cache_path;
            break :blk path;
        } else selected.shared_data;
        const options: cli.Options = .{
            .profile = selected.profile,
            .schema = selected.schemaId(),
            .shared_data = if (selected.profile == .ice) ice_source else bootstrap_shared,
            .user_data = user_override,
        };
        var paths = try cli.Paths.init(init, options, temporary);
        errdefer paths.deinit();
        var engine = try RimeEngine.initialize(init.gpa, .{
            .io = init.io,
            .shared_data_dir = paths.shared,
            .user_data_dir = paths.user,
            .required_modules = options.requiredModules(),
            .customization = .{ .profile = selected.profile, .fuzzy = selected.fuzzy, .english = selected.english, .typos = selected.typos, .dictionaries = selected.dictionaries, .downloads = downloads },
        });
        errdefer engine.deinitialize();
        if (deploy) try engine.deploy();
        // Deployment's maintenance boolean alone does not establish a schema.
        var client = try App.init(&engine, selected.schemaId());
        defer client.deinit();
        try client.configure(selected.defaults);
        // Destroy the validation session before moving the engine's map value.
        client.deinit();
        std.debug.assert(engine.sessions.count() == 0);
        var retained = selected;
        retained.shared_data = if (selected.profile == .ice) paths.shared else null;
        const font = if (selected.candidate.font_family) |name| try init.gpa.dupe(u8, name) else null;
        retained.candidate.font_family = font;
        var owned_modes: [8]?[]u8 = @splat(null);
        errdefer {
            if (font) |name| init.gpa.free(name);
            for (owned_modes) |name| if (name) |id| init.gpa.free(id);
        }
        for (&retained.app_modes, 0..) |*rule, i| if (rule.*) |r| {
            owned_modes[i] = try init.gpa.dupe(u8, r.identifier);
            rule.*.?.identifier = owned_modes[i].?;
        };
        return .{ .paths = paths, .engine = engine, .selected = retained, .owned_font = font, .owned_modes = owned_modes };
    }

    pub fn deinit(self: *Started) void {
        self.engine.deinitialize();
        if (self.owned_font) |font| self.paths.allocator.free(font);
        for (self.owned_modes) |name| if (name) |id| self.paths.allocator.free(id);
        self.paths.deinit();
    }

    /// Diagnostic-only fixed fixture in a disposable workspace. Normal startup
    /// only validates schema identity; it never types or commits test text.
    pub fn checkFixture(self: *Started) !void {
        var client = try App.init(&self.engine, self.selected.schemaId());
        defer client.deinit();
        try client.configure(self.selected.defaults);
        if (self.selected.defaults.ascii) {
            if (try client.processKey(.{ .code = 'a' })) return error.AsciiBypassFailed;
            return;
        }
        const flypy = std.mem.eql(u8, self.selected.schemaId(), "double_pinyin_flypy");
        try client.typePinyin(if (flypy) "vsgo" else "zhongguo");
        var context = try client.context();
        defer context.deinit();
        const expected = if (self.selected.profile == .ice and self.selected.defaults.traditional) "中國" else "中国";
        for (context.candidates, 0..) |candidate, index| {
            if (!std.mem.eql(u8, candidate.text, expected)) continue;
            try client.selectCandidate(index);
            const commit = try client.takeCommit() orelse return error.NoCommit;
            defer self.engine.allocator.free(commit);
            if (!std.mem.eql(u8, commit, expected)) return error.CommitMismatch;
            return;
        }
        return error.ExpectedCandidateMissing;
    }
};
