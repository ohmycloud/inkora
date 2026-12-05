# Environment and source research

Research date: 2026-12-03 (Asia/Singapore), including the Phase 3 follow-up.
Source/SDK research preceded each implementation phase.
The workspace was empty and was not a Git repository; a local `main` repository
was initialized. Nothing has been committed or pushed. Authorized IME installation
and its follow-up observations were recorded on 2026-12-04 below.

## Development host

| Item | Observed result |
|---|---|
| CPU | `arm64` (Apple Silicon) |
| macOS | 27.2.1, build 26B131 |
| Zig | 0.17.1, `/opt/homebrew/Cellar/zig/0.17.1/bin/zig` |
| Xcode selection | `/Applications/Xcode.app/Contents/Developer` |
| SDK | macOS 27.2 via `xcrun --show-sdk-version` |
| SDK path | `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk` |
| Clang | Apple clang 21.0.0, clang-2100.4.1.1 |
| Homebrew prefix | `/opt/homebrew` on this host; not assumed by the build |
| pkgconf | 3.0.11 |
| librime | 1.18.0 |
| Rime headers | `/opt/homebrew/Cellar/librime/1.18.0/include/rime_api.h` |
| Rime library | `/opt/homebrew/Cellar/librime/1.18.0/lib/librime.dylib` |
| pkg-config | `-I/opt/homebrew/Cellar/librime/1.18.0/include -L/opt/homebrew/Cellar/librime/1.18.0/lib -lrime` |

The installed librime `share/` contains CMake metadata, but no schemas. A pinned,
vendored dictionary is therefore necessary for offline acceptance tests.
`otool -L` reports dynamic dependencies on yaml-cpp 0.9, leveldb 1.23, marisa 0.3,
OpenCC 1.4, spdlog 1.17, fmt 12, libc++, and libSystem. These remain system
dependencies; this is not yet a hermetic release bundle.

## nanoui 0.14.13

`git ls-remote --tags` identified v0.14.13 as the newest versioned tag available
during research. The checked-out commit is
`29bd2f37b347a8cc9f81b0c38b52580d73eeb92c` (2026-11-30).
`build.zig.zon` declares Zig >= 0.17.0. Phase 1 did not link nanoui; Phase 2 now
builds and exercises this exact revision in its playground and tests.

Reviewed source: `build.zig`, `build.zig.zon`, `src/app.zig`, `src/window.zig`,
`src/window_types.zig`, `src/objc.zig`, `src/screens.zig`, `src/ui/metal.zig`,
`src/ui/text_mac.zig`, `src/ui/surface.zig`, and the gallery example.

| Capability | Source finding | Runtime status |
|---|---|---|
| NSPanel | `Options.kind = .panel` selects NSPanel | Native diagnostic passed |
| Nonactivating | `non_activating` adds style-mask bit 7 | Not sufficient alone; see below |
| Borderless | `decorations = false` keeps only nonactivation bit | Native diagnostic passed |
| Transparency | Panel and surface manage background/layers | Native opacity and offscreen alpha checks passed |
| Position/size | `setPosition` and `setSize`, without resize animation | Exercised in native diagnostic |
| Multiple displays | `App.screens`, `screen`, screen-change delegate | Inkora geometry tested; hardware pending |
| Spaces/full screen | `all_spaces` sets CanJoinAllSpaces and FullScreenAuxiliary | Not tested |
| Chinese/emoji fallback | CoreText line/run shaping reads each run's actual font | Offscreen snapshots visually inspected |
| Rendering | Native Metal surface; `requestFrame` schedules changed state | Zero extra frames in 250 ms; CPU/GPU not measured |
| Event loop | `App.runImpl` calls shared NSApplication `run` | Playground and local IMKServer startup passed; external clients pending |

### Focus issue and Phase 2 adaptation decision

`src/window.zig:340` implements `Window.show()` with `makeKeyAndOrderFront:`.
Creation also calls that selector when `visible` is true. Borderless window/panel
subclasses return true from both `canBecomeKeyWindow` and `canBecomeMainWindow`.
Thus setting `non_activating` alone does not establish the candidate-window
invariant that the target client retains its key window.

Implemented minimal adapter: create hidden (`visible = false`), use an NSPanel
subclass registered before native construction that rejects key/main status,
show with `orderFrontRegardless`, disable becoming key through interaction, and forward
candidate mouse selections to core. Keep nanoui for native content/rendering;
do not fork the entire framework. Native view focus eligibility queries its
owning window, preserving ordinary host-view behavior. The service uses accessory
activation policy and does not request app activation.

Phase 3 native teardown exposed AppKit KVO failure with the earlier post-init
class substitution. Matching instance sizes did not make that substitution safe.
The adapter now reserves `NanoUIBorderlessPanel` before any instance exists and
preserves all native instance classes. Full autorelease-pool teardown and normal
host-view focus eligibility now pass alongside the existing focus checks. This
adaptation depends on the pinned nanoui class names/methods and must be reviewed
on upgrades.

Phase 2 checks frontmost PID, key-window state and app activation around show,
targeted native clicks and updates, with both mock and real Rime. These checks
passed. They do not prove physical mouse behavior or typing into external
clients. Full-screen, Spaces and multiple displays remain pending manual
validation. See [panel analysis](phase2-panel-analysis.md) and the verification
ledger for the experiment boundaries. Desktop automation could not attach to
the unbundled playground executable, so no such interaction result is claimed.

CoreText shaping uses `CTLineGetGlyphRuns` / `CTRunGetAttributes` to retain the
font selected for each run, which supports system fallback at the source level.
The surface calls `setPaced(false)` when no more frames are needed; no claim of
zero idle CPU is made before measurement. InputMethodKit and nanoui must share
one main-thread NSApplication event loop, rather than nesting two loops.

Sources: [nanoui 0.14.13](https://github.com/justrach/nanoui/tree/v0.14.13),
[window](https://github.com/justrach/nanoui/blob/v0.14.13/src/window.zig),
[window options](https://github.com/justrach/nanoui/blob/v0.14.13/src/window_types.zig).

## librime 1.18.0

Read the installed public header and the upstream 1.18.0 source checkout at
`1c0a468e7fff2b2763400abe1e892ed66d08b00e`, including `src/rime_api.h`,
`src/rime_api_impl.cc`, `tools/rime_api_console.cc`, `src/rime/key_table.h`,
and `src/rime/key_event.h`.

- `rime_get_api` returns a versioned function table. `data_size` excludes only
  `sizeof(int)`, not ABI padding. Each function must fit inside the table and
  have a non-null pointer before being called.
- Zig Build's `addTranslateC` generates bindings from the installed public
  header. No manually reconstructed C++ layout or private engine class is used.
- `setup` precedes `initialize`. Traits supply dedicated shared/user paths,
  distribution identity, and logging configuration. Paths are copied into
  Zig-owned sentinel strings and retained until finalization.
- librime's `Service::instance()` is global. A process-wide atomic ownership
  guard rejects a second runtime; all active engine operations stay on one
  application thread. This guard does not make librime calls thread-safe.
- `start_maintenance(true)` schedules deployment and starts a worker;
  `join_maintenance_thread` waits at CLI startup. A true start result does not
  prove deployment success. Load and validate the schema config, then check real
  candidate generation. `select_schema` alone returns true even for a nonexistent
  schema in 1.18.0; Inkora explicitly checks `schema/schema_id` before selecting.
- Each client gets a separate `RimeSessionId`. Create returns zero on failure.
  Destroy sessions before finalizing. Finalization joins any maintenance worker.
- `process_key` takes X11/Rime KeySym and modifier bits. Key values were checked
  against upstream; they are not macOS virtual key codes or NSEvent flags.
- `get_context` allocates preedit, candidates, comments, labels, and preview in
  librime. Copy into an owned Zig snapshot, then call `free_context` on all
  successful get paths, including Zig allocation failure.
- `get_commit` consumes unread commit text. Copy it, then call `free_commit`.
  Commit OOM must surface explicitly; a consumed foreign commit cannot be
  replayed safely by this adapter.
- Visible candidate indices are page-relative. Use the optional
  `select_candidate_on_current_page` and `change_page` only after capability
  checks. Do not silently treat page-relative indices as global indices.
- `commit_composition` delegates to the session's commit operation; the adapter
  checks function-table availability before use. It is used to finish composition
  on normal client deactivation, never to cancel secure input.
- librime composition offsets are UTF-8 byte positions. The Cocoa adapter
  validates UTF-8 boundaries and converts them to UTF-16 NSRange offsets.

Sources: [public ABI](https://github.com/rime/librime/blob/1.18.0/src/rime_api.h),
[implementation](https://github.com/rime/librime/blob/1.18.0/src/rime_api_impl.cc),
[console](https://github.com/rime/librime/blob/1.18.0/tools/rime_api_console.cc).

## InputMethodKit and Cocoa

Read installed macOS 27.2 SDK headers: InputMethodKit `IMKServer.h` and
`IMKInputController.h`; HIToolbox `IMKInputSession.h`, `Events.h`,
`CarbonEventsCore.h`, `TextInputSources.h`; IOKit `hidsystem/IOLLEvent.h`;
AppKit `NSEvent.h`; Foundation `NSObjCRuntime.h`, `NSBundle.h`,
`NSFileManager.h`, `NSDistantObject.h`; and `objc/runtime.h`.
Reference-only Squirrel 1.1.2 was checked out at
`876adebaf2f612951dcdca8a591de65401222b9a` for lifecycle and plist research.
No GPL Squirrel source or assets were copied or linked.

- IMKServer reads the connection/controller names from the bundle's Info.plist.
  The public bundle initializer passed real startup/teardown in debug and safe
  builds. The alternative explicit-class initializer crashed in system
  `_IMKServerLegacy` at a null private field on this host, confirmed with LLDB;
  the implementation uses only the bundle initializer.
- Native controller initialization rejects an ordinary fake client proxy on
  this OS. Public NSDistantObject documentation marks its proxy constructors as
  private/do-not-use; no private proxy workaround is used. The local probe uses
  fixture carriers with production Zig state/callbacks. Real IMKInputController
  initialization and cross-process transport require installed-source testing.
- NSNotFound is `NSIntegerMax`, not `NSUIntegerMax`. Both replacement-range
  fields follow the public IMKTextInput convention. NSString text and selection
  indices use UTF-16; engine offsets use UTF-8.
- Event types, modifier flags, virtual key codes and device-specific Shift bits
  were read from SDK headers and mapped to pinned Rime KeySyms. Flags-changed
  events preserve one Shift release while the other Shift remains pressed.
- `IsSecureEventInputEnabled` returns Carbon Boolean. The production adapter
  checks it before reading characters and forwarding candidate actions. Native
  NSException must be caught inside Objective-C, before unwinding any Zig frame;
  the small native boundary passed a throwing-client fixture.
- `TISRegisterInputSource` registers the bundle URL; the installer never calls
  enable/select APIs. Dry-run, missing opt-in and conflicting flags were tested.
  Actual copy/registration succeeded after explicit user authorization on
  2026-12-04. A filtered, read-only TIS query reported parent enabled=false,
  Pinyin enabled=true (default input-mode state), and selected=false for both.
- A development-bundle process still held the registered IMK connection during
  the first installed startup check. The IMKServer initializer returned non-null
  despite logging connection-registration failure. After stopping that old
  process, the installed service started with empty stderr and a separate public
  NSConnection lookup confirmed a valid endpoint. Construction-only probes do
  not prove endpoint registration or real IMK controller/client transport.
- `otool` reported native minimum OS 27.2.1 and SDK 27.2 for the developer binary.
  Info.plist declares that measured minimum. Older-target and portable library
  packaging are not verified by a successful local bundle check.

See [integration analysis](phase3-imk-analysis.md) for state/lifecycle details and
[InputMethodKit documentation](https://developer.apple.com/documentation/inputmethodkit)
for the public framework overview.

## Bootstrap data and Rime Ice

The unmodified `pinyin_simp.dict.yaml` is vendored from
`rime/rime-pinyin-simp@0c6861ef7420ee780270ca6d993d18d4101049d0`, under Apache-2.0.
SHA-256: `e341598343a0f0f2035bb1aafc34a7f3bb7887deeecb3f60796262aaa2983e6b`.
Its upstream schema imports stroke/symbol/default presets. Instead of silently
omitting those requirements, Inkora provides its own small standalone schema
using the unchanged full dictionary. Candidate text is always generated by Rime.

Reviewed Rime Ice's current `rime_ice.schema.yaml` and LICENSE. The schema uses
Lua processors, translators, and filters; the full configuration will require
librime-lua plus supporting dictionaries and assets. Upstream LICENSE is GPL-3.0.
Phase 4 must pin exact revisions, audit per-file data notices and plugin licenses,
and package independent shared/user data. No Ice files/plugins were copied here.

Sources: [bootstrap data](https://github.com/rime/rime-pinyin-simp/tree/0c6861ef7420ee780270ca6d993d18d4101049d0),
[Rime Ice schema](https://github.com/iDvel/rime-ice/blob/main/rime_ice.schema.yaml),
[InputMethodKit](https://developer.apple.com/documentation/inputmethodkit).

## Native preferences source review (2026-12-04)

The implementation keeps the existing nanoui pin
`29bd2f37b347a8cc9f81b0c38b52580d73eeb92c`. Before implementation, local
`src/app.zig`, `src/window_types.zig`, `src/dialog.zig`/platform picker code,
UI widget/TextBuffer/Tester sources and the existing Inkora playground were
reviewed for queued work, close/terminate vetoes, native dialogs, buffer ownership
and offscreen rendering. `App.soon` is the intended route for modal dialogs
requested during view construction; maintenance uses the same route.

The installed SDK's `IMKInputController.h` documents an autoreleased `menu`,
`showPreferences:`, and command-dictionary dispatch for text-input menu items.
Inkora supplies a custom runtime selector and launches its nested companion
instead of relying on the default preferences nib lookup. `NSWorkspace.h`
documents `openApplicationAtURL:configuration:completionHandler:` and the
configuration's `arguments`, including that arguments apply only to newly
launched instances. A running companion therefore keeps its current document.

Configured native testing with horizontal 24-point PingFang candidates exposed
fractional content widths being rounded up by AppKit. The prior native geometry
comparison treated this rounding as a resize request on every frame. Candidate
desired sizes now use whole logical points, with bounded native idle-frame
regression coverage. See [Phase 5](phase5-preferences.md) for ownership, persistence
and the distinction between automated fixtures and pending physical acceptance.
