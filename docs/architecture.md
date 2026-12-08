# Architecture

Inkora is a modular monolith. The portable application core, Rime adapter and
terminal tools remain independent of nanoui and the macOS platform adapters.
No AppKit symbol or GUI dependency enters core.

The Android adapter reaches the same core through a thread-confined C ABI and
JNI byte arrays. Native Java views and InputMethodService own its keyboard and
editor connection; desktop nanoui/IMK remain separate adapters. See
[Android development](android.md) for ownership, private preparation and the
boundary between host verification and pending Android device acceptance.

The iOS UIKit keyboard extension uses a Foundation controller and the same mobile
C ABI. It reads a bundled, build-time-compiled bootstrap profile and retains its
own private learning directory without App Groups or Full Access. The containing
App and extension are implemented in `ios/`; [iOS development](ios.md) records
the boundary between cross-build/standalone runtime checks and pending installed
keyboard acceptance.

```text
IMK platform adapter / CLI / playground
                 |
          core.App(Backend)
                 |
    core engine contract + key/context types
                 |
            RimeEngine
                 |
       generated public C bindings
                 |
      librime + isolated local Rime data

nanoui candidate UI <-> core.CandidateModel / Driver <-> core.App(Backend)
```

## Runtime and sessions

`RimeEngine.initialize` claims the process-global librime service, validates the
versioned function table and runtime version, retains paths, and initializes
traits. A second live owner gets `AlreadyInitialized`. Calls on a deinitialized
owner fail. Once clients borrow it, the engine must not move or be copied.

`RimeConfig.io` borrows the host's `std.Io` for the runtime lifetime. Before
initializing librime, the engine acquires a nonblocking exclusive advisory lock
on `.inkora-runtime.lock` in its user directory. It retains the file/directory
handles until after librime finalizes; errors unwind the guard and the global
owner flag. Another cooperating process gets `WorkspaceInUse`. The lock file is
never unlinked, so concurrent processes cannot accidentally lock different
replacement inodes. This coordinates Inkora runtimes and offline maintenance;
it cannot force an unrelated program to honor an advisory lock.

Deployment is an explicit startup operation before sessions exist. It starts the
librime maintenance worker and joins before opening the terminal's input loop.
It never runs inside `processKey`. An interactive GUI will need asynchronous
startup/status handling; CLI blocking startup is not a GUI deployment strategy.
The playground and IMK service deploy before creating NSApplication/windows; each does
not claim background maintenance or an in-window deployment progress UI.

`core.ime_config.Config` defines a platform-independent, versioned startup
configuration. Its parsed strings belong to `std.json.Parsed`; the startup
`Started` owner copies resolved paths into `Paths` and retains its own engine.
It closes the schema-validation session before moving the engine into its final
owner, then hands out stable pointers to the platform runtime. Startup failure
unwinds the failed profile before optional recovery into the separate bootstrap
workspace. Recovery never reuses Ice's user path. `core.App.configure` applies
per-client defaults; native controllers do not call Rime directly for options.
Personal configuration is read once at startup, not in the key path.

`core.App(Backend)` uses a compile-time engine contract, without an unnecessary
runtime vtable. It owns one session and delegates key events, schema selection,
options, candidate selection, paging, commits, and context snapshots. A native
or neural backend can later satisfy the same contract without platform imports.
The current contract requires initialization/deinitialization, session lifecycle,
`processKey`, `getContext`, `getCandidates`, `selectCandidate`, `changePage`,
`getCommit`, `commitComposition`, `clearComposition`, `selectSchema`, and `setOption`.

An engine tracks active session handles and rejects invalid/destroyed handles.
Session IDs are opaque and valid only within their owner lifetime; do not keep
or reuse IDs after destroy/finalize. The adapter is thread-confined. The atomic
runtime ownership guard serializes initialization, not all engine operations.

In librime 1.18.0, a schema switcher has a separate active context with schema
ID `.default`. Clearing the underlying engine alone leaves this menu active.
The adapter's `clearComposition` checks public schema metadata into a bounded
caller-owned buffer, discards the underlying composition, then dismisses only
an active switcher with fixed Escape. It reads no client input and transfers no
buffer ownership. Schema selection validates its destination before this clear;
invalid destinations preserve the old composition/menu. UI actions still reach
these operations through core, including protected-input cancellation.

## Ownership

| Value | Owner | Release |
|---|---|---|
| Runtime | One RimeEngine | `deinitialize`, after clients |
| Session | One App/client | `deinit` / `destroySession` |
| Traits paths | RimeEngine allocator | Runtime deinitialization |
| Workspace lock and directory handles | RimeEngine / offline Manager | Close after finalization / Manager.deinit |
| std.Io passed in runtime configuration | Borrowed from host | Host outlives runtime |
| Raw C context/commit | librime | `free_context` / `free_commit` |
| Context snapshot and its strings | Caller | `Context.deinit` |
| Commit returned by core | Caller | Engine allocator's `free` |
| CLI canonical paths | Paths | `Paths.deinit` |
| Parsed startup strings | std.json.Parsed(Config) | `Parsed.deinit`, after startup copies paths |
| Startup paths and engine | Started | Engine finalization, then Paths.deinit |
| Canonical private phrase bytes | phrases.Prepared allocator | Prepared.deinit |
| Offline phrase workspace access | Borrowed from learning.Manager | Manager outlives inspect/apply |
| Candidate model snapshot | CandidateModel | Replacement or `Model.deinit` |
| Model commit callback text | Model, borrowed by callback | Immediately after callback |
| nanoui windows/surfaces | nanoui App | Window close / `App.destroy` |
| IMKServer returned by native boundary | Service main | Objective-C `release` before runtime teardown |
| Controller state and its model/App | Platform Runtime, attached to native controller | Deferred close / runtime teardown |
| Native text client | Controller, retained | `release` after model/session teardown |
| Native controller during callback/render | Scoped retain | Release after deferred cleanup |

Snapshots are independent deep copies; UI rendering cannot hold dangling Rime
candidate pointers when the next key edits the composition. Allocation failures
unwind every completed copy and still release the C object with librime.
Context indices remain UTF-8 byte offsets until a platform adapter converts them.
Foreign preedit, candidate text/comments and commits must validate as UTF-8 before
being copied. A malformed foreign string returns `InvalidContext` while the
existing librime-owned context/commit cleanup still runs; invalid bytes never
reach the candidate UI or native text conversion.
Candidate selection uses zero-based visible-page indices; CLI labels are one-based.

The CLI uses `std.process.Init`, `std.Io`, and explicit allocators from Zig 0.17.1.
Its line parser accepts lower-case ASCII pinyin/apostrophes and explicit editing
commands. It does not install a global keyboard listener. Platform adapters will
translate full keyboard events into Rime keys independently; the macOS adapter
does this without introducing platform types into core.

## Privacy and data

Ice startup marks eligible private workspaces with an Inkora/profile identity.
Offline learning maintenance requires this marker before creating any files,
then takes the same exclusive lock as the runtime. Clearing learning moves only
the closed `rime_ice.userdb` into a private, uniquely named archive. Exact restore
moves it back only when no current database exists. No reset, merge, deployment,
dictionary export or file deletion happens inside a key handler. See
[learning maintenance](phase4-data.md#learning-maintenance) for recovery and
sync boundaries. Public `rime_levers_api.h` exports are used only on fixed test
fixtures to verify learning persistence; their versioned table bounds are checked.

`data.phrases.Prepared` owns normalized UTF-8 independently of its source buffer.
The offline CLI validates before acquiring a marked workspace's guard. Publication
borrows that guard, preserves exact previous bytes under a unique backup ID and
atomically renames a synced staged file over only the selected schema's table.
It does not initialize Rime or mutate learned databases. Identical canonical
content creates no backup. The advisory lock coordinates cooperating Inkora
processes; external editors must stay closed. Rechecking the destination catches
some external edits, but does not provide isolation from noncooperating writers
or a complete power-loss transaction. See
[private phrase import](phase4-data.md#private-phrase-import).

The runtime has no networking code or telemetry. No raw keystroke logging is
implemented. The CLI prints composition/candidates/commit text because terminal
inspection is its explicit purpose; do not use terminal transcripts for sensitive
input. librime logging is set to errors on stderr with no persistent log directory.
User learning stays in Inkora's own local directory.

`diagnostics.ice` is an explicit fixture runner used by `check-ice` and the Ice
integration suite. Its report is value-owned with static identifier strings;
temporary contexts and commits remain owned and released by the diagnostic.
Normal IME startup/key handling never calls it. The v3 generated profile adds
private-environment math and scalar-only Unicode translators without changing
upstream files or mutating Lua's global math table.

The IMK adapter checks process-wide system secure-input state before reading
event characters or forwarding UI actions. It discards composition and hides
the panel while protected, bypassing Rime processing/learning. This conservative
check can bypass input when another app enables secure input. Password fields
whose apps fail to enable the system protection are not identified by this API.
The production service has no bypass switch; only local probes inject a fixture
security query. Offline learning maintenance is implemented separately; it never
runs during protected-field or key processing.

## InputMethodKit integration

InputMethodKit owns native controller creation and composition lifecycle. A
main-thread platform Runtime owns one RimeEngine reference and one shared panel.
Each native controller has an attached Zig state with its own core App/session,
candidate model and retained client. Only the active state may publish to the
panel or process candidate actions. Deactivation finishes composition in the old
client; secure input and close discard remaining composition.

The adapter translates NSEvents, updates marked text, inserts commits, and queries
caret rectangles through public IMKTextInput messages. UTF-8 offsets become
UTF-16 Cocoa ranges; invalid boundaries are rejected. Command/Option shortcuts
pass through, and Shift press/release reaches the ASCII composer. There is no
global event monitor. nanoui and IMK share one main-thread NSApplication loop.

Native client messages can synchronously reenter with close/focus callbacks.
The outer operation retains its native controller and marks Zig state busy;
cleanup/cancel is deferred until that operation returns. Rendering uses the same
guard, so a candidate click cannot free its state midway through a frame.
Finishing the previous client during activation takes the same guard. A nested,
newer activation delivered during its commit survives the enclosing transition.

`client_boundary.m` contains Objective-C exception barriers around native client
messages and server construction. Zig cannot catch NSException; the native
boundary prevents those exceptions from unwinding through Zig. It contains no
session, input-policy or rendering logic. Error diagnostics include identifiers
only, never event or client text. See `phase3-imk-analysis.md` for SDK findings
and the distinction between local state probes and real client transport.

The candidate panel must reject key/main status. It must not call nanoui's
current `Window.show` path, which makes the window key. See `research.md` for
the source findings and `phase2-panel-analysis.md` for the implementation and
bounded native focus experiments.

## Candidate presentation

`core.CandidateModel` owns one copied snapshot and forwards UI actions through
`Driver.fromApp(Backend)`. This small type-erased bridge lets the same view render
the deterministic mock or real Rime app, without embedding a concrete engine in
the UI. The compile-time engine contract is unchanged. A commit callback borrows
text synchronously; the model frees it using the backend allocator immediately
afterward. The playground counts commits and does not retain their text.

nanoui copies text into per-frame storage. The candidate view queues selection
or paging until it finishes building that frame, then replaces the core snapshot
and asks for a rebuild. This avoids freeing strings during candidate iteration.
The view has no ongoing animation or timer. One NSApplication loop serves its
control window and nonactivating panel. Before creating a native window, the
adapter reserves nanoui's borderless-panel class with key/main eligibility
disabled. Native view focus eligibility depends on its owning window. Every
instance keeps its original class and AppKit KVO machinery; an ordinary host
view retains focus eligibility. This relies on reviewed, pinned nanoui internals.

Placement uses top-left logical screen coordinates. The platform supplies the
caret display's visible size to the view so long content can scroll, then clamps
the native frame below/above the caret. The playground caret is synthetic and
tracks the control window. The IMK adapter converts real client caret rectangles
from AppKit's global bottom-left coordinates and hides the panel when geometry
is unavailable. Negative-origin and gap geometry is unit tested;
actual multi-display and Spaces behavior remains a manual verification item.
