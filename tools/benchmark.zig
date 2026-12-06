const std = @import("std");
const builtin = @import("builtin");
const inkora = @import("inkora");
const nanoui = @import("nanoui");
const candidate = @import("inkora_ui");
const Options = inkora.benchmark_options.Options;
const Clock = std.Io.Clock;
const Stamp = Clock.Timestamp;
const App = inkora.App(inkora.RimeEngine);
const Memory = @import("benchmark_memory.zig").Snapshot;

const usage =
    \\Inkora fixed-workload benchmark (macOS)
    \\  --profile bootstrap|ice  --schema inkora_pinyin|rime_ice|double_pinyin_flypy
    \\  --cycles 1..100000       Measured compositions (default: 1000)
    \\  --warmup 0..10000        Unmeasured compositions (default: 100)
    \\  --layout vertical|horizontal
    \\  --deployment in_process|isolated  Compile here (default) or in an exited helper
    \\  --memory-detail counters|regions  Optional own-task VM tag census (default: counters)
    \\  --output NEW.json       Exclusive, private report; existing files are refused
    \\Fresh private workspace, fixed fixtures only; no installed IME or settings changes.
    \\Offscreen timing excludes IMK transport, AppKit scheduling and screen presentation.
    \\
;

const Series = struct {
    // Owns this preallocated, pre-touched sample storage until deinit.
    values: []u64,
    len: usize = 0,
    fn init(gpa: std.mem.Allocator, capacity: usize) !Series {
        const values = try gpa.alloc(u64, capacity);
        @memset(values, 0);
        return .{ .values = values };
    }
    fn deinit(self: *Series, gpa: std.mem.Allocator) void {
        gpa.free(self.values);
    }
    fn add(self: *Series, value: u64) void {
        std.debug.assert(self.len < self.values.len);
        self.values[self.len] = value;
        self.len += 1;
    }
    fn summary(self: *Series) !inkora.timing.Summary {
        return inkora.timing.Summary.calculate(self.values[0..self.len]);
    }
};

const Metric = enum { process_key, snapshot_refresh, layout, key_to_layout, offscreen_render_readback, candidate_select_snapshot };
const metric_count = std.enums.values(Metric).len;
const Measurements = struct {
    series: [metric_count]Series,
    fn init(gpa: std.mem.Allocator, cycles: usize, keys: usize) !Measurements {
        var result: Measurements = undefined;
        var initialized: usize = 0;
        errdefer for (result.series[0..initialized]) |*item| item.deinit(gpa);
        for (&result.series, 0..) |*item, index| {
            item.* = try Series.init(gpa, if (index < 4) keys else cycles);
            initialized += 1;
        }
        return result;
    }
    fn deinit(self: *Measurements, gpa: std.mem.Allocator) void {
        for (&self.series) |*item| item.deinit(gpa);
    }
    fn add(self: *Measurements, metric: Metric, start: Stamp, end: Stamp) void {
        self.series[@backingInt(metric)].add(elapsed(start, end));
    }
};

const Sink = struct {
    expected: []const u8 = "",
    matched: bool = false,
    count: usize = 0,
    fn receive(ptr: *anyopaque, text: []const u8) void {
        const self: *Sink = @ptrCast(@alignCast(ptr));
        self.matched = std.mem.eql(u8, self.expected, text) and std.unicode.utf8ValidateSlice(text);
        self.count += 1;
    }
};

fn now(io: std.Io) Stamp {
    return .now(io, .awake);
}
fn elapsed(start: Stamp, end: Stamp) u64 {
    return @intCast(start.durationTo(end).raw.toNanoseconds());
}

fn prepareIsolated(init: std.process.Init, paths: *const inkora.cli.Paths, options: Options) !void {
    // paths.user was just created by this invocation, never supplied by the
    // operator. The helper exits and releases its guard before our runtime opens.
    // Captured helper text contains fixed diagnostic fixtures only; do not emit it.
    const directory = try std.process.executableDirPathAlloc(init.io, init.gpa);
    defer init.gpa.free(directory);
    const sibling = try std.fs.path.join(init.gpa, &.{ directory, "rime-probe" });
    defer init.gpa.free(sibling);
    const installed = present: {
        std.Io.Dir.cwd().access(init.io, sibling, .{}) catch break :present false;
        break :present true;
    };
    // Installed diagnostics use their sibling; Zig Build run artifacts use the
    // tracked helper dependency. Neither is selected through PATH or user input.
    const helper = if (installed) sibling else @import("benchmark_build").probe;
    const result = try std.process.run(init.gpa, init.io, .{
        .argv = &.{ helper, "--profile", @tagName(options.profile), "--schema", options.schema, "--shared-data", paths.shared, "--user-data", paths.user, "--repeat", "1" },
        .stdout_limit = .limited(64 * 1024),
        .stderr_limit = .limited(64 * 1024),
        .timeout = (std.Io.Timeout{ .duration = .{ .clock = .awake, .raw = .fromSeconds(120) } }).toDeadline(init.io),
    });
    defer init.gpa.free(result.stdout);
    defer init.gpa.free(result.stderr);
    if (!result.term.success()) return error.DeploymentHelperFailed;
}

// The autorelease pool is drained every composition, including on errors.
fn cycle(init: std.process.Init, app: *App, model: *inkora.CandidateModel, tester: *nanoui.ui.Tester, sink: *Sink, input: []const u8, metrics: ?*Measurements) !void {
    const pool = nanoui.objc.Pool.push();
    defer pool.pop();
    for (input) |byte| {
        const t0 = now(init.io);
        const handled = try app.processKey(.{ .code = byte });
        const t1 = now(init.io);
        try model.refresh();
        const t2 = now(init.io);
        tester.frame();
        const t3 = now(init.io);
        if (metrics) |m| {
            m.add(.process_key, t0, t1);
            m.add(.snapshot_refresh, t1, t2);
            m.add(.layout, t2, t3);
            m.add(.key_to_layout, t0, t3);
        }
        if (!handled or model.error_name != null or !model.visible()) return error.InvalidComposition;
    }
    const ctx = model.context orelse return error.MissingContext;
    if (ctx.candidates.len == 0) return error.NoCandidates;
    const selected = ctx.candidates[0].text;
    if (!std.unicode.utf8ValidateSlice(selected) or !tester.hasText(selected)) return error.CandidateNotLaidOut;
    if (tester.ctx.animating or tester.ctx.frame_in != null) return error.UnexpectedFrameTimer;
    const r0 = now(init.io);
    const pixels = try tester.render(init.gpa);
    const valid_pixels = pixels.bytes.len > 0;
    pixels.deinit(init.gpa);
    const r1 = now(init.io);
    if (!valid_pixels) return error.EmptyRender;
    if (metrics) |m| m.add(.offscreen_render_readback, r0, r1);

    // refresh calls the commit sink before releasing the previous context;
    // this expected string is borrowed only until perform returns.
    sink.expected = selected;
    sink.matched = false;
    const previous_count = sink.count;
    const c0 = now(init.io);
    model.perform(.{ .select = 0 });
    const c1 = now(init.io);
    sink.expected = "";
    if (metrics) |m| m.add(.candidate_select_snapshot, c0, c1);
    if (model.error_name != null or !sink.matched or sink.count != previous_count + 1 or model.visible()) return error.CommitMismatch;
    tester.frame();
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const options = try Options.parse(args[1..]);
    var buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &output.interface;
    if (options.help) {
        try writer.writeAll(usage);
        return writer.flush();
    }
    // Reserve the destination before deployment or other expensive work. Never
    // truncate a report or open an operator-supplied workspace for this tool.
    var report_file: ?std.Io.File = null;
    if (options.output) |path| report_file = try std.Io.Dir.cwd().createFile(init.io, path, .{ .exclusive = true, .permissions = .fromMode(0o600) });
    defer if (report_file) |file| file.close(init.io);
    // Pre-touch all bounded census storage before the first sample; it remains
    // part of this diagnostic process through the final teardown observation.
    var memory: [8]Memory = @splat(.{});
    const include_regions = options.memory_detail == .regions;
    try memory[0].read(init.io, "process_start", include_regions);
    const engine_options: inkora.cli.Options = .{ .profile = options.profile, .schema = options.schema };
    var paths = try inkora.cli.Paths.init(init, engine_options, true);
    defer paths.deinit();
    var helper_prepare_ns: u64 = 0;
    if (options.deployment == .isolated) {
        const helper_start = now(init.io);
        try prepareIsolated(init, &paths, options);
        helper_prepare_ns = elapsed(helper_start, now(init.io));
    }
    const e0 = now(init.io);
    var engine = try inkora.RimeEngine.initialize(init.gpa, .{ .io = init.io, .shared_data_dir = paths.shared, .user_data_dir = paths.user, .required_modules = engine_options.requiredModules() });
    defer engine.deinitialize();
    const e1 = now(init.io);
    const version = try init.gpa.dupe(u8, try engine.version());
    defer init.gpa.free(version);
    if (options.deployment == .in_process) try engine.deploy();
    const e2 = now(init.io);
    var app = try App.init(&engine, options.schema);
    defer app.deinit();
    const e3 = now(init.io);
    try memory[1].read(init.io, "runtime_ready", include_regions);
    const fixtures: [3][]const u8 = if (std.mem.eql(u8, options.schema, "double_pinyin_flypy")) .{ "nihc", "vsgo", "uijp" } else .{ "nihao", "zhongguo", "shijie" };
    var keys: usize = 0;
    for (0..options.cycles) |index| keys += fixtures[index % fixtures.len].len;
    var metrics = try Measurements.init(init.gpa, options.cycles, keys);
    defer metrics.deinit(init.gpa);
    var overhead: [1000]u64 = undefined;
    for (&overhead) |*value| {
        const a = now(init.io);
        const b = now(init.io);
        value.* = elapsed(a, b);
    }
    var sink: Sink = .{};
    var ui_init_ns: u64 = 0;
    var measured_ns: u64 = 0;
    {
        const pool = nanoui.objc.Pool.push();
        defer pool.pop();
        var model = try inkora.CandidateModel.init(init.gpa, inkora.CandidateDriver.fromApp(inkora.RimeEngine, &app));
        defer model.deinit();
        model.on_commit = .{ .ptr = &sink, .call = Sink.receive };
        var view: candidate.CandidateWindow = .{ .model = &model, .settings = .{ .layout = options.layout, .appearance = .light } };
        var tester: nanoui.ui.Tester = undefined;
        const ui_start = now(init.io);
        try tester.init(init.gpa, view.asView(), .{ .width = 640, .height = 360, .scale = 2 });
        defer tester.deinit();
        ui_init_ns = elapsed(ui_start, now(init.io));
        try memory[2].read(init.io, "ui_ready_and_samples_allocated", include_regions);
        for (0..options.warmup) |index| try cycle(init, &app, &model, &tester, &sink, fixtures[index % fixtures.len], null);
        try memory[3].read(init.io, "after_warmup", include_regions);
        const start = now(init.io);
        for (0..options.cycles) |index| {
            try cycle(init, &app, &model, &tester, &sink, fixtures[index % fixtures.len], &metrics);
            if (index + 1 == (options.cycles + 1) / 2) try memory[4].read(init.io, "measurement_halfway", include_regions);
        }
        measured_ns = elapsed(start, now(init.io));
        try memory[5].read(init.io, "after_measurement", include_regions);
    }
    try memory[6].read(init.io, "after_ui_teardown", include_regions);
    app.deinit();
    engine.deinitialize();
    try memory[7].read(init.io, "after_runtime_teardown", include_regions);
    const MetricReport = struct { metric: Metric, timing: inkora.timing.Summary };
    var timings: [metric_count]MetricReport = undefined;
    for (std.enums.values(Metric)) |metric| timings[@backingInt(metric)] = .{ .metric = metric, .timing = try metrics.series[@backingInt(metric)].summary() };
    const json = try std.json.Stringify.valueAlloc(init.gpa, .{
        .format_version = 3,
        .profile = options.profile,
        .schema = options.schema,
        .layout = options.layout,
        .deployment = options.deployment,
        .memory_detail = options.memory_detail,
        .memory_snapshot_storage_bytes = @sizeOf(@TypeOf(memory)),
        .helper_validated_compositions = @as(usize, if (options.deployment == .isolated) 1 else 0),
        .zig = builtin.zig_version_string,
        .optimization = @tagName(builtin.mode),
        .arch = @tagName(builtin.cpu.arch),
        .os = @tagName(builtin.os.tag),
        .librime = version,
        .fixture_set = "fixed-three-compositions-v1",
        .warmup_compositions = options.warmup,
        .measured_compositions = options.cycles,
        .measured_keys = keys,
        .validated_commits = sink.count,
        .clock = "awake / CLOCK_UPTIME_RAW; nanoseconds; nearest-rank percentiles; no trimming",
        .clock_resolution_ns = (try Clock.awake.resolution(init.io)).toNanoseconds(),
        .clock_pair_overhead = try inkora.timing.Summary.calculate(&overhead),
        .startup = .{ .helper_prepare_ns = helper_prepare_ns, .initialize_ns = elapsed(e0, e1), .deploy_ns = if (options.deployment == .in_process) elapsed(e1, e2) else 0, .session_ns = elapsed(e2, e3), .ui_init_ns = ui_init_ns },
        .measurement_wall_ns = measured_ns,
        .measurement_memory_query_ns = memory[4].query_duration_ns,
        .viewport = .{ .width_points = 640, .height_points = 360, .scale = 2 },
        .timings = timings,
        .memory = &memory,
        .scope = "Fresh private workspace; one runtime/session; fixed fixtures; per-composition autorelease pool. Memory includes diagnostic storage, native caches and Metal. Optional VM walks are non-atomic and outside individual timing samples; midpoint query remains in measurement_wall_ns. Region page sums may count shared/aliased objects and do not equal RSS, physical footprint or private heap. External-pager totals overlap tag totals. No addresses, mapped filenames or memory contents are retained. Offscreen render includes synchronous GPU readback. Excludes IMK transport, AppKit scheduling, vsync, screen presentation and human input. Not a leak proof or release gate.",
    }, .{ .whitespace = .indent_2 });
    defer init.gpa.free(json);
    if (report_file) |file| {
        var report_buffer: [4096]u8 = undefined;
        var report_output = file.writer(init.io, &report_buffer);
        try report_output.interface.writeAll(json);
        try report_output.interface.writeByte('\n');
        try report_output.interface.flush();
        try writer.print("PASS: {d} fixed conversions, {d} measured keys; report: {s}\n", .{ sink.count, keys, options.output.? });
    } else {
        try writer.writeAll(json);
        try writer.writeByte('\n');
    }
    try writer.flush();
}
