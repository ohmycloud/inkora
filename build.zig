const std = @import("std");
const builtin = @import("builtin");

pub fn build(b: *std.Build) void {
    if (!std.mem.eql(u8, builtin.zig_version_string, "0.17.1"))
        @panic("Inkora requires Zig 0.17.1; see .zigversion");

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const prefix = b.option([]const u8, "rime-prefix", "librime 1.18.0 prefix (otherwise use pkg-config rime)");
    const android_sysroot = b.option([]const u8, "android-sysroot", "Prepared NDK sysroot for the arm64 Android mobile core");
    const java_home = b.option([]const u8, "java-home", "Host-architecture JDK directory for Android diagnostics");
    const android_jar = b.option([]const u8, "android-jar", "Android framework jar for check-android (type checking only)");
    const ios_sdk = b.option([]const u8, "ios-sdk", "Installed Apple SDK for the arm64 iOS static mobile core");
    const is_ios = target.result.os.tag == .ios;
    const ios_platform = b.option(enum { iphonesimulator, iphoneos }, "ios-platform", "SDK for the unsigned iOS App/keyboard build") orelse .iphonesimulator;
    if (is_ios and (ios_sdk == null or prefix == null or target.result.cpu.arch != .aarch64))
        @panic("iOS mobile-core requires arm64, -Dios-sdk and a target-specific -Drime-prefix; see docs/ios.md");
    if (target.result.abi.isAndroid() and (android_sysroot == null or prefix == null or target.result.cpu.arch != .aarch64))
        @panic("Android mobile-core requires arm64, -Dandroid-sysroot and a target-specific -Drime-prefix; see docs/android.md");
    const translated = b.addTranslateC(.{
        .root_source_file = b.path("src/engines/rime/rime.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = !target.result.abi.isAndroid() and !is_ios,
    });
    if (target.result.abi.isAndroid()) {
        translated.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ android_sysroot.?, "usr/include" }) });
        translated.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ android_sysroot.?, "usr/include/aarch64-linux-android" }) });
    }
    if (is_ios) translated.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ ios_sdk.?, "usr/include" }) });
    if (prefix) |p| {
        translated.addIncludePath(.{ .cwd_relative = b.pathJoin(&.{ p, "include" }) });
    } else {
        translated.linkSystemLibrary("rime", .{ .use_pkg_config = .force });
    }

    const inkora = b.addModule("inkora", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    inkora.addImport("rime_c", translated.createModule());
    if (prefix) |p| {
        inkora.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ p, "lib" }) });
        if (!target.result.abi.isAndroid() and !is_ios) inkora.addRPath(.{ .cwd_relative = b.pathJoin(&.{ p, "lib" }) });
        inkora.linkSystemLibrary("rime", .{ .use_pkg_config = .no });
    } else {
        inkora.linkSystemLibrary("rime", .{ .use_pkg_config = .force });
    }

    const mobile = b.addLibrary(.{
        .name = "inkora_mobile",
        .linkage = if (is_ios) .static else .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/mobile/bridge.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "inkora", .module = inkora }},
        }),
    });
    if (is_ios) {
        const sdk = ios_sdk.?;
        const libc = b.addWriteFiles().add("ios-libc.txt", b.fmt(
            \\include_dir={0s}/usr/include
            \\sys_include_dir={0s}/usr/include
            \\crt_dir={0s}/usr/lib
            \\msvc_lib_dir=
            \\kernel32_lib_dir=
            \\cc_dir=
            \\darwin_sdk_dir={0s}
            \\
        , .{sdk}));
        mobile.setLibCFile(libc);
        mobile.use_llvm = true;
        inkora.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/lib" }) });
        inkora.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System/Library/Frameworks" }) });
    }
    if (target.result.abi.isAndroid()) {
        const sysroot = android_sysroot.?;
        const api = target.result.os.version_range.linux.android;
        if (api < 29) @panic("Inkora Android requires API 29 or later");
        const lib_dir = b.pathJoin(&.{ sysroot, "usr/lib/aarch64-linux-android", b.fmt("{d}", .{api}) });
        const libc = b.addWriteFiles().add("android-libc.txt", b.fmt(
            \\include_dir={0s}/usr/include
            \\sys_include_dir={0s}/usr/include/aarch64-linux-android
            \\crt_dir={1s}
            \\msvc_lib_dir=
            \\kernel32_lib_dir=
            \\cc_dir={1s}
            \\darwin_sdk_dir=
            \\
        , .{ sysroot, lib_dir }));
        mobile.setLibCFile(libc);
        mobile.root_module.addIncludePath(b.path("include"));
        mobile.root_module.addCSourceFile(.{ .file = b.path("src/platform/android/jni.c"), .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" } });
        mobile.use_llvm = true;
        mobile.use_lld = true;
        mobile.link_z_max_page_size = 16384;
        mobile.build_id = .sha1;
    }
    mobile.installHeader(b.path("include/inkora_mobile.h"), "inkora_mobile.h");
    const install_mobile = b.addInstallArtifact(mobile, .{});
    b.step("mobile-core", "Build the thread-confined shared-core C ABI for a mobile host").dependOn(&install_mobile.step);
    if (is_ios) {
        // iOS exposes only the implemented static core; host tools cannot run here.
        b.default_step.dependOn(&install_mobile.step);
        return;
    }
    const mobile_wire_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/mobile/wire.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "inkora", .module = inkora }},
    }) });
    const test_mobile = b.step("test-mobile", "Verify the mobile wire protocol and real-engine C ABI ownership");
    test_mobile.dependOn(&b.addRunArtifact(mobile_wire_tests).step);
    const mobile_abi_test = b.addExecutable(.{ .name = "mobile-abi-test", .root_module = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    mobile_abi_test.root_module.addIncludePath(b.path("include"));
    mobile_abi_test.root_module.addCSourceFile(.{ .file = b.path("tests/mobile_abi.c"), .flags = &.{ "-Wall", "-Wextra", "-Werror" } });
    mobile_abi_test.root_module.linkLibrary(mobile);
    const run_mobile_abi = b.addRunArtifact(mobile_abi_test);
    run_mobile_abi.addDirectoryArg(b.path("resources/schemas"));
    test_mobile.dependOn(&run_mobile_abi.step);
    if (target.result.os.tag == .macos) {
        const android_host = b.addSystemCommand(&.{"python3"});
        android_host.addFileArg(b.path("tools/test_android_host.py"));
        android_host.addArg("--core-library");
        android_host.addArtifactArg(mobile);
        if (java_home) |home_path| android_host.addArgs(&.{ "--java-home", home_path });
        android_host.has_side_effects = true;
        b.step("test-android-host", "Exercise real Rime through JNI and editor lifecycle without installing an input source").dependOn(&android_host.step);
        const ios_host = b.addSystemCommand(&.{"python3"});
        ios_host.addFileArg(b.path("tools/test_ios_host.py"));
        ios_host.addArg("--core-library");
        ios_host.addArtifactArg(mobile);
        ios_host.has_side_effects = true;
        b.step("test-ios-host", "Verify Foundation/controller/precompiled-profile behavior through real Rime").dependOn(&ios_host.step);
        const ios_build = b.addSystemCommand(&.{"python3"});
        ios_build.addFileArg(b.path("tools/build_ios.py"));
        ios_build.addArgs(&.{ "--sdk", @tagName(ios_platform), "--host-core" });
        ios_build.addArtifactArg(mobile);
        ios_build.has_side_effects = true;
        b.step("ios", "Build an unsigned UIKit App and embedded keyboard; never install or enable").dependOn(&ios_build.step);
        const ios_package = b.addSystemCommand(&.{ "python3", "tools/ios_release.py", "package" });
        ios_package.addPassthruArgs();
        ios_package.has_side_effects = true;
        b.step("ios-package", "Package a device IPA; optional -- --sign for both App and keyboard").dependOn(&ios_package.step);
        const ios_deploy = b.addSystemCommand(&.{ "python3", "tools/ios_release.py", "deploy" });
        ios_deploy.addPassthruArgs();
        ios_deploy.has_side_effects = true;
        b.step("ios-deploy", "Explicit device deployment; -- --check only inspects, -- --build-only never installs").dependOn(&ios_deploy.step);
        const ios_release_tests = b.addSystemCommand(&.{ "python3", "-m", "unittest", "discover", "-s", "tests", "-p", "test_ios_release.py" });
        ios_release_tests.has_side_effects = true;
        b.step("test-ios-release", "Verify profile pairing, nested signing and deployment boundaries without installing").dependOn(&ios_release_tests.step);
        const ios_simulator = b.addSystemCommand(&.{"python3"});
        ios_simulator.addFileArg(b.path("tools/test_ios_simulator.py"));
        ios_simulator.addArg("--core-library");
        ios_simulator.addArtifactArg(mobile);
        ios_simulator.has_side_effects = true;
        b.step("test-ios-simulator", "Run standalone core fixtures in a workspace-owned Simulator without installing a keyboard").dependOn(&ios_simulator.step);
    }
    const android_check = b.addSystemCommand(&.{"python3"});
    android_check.addFileArg(b.path("tools/build_android.py"));
    android_check.addArg("--check-only");
    if (java_home) |home_path| android_check.addArgs(&.{ "--java-home", home_path });
    if (android_jar) |jar_path| android_check.addArgs(&.{ "--android-jar", jar_path });
    android_check.has_side_effects = true;
    b.step("check-android", "Compile Android service/setup/keyboard Java; no APK or device acceptance").dependOn(&android_check.step);
    const android_deploy = b.addSystemCommand(&.{ "python3", "tools/android_release.py" });
    android_deploy.addPassthruArgs();
    android_deploy.has_side_effects = true;
    b.step("android-deploy", "Build/sign/install/launch on one Android phone; -- --check or -- --build-only never installs").dependOn(&android_deploy.step);
    const android_release_tests = b.addSystemCommand(&.{ "python3", "-m", "unittest", "discover", "-s", "tests", "-p", "test_android_release.py" });
    android_release_tests.has_side_effects = true;
    b.step("test-android-release", "Verify Android deployment selection, integrity and failure boundaries without installing").dependOn(&android_release_tests.step);

    const cli = executable(b, inkora, target, optimize, "inkora-cli", "tools/cli.zig");
    const probe = executable(b, inkora, target, optimize, "rime-probe", "tools/rime_probe.zig");
    b.installArtifact(cli);
    b.installArtifact(probe);
    b.installDirectory(.{ .source_dir = b.path("resources/schemas"), .install_dir = .prefix, .install_subdir = "share/inkora/schemas" });
    b.installDirectory(.{ .source_dir = b.path("third_party/licenses"), .install_dir = .prefix, .install_subdir = "share/inkora/licenses" });

    const run_cli = b.addRunArtifact(cli);
    run_cli.addPassthruArgs();
    b.step("cli", "Run the interactive librime CLI (arguments after --)").dependOn(&run_cli.step);
    const run_probe = b.addRunArtifact(probe);
    run_probe.addPassthruArgs();
    b.step("rime-probe", "Deploy a private workspace and verify real candidates and commits").dependOn(&run_probe.step);
    const lookup = executable(b, inkora, target, optimize, "inkora-lookup", "tools/lookup.zig");
    b.installArtifact(lookup);
    const run_lookup = b.addRunArtifact(lookup);
    run_lookup.addPassthruArgs();
    b.step("lookup", "Query first-page local candidates as JSONL in a fresh workspace").dependOn(&run_lookup.step);
    const prepare_reranker = b.addSystemCommand(&.{ "python3", "tools/rerank_experiment.py", "prepare" });
    prepare_reranker.has_side_effects = true;
    b.step("prepare-reranker", "Explicitly fetch/hash-check pinned experimental model/code and build standalone C FFI").dependOn(&prepare_reranker.step);
    const rerank_experiment = b.addSystemCommand(&.{ "python3", "tools/rerank_experiment.py", "run" });
    rerank_experiment.addPassthruArgs();
    rerank_experiment.has_side_effects = true;
    b.step("rerank-experiment", "Offline fixed-pool model measurements; requires explicit prepare-reranker; never uses installed IME").dependOn(&rerank_experiment.step);
    const quality = executable(b, inkora, target, optimize, "inkora-quality", "tools/quality_probe.zig");
    b.installArtifact(quality);
    const run_quality = b.addRunArtifact(quality);
    run_quality.addPassthruArgs();
    b.step("quality-probe", "Measure fixed synthetic candidate recall without personal learning or commits").dependOn(&run_quality.step);
    const lookup_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("tools/lookup.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "inkora", .module = inkora }} }) });
    b.step("test-lookup", "Validate isolated query arguments and boundaries").dependOn(&b.addRunArtifact(lookup_tests).step);

    const prepare_ice = executable(b, inkora, target, optimize, "prepare-ice", "tools/prepare_ice.zig");
    const run_prepare_ice = b.addRunArtifact(prepare_ice);
    run_prepare_ice.addPassthruArgs();
    run_prepare_ice.has_side_effects = true;
    b.step("prepare-ice", "Explicitly prepare hash-pinned Ice data from --source PATH in a local cache").dependOn(&run_prepare_ice.step);

    const learning = executable(b, inkora, target, optimize, "inkora-learning", "tools/learning.zig");
    b.installArtifact(learning);
    const run_learning = b.addRunArtifact(learning);
    run_learning.addPassthruArgs();
    run_learning.has_side_effects = true;
    b.step("learning", "Offline Ice learning status, recoverable archive or exact restore in --user-data PATH").dependOn(&run_learning.step);

    const phrases = executable(b, inkora, target, optimize, "inkora-phrases", "tools/phrases.zig");
    b.installArtifact(phrases);
    const run_phrases = b.addRunArtifact(phrases);
    run_phrases.addPassthruArgs();
    run_phrases.has_side_effects = true;
    b.step("phrases", "Validate or explicitly import private phrase tables with an offline backup").dependOn(&run_phrases.step);

    const dictionaries = executable(b, inkora, target, optimize, "inkora-dictionaries", "tools/dictionaries.zig");
    b.installArtifact(dictionaries);
    const run_dictionaries = b.addRunArtifact(dictionaries);
    run_dictionaries.addPassthruArgs();
    run_dictionaries.has_side_effects = true;
    b.step("dictionaries", "List pinned optional dictionaries or explicitly download one with --download ID").dependOn(&run_dictionaries.step);

    const ice_check = executable(b, inkora, target, optimize, "inkora-ice-check", "tools/ice_check.zig");
    b.installArtifact(ice_check);
    const run_ice_check = b.addRunArtifact(ice_check);
    run_ice_check.addPassthruArgs();
    run_ice_check.has_side_effects = true;
    b.step("check-ice", "Verify both Ice schemas and plugins in a fresh isolated workspace").dependOn(&run_ice_check.step);

    const ime_config = executable(b, inkora, target, optimize, "inkora-ime-config", "tools/ime_config.zig");
    b.installArtifact(ime_config);
    const run_ime_config = b.addRunArtifact(ime_config);
    run_ime_config.addPassthruArgs();
    run_ime_config.has_side_effects = true;
    b.step("ime-config", "Generate and optionally verify a startup JSON without replacing existing files").dependOn(&run_ime_config.step);

    const unit = b.addTest(.{ .root_module = inkora });
    b.step("test", "Run ABI, ownership, core, and argument validation tests").dependOn(&b.addRunArtifact(unit).step);

    const integration = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/rime_integration.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "inkora", .module = inkora }},
    }) });
    b.step("test-integration", "Deploy real pinyin data and test independent sessions and commits").dependOn(&b.addRunArtifact(integration).step);

    const ice_integration = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/ice_integration.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "inkora", .module = inkora }},
    }) });
    b.step("test-ice", "Verify prepared Ice data with real full/Flypy, Lua, options and private phrases").dependOn(&b.addRunArtifact(ice_integration).step);

    const dictionary_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/dictionaries_integration.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "inkora", .module = inkora }},
    }) });
    const dictionary_fixtures = b.addOptions();
    dictionary_fixtures.addOption([]const u8, "root", b.option([]const u8, "dictionary-store", "Verified optional dictionary fixture store for test-dictionaries") orelse ".zig-cache/inkora-dictionary-fixtures");
    dictionary_tests.root_module.addOptions("dictionary_fixtures", dictionary_fixtures);
    b.step("test-dictionaries", "Verify explicitly downloaded packages, enable/disable and tamper refusal in private runtimes").dependOn(&b.addRunArtifact(dictionary_tests).step);

    if (target.result.os.tag == .macos) {
        const dependency = b.lazyDependency("nanoui", .{ .target = target, .optimize = optimize }) orelse return;
        const nanoui = dependency.module("nanoui");
        const ui_module = b.addModule("inkora_ui", .{
            .root_source_file = b.path("src/ui/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "inkora", .module = inkora }, .{ .name = "nanoui", .module = nanoui } },
        });
        ui_module.addAnonymousImport("brand_icon", .{ .root_source_file = b.path("resources/branding/wenxin/app-icon-256.png") });
        const build_info = b.addOptions();
        build_info.addOption([]const u8, "version", plistString("CFBundleShortVersionString"));
        build_info.addOption([]const u8, "build_number", plistString("CFBundleVersion"));
        const revision = switch (b.runFallible(&.{ "git", "describe", "--always", "--dirty" }, .{ .stderr_behavior = .ignore })) {
            .success => |value| std.mem.trim(u8, value, "\r\n"),
            else => "unknown",
        };
        const source_date = switch (b.runFallible(&.{ "git", "show", "-s", "--format=%cs", "HEAD" }, .{ .stderr_behavior = .ignore })) {
            .success => |value| std.mem.trim(u8, value, "\r\n"),
            else => "unknown",
        };
        build_info.addOption([]const u8, "revision", revision);
        build_info.addOption([]const u8, "source_date", source_date);
        build_info.addOption([]const u8, "mode", @tagName(optimize));
        ui_module.addOptions("build_info", build_info);
        const panel = b.createModule(.{
            .root_source_file = b.path("src/platform/macos/panel.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "inkora_ui", .module = ui_module }, .{ .name = "nanoui", .module = nanoui } },
        });
        const playground = executable(b, inkora, target, optimize, "ui-playground", "tools/ui_playground.zig");
        const benchmark = executable(b, inkora, target, optimize, "inkora-benchmark", "tools/benchmark.zig");
        benchmark.root_module.addImport("nanoui", nanoui);
        benchmark.root_module.addImport("inkora_ui", ui_module);
        const benchmark_build = b.addOptions();
        benchmark_build.addOptionPath("probe", probe.getEmittedBin());
        benchmark.root_module.addOptions("benchmark_build", benchmark_build);
        const memory_abi = b.addTranslateC(.{ .root_source_file = b.path("tools/benchmark_memory.h"), .target = target, .optimize = optimize });
        const memory_abi_module = memory_abi.createModule();
        benchmark.root_module.addImport("memory_abi", memory_abi_module);
        benchmark.root_module.addIncludePath(b.path("tools"));
        benchmark.root_module.addCSourceFile(.{ .file = b.path("tools/benchmark_memory.c") });
        b.installArtifact(benchmark);
        const run_benchmark = b.addRunArtifact(benchmark);
        run_benchmark.addPassthruArgs();
        run_benchmark.has_side_effects = true;
        b.step("benchmark", "Measure fixed real-engine workloads, layout, offscreen rendering and own-process memory").dependOn(&run_benchmark.step);
        const memory_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("tools/benchmark_memory.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }) });
        memory_tests.root_module.addImport("memory_abi", memory_abi_module);
        memory_tests.root_module.addIncludePath(b.path("tools"));
        memory_tests.root_module.addCSourceFile(.{ .file = b.path("tools/benchmark_memory.c"), .flags = &.{ "-Wall", "-Wextra", "-Werror" } });
        memory_tests.root_module.addCSourceFile(.{ .file = b.path("tests/benchmark_memory.c"), .flags = &.{ "-Wall", "-Wextra", "-Werror" } });
        b.step("test-benchmark", "Verify own-task VM mapping attribution and diagnostic report boundaries").dependOn(&b.addRunArtifact(memory_tests).step);
        playground.root_module.addImport("nanoui", nanoui);
        playground.root_module.addImport("inkora_ui", ui_module);
        playground.root_module.addImport("inkora_panel", panel);
        b.installArtifact(playground);
        const preferences = executable(b, inkora, target, optimize, "inkora-preferences", "tools/preferences.zig");
        preferences.root_module.addImport("nanoui", nanoui);
        preferences.root_module.addImport("inkora_ui", ui_module);
        preferences.root_module.addAnonymousImport("app_icon", .{ .root_source_file = b.path("resources/macos/icons/Inkora.icns") });
        b.installArtifact(preferences);
        const run_preferences = b.addRunArtifact(preferences);
        run_preferences.addPassthruArgs();
        run_preferences.has_side_effects = true;
        b.step("preferences", "Open auto-applying settings; snapshot and ordinary native checks are read-only").dependOn(&run_preferences.step);
        const run_ui = b.addRunArtifact(playground);
        run_ui.addPassthruArgs();
        b.step("ui-playground", "Run the nanoui candidate playground; --snapshot PATH renders offscreen").dependOn(&run_ui.step);
        const ui_tests = b.addTest(.{ .root_module = ui_module });
        b.step("test-ui", "Test candidate rendering, selection, themes, layout and placement offscreen").dependOn(&b.addRunArtifact(ui_tests).step);

        const imk = b.createModule(.{
            .root_source_file = b.path("src/platform/macos/imk.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "inkora", .module = inkora }, .{ .name = "nanoui", .module = nanoui }, .{ .name = "inkora_ui", .module = ui_module }, .{ .name = "inkora_panel", .module = panel } },
        });
        imk.addCSourceFile(.{ .file = b.path("src/platform/macos/client_boundary.m"), .flags = &.{ "-fno-objc-arc", "-fobjc-exceptions" } });
        imk.linkFramework("InputMethodKit", .{});
        imk.linkFramework("Carbon", .{});
        preferences.root_module.addImport("inkora_imk", imk);
        const doctor = executable(b, inkora, target, optimize, "inkora-doctor", "tools/doctor.zig");
        doctor.root_module.addImport("nanoui", nanoui);
        doctor.root_module.addImport("inkora_imk", imk);
        b.installArtifact(doctor);
        const run_doctor = b.addRunArtifact(doctor);
        run_doctor.addPassthruArgs();
        b.step("doctor", "Read-only installed version/path/configuration and endpoint diagnosis; -- --json").dependOn(&run_doctor.step);
        const ime = executable(b, inkora, target, optimize, "inkora-ime", "src/main.zig");
        ime.root_module.addImport("inkora_imk", imk);
        ime.root_module.addImport("nanoui", nanoui);
        b.installArtifact(ime);
        const imk_probe = executable(b, inkora, target, optimize, "imk-probe", "tools/imk_probe.zig");
        imk_probe.root_module.addImport("inkora_imk", imk);
        imk_probe.root_module.addImport("nanoui", nanoui);
        imk_probe.root_module.addCSourceFile(.{ .file = b.path("tools/imk_fault_client.m"), .flags = &.{ "-fno-objc-arc", "-fobjc-exceptions" } });
        imk_probe.root_module.addCSourceFile(.{ .file = b.path("tools/imk_native_text_client.m"), .flags = &.{ "-fno-objc-arc", "-fobjc-exceptions" } });
        const probe_bundle = b.step("imk-probe-files", "Assemble an isolated, unregistered IMK probe bundle");
        probe_bundle.dependOn(&b.addInstallArtifact(imk_probe, .{ .dest_dir = .{ .override = .{ .custom = "InkoraIMKProbe.app/Contents/MacOS" } }, .dest_sub_path = "Inkora" }).step);
        probe_bundle.dependOn(&b.addInstallFile(b.path("resources/macos/IMKProbe.plist"), "InkoraIMKProbe.app/Contents/Info.plist").step);
        const run_imk_probe = std.Build.Step.Run.create(b, "run bundled IMK probe");
        run_imk_probe.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "InkoraIMKProbe.app/Contents/MacOS/Inkora" } });
        run_imk_probe.step.dependOn(probe_bundle);
        run_imk_probe.addPassthruArgs();
        run_imk_probe.has_side_effects = true;
        b.step("imk-probe", "Exercise production controller state and Rime with local fixture carriers").dependOn(&run_imk_probe.step);

        const client_probe = executable(b, inkora, target, optimize, "imk-client-probe", "tools/imk_client_probe.zig");
        client_probe.root_module.addImport("nanoui", nanoui);
        client_probe.root_module.linkFramework("Carbon", .{});
        const client_bundle = b.step("imk-client-probe-files", "Assemble a real Cocoa client for installed-source testing");
        client_bundle.dependOn(&b.addInstallArtifact(client_probe, .{ .dest_dir = .{ .override = .{ .custom = "InkoraClientProbe.app/Contents/MacOS" } }, .dest_sub_path = "InkoraClientProbe" }).step);
        client_bundle.dependOn(&b.addInstallFile(b.path("resources/macos/ClientProbe.plist"), "InkoraClientProbe.app/Contents/Info.plist").step);
        client_bundle.dependOn(&b.addInstallFile(b.path("resources/diagnostics/ime-client.html"), "ime-client.html").step);
        const run_client = std.Build.Step.Run.create(b, "test installed Inkora from a real Cocoa client");
        run_client.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "InkoraClientProbe.app/Contents/MacOS/InkoraClientProbe" } });
        run_client.addPassthruArgs();
        run_client.step.dependOn(client_bundle);
        run_client.has_side_effects = true;
        b.step("imk-client-probe", "Test real Cocoa composition/panel/commit after manual Inkora selection").dependOn(&run_client.step);

        const restarter = executable(b, inkora, target, optimize, "inkora-restart", "tools/restart_ime.zig");
        restarter.root_module.addImport("nanoui", nanoui);
        restarter.root_module.addImport("inkora_imk", imk);
        b.installArtifact(restarter);
        const bundle_files = b.step("bundle-files", "Assemble the developer Inkora.app without registering it");
        const apply_helper = b.addInstallArtifact(restarter, .{ .dest_dir = .{ .override = .{ .custom = "Inkora.app/Contents/Helpers" } } });
        const sign_helper = b.addSystemCommand(&.{ "/usr/bin/codesign", "--force", "--sign", "-" });
        sign_helper.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "Inkora.app/Contents/Helpers/inkora-restart" } });
        sign_helper.step.dependOn(&apply_helper.step);
        sign_helper.has_side_effects = true;
        bundle_files.dependOn(&sign_helper.step);
        const preferences_dir = "Inkora.app/Contents/Applications/Inkora Settings.app";
        const preferences_files = b.step("preferences-files", "Assemble the native settings companion");
        preferences_files.dependOn(&b.addInstallArtifact(preferences, .{ .dest_dir = .{ .override = .{ .custom = preferences_dir ++ "/Contents/MacOS" } }, .dest_sub_path = "InkoraSettings" }).step);
        preferences_files.dependOn(&b.addInstallFile(b.path("resources/macos/Preferences.plist"), preferences_dir ++ "/Contents/Info.plist").step);
        preferences_files.dependOn(&b.addInstallFile(b.path("resources/macos/icons/Inkora.icns"), preferences_dir ++ "/Contents/Resources/Inkora.icns").step);
        const sign_preferences = b.addSystemCommand(&.{ "/usr/bin/codesign", "--force", "--sign", "-" });
        sign_preferences.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = preferences_dir } });
        sign_preferences.step.dependOn(preferences_files);
        sign_preferences.has_side_effects = true;
        bundle_files.dependOn(&sign_preferences.step);
        bundle_files.dependOn(&b.addInstallArtifact(ime, .{ .dest_dir = .{ .override = .{ .custom = "Inkora.app/Contents/MacOS" } }, .dest_sub_path = "Inkora" }).step);
        bundle_files.dependOn(&b.addInstallFile(b.path("resources/macos/Info.plist"), "Inkora.app/Contents/Info.plist").step);
        for ([_][]const u8{ "Inkora.icns", "InkoraTemplate.pdf", "InkoraSourceTemplate.tiff" }) |icon| {
            bundle_files.dependOn(&b.addInstallFile(b.path(b.fmt("resources/macos/icons/{s}", .{icon})), b.fmt("Inkora.app/Contents/Resources/{s}", .{icon})).step);
        }
        for ([_][]const u8{ "en", "zh-Hans", "zh-Hant" }) |locale| {
            bundle_files.dependOn(&b.addInstallFile(b.path("resources/macos/InfoPlist.strings"), b.fmt("Inkora.app/Contents/Resources/{s}.lproj/InfoPlist.strings", .{locale})).step);
        }
        bundle_files.dependOn(&b.addInstallDirectory(.{ .source_dir = b.path("resources/schemas"), .install_dir = .prefix, .install_subdir = "Inkora.app/Contents/Resources/schemas" }).step);
        // Explicitly prepared, hash-verified Ice bytes are bundled offline.
        // Builds never download a dictionary or modify an installed input source.
        bundle_files.dependOn(&b.addInstallDirectory(.{ .source_dir = b.path(@import("src/data/ice.zig").cache_path), .install_dir = .prefix, .install_subdir = "Inkora.app/Contents/Resources/ice" }).step);
        bundle_files.dependOn(&b.addInstallDirectory(.{ .source_dir = b.path("resources/themes"), .install_dir = .prefix, .install_subdir = "Inkora.app/Contents/Resources/themes" }).step);
        bundle_files.dependOn(&b.addInstallDirectory(.{ .source_dir = b.path("third_party/licenses"), .install_dir = .prefix, .install_subdir = "Inkora.app/Contents/Resources/licenses" }).step);
        bundle_files.dependOn(&b.addInstallFile(b.path("LICENSE"), "Inkora.app/Contents/Resources/licenses/Inkora-MIT.txt").step);
        const bundle_path: std.Build.LazyPath = .{ .relative = .{ .base = .install_prefix, .sub_path = "Inkora.app" } };
        const sign = b.addSystemCommand(&.{ "/usr/bin/codesign", "--force", "--sign", "-" });
        sign.addDirectoryArg(bundle_path);
        sign.has_side_effects = true;
        sign.step.dependOn(bundle_files);
        b.step("bundle", "Build and ad-hoc sign Inkora.app in the build prefix only").dependOn(&sign.step);
        const release_audit = b.addSystemCommand(&.{ "python3", "tools/release_audit.py" });
        release_audit.addDirectoryArg(bundle_path);
        release_audit.addPassthruArgs();
        release_audit.has_side_effects = true;
        release_audit.step.dependOn(&sign.step);
        b.step("release-audit", "Inventory Mach-O dependencies, Rime plugin candidates and signatures without installation").dependOn(&release_audit.step);
        const release_preflight = b.addSystemCommand(&.{ "python3", "tools/release_preflight.py" });
        release_preflight.addPassthruArgs();
        release_preflight.has_side_effects = true;
        b.step("release-preflight", "Read-only deployment/signature checks; pass an explicit staged .app after --").dependOn(&release_preflight.step);
        const portable_bundle = b.addSystemCommand(&.{ "python3", "tools/portable_bundle.py" });
        portable_bundle.addDirectoryArg(bundle_path);
        portable_bundle.addPassthruArgs();
        portable_bundle.has_side_effects = true;
        portable_bundle.step.dependOn(&sign.step);
        b.step("portable-bundle", "Stage a local bootstrap bundle with pinned notices; requires --output, optional --source-cache and --verify").dependOn(&portable_bundle.step);
        const test_release = b.addSystemCommand(&.{ "python3", "-m", "unittest", "discover", "-s", "tests", "-p", "test_portable_bundle.py" });
        test_release.has_side_effects = true;
        b.step("test-release", "Check portable staging, dependency materials, checksums and output guards").dependOn(&test_release.step);
        const lint = b.addSystemCommand(&.{ "/usr/bin/plutil", "-lint" });
        lint.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "Inkora.app/Contents/Info.plist" } });
        lint.step.dependOn(&sign.step);
        const verify_sign = b.addSystemCommand(&.{ "/usr/bin/codesign", "--verify", "--strict" });
        verify_sign.addDirectoryArg(bundle_path);
        verify_sign.step.dependOn(&lint.step);
        const verify_preferences = b.addSystemCommand(&.{ "/usr/bin/codesign", "--verify", "--strict" });
        verify_preferences.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = preferences_dir } });
        verify_preferences.step.dependOn(&sign.step);
        verify_sign.step.dependOn(&verify_preferences.step);
        const check_files = b.step("bundle-check-files", "Assemble an isolated, unregistered bundle-check carrier");
        check_files.dependOn(&b.addInstallArtifact(ime, .{ .dest_dir = .{ .override = .{ .custom = "InkoraBundleCheck.app/Contents/MacOS" } }, .dest_sub_path = "Inkora" }).step);
        check_files.dependOn(&b.addInstallFile(b.path("resources/macos/BundleCheck.plist"), "InkoraBundleCheck.app/Contents/Info.plist").step);
        const check_bundle = std.Build.Step.Run.create(b, "check Inkora bundle and isolated server startup");
        check_bundle.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "InkoraBundleCheck.app/Contents/MacOS/Inkora" } });
        check_bundle.addArg("--check-bundle");
        check_bundle.addDirectoryArg(bundle_path);
        check_bundle.addPassthruArgs();
        check_bundle.has_side_effects = true;
        check_bundle.step.dependOn(check_files);
        check_bundle.step.dependOn(&verify_sign.step);
        b.step("verify-bundle", "Lint/signature-check and probe bundle startup without installation").dependOn(&check_bundle.step);
        const installer = executable(b, inkora, target, optimize, "inkora-install", "tools/install_ime.zig");
        installer.root_module.addImport("nanoui", nanoui);
        installer.root_module.addImport("inkora_imk", imk);
        const install_ime = b.addRunArtifact(installer);
        install_ime.step.dependOn(&sign.step);
        install_ime.addArg("--bundle");
        install_ime.addDirectoryArg(bundle_path);
        install_ime.addPassthruArgs();
        install_ime.has_side_effects = true;
        b.step("install-ime", "Explicit opt-in only: -- --dry-run or -- --confirm-install; refuses overwrites").dependOn(&install_ime.step);
        const restart_ime = b.addRunArtifact(restarter);
        restart_ime.addPassthruArgs();
        restart_ime.has_side_effects = true;
        b.step("restart-ime", "Restart the installed user service only; optional -- --dry-run or --timeout SECONDS").dependOn(&restart_ime.step);
        const update_ime = b.addRunArtifact(restarter);
        update_ime.step.dependOn(&sign.step);
        update_ime.addArg("--update-from");
        update_ime.addDirectoryArg(bundle_path);
        update_ime.addPassthruArgs();
        update_ime.has_side_effects = true;
        b.step("update-ime", "Backed-up installed bundle update; requires -- --dry-run or --confirm-update").dependOn(&update_ime.step);
    }
}

fn plistString(comptime key: []const u8) []const u8 {
    const bytes = @embedFile("resources/macos/Preferences.plist");
    const token = "<key>" ++ key ++ "</key><string>";
    const begin = (std.mem.indexOf(u8, bytes, token) orelse @panic("Missing bundle metadata")) + token.len;
    const end = std.mem.indexOfScalarPos(u8, bytes, begin, '<') orelse @panic("Invalid bundle metadata");
    return bytes[begin..end];
}

fn executable(b: *std.Build, inkora: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.Optimize, name: []const u8, path: []const u8) *std.Build.Step.Compile {
    return b.addExecutable(.{ .name = name, .root_module = b.createModule(.{
        .root_source_file = b.path(path),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "inkora", .module = inkora }},
    }) });
}
