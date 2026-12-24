# Development

## Toolchain and library discovery

Use Zig 0.17.1. The build intentionally rejects other compiler versions rather
than relying on APIs from an older standard library. macOS builds fetch the
pinned nanoui package through Zig Build on the first run. Keep `zig-pkg` / the
Zig package cache for subsequent offline builds; no network is used at runtime.

The default build discovers `rime` with pkg-config, so neither Homebrew's Apple
Silicon path nor any Intel prefix is hard-coded. Confirm the installed version:

```sh
zig version
pkg-config --modversion rime
pkg-config --cflags --libs rime
```

If missing, install development dependencies yourself (`brew install zig librime
pkgconf` on macOS), then verify versions. For a separate librime 1.18.0 build:

```sh
zig build -Drime-prefix=/absolute/path/to/librime-prefix
zig build test-integration -Drime-prefix=/absolute/path/to/librime-prefix
```

The prefix must contain `include/rime_api.h` and `lib/librime.*`. Alternatively
set `PKG_CONFIG_PATH` for a prefix's `lib/pkgconfig` directory. librime runtime
1.18.0 is required and checked during startup. Transitive shared libraries
must remain discoverable by the system loader.

Bindings are generated from the installed header with `std.Build.addTranslateC`.
There is no generated ABI file to update manually or C++ implementation shim.

## Verification commands

```sh
zig fmt --check build.zig build.zig.zon src tools tests
zig build
zig build test
zig build test-integration
zig build test-ui
zig build rime-probe
zig build imk-probe
zig build verify-bundle
zig build cli -- --input nihao --select 1
zig build -Doptimize=safe
```

`test` runs deterministic ABI, argument, macOS key and Unicode-range checks. `test-integration`
uses `std.testing.allocator` and a fresh temporary workspace, deploys the actual
dictionary, checks independent sessions, repeated commits, edit/cancel, page-relative
selection, invalid input/schema/session errors, and runtime restart. It does not
use mocked candidate strings. Context copying is tested with an allocation failure
injected at every allocation point. The probe uses a fresh `.zig-cache/inkora-probe-*`
workspace by default and leaves it available for inspection; tests clean only
their own temporary fixtures.

Normal build installation means writing `zig-out` only. The macOS build includes
`ui-playground`, `inkora-preferences` and `inkora-ime`; bundle and installation targets are described
below. `inkora-benchmark` provides fixed-fixture performance diagnostics on macOS.
Ordinary builds never modify
`~/Library/Input Methods` or register an input source.

## Performance and release diagnostics

The [portable bundle workflow](portable-bundle.md) stages the bootstrap profile
with private dynamic libraries, pinned notices/source references, regular and
relocated runtime checks, and an exclusive output directory. Optional verified
source archives are acquired explicitly, then packaged offline as sidecars.
It never installs/registers an input source. Run `zig build test-release` for
staging and material identity regressions.

The [read-only release preflight](release-preflight.md) accepts an explicit
staged `.app` after `zig build release-preflight --`. It checks deployment
metadata and each code signature, with optional oldest-OS/architecture assertions.
Local success does not promote Pending signing/notarization or manual reviews.

```sh
zig build benchmark -Doptimize=safe -- --cycles 1000 --output .zig-cache/benchmark-new.json
zig build benchmark -Doptimize=safe -- --profile ice --schema double_pinyin_flypy --layout horizontal
zig build benchmark -Doptimize=safe -- --profile ice --deployment isolated
zig build benchmark -Doptimize=safe -- --deployment isolated --memory-detail regions --output .zig-cache/memory-new.json
zig build test-benchmark
zig build release-audit -Doptimize=safe -- --output .zig-cache/release-new.json
```

The benchmark always uses a fresh private workspace and fixed fixtures; it never
accepts human input or an existing user-data path. Reports are exclusive mode-0600
files. `--deployment isolated` prepares the new workspace in a separate exited
helper before measuring; its own-process memory excludes dictionary compilation.
`--memory-detail regions` additionally walks only the benchmark's own VM mappings
at eight checkpoints, retaining tag aggregates and query duration without memory
contents, addresses or filenames. These non-atomic mapping page totals are not
private heap or physical footprint. The default is counters only. See the
[measurement boundaries](performance.md#own-process-mapping-attribution).
Metrics separate real key processing, snapshots, layout, final-frame
offscreen rendering and selection. The Python 3.11+ release audit inventories static Mach-O
loads, adjacent Rime plugin candidates, binary hashes and app signatures. Its
optional `--require-portable` exits 2 for host dependencies/unresolved loads.
Neither target installs an input source. See [the measurement boundaries and
observed baseline](performance.md); offscreen rendering is not screen latency and
an inventory is not redistribution approval.

## Candidate UI verification

### Shift mode status

The production controller shows the current `中文` / `English` mode next to the
caret while Shift is held. Releasing Shift retains the actual resulting mode for
800 ms. A standalone physical Shift release sends a balanced press/release pair
through core, so holding Shift longer than pinned Rime's 500 ms tap deadline
still applies the schema's configured action. Any intervening key, modifier
chord, client change, palette hiding or protected-input interruption disarms
that gesture. Both Shift keys together also disarm it. The indicator reads the
actual engine option; it never forces a toggle or inserts its label into the
document.
Bootstrap 0.1.1 explicitly binds both Shift keys to Rime's `commit_code`; Ice's
pinned configuration is unchanged. Normal typing, shortcuts, client changes,
palette hiding and protected-input interruption dismiss the presentation.

Presentation state is per-client and platform independent. The current option
comes through core App and the public `get_option` C ABI, with no foreign memory
allocation. A single coalesced native expiry callback retains the Objective-C
owner as a lifetime token; closed controllers clear that association before
freeing Zig state. The candidate panel stays nonactivating and uses the existing
caret/display placement and deferred geometry path. With active composition the
status sits in the candidate footer; an empty editor gets a compact themed card.
There is no polling, repeated animation or status text in marked/committed input.

```sh
zig build ui-playground -- --mode-hint chinese --snapshot .zig-cache/shift-hint-chinese.png --theme light
zig build ui-playground -- --mode-hint english --snapshot .zig-cache/shift-hint-english.png --theme dark
```

The snapshot-only diagnostic rejects native-check/interactive combinations.
Offscreen tests cover both modes, light/dark rendering, candidate coexistence and
empty-state dismissal. The production IMK fixture checks actual left/right Shift
switching, the engine option, no document insertion, fixed geometry, renewed
expiry, uppercase chords, secure/focus dismissal and delayed callbacks after
close. The 2026-12-15 regression also holds left Shift for 650 ms and right Shift
for 1.1 seconds, checks recovery in both directions, and verifies that a held
Shift still commits composition exactly once according to `commit_code`.
Overlap, duplicate/orphan release, shortcut and interruption cases must not
toggle either client. These are private native fixtures; installed physical
long-hold acceptance remains Pending. The user separately accepted physical Zed
status display, automatic dismissal and Chinese/English switching on 2026-12-04.
Other client/display environments remain outside that bounded observation.

```sh
zig build ui-playground
zig build ui-playground -- --rime --input nihao
zig build ui-playground -- --snapshot zig-out/candidate-light.png --theme light
zig build ui-playground -- --snapshot zig-out/candidate-dark.png --theme dark --layout horizontal
zig build ui-playground -- --rime --snapshot zig-out/candidate-rime.png
zig build ui-playground -- --native-check
zig build ui-playground -- --rime --native-check
```

The candidate panel omits the duplicate preedit header, numeric page counter and
paging arrows. With Chinese candidates active, `-` pages backward and `=` pages
forward; first/last-page presses are consumed. Core forwards ordinary PageUp/
PageDown events through the backend, including Rime's Shift state handling.
Control/Option/Command shortcuts, key releases, empty composition and ASCII mode
retain their ordinary symbol/key behavior. Composition remains inline in the
client, and candidate selection labels remain visible. The panel's width depends
on candidate content only; the bottom status row exists only during a mode hint.
Preedit without candidates stays inline and does not create an empty panel.
Candidate rows have no inner selection fill. All candidates use regular weight;
selection uses the theme's foreground accent. Aqua/Ink reuse their selection fill
color as a readable foreground on the plain panel. Moving the selection cannot
change window width or wrapping. Compact rows keep
six points of vertical item padding and reserve a second line only for horizontal
candidate comments. The font size and configured outer padding remain effective.
The bootstrap schema supports single-initial and `zh/ch/sh` abbreviations,
including consecutive initials such as `ll`.

Modifier-only events preserve composition and reach Rime for modifier state
tracking. The global Control+Command+A capture chord passes through without
committing composition or hiding candidates. Ordinary Command/Option key-down
shortcuts still finish the composition. Secure input and genuine client/session
deactivation retain their existing cancellation/finish behavior; these local
event fixtures do not establish a particular screenshot application's focus
behavior.

`+` uses ordinary backend symbol handling; it is not a paging alias.

`test-ui` uses nanoui's offscreen Tester and the Zig testing allocator. It checks
hidden duplicate preedit/page labels, UTF-8 fixtures, comments, highlight changes,
paging, candidate selection,
hidden empty states, dynamic sizing, horizontal wrapping, display bounds,
transparent corner pixels, and absence of animation/frame timers. Core-only
placement tests include negative display origins and monitor gaps. The mock
engine is a deterministic single-session UI fixture, never a production backend.

The explicit native diagnostic briefly displays the candidate panel. It sends
NSEvents only to that panel's NSWindow and verifies commit, frontmost PID,
key-window state, opacity, 100 rapid updates, and a 250 ms idle-frame observation.
It also verifies that an ordinary nanoui host view remains eligible for focus.
The outer autorelease pool exercises native window teardown on process exit.
No Accessibility permission or global keyboard/mouse events are used. A zero
frame count in this bounded window is not a CPU/GPU benchmark or proof about
long-term idle behavior.

The native diagnostic also replays `n` / `ni` / `n`, grows/shrinks the font,
and checks each observed frame's logical layout, native bounds and actual Metal
texture dimensions. The synthetic caret anchor must remain stable and text nodes
must fit vertically. It closes a separate panel after a CPU frame has queued a
resize, then drains the callback to check safe teardown. The IMK fixture probe
additionally sends `n`, `i` and Backspace through one real Rime session and the
production controller's frame callback. See
[the geometry correction](phase2-panel-analysis.md#dynamic-geometry-correction)
for the source findings and the distinction from external-client verification.

Manual checks: launch the playground, focus its input field, select candidates
with a physical mouse, and confirm typing still reaches that field. Repeat with
an external text application in front, checking that showing/clicking candidates
preserves its focus; this prototype does not yet insert text there. Move the
control window between displays, near each display edge, and across Spaces or
full-screen apps. Verify real system caret placement and text insertion with the
InputMethodKit bundle after authorized installation.
Mark these separately in the roadmap; targeted NSWindow events cannot prove them.

`--font FAMILY` and `--font-size 12..36` apply to candidate text with CoreText
fallback for Chinese and Emoji. The core model owns copied snapshots; callbacks
borrow commit text only until they return. Playground commits are immediately
freed, and neither input nor commit text is logged.

## Input method bundle and installation

Native preferences and their offscreen/native diagnostics are described in
[Phase 5 preferences](phase5-preferences.md). `test-ui` includes disposable
preferences save/reload/defaults and offline maintenance tests. `bundle` signs
the nested settings companion before signing the outer IME; `verify-bundle`
verifies both signatures. Neither ordinary builds nor preferences diagnostics
register an input source or write personal configuration.

```sh
zig build bundle
zig build verify-bundle
zig build imk-probe
zig build install-ime -- --dry-run
```

The developer artifact is `zig-out/Inkora.app`. Its native executable currently
has a macOS 27.2.1 deployment target, matching `LSMinimumSystemVersion`. It links
the discovered system librime and transitive libraries. The bundle is ad-hoc
signed for local development; dependency bundling, older deployment targets and
release signing remain Phase 6.

`verify-bundle` lints the production Info.plist, verifies its signature, and stages
the same built executable in `InkoraBundleCheck.app`. That carrier runs
`--check-bundle PATH`, where PATH is the production bundle under inspection.
It validates that bundle's metadata and deploys its actual schema resources into
isolated Rime data, then verifies ownership of a separate diagnostic IMK endpoint.
`bundle-check-files` assembles the carrier without running it. Direct check mode
from the production bundle is rejected, keeping the production endpoint out of
diagnostic startup. Neither diagnostic invokes TIS registration.

The three endpoint identities are explicit in `src/platform/macos/imk.zig`:

| Role | Bundle identifier | Registered local endpoint |
| --- | --- | --- |
| Production | `org.inkora.inputmethod.Inkora` | `org.inkora.inputmethod.Inkora_Connection` |
| Controller probe | `org.inkora.testing.IMKProbe` | `org.inkora.testing.IMKProbe_Connection` |
| Bundle check | `org.inkora.testing.BundleCheck` | `org.inkora.testing.BundleCheck_Connection` |

The diagnostic plists have no input-mode/TIS source declarations. Each diagnostic
identity supports one live process; a second invocation fails
`ServerEndpointOccupied`. Controller and bundle checks can run concurrently
because they use different identities. Normal startup checks availability before
Rime initialization/deployment, then checks again immediately before constructing
the server. After construction it requires a live local connection whose receive
port matches the registered endpoint. A non-null IMKServer is insufficient.
The Objective-C exception boundary queries public local Mach name-server and
current-process NSConnection metadata, without sending client requests. All
Foundation query objects are borrowed within an autorelease pool. The returned
server is retained and released by its Zig owner.

Normal startup deploys into Inkora's own user directory before server creation;
`--user-data PATH` and `--no-deploy` remain available for dedicated workspaces.

`imk-probe` runs a separately staged probe bundle. macOS rejects arbitrary fake
objects passed to the real IMKInputController initializer. The probe therefore
uses NSObject fixture carriers attached to the production Zig state and shared
callbacks, alongside a real IMKServer and real Rime. It verifies marked text,
UTF-16 selection/replacement, commits, caret conversion, paging/editing, session
isolation, focus transitions, secure/shortcut bypass, exception containment,
repeated state lifecycles, reentrant close during marked text/focus-change commit,
and nested activation during commit. The intentional failing
client prints one `ClientUnavailable` diagnostic. This fixture probe alone does
not verify native IMKInputController initialization or cross-process transport.

The same probe also uses a real offscreen NSTextView with a test-only native
selector adapter in `tools/imk_native_text_client.m`. Zig checks replacement of
an existing selection after a ZWJ emoji and combining accent, real-Rime marked
text/Chinese commit/Escape, Unicode marked-text update/cancel, UTF-16 selections
covering a supplementary scalar, and invalid UTF-8 leaving the view unchanged.
Assertions compare only owned fixed test text; no text is logged. The factory
returns a retained view; the controller retains it independently and both owners
release it. Objective-C forwarding stays inside the production exception boundary.
Geometry is fixed by this fixture and is not a real-client caret assertion.
On this host the offscreen view can retain a zero-length marked range at the
document end after commit; absent-mark checks require `hasMarkedText == false`
and zero length, without assuming the inactive location equals `NSNotFound`.
The debug/safe runs passed on 2026-12-04. Earlier production-namespace diagnostics
could emit connection-registration warnings while still returning a non-null
server. The isolated identities and ownership checks now reject that false
success path. Local endpoint ownership does not establish cross-process client
initialization or text transport; those remain separate real-client checks.

```sh
zig build imk-client-probe -- --timeout 180
```

`imk-client-probe` opens a disposable real Cocoa NSTextView in a separate bundle.
Run it with the installed Inkora service, manually select Inkora, then type
`nihao` and Space. It exits successfully only after observing marked text, an
onscreen Inkora-owned candidate window, and the exact `你好` commit in its own
text view. Window inspection reads process/layer/opacity metadata, without
screenshots, window titles, or another client's text. No raw text is logged.
The tool does not synthesize keyboard events or call source enable/select APIs.
Only one Inkora service should be running. Focus changes pause observation;
`--timeout` accepts 1..600 seconds. Success/failure closes the disposable window.
Do not activate the IME's window to inspect candidates while composing: changing
focus may finish the composition. This check passed against the updated installed
service on 2026-12-04; external application results remain separate.

```sh
zig build imk-client-probe -- --click-and-continue --timeout 300
```

The click protocol first asks for `nihao` and a physical click on the first
candidate. Without clicking back into the text view, type `zhongguo` and Space.
The probe checks two separate marked-text/candidate observations and the exact
combined commit, while sampling client activation, key-window status and the
text view's first-responder identity every 200 ms. Once composition begins,
leaving the client or changing the source fails the protocol. Do not inspect
the IME by activating its app during this check. Window titles show each step;
the disposable text is never logged. The probe does not identify the selection
device, so operator confirmation is required to record physical mouse behavior.
The focus samples cannot rule out transitions shorter than the sampling period.

```sh
zig build imk-client-probe -- --switch-clients --timeout 300
```

The client-switch protocol creates two independently owned NSTextViews and
asserts that their public NSTextInputContext objects differ. In upper A, type
`nihao` without committing. Click lower B, type `zhongguo` and Space, then click
at the end of A and type `shijie` and Space. The protocol requires A's pending
composition to commit to A on focus change, B to contain its own commit, and A's
continuation to leave B unchanged. It also observes candidate-window bounds via
public CoreGraphics metadata: the panel must move vertically more than 40 points
for the lower client and return within 20 points of the upper client's original
position. These thresholds cover this fixed, single-window layout; they do not
verify display-edge clamping, multiple displays or Spaces. Neither client text
nor window coordinates are logged. The click and client-switch modes are
mutually exclusive. Source selection remains manual for each active client.
The complete A/B/A protocol passed against the installed service on 2026-12-04,
and the user confirmed both expected client values and automatic window closure.

```sh
zig build imk-client-probe -- --secure-input --timeout 300
```

The secure-input protocol uses an upper normal NSTextView and a lower native
NSSecureTextField. Start an uncommitted `nihao` composition in the normal view,
click the protected field and enter only the fixed test letters `nihao`, then
return to the end of the normal view and type `shijie` and Space. AppKit manages
the protected field's secure-input lifetime. The probe only queries the public
`IsSecureEventInputEnabled` state; it never calls enable/disable protection APIs.
It requires observed system protection, no marked text or visible Inkora panel
while the protected field is focused, the exact fixed ASCII test value, released
protection on returning, and recovered Chinese composition. Depending on native
callback order, the old normal composition may commit before protection starts
or be discarded after it starts; it must not remain marked or enter the protected
field. Only this disposable probe's own fixed test value is compared, without
retaining or logging it. These 200 ms observations complement the fixture guard
tests; they do not measure internal engine-call counts or dictionary writes and
do not establish every application's password-field behavior. All extended
protocol modes are mutually exclusive.
The native-field protocol passed on 2026-12-04, and the user confirmed Chinese
recovery and automatic probe closure. Other applications' protected fields remain
separate compatibility checks.

```sh
zig build imk-client-probe -- --keyboard --timeout 600
```

The keyboard protocol guides 17 checkpoints using instructions above its text
view. It checks Escape cancellation; Backspace editing and Space commit; number-1
selection; composition resolution and full selection with Command+A; Return's
literal-code commit; Shift to literal ASCII and back to Chinese; and native
Option+Left/Right cursor movement. The final `shi` case asks the operator to
verify PageDown/PageUp and Down/Up candidate changes before selecting with 1.
On compact keyboards, Fn+Down/Up may provide PageDown/PageUp. Only the final
single-Han commit is machine-checked for that case: page numbers and highlight
contents require explicit operator confirmation. The probe does not read another
process's UI text or identify the physical keys used.

Expectations live in `tools/imk_keyboard_protocol.zig`, independent of AppKit and
the engine. The native adapter supplies borrowed own-view text, marked/panel
state and UTF-16 selection ranges. Resolved test text is cleared between cases;
the label remains above the editor so the candidate window cannot cover the
instructions. Logs contain checkpoint identifiers only. The default timeout is
still 180 seconds; the extended manual protocol can use up to 600 seconds.
All 17 text/selection checkpoints passed against the installed service on
2026-12-04. The user also confirmed page/highlight changes and automatic closure;
those visual confirmations remain distinct from the machine-checked outcomes.

### Cross-application switching

Prepare an empty disposable document, without changing any existing document:

```sh
scratch_dir=$(mktemp -d "$PWD/.zig-cache/inkora-app-switch.XXXXXX")
touch "$scratch_dir/Inkora-App-Switch.txt"
open -g -a TextEdit "$scratch_dir/Inkora-App-Switch.txt"
zig build imk-client-probe -- --switch-apps --timeout 600
```

In the probe, select Inkora manually and type `nihao` without committing. Pause,
then switch to the prepared TextEdit document and pause for two seconds before
typing. Select Inkora there if needed; type `zhongguo`, pause with the candidate
window visible, then press Space. Check that TextEdit contains `中国`, pause for
two seconds, return to the end of the probe's text, and type `shijie` and Space.
The probe should finish with `你好世界`. Keep the document open until its result
has been reported; the tool does not close TextEdit or remove the test file.

The probe checks its own composition/commit, TextEdit's frontmost bundle ID,
candidate disappearance on departure, a visible/hidden candidate cycle while
TextEdit is active, stable own-view text during sampled TextEdit activation, and
Chinese composition/commit after returning. It uses public NSWorkspace metadata
and the existing Inkora-only CoreGraphics window filter. It never reads TextEdit
text, creates an IMK session on its behalf, synthesizes keys or selects a source.
External text and physical interaction remain operator-verified. Sampling is
every 200 ms: brief transitions, exact external caret placement and other apps
remain separate cases. This mode is mutually exclusive with the other protocols.
The first 600-second attempt timed out in its initial stage before any checkpoint
was recorded. It is incomplete and supplies no cross-application pass result.
The repeat on 2026-12-04 passed all three checkpoints; the user confirmed the
expected text in both applications and automatic probe closure. One AppKit
`IMKCFRunLoopWakeUpReliable` diagnostic was emitted during the passing run.

The same protocol supports `--target-app textedit|notes|safari|terminal|zed|vscode`
with `--switch-apps`; the default remains TextEdit. Target bundle identifiers
were checked against the installed application metadata and are matched through
public NSWorkspace/NSRunningApplication properties. Instructions and checkpoint
labels identify the target, while its document text is never read. The argument
is rejected in other modes, with an unknown target, or when repeated.

For Safari, `imk-client-probe-files` also stages `zig-out/ime-client.html`.
Open it in Safari and use empty field A before starting:

```sh
open -a Safari "$PWD/zig-out/ime-client.html"
zig build imk-client-probe -- --switch-apps --target-app safari --timeout 600
```

The offline page uses labeled native textareas and persistent instructions,
retains native focus indicators and resizing, and has no scripts, form submission
or external resources. Modern Web Guidance's forms/accessibility instructions
informed its markup. No web dependency is added to the IME. The page supplies a
manual fixture, not automatic IME assertions. See the
[acceptance ledger](phase3-acceptance.md) for each application's destination,
fixed editing protocol and remaining environment cases. Pause for two seconds
with each candidate window visible, as well as after committing in the target,
so the 200 ms observer can sample the intended states.
The final Safari repeat on 2026-12-04 passed all three checkpoints; the user
confirmed `你好世界` in the probe, `中国` in the local Safari textarea, and automatic
probe closure. One AppKit `IMKCFRunLoopWakeUpReliable` diagnostic was emitted.
Earlier interrupted/withdrawn attempts are not counted as complete passes.
This does not establish Safari's additional editing or physical-selection cases.

The VS Code round trip also passed all three checkpoints on 2026-12-04, and the
user confirmed the expected text in both applications and automatic probe closure.
One AppKit `IMKCFRunLoopWakeUpReliable` diagnostic was emitted during this passing
run. Other VS Code editing, selection and environment cases remain separate.

The Notes round trip passed all three checkpoints on 2026-12-04. The user used a
new test note and confirmed the expected text in both applications and automatic
probe closure. The probe did not read or modify the note. One AppKit
`IMKCFRunLoopWakeUpReliable` diagnostic was emitted during the passing run.
Other Notes editing, selection and protected-field behavior remain separate.

The Terminal round trip passed all three checkpoints on 2026-12-04. A separately
prepared disposable `.command` file launched a Python input reader in a new
Terminal window. It reads and discards lines, without evaluating input, printing
its value or enabling command history. The user confirmed `中国` at its prompt,
`你好世界` in the probe and automatic probe closure. One AppKit
`IMKCFRunLoopWakeUpReliable` diagnostic was emitted during the passing run.
This does not verify Terminal editing, secure keyboard entry or every shell/TUI.

The Zed round trip passed all three checkpoints on 2026-12-04. The user confirmed
the expected text in both applications and automatic probe closure. One AppKit
`IMKCFRunLoopWakeUpReliable` diagnostic was emitted during the passing run.
All six target apps have now passed this bounded switching protocol. Per-app
editing and physical selection remain separate checks in the acceptance ledger.

The installer requires an explicit flag and refuses to overwrite
`~/Library/Input Methods/Inkora.app`. `--dry-run` validates the bundle and prints
the destination without copying files or calling TIS. After the user explicitly
authorizes installation and registration, run:

```sh
zig build install-ime -- --confirm-install
```

This copies only Inkora.app and calls public `TISRegisterInputSource`. The
installer never calls enable/select APIs. macOS may report a default-enabled
input mode while the parent method is disabled; neither is selected by this tool.
The user adds Inkora under System Settings >
Keyboard > Text Input > Edit, then selects it. If registration fails after a
successful copy, the bundle is retained; `--register-existing --confirm-install`
retries registration without replacement. No uninstall/delete operation exists.
For an already installed bundle, `--register-existing --dry-run` validates the
existing copy without registering it again.

To restart only the already installed user service:

```sh
./scripts/restart_macos.sh --dry-run
./scripts/restart_macos.sh
# Equivalent Zig Build entry point, with a longer bounded wait:
zig build restart-ime -- --timeout 120
# Explicitly start a package manually copied into Applications:
./scripts/restart_macos.sh --bundle /Applications/Inkora.app
```

The wrapper works from any working directory. It validates the installed bundle's
identity, executable and signature, then checks the executable path of every
running application with Inkora's production bundle ID. `--bundle` can choose
the fixed Inkora.app path in the user/system Input Methods or Applications
directories. Without it, the tool follows a single running installed copy, or
falls back to the user Input Methods path when none is running. Multiple running
copies require an explicit target. Known installed copies can quit together;
a development path is refused before any quit request. A private lock serializes
restart commands. The tool requests normal application termination, waits for
the old PIDs to exit, and launches the installed bundle in the background. A
macOS-initiated replacement is reused only if it matches the requested target.
A different installed copy being relaunched is an explicit failure, never
reported as success. Success requires one new matching PID
and the production Mach endpoint to remain present for 500 ms. This bounded
readiness check does not establish installed-client typing acceptance.

The default wait is 60 seconds; `--timeout` accepts 1–300. A refusal or timeout
does not trigger forced termination. `--dry-run` creates no lock or other file
and never quits or launches. Restarting does not copy a new build, register,
enable or select an input source, save preferences, or type diagnostic fixtures.
Newly developed features require a separately authorized installed-bundle update.

The main Inkora bundle is a background input-method service with no main window;
double-clicking it does not open preferences. Its production Mach endpoint has
one owner, so an older running copy prevents another copy from starting.
Preferences are available through the input-method menu or the nested
`Contents/Applications/Inkora Settings.app`. Starting an Applications copy does
not register its new path as an input source. Updating the original registered
Input Methods bundle, with a retained backup, is a separate installation action
for persistence across future macOS launches/logins.

After a system upgrade or login, check the running executable path before
diagnosing a compatibility regression:

```sh
ps -axo pid=,comm= | rg '/Inkora.app/Contents/MacOS/Inkora$'
```

A newer Applications copy does not replace an older registered Input Methods
copy. The older settings companion can exit on newer configuration fields, and
the older service can retain already-fixed Shift behavior. Restarting the newer
copy restores that version for the current session; it does not update the
registered bundle for the next login. Preserve the old bundle outside Input
Methods and update the registered path only after explicit installation approval.
Compare executable hashes as well as build numbers when identifying copies:
older developer packages reused build numbers. Do not remove configuration or
learned data to repair this mismatch.

Only one Inkora service should own the production connection name. An older
running `zig-out/Inkora.app` can conflict with the installed copy; duplicate
startup now fails before initializing/deploying Rime, and post-construction
ownership is also required. Diagnostic carriers use separate namespaces.
The authorized installation check
on 2026-12-04 stopped the old development process, then confirmed the installed
service stayed running with an empty stderr and a reachable, valid NSConnection
endpoint. This is an endpoint check, not a completed IMK client-session test.

After installation, record results separately for TextEdit, Notes, Safari,
Terminal, Zed and VS Code: composition/marked text, Space/Return/number and mouse
selection, cursor editing, paging, Escape, client switching, caret positioning,
Command/Option shortcuts, and continued client focus after candidate clicks.
Use disposable text to check secure-input bypass; do not enter credentials or
record sensitive input. Also check full-screen/Spaces and available displays.
Mark only observed results as Manually Verified in the roadmap.

## CLI and deployment

Run commands from the repository root during development:

```sh
zig build cli
zig build cli -- --input zhongguo --select 1
zig build rime-probe -- --repeat 100
```

Installed executables first search `../share/inkora/schemas` relative to their
location, then `resources/schemas` in the working directory. Override with
`--shared-data /absolute/path` to supply another complete schema collection.

The CLI's dedicated default user directory is
`~/Library/Application Support/Inkora/rime`. For experiments, use a different
`--user-data` directory. Do not point it at another input method's workspace.
Startup deployment runs before input; `--no-deploy` reuses predeployed data.
Changing schemas requires supplying the corresponding files and deploying them.

The CLI handles EOF and CRLF. Its input buffer bounds a line to about 4 KiB;
longer lines fail explicitly rather than allocating unbounded memory. Selection
may refine composition instead of producing a commit for partial phrases, just
as in librime. The probe expects full-phrase input for exact commit checks.

## Diagnostics and limits

- `UnsupportedVersion`: install/pick librime 1.18.0; inspect `pkg-config` and
  `otool -L zig-out/bin/inkora-cli` for a header/runtime mismatch.
- Missing `rime_api.h` or `-lrime`: install the development library and pkgconf,
  or supply `-Drime-prefix` / `PKG_CONFIG_PATH`.
- `SchemaUnavailable`: check schema files and deployment output; a missing
  schema is not replaced with fake candidates or a silent default.
- `DeploymentFailed`: inspect private-directory permissions and the stderr
  diagnostic. Deployment start alone is not proof that a schema compiled.
- `MaintenanceInProgress`: never start deployment while clients are active.

Zig's testing/debug allocator checks Zig-owned allocations. It cannot prove the
absence of leaks in librime or other C++ libraries. Phase 6 will add systematic
native heap analysis, timing benchmarks, and long-running/multi-app testing.

A bounded native diagnostic is available on macOS:

```sh
leaks --atExit -- ./zig-out/bin/rime-probe --repeat 100
```

The initial run reported zero leaks, but macOS restricted inspection because
the process was not debuggable. Keep that limitation with the result; do not
interpret it as a complete native-memory safety proof. See the roadmap ledger.

### Observable maintenance and isolated quality tools

`zig build doctor -- --json` inspects Inkora's own copies, configuration metadata
and endpoint without changing a source or settings. Preferences exposes the same
collector through a queued action; errors retain the current draft.
`zig build update-ime -- --dry-run` previews a signed, configuration-compatible
update. `scripts/update_macos.sh --confirm-update` builds Safe and explicitly applies it,
retains the previous full bundle and normally restarts under the maintenance lock.
See [the delivery and acceptance guide](msime-delivery.md) for the Safe prefix,
multiple-copy behavior and configuration rollback boundary.

`zig build lookup -- --profile ice --input nihao` emits isolated first-page JSONL.
`quality-probe` runs fixed synthetic cases, separates top1/top5 from bounded
40-page pool recall, and excludes deployment/recall scanning from query timing.
Neither tool reads personal learning, commits, or controls the installed service.
`prepare-reranker` is a separate explicit pinned download/build;
`rerank-experiment` runs offline and does not link the model into normal input.
