# Phase 2: candidate panel adaptation

The pinned nanoui 0.14.13 implementation supports NSPanel, borderless content,
screen coordinates, Metal rendering and CoreText shaping. Its `Window.create`
and `show` nevertheless call `makeKeyAndOrderFront:`; borderless subclasses
accept key/main status. Its surface also accepts first-responder status.
Those defaults are unsuitable for an IME candidate window.

The minimal Inkora adapter keeps the upstream window, view, events, renderer,
layout and lifecycle, with no fork or source patch:

1. Create a hidden, borderless, nonactivating NSPanel, visible on all Spaces.
2. Before creating any panel, reserve nanoui's `NanoUIBorderlessPanel` class using
   its `objc.defineClass`, with NSPanel as superclass and key/main eligibility
   disabled. nanoui reuses that class and its expected `zigPtr` storage. Inkora
   reserves this class for candidate panels; an already incompatible class is
   rejected. No initialized window changes its native class.
3. Replace `NanoUIView`'s focus-eligibility methods with a query of the owning
   window's `canBecomeKeyWindow`. Candidate views reject first-responder status;
   ordinary host views retain it. Native instances preserve their original class,
   private storage and AppKit KVO bookkeeping.
4. Use `orderFrontRegardless` rather than `Window.show`. Disable moving and
   the system shadow, clear the window background, and enable transparent Metal
   rendering. Inkora draws its own restrained rounded surface and shadow.
5. Keep all AppKit/Metal calls on the main thread and one NSApplication loop.
   Candidate actions go through a platform-independent core model/driver.
6. Pack horizontal candidates by measured CoreText widths; wrap into additional
   rows when needed. Resize without animation and clamp to the caret display's
   visible bounds. The playground supplies a synthetic caret; real client caret
   rectangles are supplied by the InputMethodKit adapter in Phase 3.

The Objective-C Runtime, NSWindow/NSPanel and NSEvent signatures were checked
against the installed macOS SDK headers. This panel adapter needs no native shim.

Phase 3 startup/teardown testing exposed a defect in the initial Phase 2
adaptation: swapping an initialized NSPanel's class, even with matching instance
sizes, broke AppKit KVO cleanup at deallocation. Registering the final class
before construction fixes that failure. The playground now has an outer
autorelease pool, so native window deallocation is exercised on exit. The local
IMKServer bundle check also completes native teardown. These regressions passed
in debug and safe modes.

Verification is split deliberately: headless nanoui Tester checks pixels,
layout, interaction and frame requests; the explicit `--native-check` diagnostic
briefly displays a nonactivating panel and delivers mouse events directly to
that panel through NSWindow. It checks frontmost PID, key-window retention,
candidate commit, ordinary host-view focus eligibility, and idle frame counts without posting global events or
requesting Accessibility access. It does not establish external-client input
delivery, physical mouse behavior, multi-display hardware or full-screen Spaces.

Manual checks must still use real applications before claiming those behaviors.
The adapter's use of source-reviewed nanoui internals requires rechecking on any
dependency upgrade. Reserving an upstream class name and changing its view
methods are explicit integration assumptions, not a stable upstream extension API.

## Dynamic geometry correction

On 2026-12-04 the user reported large candidate displacement, compressed glyphs
and clipping in Zed when typing `ni` and deleting `i`. The old adapter resized
the NSPanel from `Surface.after_frame`. In pinned nanoui, that callback runs
after CPU layout/paint. A native `setFrameSize:` synchronously calls
`updateGeometry`, changing the surface size and Metal drawable size, while its
attempt to rebuild the frame is rejected by `in_frame`. Existing paint instances
can therefore be submitted with a different viewport/drawable size. A new
native invariant check reproduced `FrameViewportChangedDuringLayout` before
the correction.

Panel geometry requests now keep the latest target and dispatch a single
coalesced main-queue update when painting is in progress. Outside painting, a
single nonanimated `setFrame:display:animate:` applies position and size together.
A subsequent frame is explicitly requested. Native geometry is never changed
under the paint instances of an unfinished frame. One geometry state is allocated
from App.gpa per panel and freed by its window's close callback; there is no
per-keystroke geometry allocation. Queued callbacks retain only the native
delegate, revalidate its Zig Window pointer/closed state, and release that token.
They do not borrow a movable Panel or a destroyed Runtime.

Mock and real-Rime native checks passed exact `n` / `ni` / `n` updates and
font growth/shrink, with coherent logical layout, view bounds, Metal texture
dimensions and stable synthetic anchor. Text nodes fit vertically. The IMK
fixture also passed incremental `n`, `i`, Backspace in one Rime session, including
panel growth and restoration at the same fixture caret. All three final native
runs (debug mock/real and safe real) again observed zero extra frames in 250 ms.
These are bounded geometry/frame checks, not a GPU pixel comparison or a
multi-display benchmark.

The queued-close regression closes its panel after CPU frame completion and
before the queued resize, then drains the callback successfully. An earlier
stronger experiment closed a separate panel inside its paint callback and
exposed pinned nanoui wake-list corruption during later teardown. Inkora's
production panel shutdown happens outside painting; closing a native panel
inside painting is not established as supported by this correction.

The authorized installed update preserved the previous bundle at
`~/Library/Application Support/Inkora/backups/20261204-132247/Inkora.app`.
All ten installed files match the built bundle; signature and public connection
checks passed. The user subsequently repeated `n`, `i`, Backspace, `i` in a new
Zed buffer and confirmed normal candidate position and display. This manually
verifies the reported Zed regression, separately from the synthetic-caret tests.

Sources: [pinned nanoui window](https://github.com/justrach/nanoui/blob/v0.14.13/src/window.zig),
[surface](https://github.com/justrach/nanoui/blob/v0.14.13/src/ui/surface.zig),
[runtime](https://github.com/justrach/nanoui/blob/v0.14.13/src/objc.zig), and
the installed SDK's `objc/runtime.h`, `NSWindow.h`, `NSPanel.h`, `NSView.h`,
and `NSEvent.h`.
