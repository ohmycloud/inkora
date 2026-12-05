# Performance and release engineering

Phase 6 engineering is in progress. These measurements establish a repeatable
development baseline, not acceptance of the release or every client environment.

## Reproduce the benchmark

```sh
zig build benchmark -Doptimize=safe -- --cycles 1000 --warmup 100 --output .zig-cache/bootstrap-new.json
zig build benchmark -Doptimize=safe -- --profile ice --cycles 1000 --warmup 100 --output .zig-cache/ice-new.json
zig build benchmark -Doptimize=safe -- --profile ice --deployment isolated --output .zig-cache/ice-prepared-new.json
zig build benchmark -Doptimize=safe -- --profile ice --schema double_pinyin_flypy --layout horizontal --output .zig-cache/flypy-new.json
```

Ice requires the existing pinned `prepare-ice` cache. Each invocation creates a
new probe workspace; it cannot select an existing user workspace or accept
arbitrary input. Reports are created exclusively with mode 0600. Existing files,
unknown options, incompatible profiles/schemas and excessive counts are refused.
A failed run may leave its reserved report empty; use a new destination. The
workspace remains available for inspection. No installed IME, personal
configuration, input source selection or other input method's data is accessed.

Use ReleaseSafe results for comparisons and run workloads serially after builds
finish. `--cycles` permits 1–100000 compositions, `--warmup` 0–10000, and
`--layout` vertical or horizontal. `zig build` installs the diagnostic executable
into the build prefix; it is not included in Inkora.app.

## Measurement boundaries

One process owns one real librime runtime and one core App session. Fresh-workspace
deployment finishes before any measured key handling. Fixed fixtures cycle through
`nihao`, `zhongguo`, `shijie`, or the corresponding Flypy spellings. There is no
human input, telemetry, global input injection or system-client connection.

The UI receives the production CandidateModel snapshots through core. Every
composition validates visible UTF-8 candidates, layout presence, the exact
candidate/commit match, one commit callback and an empty state after selection.
An error fails the run instead of producing successful timing data. The candidate
uses the Inkora light palette, default font settings, a 640×360 logical-point
viewport and 2× offscreen scale. Unexpected animation or frame timers fail.

| Metric | Timed interval |
|---|---|
| `process_key` | Core App key call through librime's public C ABI |
| `snapshot_refresh` | Owned context/commit snapshot refresh and old snapshot release |
| `layout` | nanoui CPU frame, text shaping/cache access and candidate layout |
| `key_to_layout` | One directly measured interval covering the three stages above |
| `offscreen_render_readback` | Final composition frame drawn to Metal, synchronous CPU pixel readback and buffer release |
| `candidate_select_snapshot` | Core selection, snapshot refresh and exact-commit callback |

Per-key metrics have one sample per key; rendering and selection have one sample
per measured composition. Rendering intermediate composition states is excluded.
Validation, statistics recording and the blank frame after commit are outside
these intervals. Total measured-loop wall time includes them. An autorelease
pool drains after every composition, including failures. The UI initialization
pool drains after renderer/text-cache teardown.

The monotonic `awake` clock uses CLOCK_UPTIME_RAW on this host. Samples are integer
nanoseconds; quantiles use nearest rank without trimming or interpolation. Min,
median, P95, P99, max and mean are retained. Clock-pair overhead is reported
separately and is not subtracted. Sample storage is preallocated and touched
before warmup. No percentile is calculated by adding stage percentiles.

`--deployment in_process` is the default first-deployment workload.
`--deployment isolated` creates its own new workspace, prepares it with the
tracked `rime-probe` helper, waits for that process to exit, then initializes the
measured runtime without deployment. The helper performs one fixed validation
conversion; reports count it separately. It never receives an operator-supplied
workspace. Captured helper buffers are freed before initialization; output is
bounded and preparation has a 120-second deadline. Only the diagnostic process's
own task counters are sampled, excluding the helper. Installed diagnostics use
the sibling `rime-probe`; Zig Build run artifacts use their tracked build helper.

Startup measurements cover runtime initialization, deployment bookkeeping,
session creation and UI initialization. They exclude Paths creation and the Ice
source-manifest validation that precede runtime initialization. A fresh workspace
does not imply an empty OS filesystem cache. These are not cold-boot results.

**No result here is key-to-screen latency.** IMK transport, an external editor,
AppKit scheduling, display refresh, vsync and physical presentation are excluded.
The offscreen readback workload is intentionally synchronous and differs from
production presentation. Rendering every final composition also changes cache,
power and scheduling behavior relative to ordinary typing.

## Observed baseline — 2026-12-04

Host: Apple M2, 24 GiB RAM, macOS 27.2.1 (26B131), arm64, Zig 0.17.1,
ReleaseSafe, librime 1.18.0. Builds finished before the seven serial runs.
Ordinary desktop activity was not controlled. Each normal run had 100 warmup and
1000 measured compositions: 6332 full-pinyin keys or 4000 Flypy keys. All 6600
normal-run commits matched; the separate stress run validated another 11000.

| Profile / layout | Key call P95, ms | Snapshot P95, ms | Layout P95, ms | Key to layout P95, ms | Offscreen P95, ms |
|---|---:|---:|---:|---:|---:|
| Bootstrap / vertical | 0.0272 | 0.0113 | 0.0125 | 0.0458 | 2.5658 |
| Bootstrap / horizontal | 0.0239 | 0.0105 | 0.0132 | 0.0416 | 2.2357 |
| Ice full / vertical | 0.4437 | 0.3297 | 0.0129 | 0.6119 | 2.8032 |
| Ice full / horizontal | 0.4343 | 0.3182 | 0.0135 | 0.5951 | 2.5650 |
| Ice Flypy / vertical | 0.2630 | 0.0708 | 0.0131 | 0.3177 | 2.2498 |
| Ice Flypy / horizontal | 0.2522 | 0.0706 | 0.0131 | 0.3079 | 2.1910 |

The separate Ice full/vertical stress run used 1000 warmup and 10000 measured
compositions, 63332 measured keys and 46.31 seconds of measured-loop wall time.
Key-to-layout P95 was 0.6103 ms and offscreen P95 2.9579 ms. The project target of
core short-pinyin P95 below 5 ms is met for these fixed samples. This does not
accept arbitrary long compositions, tail behavior in other workloads, on-screen
latency or a different machine.

The complete seven reports, binary/source fingerprints, host metadata and bounded
heap observations are retained in [performance-baseline.json](performance-baseline.json).
Original reports, logs and the measured diagnostic binary are in
`.zig-cache/inkora-performance-20261204/`. Fingerprints identify an uncommitted
workspace, not a Git release revision. Timings from native leak-tool runs are
excluded from the baseline.
The later isolated-deployment comparison has its own source and both executable
fingerprints in that JSON file. Version-1 baseline sources and the measured
executable are retained in the diagnostic evidence directory; version-2 binaries
are retained under its `isolated-v2/` directory.

## Memory and native heap observations

The helper queries only its own task with `task_info(TASK_VM_INFO)` and
`getrusage(RUSAGE_SELF)`. It records resident size, physical footprint and
lifetime peak RSS in bytes at eight stages, through UI and runtime teardown.
These are different counters: file-backed mappings, shared pages, native caches,
allocator retention, Metal allocations and preallocated diagnostic storage can
affect them differently. RSS is not a measurement of leaked or private heap bytes.

| Workload, end of measurement | RSS, MiB | Physical footprint, MiB |
|---|---:|---:|
| Bootstrap / vertical, 1000 | 66.84 | 50.19 |
| Bootstrap / horizontal, 1000 | 67.84 | 51.13 |
| Ice full / vertical, 1000 | 633.09 | 120.25 |
| Ice full / horizontal, 1000 | 674.00 | 160.99 |
| Ice Flypy / vertical, 1000 | 637.25 | 127.80 |
| Ice Flypy / horizontal, 1000 | 637.64 | 127.61 |
| Ice full / vertical, 10000 | 599.11 | 55.38 |

These processes compiled fresh dictionaries before measuring. They do not isolate
already-deployed startup or establish everyday installed-IME memory use. In the
stress run, footprint was 107.83 MiB after warmup, 54.83 halfway, 55.38 at the end
and 36.97 after runtime teardown. The observations do not show sustained growth
over this bounded loop, but do not prove stability over hours or other workloads.
Attribute mappings and heap retention before proposing memory optimizations.

A later version-2 comparison measured prepared-workspace loading separately,
with 100 warmup plus 1000 measured compositions for each profile, vertical layout.
Each helper compiled a fresh private workspace and exited before the measured
runtime initialized; these are separate-process measurements, not an engine
restart in the dictionary compiler's retained heap. All 3300 parent commits and
the three helper validation commits matched. These desktop observations still
do not measure the installed IME service or every app's native presentation.

| Prepared profile | Runtime-ready RSS / footprint, MiB | End RSS / footprint, MiB | Key-to-layout P95, ms |
|---|---:|---:|---:|
| Bootstrap | 13.20 / 3.63 | 47.44 / 30.78 | 0.0500 |
| Ice full | 18.17 / 7.66 | 63.42 / 40.03 | 0.5813 |
| Ice Flypy | 18.09 / 7.58 | 58.55 / 38.11 | 0.3090 |

Footprint rose by 0.12, 0.33 and 0.14 MiB respectively between warmup and the end
of these 1000-composition runs. The comparison separates first-deployment memory
from prepared-workspace input behavior. It does not attribute every native
allocation or establish a production memory budget. It also does not change
production startup/deployment behavior.

`leaks --atExit` was also run separately for bootstrap and Ice, each with 10
warmup plus 100 measured conversions, including UI render/teardown. Both reported
zero leaks. Both warned that the process was restricted and only readonly memory
could be shown/saved. Treat this as a bounded native diagnostic, not exhaustive
C++/Metal leak analysis or a substitute for Instruments and long-running tests.

## Release dependency inventory

```sh
zig build release-audit -Doptimize=safe --prefix zig-out/safe -- --output .zig-cache/release-new.json
zig build release-audit -Doptimize=safe --prefix zig-out/safe -- --require-portable --output .zig-cache/release-strict-new.json
```

This target builds/signs only the developer bundle in the build prefix and runs a
read-only Python 3.11+ inventory. It never loads the inspected executable or plugin.
It follows Mach-O dependencies and LC_RPATH inheritance separately for both
executable roots, fingerprints resolved images and verifies both app signatures.
Unresolved paths are retained as failures. Universal images are refused rather
than merging incompatible architecture-specific load graphs. System shared-cache
libraries are classified by system path and are not opened.

Pinned `librime/plugins/plugins_module.cc` discovers plugins next to librime, so
the audit also inventories observed files in `rime-plugins/` and their dependencies.
This identifies plugin candidates, not proof of modules loaded at runtime or every
possible dlopen. License compatibility, deployment compatibility, Developer ID
signing and notarization are separate release requirements.

The observed developer bundle contains two executable images and references
**15 external images**, including four adjacent Rime plugin candidates. All
observed loads resolved on this host; both app signatures verified as ad-hoc.
The external components are librime, yaml-cpp, leveldb, snappy, marisa, OpenCC,
spdlog, fmt, Lua, Cap'n Proto's capnp/kj libraries, and the lua/octagram/predict/proto
Rime plugins. Exact paths, binary hashes and architectures are in
[release-inventory.json](release-inventory.json). These are observed development
binaries, not approved redistributables or runtime-enforced binary pins.

`--require-portable` correctly exits 2 for this bundle. The ordinary audit exits
successfully after producing an inventory even when portability is false. It
does not approve a release. Dependency bundling, plugin selection, full license
inventory/source obligations, redistribution review, portable loader paths,
Developer ID signing, notarization and clean-machine validation remain Pending.
Do not distribute the current Homebrew-linked developer bundle as a portable app.

The 2026-12-06 [portable development workflow](portable-bundle.md) now stages the
accepted bootstrap shared data and executable-rooted dependencies separately.
It closes the observed static library/search-path gap for that local artifact;
the original developer bundle remains Homebrew-linked. Runtime tracing of fixed
bootstrap/settings diagnostics and relocation are separate from clean-machine,
Ice, license/source and release-signing acceptance.

The subsequent 2026-12-06 [material retention gate](../third_party/portable/README.md)
pins the observed eight library binaries and retains their notices/source
references, native UI/data notices and optional eight verified source archives.
The 21 release-policy regressions and all six relocation/native checks pass.
This closes bounded material identity/retention, while complete static/header
and runtime provenance, GPL compatibility/source obligations and redistribution
review remain Pending; see [the recorded results](release-materials-baseline.json).
