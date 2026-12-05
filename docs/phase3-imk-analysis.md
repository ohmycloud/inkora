# Phase 3: InputMethodKit integration

SDK research uses the installed macOS 27.2 headers: `IMKServer.h`,
`IMKInputController.h`, HIToolbox `IMKInputSession.h`, `NSEvent.h`, `Events.h`,
`CarbonEventsCore.h`, `TextInputSources.h`, and IOKit `IOLLEvent.h`.
Squirrel 1.1.2, commit `876adebaf2f612951dcdca8a591de65401222b9a`, was read as
a reference for lifecycle and bundle metadata. No Squirrel code or assets are
copied or linked.

One IMKServer owns the local input-method connection. InputMethodKit creates an
IMKInputController subclass for each client session. The subclass is registered
with Objective-C Runtime before server creation; its extra ivar owns a Zig state
object. Each state owns a core App/Rime session and candidate model, and retains
its client. One shared
nanoui panel renders only the active state. Core contains no AppKit types.

Public `initWithName:bundleIdentifier:` works with the staged bundle metadata.
On this host, the alternative public explicit-class initializer crashes inside
`_IMKServerLegacy` while accessing null private storage; LLDB confirmed the
framework fault. Production therefore uses only the bundle initializer, without
private-framework workarounds.

Remote client calls may synchronously reenter close/focus callbacks. Busy state
and a scoped native-controller retain defer state destruction and cancellation
until the outer callback or candidate frame completes. The previous state is
also guarded while activation finishes its composition. A newer activation
delivered during that commit remains active. Close is idempotent.

The platform maps macOS virtual keys and NSEvent flags explicitly to X11/Rime
KeySyms and modifier masks from pinned librime source. Command and Option
shortcuts pass through. Shift press/release reaches Rime's ASCII composer. No
global event monitor or keyboard override is installed.

Client text uses public IMKTextInput methods, with Cocoa UTF-16 indices converted
from Rime's UTF-8 offsets. Caret rectangles query inline character index zero,
as specified by `IMKInputSession.h` and used by the pinned Squirrel reference.
The insertion cursor can be one past the last inline character; querying that
position can return an empty rectangle and hide otherwise valid candidates.
Rectangles are converted from AppKit's global bottom-left coordinates to nanoui's top-left
coordinates. Missing/invalid caret information hides the panel.

Zig cannot catch Objective-C exceptions. A small Objective-C file provides an
exception boundary around remote IMKTextInput messages and server construction.
It performs no input policy, conversion, session management, or UI logic. Keeping
the boundary entirely inside Objective-C prevents exception unwinding across Zig
frames. Disconnected/misbehaving clients fail closed without logging their text.

`IsSecureEventInputEnabled` is checked before reading event characters or passing
actions to Rime. While secure input is enabled, pending composition is discarded,
marked text is cleared, the panel is hidden, and keys pass through. Events are
not forwarded to Rime when the secure-input query reports protection. This
conservative process-wide check can bypass input
when another application enables secure input. It does not claim to identify
every password field whose application fails to enable the system protection.

The developer bundle uses the existing system librime and transitive libraries;
portable dependency packaging/signing remains Phase 6. The current native
artifact's minimum OS is 27.2.1, also declared in Info.plist. Bundle creation, linting,
and local IMK/fake-client probes do not register an input source. Installation
requires a separately invoked opt-in target and refuses to overwrite an existing
destination. The installer never calls enable/select APIs. macOS can expose a
default-enabled input mode while the parent input method is disabled.

The bundled probe creates a real local IMKServer and deploys real Rime. This SDK
rejects arbitrary fake clients passed to IMKInputController's initializer with
an "unexpected client proxy" exception. The probe does not impersonate a private
proxy. NSObject fixture carriers instead attach to the production Zig state and
reuse its production event/lifecycle callbacks. This fixture probe alone does
not establish native controller initialization or cross-process client transport.

The probe passed marked text/commit/caret, independent sessions, paging/editing,
focus transitions, shortcut/secure bypass, a throwing native-client fixture,
32 state lifecycles, reentrant close during marked-text delivery and focus-change
commit, and nested activation during commit. Zig's debug
allocator reported no leak. The throwing fixture emits the expected generic
`ClientUnavailable` diagnostic, without input text. Separate bundle verification
passed real startup and native teardown. Debug and safe builds passed both probes.
These results do not establish real external-application compatibility. The
TextEdit/Notes/Safari/Terminal/Zed/VS Code matrix requires user activation and
manual verification after installation.

Installation/registration was explicitly authorized and completed on 2026-12-04.
The installed bundle matched all 10 built files byte-for-byte; its signature and
metadata passed verification. A stale development-bundle process initially
occupied the connection. After stopping that process, normal installed-service
startup produced no stderr and its public NSConnection endpoint was reachable
and valid. Native IMKServer initialization can return non-null even when endpoint
registration fails; the initial construction-only bundle check had that
limitation, corrected by the endpoint isolation described below.
TIS reported parent enabled=false, Pinyin enabled=true, and selected=false for
both at installation time. No enable/select API was called.

The user's follow-up reported only Latin letters and no candidate window in Zed.
A separate `imk-client-probe` now provides a disposable bundled NSTextView client.
After manual source selection, a person or native UI driver types the fixed
`nihao` and Space sequence; the probe does not synthesize events. It checks marked
text, an onscreen Inkora-owned candidate window via window metadata, and the
exact `你好` commit. It reads only its own text, does not log that text, and never
enables or selects an input source. Losing focus pauses observation. Its window
closes on success, timeout, or failure.

Before the caret correction, this real client observed marked text and the
expected commit but failed `CandidatePanelNotVisible`. After the correction,
the installed service passed all three checks on 2026-12-04. AppKit emitted one
`IMKCFRunLoopWakeUpReliable` mach-port diagnostic during the successful run.
This establishes real native controller/client transport for the Cocoa probe.
A Zed follow-up also exposed the live candidate window through Accessibility,
but focus-changing automation interrupted the full composition sequence. The
user subsequently verified the candidate window and `你好` commit manually in
Zed on 2026-12-04. Do not infer the remaining application matrix from this result.

The real-client probe also supports `--click-and-continue`. After the first
composition, it asks for another without refocusing and requires the exact
combined commit. Once composition starts, sampled loss of application activity,
key-window status, text-view first responder or selected Inkora source fails
the protocol. The 200 ms samples do not rule out briefer transitions, and the
probe cannot identify a selection device. On 2026-12-04 the user confirmed a
physical first-candidate click followed directly by continued typing; the probe
passed both marked/candidate observations and the combined commit. This records
one real cross-process candidate-click/focus case, separately from synthetic
in-process NSWindow events and the broader external application matrix.

The `--switch-clients` mode creates two real NSTextViews and rejects shared
NSTextInputContext identity before running. Its A/B/A sequence requires the
uncommitted A composition to commit to A on focus change, the next commit to
belong to B, and returning to A to preserve B's text while appending to A.
The probe reads `kCGWindowBounds` with the public
`CGRectMakeWithDictionaryRepresentation` API to check vertical panel movement
between these fixed text views and its return to A. These are bounded geometry
assertions for this layout, not general caret-distance or multi-display checks.
Text and coordinates are not logged. The complete protocol passed against the
installed service on 2026-12-04, with the user confirming the two expected client
values and automatic window closure. A preceding automation attempt timed out
after the UI driver reset; its partial results are not a completed pass.

The `--secure-input` protocol uses a real native NSSecureTextField and the
public `IsSecureEventInputEnabled` query. AppKit manages entry and release; the
probe never calls protection enable/disable APIs. An ordinary pending
composition must be resolved on entry: committing before protection starts or
discarding after protection starts are both allowed, while marked text and
candidate visibility in the protected phase are rejected. The probe compares
only its own fixed ASCII test value, then verifies released system protection
and Chinese recovery in the normal text view. It retains no protected value
and logs no client text. SDK research additionally covered `NSSecureTextField.h`,
`NSControl.h` and the secure-event-input contract in `CarbonEventsCore.h`.

The complete native-field protocol passed on 2026-12-04; the user confirmed
Chinese recovery and automatic probe closure. AppKit emitted one
`IMKCFRunLoopWakeUpReliable` diagnostic during the passing run. These 200 ms
observations complement the existing injected-security fixture's processed-key
guard checks. The native probe does not trace internal engine calls or dictionary
writes, and does not establish the behavior of every application's protected
fields or fields that fail to enable system protection.

The `--keyboard` protocol keeps its fixed expectations in the platform-independent
`tools/imk_keyboard_protocol.zig`. The native adapter supplies borrowed text,
marked state, candidate visibility and Cocoa UTF-16 selection ranges. It guides
Escape, Backspace/Space, number selection, Command+A, Return, Shift ASCII/Chinese
switching and Option cursor movement; it clears only resolved disposable text.
Instruction labels are placed above the editor and do not accept text focus.
An isolated CLI workspace confirmed Return's raw-code behavior using the same
bootstrap schema before the real-client test. No production user directory was
opened by that reference process.

All 17 native text/selection checkpoints passed on 2026-12-04. The user separately
confirmed PageDown/PageUp page changes and Down/Up highlight changes, which are
not machine-inferred from the final Chinese commit. The probe logs only checkpoint
identifiers, never keys or observed text. This is a bounded Cocoa keyboard result,
not a completed application/keyboard-layout matrix. AppKit emitted one
`IMKCFRunLoopWakeUpReliable` diagnostic during the successful run.

The `--switch-apps` diagnostic extends observation across Cocoa/TextEdit/Cocoa
activation. The installed SDK's NSWorkspace/NSRunningApplication headers define
the public `frontmostApplication` and nullable `bundleIdentifier` properties;
the pinned nanoui runtime supplies the existing typed Objective-C messaging.
Only bundle metadata and Inkora window bounds are read externally. Own-view
observations must establish focus-change commit, an inactive stable commit and
fresh Chinese composition after returning. Candidate visibility must disappear
after departure and complete a visible/hidden cycle while TextEdit is frontmost.
TextEdit's document is never read, so its text requires operator confirmation.
The guided pauses accommodate 200 ms sampling; short transitions, external caret
position and other application implementations remain outside this bounded
case. Debug/safe builds passed; the real cross-application run is pending.
Its first 600-second attempt timed out before any initial-stage checkpoint;
that incomplete attempt establishes no compatibility result.

The in-process probe now also exercises the real offscreen AppKit text editor.
The SDK gives IMKTextInput `setMarkedText:selectionRange:replacementRange:` and
NSTextInputClient `setMarkedText:selectedRange:replacementRange:` different
selector spellings. A test-only NSTextView subclass adapts the former to the
latter entirely in Objective-C, so native exceptions remain inside the production
boundary instead of unwinding through a Zig callback. The retained factory result
and controller retain have separate explicit releases. Its caret rectangle is
fixed test geometry; it is not an IMK proxy or a transport/caret-position test.

Zig assertions check document text, marked state, active UTF-16 marked ranges and
selections around a ZWJ emoji and combining accent. Real Rime drives replacement
of an existing selection, Chinese commit and Escape cancellation. Direct calls
to the production native boundary additionally exercise Unicode preedit updates,
whole-supplementary-scalar selections, Unicode commit and invalid UTF-8 rejection.
Only owned fixed text is compared; no text is logged. On this host the offscreen
view returns an inactive zero-length marked range at the document end after
commit. Absence checks use the marked-state flag and zero length rather than
requiring `NSNotFound` in that inactive location.

All assertions passed in debug and safe on 2026-12-04, and the debug Zig allocator
reported no leak. Those initial native-editor runs used the production namespace
and emitted SDK connection-registration diagnostics; construction-only results
were recorded separately from endpoint registration and client transport.
The intentional throwing-client fixture still emits its contained
`ClientUnavailable` diagnostic. This bounded native-editor result adds no manual
acceptance for TextEdit or the broader application matrix.

## Startup endpoint isolation

The installed SDK's `IMKServer.h` documents NSConnection registration, but this
host can return a non-null server when registration fails. Previously the probe
and production artifact shared bundle metadata, and random constructor-name
arguments did not isolate the actual production-normalized endpoint. Startup now
uses explicit production, controller-probe and bundle-check identities, with
dedicated diagnostic plists and fully qualified diagnostic connection names.
No diagnostic input source is registered or enabled.

Before Rime initialization/deployment, the service checks its endpoint's
availability. The factory repeats this immediately before construction and
requires ownership afterward, covering a competing registration between those
steps. The native boundary uses public `NSMachBootstrapServer` local lookup and
`NSConnection.allConnections`: a valid current-process connection with a root
object must have the same receive port as the published name. It sends no client
requests and uses no private IMK classes. Query objects remain inside the native
autorelease pool; the retained server is released by Zig on failure or teardown.
The probe's duplicate-start test is rejected before a second server is constructed.

`verify-bundle` still verifies the actual production signature and metadata. It
then runs the same built executable from an unregistered `InkoraBundleCheck.app`
carrier, passing the production bundle path to `--check-bundle PATH`. Resource
deployment uses that inspected production bundle's actual schema directory.
Strict carrier identity validation prevents direct check-mode use of the
production namespace. Controller and bundle checks can coexist with the installed
service; simultaneous invocations of the same diagnostic identity fail clearly.

On 2026-12-04 combined debug checks passed **31/31 build steps** and safe
install/core/UI/IMK/bundle checks passed **41/41 steps**. Both local diagnostic
servers proved endpoint ownership without registration warnings. Missing check
arguments, the wrong carrier, corrupted inspected connection metadata and an
occupied production endpoint all failed with no success message. The installed
service PID and public endpoint remained unchanged during those negative checks.
The expected throwing-client fixture still emits one contained `ClientUnavailable`.

The authorized installed update then passed production startup with its own
endpoint ownership check, empty startup stderr, matching hashes for all ten files,
signature verification and the separate public connection check. The previous
bundle is preserved at
`~/Library/Application Support/Inkora/backups/20261204-133617/Inkora.app`.
This verifies startup ownership, not additional external-application behavior.

The authorized update preserved the previous application bundle under
`~/Library/Application Support/Inkora/backups/20261204-012844/Inkora.app`.
The updated installed executable matches the built executable and its signature
and public connection endpoint passed checks. No Rime user data was removed.
