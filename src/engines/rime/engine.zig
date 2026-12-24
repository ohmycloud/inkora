const std = @import("std");
const abi = @import("bindings.zig");
const c = abi.c;
const core = @import("../../core/engine.zig");
const workspace = @import("../../storage/workspace.zig");

// librime owns a process-global service. This guard rejects a second owner;
// individual engine/session calls are confined to one application thread.
var runtime_owned: std.atomic.Value(bool) = .init(false);

pub const Config = struct {
    /// Borrowed for the entire runtime lifetime by the private workspace guard.
    io: std.Io,
    shared_data_dir: [:0]const u8,
    user_data_dir: [:0]const u8,
    /// Borrowed only during initialize. Modules must already be provided by the
    /// installed librime runtime; this does not load code from arbitrary paths.
    required_modules: []const [:0]const u8 = &.{},
    customization: ?@import("../../data/customization.zig").Settings = null,
};

pub const RimeEngine = struct {
    allocator: std.mem.Allocator,
    api: *c.RimeApi,
    shared_dir: [:0]u8,
    user_dir: [:0]u8,
    workspace_guard: workspace.Guard,
    sessions: std.AutoHashMapUnmanaged(usize, void) = .empty,
    active: bool = true,

    pub fn initialize(allocator: std.mem.Allocator, config: Config) core.Error!RimeEngine {
        for (config.required_modules) |name| {
            if (name.len == 0 or std.mem.indexOfScalar(u8, name, 0) != null) return error.InvalidModule;
        }
        if (!std.fs.path.isAbsolute(config.shared_data_dir) or
            !std.fs.path.isAbsolute(config.user_data_dir) or
            std.mem.eql(u8, config.shared_data_dir, config.user_data_dir) or
            std.mem.indexOfScalar(u8, config.shared_data_dir, 0) != null or
            std.mem.indexOfScalar(u8, config.user_data_dir, 0) != null)
            return error.InvalidPath;
        if (runtime_owned.cmpxchgStrong(false, true, .acq_rel, .acquire) != null)
            return error.AlreadyInitialized;
        errdefer runtime_owned.store(false, .release);

        const raw_api = c.rime_get_api();
        if (raw_api == null) return error.UnsupportedApi;
        const api: *c.RimeApi = @ptrCast(raw_api);
        inline for (.{ "setup", "initialize", "finalize", "start_maintenance", "is_maintenance_mode", "join_maintenance_thread", "create_session", "destroy_session", "process_key", "clear_composition", "get_commit", "free_commit", "get_context", "free_context", "get_current_schema", "select_schema", "set_option", "get_version" }) |name| {
            _ = try abi.require(api, name);
        }
        const shared = try allocator.dupeSentinel(u8, config.shared_data_dir, 0);
        errdefer allocator.free(shared);
        const user = try allocator.dupeSentinel(u8, config.user_data_dir, 0);
        errdefer allocator.free(user);
        var guard = workspace.Guard.acquire(config.io, user) catch |err| {
            return if (err == error.WouldBlock) error.WorkspaceInUse else error.WorkspaceUnavailable;
        };
        errdefer guard.deinit();
        if (config.customization) |settings| @import("../../data/customization.zig").apply(allocator, &guard, shared, settings) catch |err| {
            return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.CustomizationConflict => error.CustomizationConflict,
                error.DictionaryNotInstalled => error.DictionaryNotInstalled,
                else => error.CustomizationFailed,
            };
        };
        var traits = abi.initStruct(c.RimeTraits);
        traits.shared_data_dir = shared;
        traits.user_data_dir = user;
        traits.distribution_name = "Inkora";
        traits.distribution_code_name = "inkora";
        traits.distribution_version = "0.1.0";
        traits.app_name = "rime.inkora";
        traits.min_log_level = 2;
        traits.log_dir = ""; // No persistent logs; errors only on stderr.
        api.setup.?(&traits);
        api.initialize.?(&traits);
        errdefer api.finalize.?();
        if (!std.mem.eql(u8, abi.string(api.get_version.?()), "1.18.0"))
            return error.UnsupportedVersion;
        if (config.required_modules.len != 0) {
            const find_module = try abi.require(api, "find_module");
            for (config.required_modules) |name| {
                if (find_module(name) == null) return error.RequiredModuleUnavailable;
            }
        }
        return .{ .allocator = allocator, .api = api, .shared_dir = shared, .user_dir = user, .workspace_guard = guard };
    }

    /// Destroys outstanding sessions before finalizing the one global runtime.
    /// Do not copy an initialized engine or use sessions after deinitialization.
    pub fn deinitialize(self: *RimeEngine) void {
        if (!self.active) return;
        self.api.join_maintenance_thread.?();
        var ids = self.sessions.keyIterator();
        while (ids.next()) |id| _ = self.api.destroy_session.?(id.*);
        self.sessions.deinit(self.allocator);
        self.api.finalize.?();
        self.workspace_guard.deinit();
        self.allocator.free(self.shared_dir);
        self.allocator.free(self.user_dir);
        self.active = false;
        runtime_owned.store(false, .release);
    }

    pub fn version(self: *const RimeEngine) core.Error![]const u8 {
        try self.ensureActive();
        return abi.string(self.api.get_version.?());
    }

    /// Explicit startup-only operation. No key handler calls this method.
    /// start_maintenance creates the librime worker; joining is for CLI startup.
    /// Verify a loaded schema and real candidates afterwards, not this bool alone.
    pub fn deploy(self: *RimeEngine) core.Error!void {
        try self.ensureActive();
        if (self.sessions.count() != 0) return error.MaintenanceInProgress;
        if (self.api.is_maintenance_mode.?() != 0) return error.MaintenanceInProgress;
        if (self.api.start_maintenance.?(1) == 0) return error.DeploymentFailed;
        self.api.join_maintenance_thread.?();
    }

    pub fn createSession(self: *RimeEngine) core.Error!core.SessionId {
        try self.ensureReady();
        const id = self.api.create_session.?();
        if (id == 0) return error.SessionCreationFailed;
        errdefer _ = self.api.destroy_session.?(id);
        try self.sessions.put(self.allocator, id, {});
        return @fromBackingInt(@intCast(id));
    }

    pub fn destroySession(self: *RimeEngine, session: core.SessionId) core.Error!void {
        try self.checkSession(session);
        if (self.api.destroy_session.?(@backingInt(session)) == 0) return error.InvalidSession;
        _ = self.sessions.remove(@backingInt(session));
    }

    pub fn processKey(self: *RimeEngine, session: core.SessionId, key: core.Key) core.Error!bool {
        try self.checkSession(session);
        return self.api.process_key.?(@backingInt(session), key.code, key.modifiers) != 0;
    }

    /// Own a validated copy of this session's raw composition, not editor text.
    pub fn getInput(self: *RimeEngine, session: core.SessionId) core.Error![]u8 {
        try self.checkSession(session);
        const get = try abi.require(self.api, "get_input");
        return self.allocator.dupe(u8, try abi.utf8String(get(@backingInt(session))));
    }

    /// Deep-copy data before freeing the foreign allocation, including OOM paths.
    pub fn getContext(self: *RimeEngine, session: core.SessionId) core.Error!core.Context {
        try self.checkSession(session);
        var ctx = abi.initStruct(c.RimeContext);
        if (self.api.get_context.?(@backingInt(session), &ctx) == 0) return error.ContextUnavailable;
        defer _ = self.api.free_context.?(&ctx);
        if (ctx.menu.num_candidates < 0 or ctx.menu.page_no < 0 or ctx.menu.page_size < 0 or
            ctx.menu.highlighted_candidate_index < 0 or ctx.composition.cursor_pos < 0 or
            ctx.composition.sel_start < 0 or ctx.composition.sel_end < 0)
            return error.InvalidContext;
        const count: usize = @intCast(ctx.menu.num_candidates);
        if (count > 0 and ctx.menu.candidates == null) return error.InvalidContext;
        const preedit = try self.allocator.dupe(u8, try abi.utf8String(ctx.composition.preedit));
        errdefer self.allocator.free(preedit);
        const candidates = try self.allocator.alloc(core.Candidate, count);
        var initialized: usize = 0;
        errdefer {
            for (candidates[0..initialized]) |candidate| {
                self.allocator.free(candidate.text);
                self.allocator.free(candidate.comment);
            }
            self.allocator.free(candidates);
        }
        for (candidates, 0..) |*dest, i| {
            const src = ctx.menu.candidates[i];
            const text = try self.allocator.dupe(u8, try abi.utf8String(src.text));
            errdefer self.allocator.free(text);
            const comment = try self.allocator.dupe(u8, try abi.utf8String(src.comment));
            dest.* = .{ .text = text, .comment = comment };
            initialized += 1;
        }
        return .{
            .allocator = self.allocator,
            .preedit = preedit,
            .cursor = @intCast(ctx.composition.cursor_pos),
            .selection_start = @intCast(ctx.composition.sel_start),
            .selection_end = @intCast(ctx.composition.sel_end),
            .candidates = candidates,
            .page = @intCast(ctx.menu.page_no),
            .page_size = @intCast(ctx.menu.page_size),
            .is_last_page = ctx.menu.is_last_page != 0,
            .highlighted = @intCast(ctx.menu.highlighted_candidate_index),
        };
    }

    /// Returns an owned context; candidates are a view into that same snapshot.
    pub fn getCandidates(self: *RimeEngine, session: core.SessionId) core.Error!core.Context {
        return self.getContext(session);
    }

    /// Indices are zero-based on the visible page, never global candidate indices.
    pub fn selectCandidate(self: *RimeEngine, session: core.SessionId, index: usize) core.Error!void {
        try self.checkSession(session);
        const select = try abi.require(self.api, "select_candidate_on_current_page");
        var ctx = try self.getContext(session);
        defer ctx.deinit();
        if (index >= ctx.candidates.len) return error.CandidateOutOfRange;
        if (select(@backingInt(session), index) == 0) return error.CandidateSelectionFailed;
    }

    pub fn changePage(self: *RimeEngine, session: core.SessionId, direction: core.PageDirection) core.Error!bool {
        try self.checkSession(session);
        const change = try abi.require(self.api, "change_page");
        return change(@backingInt(session), @intFromBool(direction == .previous)) != 0;
    }

    /// Caller owns the returned UTF-8 allocation and frees it with self.allocator.
    pub fn getCommit(self: *RimeEngine, session: core.SessionId) core.Error!?[]u8 {
        try self.checkSession(session);
        var commit = abi.initStruct(c.RimeCommit);
        if (self.api.get_commit.?(@backingInt(session), &commit) == 0) return null;
        defer _ = self.api.free_commit.?(&commit);
        return try self.allocator.dupe(u8, try abi.utf8String(commit.text));
    }

    pub fn commitComposition(self: *RimeEngine, session: core.SessionId) core.Error!bool {
        try self.checkSession(session);
        const commit = try abi.require(self.api, "commit_composition");
        return commit(@backingInt(session)) != 0;
    }

    pub fn clearComposition(self: *RimeEngine, session: core.SessionId) core.Error!void {
        try self.checkSession(session);
        // In pinned librime, the active switcher reports schema ".default".
        // Its clear_composition only aborts the underlying engine composition.
        // This bounded caller-owned buffer compares the complete ID and NUL;
        // strncpy may omit NUL for longer schema IDs, so never scan it as a C string.
        var schema: [9]u8 = undefined;
        if (self.api.get_current_schema.?(@backingInt(session), &schema, schema.len) == 0)
            return error.ContextUnavailable;
        self.api.clear_composition.?(@backingInt(session));
        if (std.mem.eql(u8, &schema, ".default\x00")) {
            // Discard underlying text first. This fixed control event then exits
            // the switcher; it contains no client characters and cannot select
            // a schema or commit the discarded composition.
            _ = self.api.process_key.?(@backingInt(session), core.Key.escape.code, 0);
        }
    }

    pub fn selectSchema(self: *RimeEngine, session: core.SessionId, schema: [:0]const u8) core.Error!void {
        try self.checkSession(session);
        if (schema.len == 0 or std.mem.indexOfScalar(u8, schema, 0) != null) return error.SchemaUnavailable;
        const open = try abi.require(self.api, "schema_open");
        const close = try abi.require(self.api, "config_close");
        const get = try abi.require(self.api, "config_get_cstring");
        var config = std.mem.zeroes(c.RimeConfig);
        if (open(schema, &config) == 0) return error.SchemaUnavailable;
        defer _ = close(&config);
        // librime 1.18's select_schema returns true even for nonexistent data.
        // Check a loaded schema's identity before changing the live session.
        const actual = get(&config, "schema/schema_id");
        if (actual == null or !std.mem.eql(u8, abi.string(actual), schema)) return error.SchemaUnavailable;
        // ApplySchema resets the underlying composition, but does not deactivate
        // an open switcher. Validate first so invalid requests preserve it.
        try self.clearComposition(session);
        if (self.api.select_schema.?(@backingInt(session), schema) == 0) return error.SchemaUnavailable;
    }

    /// Borrowed NUL-terminated name; librime returns a scalar with no allocation.
    pub fn getOption(self: *RimeEngine, session: core.SessionId, option: [:0]const u8) core.Error!bool {
        try self.checkSession(session);
        const get = try abi.require(self.api, "get_option");
        return get(@backingInt(session), option) != 0;
    }

    pub fn setOption(self: *RimeEngine, session: core.SessionId, option: [:0]const u8, value: bool) core.Error!void {
        try self.checkSession(session);
        self.api.set_option.?(@backingInt(session), option, @intFromBool(value));
    }

    fn ensureActive(self: *const RimeEngine) core.Error!void {
        if (!self.active) return error.NotInitialized;
    }

    fn ensureReady(self: *const RimeEngine) core.Error!void {
        try self.ensureActive();
        if (self.api.is_maintenance_mode.?() != 0) return error.MaintenanceInProgress;
    }

    fn checkSession(self: *const RimeEngine, session: core.SessionId) core.Error!void {
        try self.ensureReady();
        if (!self.sessions.contains(@backingInt(session))) return error.InvalidSession;
    }
};

comptime {
    core.validate(RimeEngine);
}
