# Roadmap and verification ledger

Status vocabulary: **Implemented**, **Build Verified**, **Test Verified**,
**Manually Verified**, **Blocked**, and **Planned**. Source review is not runtime
verification. Initial development results were measured on 2026-12-03; authorized
installation began on 2026-12-04. Later dated entries record subsequent changes
and bounded verification on the same host.

## Phase 0 — Bootstrap

- Implemented: environment inventory, local Git initialization, pinned Zig
  version, native librime discovery, generated C ABI bindings, build targets,
  agent rules, architecture/research/development documentation, license notices.
- Implemented: pinned unchanged upstream dictionary for offline reproducibility.
- Build Verified: default `zig build`, `-Doptimize=safe` (separate prefix), and
  `-Drime-prefix=/opt/homebrew/opt/librime` (separate prefix), each 8/8 build steps.
- Test Verified: formatting check and 5/5 unit tests.
- nanoui 0.14.13 is pinned; runtime results are recorded under Phase 2 below.
- No system settings, input sources, or unrelated user data were modified.

## Phase 1 — librime foundation

- Implemented: version/ABI checks, global runtime ownership, isolated data paths,
  startup deployment, session tracking, processKey, owned snapshots, candidate
  selection, paging, commits, composition clearing, schema and option access.
- Implemented: platform-independent application core; interactive `inkora-cli`,
  batch mode, `rime-probe`, and real engine integration tests.
- Build Verified: `inkora-cli` and `rime-probe` in debug and safe modes.
- Test Verified: 2/2 real engine integration tests; independent sessions,
  snapshot lifetime, every snapshot allocation failure, page-relative selection,
  backspace/Escape, ASCII mode, invalid input/schema/session, 32 repeated commits,
  outstanding-session cleanup, and runtime restart.
- Test Verified: probe converted `nihao`, `zhongguo`, and `shijie` to the actual
  dictionary candidates `你好`, `中国`, and `世界`; all selected candidate/commit
  pairs matched. No candidate output is hard-coded in the implementation.
- Test Verified: 100 real conversions/session create-destroy cycles under the
  native `leaks --atExit` diagnostic. It reported **0 leaks / 0 leaked bytes**.
  macOS also reported that the process was not debuggable and limited inspection
  of restricted process memory; this is a bounded diagnostic, not proof of the
  absence of native leaks. Comprehensive heap analysis remains in Phase 6.
- Test Verified: scripted CLI batch and interactive operation, multiple commits,
  page navigation, editing/cancel, invalid input/selection, CRLF, EOF, argument
  failure exit codes, and installed schema discovery from outside the repository.
- Default probe and integration runs completed without stderr diagnostics after
  adding the required ascii-composer bindings.
- Bootstrap data: original standalone Inkora full-pinyin schema using the real
  Apache-2.0 pinyin-simp dictionary. It is not Rime Ice.
- Manually Verified (user reported, 2026-12-03): Phase 0/1 results accepted by the
  user before continuing. No additional app/focus behavior is inferred from that
  confirmation.

## Phase 2 — nanoui candidate window

- Implemented: platform-independent candidate model/driver, explicitly mocked
  engine fixtures, nanoui candidate view and independent `ui-playground`.
- Implemented: real Rime mode with startup deployment into an isolated workspace,
  owned snapshots and immediate commit release through the application core.
- Implemented: preedit, numbering, highlight, comments, mouse selection, paging,
  horizontal/vertical layouts, Chinese/English/Emoji fallback, light/dark/system
  themes, font settings, radius/padding/opacity and dynamically measured sizes.
- Implemented: hidden borderless nonactivating NSPanel creation, pre-registered
  native panel class rejecting key/main status, window-dependent view focus eligibility, transparent rendering,
  and `orderFrontRegardless` display without patching upstream nanoui.
- Implemented: synthetic caret tracking, nearest-display selection, visible-bound
  clamping, above-caret fallback and constrained-content scrolling.
- Build Verified: the macOS default build includes `ui-playground` (14/14 steps).
- Build Verified / Test Verified: safe-mode installation plus unit/UI checks
  completed with **20/20 build steps and 11/11 tests passed**.
- Test Verified: 6/6 offscreen UI/placement tests, including paging/selection,
  owned snapshot replacement, 100 commit cycles, invalid-input preservation,
  narrow horizontal wrapping, display constraints, transparent corner pixels,
  disabled page controls and no animation/frame timers.
- Test Verified: mock and real Rime `--native-check` diagnostics both displayed
  the panel and delivered mouse events to its NSWindow. Selection committed;
  frontmost PID, key-window state and activation state were preserved on show,
  click and update. The panel remained non-key/non-main. The real Rime diagnostic
  also passed using the safe-mode executable.
- Test Verified: both native modes handled 100 rapid composition updates, then
  recorded **0 additional candidate frames during a 250 ms idle observation**.
  This is a bounded frame diagnostic, not a CPU/GPU performance benchmark.
- Test Verified: light/vertical, dark/horizontal and real Rime `zhongguo` PNG
  snapshots generated and visually inspected; the real first candidate was `中国`.
- Manually Verified (user reported, 2026-12-03): Phase 2 results accepted before
  continuing to Phase 3. The confirmation did not enumerate individual client,
  physical-mouse, multi-display or Spaces results; those are not inferred.
- The ordinary playground process was launched successfully. Desktop automation
  could not attach to the unbundled executable; it was stopped after the launch
  smoke check. This is not recorded as a completed manual interaction check.
- Pending manual verification: physical clicks with continued typing in the
  control window and an external app; multi-display hardware, full-screen and
  Spaces. `--native-check` sends only targeted in-process NSWindow events.
- See `phase2-panel-analysis.md` for source findings, native adaptation and limits.
- Test Verified (Phase 3 regression): fixed post-init class substitution that
  broke AppKit KVO at native window deallocation. Complete autorelease-pool
  teardown now passes. Mock/real native checks and safe real mode pass with
  ordinary host-view focus eligibility preserved; all three again measured
  0 extra frames in the bounded 250 ms idle observation.

## Phase 3 — InputMethodKit

- Implemented: real IMKServer using bundle metadata; native controller subclass
  with per-client core App/Rime session, explicit virtual-key/KeySym/modifier
  conversion, marked text/insertText, UTF-16 ranges, caret conversion and shared
  active-client candidate panel. Deployment completes before server creation.
- Implemented: Command/Option passthrough; Shift press/release; secure-input
  checks before event characters and UI actions, discarding composition and
  bypassing Rime while protected. No global event monitor or raw-input logging.
- Implemented: retained native clients, scoped controller retains, deferred
  reentrant close/cancel, and a minimal Objective-C exception boundary. Zig owns
  policy, lifecycle, engine/session state and rendering.
- Implemented (2026-12-04 correction): query inline character index zero for
  caret geometry instead of the one-past-end insertion cursor. The fixture
  rejects end-cursor geometry and asserts that the candidate panel is visible.
- Implemented: `imk-client-probe`, a disposable real Cocoa NSTextView client.
  Manual source selection and typed fixed test input exercise the real IMK
  transport; the tool never synthesizes keys or enables/selects sources.
- Implemented: its `--click-and-continue` protocol checks two compositions and
  exact combined commits, sampling client activation, key-window status and
  text-view focus every 200 ms. Physical mouse use requires operator confirmation;
  the sampling period cannot rule out briefer focus transitions.
- Implemented: `--switch-clients` creates two real Cocoa text clients with
  distinct input contexts. Its guided A/B/A protocol checks focus-change commit,
  client text isolation, return-to-client continuation, and candidate movement
  using public CoreGraphics window bounds. Geometry thresholds apply only to
  this fixed single-window layout, not multiple displays or display edges.
- Implemented: `--secure-input` uses a native NSSecureTextField, observes the
  public system protection state, checks resolved normal composition and absent
  marked text/candidates in the protected field, then checks Chinese recovery.
  AppKit owns protection lifetime; the probe does not enable/disable protection,
  synthesize input, record protected text or access another client's text.
  Only the probe's fixed test value is compared synchronously.
- Implemented: `--keyboard` guides 17 real-client checkpoints for Escape,
  Backspace/Space, number selection, Command+A, Return, Shift ASCII/Chinese
  switching, Option cursor movement and final candidate selection. Expectations
  are platform independent; the native adapter checks own-view text, marked
  state, panel visibility and UTF-16 selection. Page/highlight changes require
  operator confirmation; they are not inferred from the final Chinese commit.
  Only checkpoint identifiers are logged. Manual timeout accepts up to 600 s.
- Implemented: `--switch-apps` guides Cocoa/TextEdit/Cocoa transitions. It checks
  focus-change commit, inactive own-text stability, an external candidate
  visibility cycle, and Chinese continuation after returning. Only public
  frontmost-app metadata and Inkora window geometry are read externally;
  TextEdit text and physical interaction require operator confirmation.
- Implemented (2026-12-04): explicit `--target-app` choices for TextEdit, Notes,
  Safari, Terminal, Zed and VS Code using verified installed bundle identifiers.
  Each uses the same own-client/candidate observations and requires a separate
  operator run. An offline Safari page supplies two labeled native textareas,
  without scripts, submission or external resources. The
  [acceptance ledger](phase3-acceptance.md) records per-app scope and pending cases.
- Implemented: the in-process probe includes a real offscreen NSTextView with a
  test-only IMK selector adapter. Production controller/Rime and native-boundary
  checks cover existing-selection replacement, Unicode-adjacent composition,
  commit/cancel, inline Unicode updates, UTF-16 selections and invalid UTF-8
  preservation. Fixed fixture geometry makes no external caret-placement claim.
- Implemented (2026-12-04 geometry correction): coalesce panel geometry changes
  until the current paint frame finishes, then apply size/position atomically.
  Window-owned geometry state is allocated once; queued work uses a retained,
  validated native delegate token. This prevents layout/Metal viewport size
  changes midway through a candidate frame.
- Implemented: explicit production/controller-probe/bundle-check identities and
  dedicated diagnostic plists. Startup checks endpoint availability before Rime
  initialization/deployment and requires current-process receive-port ownership
  after IMKServer construction. Duplicate startup fails explicitly. Bundle checks
  use a separate carrier while inspecting the production artifact's metadata and
  actual schema resources; a non-null server alone no longer implies success.
- Implemented: developer Inkora.app with schemas/notices, ad-hoc signing,
  metadata/signature/startup verification, and an explicit opt-in installer.
  The installer refuses replacement and never calls enable/select APIs.
- Build Verified: initial default debug build and bundle verification combined
  completed **26/26 steps**. The native developer bundle targets macOS 27.2.1
  and depends on installed librime/transitive libraries.
- Build Verified: final standalone `zig build` completed **16/16 steps**.
- Build Verified / Test Verified: safe install + core/UI tests + IMK probe +
  bundle verification completed **38/38 steps, 16/16 tests passed**.
- Test Verified: combined core/UI/integration/probe run completed **17/17 build
  steps, 18/18 tests passed** (10 core/key/Unicode, 6 UI, 2 real integration).
  The real engine probe again matched nihao/zhongguo/shijie candidates and commits.
- Test Verified: bundled IMK probe completed **11/11 steps** in debug; safe also
  passed. A real local IMKServer and real Rime exercise production Zig state and
  shared callbacks through in-process NSObject fixture carriers. Checks cover
  marked/commit/UTF-16/caret, isolated sessions, paging/editing/selection, focus
  transitions, shortcut/secure bypass, native-client exception containment,
  32 state lifecycles, reentrant close during marked text/focus-change commit,
  and nested activation during commit. Zig debug allocator found no
  leaks. The throwing-client fixture emits one expected `ClientUnavailable`.
- Test Verified: bundle checks passed metadata/resources, signature, real Rime
  deployment and local IMKServer startup plus native teardown, in debug and safe.
- Test Verified: formatting and local documentation-link checks passed.
- Test Verified: installer dry-run passed. No-opt-in and conflicting-flag paths
  refused execution; destination existence was unchanged during those checks.
- Test Verified (2026-12-04, explicit user authorization): copied Inkora.app to
  `~/Library/Input Methods/Inkora.app` and registered it successfully. All 10
  installed files matched the built bundle byte-for-byte; signature/metadata
  and installed-bundle construction/teardown checks passed.
- Test Verified: an old development-bundle process initially occupied the IMK
  connection. After stopping that old process, the installed normal service
  stayed running with no stderr diagnostics, and its public NSConnection
  endpoint was reachable and valid. The isolated smoke process was then stopped.
  This does not establish actual IMK client initialization or text delivery.
- Test Verified: filtered, read-only TIS queries returned the registered parent
  and Pinyin mode. Parent enabled=false; Pinyin enabled=true (default mode flag);
  selected=false for both. The installer did not call enable/select APIs.
- Test Verified (2026-12-04): the real Cocoa probe reproduced the missing panel
  before the correction: marked text and the expected commit were observed, but
  it failed `CandidatePanelNotVisible`. Against the updated installed service,
  it passed marked text, onscreen candidate-window metadata and exact `你好`
  commit. AppKit emitted one `IMKCFRunLoopWakeUpReliable` mach-port diagnostic
  during the successful run. This verifies native IMKInputController creation
  and cross-process text delivery for this bounded Cocoa case.
- Test Verified: the authorized update preserved the prior bundle at
  `~/Library/Application Support/Inkora/backups/20261204-012844/Inkora.app`.
  Installed/built executable hashes match; signature and the installed public
  connection endpoint checks passed. Rime user data was preserved.
- Manually Verified (user reported, 2026-12-04): after initially reporting only
  English letters in Zed, the user retested the updated installed version and
  confirmed that the candidate window appears and `nihao` + Space commits `你好`.
- Build Verified / Test Verified: the extended Cocoa probe compiled in debug
  and safe (**9/9 safe build steps**); formatting, default build and core/UI tests
  passed. Its completed click protocol observed two separate marked compositions,
  visible candidate windows and exact combined `你好中国` commit while sampled
  client activation, key-window and text-view focus remained valid. AppKit
  emitted one `IMKCFRunLoopWakeUpReliable` diagnostic during the passing run.
- Manually Verified (user reported, 2026-12-04): in the disposable Cocoa client,
  the user physically clicked the first candidate for `nihao`, then typed
  `zhongguo` and Space without refocusing. The result was `你好中国` and the probe
  closed successfully. This establishes this click/continued-typing case, not
  the same mouse behavior in every external application.
- Build Verified / Test Verified: the client-switch probe compiled in debug
  and safe (**9/9 safe steps**); formatting, default build and core/UI tests
  passed. A complete real-client run verified distinct NSTextInputContexts,
  focus-change commit to A, isolated B commit, return-to-A continuation, and
  candidate-panel movement away from and back to A. AppKit emitted one
  `IMKCFRunLoopWakeUpReliable` diagnostic during this passing run. An earlier
  automation attempt reached the return-to-A stage before its driver reset and
  the probe timed out; that incomplete attempt is not counted as a pass.
- Manually Verified (user reported, 2026-12-04): completed A/B/A input in the
  disposable Cocoa probe. A contained `你好世界`, B contained `中国`, and the
  successful probe closed automatically. This covers two text clients in one
  application; switching across separate applications remains a distinct case.
- Build Verified / Test Verified: `--secure-input` compiled in debug and safe
  (**9/9 safe steps**); formatting, default build, core/UI tests and conflicting
  mode argument guards passed. The completed native-field protocol observed
  system secure input enabled, no marked text or visible Inkora candidates
  while the protected editor was focused, the exact fixed ASCII test value,
  released protection after returning, and successful Chinese recovery. AppKit
  emitted one `IMKCFRunLoopWakeUpReliable` diagnostic during this passing run.
  These are 200 ms observations, not engine-call or dictionary-write tracing.
- Manually Verified (user reported, 2026-12-04): followed the fixed-text protected
  field sequence, returned to normal Chinese input, and observed automatic probe
  closure. This verifies the native Cocoa control case; other applications'
  protected-field implementations remain separate validation cases.
- Build Verified / Test Verified: the keyboard protocol compiled in debug and
  safe (**9/9 safe steps**); formatting, default build, core/UI tests, conflicting
  mode guards and timeout validation passed. An isolated bootstrap CLI reference
  confirmed Return's literal-code behavior before the native run. The installed
  service passed all **17 real-client text/selection checkpoints**, covering
  cancellation, deletion, Space/number commits, Command+A selection, Return code
  commit, Shift ASCII/Chinese recovery and Option cursor movement. AppKit emitted
  one `IMKCFRunLoopWakeUpReliable` diagnostic during the passing native run.
- Manually Verified (user reported, 2026-12-04): completed all keyboard instructions,
  observed candidate page and highlight changes, and confirmed automatic window
  closure. The page/highlight result is operator-reported, not inferred by the
  probe from its final single-Han commit. Other applications and keyboard layouts
  remain separate compatibility cases.
- Build Verified / Test Verified: the cross-application diagnostic compiled in
  debug and safe (**9/9 safe steps**). Formatting, default build and core/UI
  tests passed. Real Cocoa/TextEdit/Cocoa execution and external text confirmation
  are pending; a compiled diagnostic does not establish app compatibility.
- Test Verified: the first cross-application run ended `ProbeTimedOut` in its
  initial stage with no recorded checkpoint. The attempted run is incomplete;
  no TextEdit or cross-application compatibility pass is inferred.
- Test Verified (2026-12-04 repeat): all three Cocoa/TextEdit/Cocoa checkpoints
  passed against the installed service, including focus-change commit, stable
  own inactive text, an external candidate visibility cycle and Chinese recovery.
  AppKit emitted one `IMKCFRunLoopWakeUpReliable` diagnostic during this run.
- Manually Verified (user reported, 2026-12-04): the round trip produced
  `你好世界` in the probe and `中国` in TextEdit, with automatic probe closure.
  This covers the bounded switching protocol; TextEdit editing, mouse selection
  and other environment cases remain separate checks.
- Build Verified / Test Verified: formatting and default build passed after
  adding explicit app targets. Combined unit/client/controller/bundle checks
  completed **33/33 debug steps**; safe client assembly completed **10/10 steps**.
  All seven new/existing argument guard cases failed as expected in both modes,
  before creating a window, and help listed all six targets. Offline page staging,
  labels/help references and absence of executable/external resources passed
  structural checks. The contained throwing-client diagnostic remained expected.
- Earlier incomplete attempt: the first Safari round trip had correct text
  reported by the user but no automatic closure; only checkpoint 1/3 was observed.
  The user reported an accidental click and requested a fresh run. The old
  disposable probe was stopped and a new empty local page/probe was opened;
  neither partial run is counted as a complete automatic pass.
- Test Verified (2026-12-04 final Safari repeat): all three target-specific
  checkpoints passed against the installed service. The probe observed its own
  focus-change commit, stable inactive text, an external candidate visibility
  cycle and recovered Chinese input. AppKit emitted one
  `IMKCFRunLoopWakeUpReliable` diagnostic during the passing run.
- Manually Verified (user reported, 2026-12-04): the final Safari round trip
  produced the expected `你好世界` in the probe and `中国` in the local textarea,
  with automatic probe closure. Earlier confirmations withdrawn by the user
  are not counted. Safari editing, physical candidate selection and environment
  cases remain separate pending checks.
- Test Verified (2026-12-04 VS Code run): all three target-specific cross-app
  checkpoints passed, covering focus-change commit, stable own inactive text,
  an external candidate visibility cycle and Chinese recovery. AppKit emitted
  one `IMKCFRunLoopWakeUpReliable` diagnostic during the passing run.
- Manually Verified (user reported, 2026-12-04): the VS Code round trip produced
  the expected `你好世界` in the probe and `中国` in the disposable VS Code document,
  with automatic probe closure. Remaining VS Code editing and physical-selection
  cases are not inferred from this result.
- Test Verified (2026-12-04 Notes run): all three target-specific cross-app
  checkpoints passed. The probe checked its own composition resolution and
  inactive text, the external candidate visibility cycle and Chinese recovery.
  One AppKit `IMKCFRunLoopWakeUpReliable` diagnostic was emitted.
- Manually Verified (user reported, 2026-12-04): the Notes round trip produced
  `你好世界` in the probe and `中国` in the new test note, with automatic probe
  closure. The probe did not inspect the note; other editing, selection and
  security cases remain pending.
- Test Verified (2026-12-04 Terminal run): all three target-specific cross-app
  checkpoints passed, covering the own-client focus-change commit and inactive
  text, an external candidate visibility cycle and Chinese recovery. AppKit
  emitted one `IMKCFRunLoopWakeUpReliable` diagnostic during the passing run.
- Manually Verified (user reported, 2026-12-04): the Terminal round trip produced
  `你好世界` in the probe and `中国` in the disposable input-reader prompt, with
  automatic probe closure. The reader discards lines without evaluating them or
  enabling command history. Terminal editing, secure keyboard entry and shell/TUI
  compatibility remain separate checks.
- Test Verified (2026-12-04 Zed run): all three target-specific cross-app
  checkpoints passed, covering focus-change commit, stable own inactive text,
  an external candidate visibility cycle and Chinese recovery. One AppKit
  `IMKCFRunLoopWakeUpReliable` diagnostic was emitted during the passing run.
- Manually Verified (user reported, 2026-12-04): the Zed round trip produced
  `你好世界` in the probe and `中国` in the new disposable document, with automatic
  probe closure. All six target app-switch runs have passed machine checkpoints
  and operator confirmation; the per-app editing/selection baseline is pending.
- Build Verified / Test Verified (2026-12-04): default build and formatting
  passed. Combined core/UI, updated IMK probe and bundle verification completed
  **28/28 debug steps**; safe IMK probe and bundle verification completed
  **22/22 steps**. Real NSTextView assertions passed Unicode-adjacent replacement,
  real-Rime composition/commit/Escape, supplementary-scalar selections,
  marked-text update/cancel and invalid-text preservation. Zig's debug allocator
  reported no leak. The expected throwing-client `ClientUnavailable` remained
  contained. The installed service occupied the connection, causing SDK
  registration diagnostics: local construction passed, endpoint registration
  was not asserted. This adds no external-application manual acceptance.
- Test Verified (2026-12-04): the new native invariant check failed against the
  old adapter with `FrameViewportChangedDuringLayout`, reproducing the cause of
  the reported Zed compression/clipping. After correction, debug mock/real and
  safe real native checks passed `n` / `ni` / `n`, font growth/shrink, layout/view/
  actual Metal texture dimensions, stable synthetic anchor, candidate click and
  queued-close cleanup. Each measured zero extra frames in 250 ms. The IMK
  fixture also passed incremental `n`, `i`, Backspace through one real Rime
  session with candidate growth and restoration at a fixed caret.
- Build Verified / Test Verified: formatting and default build passed; combined
  core/UI/IMK/bundle checks completed **28/28 debug steps**, and the safe install/
  core/UI/IMK/bundle run completed **38/38 steps**. Zig's IMK-probe debug allocator
  reported no leak. Existing occupied-connection and throwing-client diagnostics
  retain their documented scope. An experimental close inside a paint callback
  exposed upstream wake-list corruption; the passing queued-close regression
  closes after CPU frame completion, matching production panel shutdown.
- Test Verified: updated the installed bundle under the existing installation
  authorization. All **10 files** match the build; signature, normal service
  startup with empty stderr, and public connection checks passed. The previous
  bundle is preserved at
  `~/Library/Application Support/Inkora/backups/20261204-132247/Inkora.app`.
- Manually Verified (user reported, 2026-12-04): after the update, a new Zed
  buffer passed `n`, `i`, Backspace, `i`; candidate position and display were
  normal, without the reported compression, stretching or clipping. Other
  application/display cases remain separate acceptance items.
- Build Verified / Test Verified (2026-12-04): isolated startup verification,
  core/UI/IMK/bundle checks completed **31/31 debug steps**; safe install and checks
  completed **41/41 steps**. Both diagnostic servers proved local endpoint
  ownership without production connection-registration warnings. A second
  same-process probe startup was rejected while retaining the first endpoint.
- Test Verified: missing check arguments, wrong diagnostic carrier, corrupted
  inspected connection metadata and an occupied production endpoint failed
  without a success message or attempted duplicate registration. The existing
  installed PID and public endpoint remained unchanged during negative checks.
  The expected throwing-client diagnostic remained contained, with no Zig leak.
- Test Verified: installed the startup-ownership correction under the existing
  authorization. Normal startup proved ownership of the production endpoint;
  stderr was empty, all **10 files** matched the built bundle, and signature and
  separate public connection checks passed. The previous bundle is preserved at
  `~/Library/Application Support/Inkora/backups/20261204-133617/Inkora.app`.
  This adds no new external-application manual acceptance.
- Test Verified: formatting, default build, core/UI/integration/probe checks and
  mock/real native panel checks passed after the caret correction. The native
  checks again measured 0 extra frames in their bounded 250 ms idle observation.
- Manually Verified (user reported, 2026-12-04): all six target applications
  passed all four baseline checks: pinyin deletion and Space commit, Escape
  cancellation preserving committed text, number-1 selection, and a physical
  candidate click followed by continued Chinese typing without refocusing.
  The compact protocol specified each intermediate result and final
  `你好你好你好中国`. These **24 cases are operator-verified**, not automated tests.
- Phase 3 application baseline accepted: six real app-switch runs (**18/18
  automated checkpoints** plus operator text confirmation) and the separate
  four-case baseline in every target app satisfy the project brief's basic
  application acceptance. Phase 4 is current. Additional secure-input,
  shortcut, display and Spaces coverage remains Pending toward Phase 6.
  This SDK rejects arbitrary
  fake clients at the native initializer; fixture-carrier results alone still
  do not establish a native client connection.
- Installation/registration authorization has been fulfilled. No automatic
  source selection or System Settings edit was performed. The remaining manual
  work is pending, not labeled Blocked without evidence of an obstacle.

## Phase 4 — Rime Ice (Implemented / Test Verified; manual acceptance Pending)

- Implemented (2026-12-04): pinned Ice revision
  `927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6`, a 42-file SHA-256 manifest,
  and an explicit Zig `prepare-ice` tool. It retains upstream files/notices,
  stages in a unique cache directory, refuses replacement and verifies repeat
  preparation. No fetch/preparation is part of an ordinary build or key handler.
- Implemented: explicit CLI/probe `--profile ice`, independent shared/user data
  and startup hash verification, including rejection of extra scripts/symlinks.
  The default remains bootstrap unless a versioned IME configuration selects Ice.
- Implemented: required-module validation through librime's public C ABI with
  failure cleanup; reviewed installed librime-lua source pin and its Lua runtime.
  Core exposes per-session schema/option changes; the CLI supports full/Flypy
  switching and simplified/traditional selection.
- Build Verified: the initial isolated milestone's default debug build completed **16/16 steps**; the
  preparation tool and Ice integration target compile in debug and safe.
- Test Verified: **11/11 unit tests**, **2/2 bootstrap integration tests**, and
  the default three-conversion Rime probe pass after the engine changes.
  That milestone's combined unit/bootstrap/Ice/probe run reports **13/13 build steps**
  and **15/15 tests passed**.
- Test Verified: Ice integration passes in debug and safe. It verifies exact
  full/Flypy Chinese fixtures, real Lua calculation, private custom phrases in
  both schemas, simplified/traditional conversion, independent options, ASCII
  bypass/recovery, schema isolation, missing-module cleanup, invalid-module
  rejection, reopening compiled data and unchanged shared hashes. A separate
  case rejects an unreviewed `rime.lua` before runtime startup.
- Test Verified: full and Flypy diagnostic probes each submit `你好`, `中国`,
  `世界`; scripted interactive CLI checks private phrases, schema/option changes,
  invalid-schema preservation and no-deploy reopening. Five preparation/startup
  guard checks pass without publishing invalid data or overwriting a fixture.
- Source Reviewed: root GPL-3.0 and mixed per-file/source notices; retained GPL
  and librime-lua BSD texts. The English dictionary's cited source has a separate
  commercial-use notice, and complete redistribution review remains pending.
  Ice data/plugin binaries are excluded from the default bundle. See
  [the Phase 4 data inventory](phase4-data.md) for pins, evidence and commands.
- Implemented / Test Verified: the v2 prepared profile adds separate Emoji
  configuration/schema adapters with explicit `short_circuit` matching, preserving
  all 42 upstream files and the original parser's default behavior. Installed
  OpenCC 1.4.2 headers, pinned parser and JSON schema were reviewed. Real
  full/Flypy Emoji-on/off checks pass without the former validation warnings.
- Implemented (learning maintenance milestone): a nonblocking private-workspace
  lock held by every updated Rime runtime until after finalization; explicit Ice
  ownership markers; offline status, recoverable archive/reset and exact restore.
  Only the active `rime_ice.userdb` is moved. No user file is deleted or current
  database overwritten; custom phrases, configuration and sync snapshots remain.
- Build Verified: the maintenance milestone's default build completes **18/18
  steps**, including the real `inkora-learning` tool. The public levers C header
  and pinned source were reviewed; generic versioned table checks now also cover
  custom module APIs. Every runtime call site supplies its lifetime-borrowed Io.
- Test Verified: **19/19 tests pass in debug and safe** (15 unit, 2 bootstrap,
  2 Ice). Fixed-fixture exports verify learned records survive full runtime
  restart, become empty after reset, and match the original after exact restore.
  Tests also cover live-runtime exclusion, missing/invalid archives, overwrite
  refusal, unchanged configuration, symlink rejection and foreign/unmarked paths.
- Test Verified: default and full/Flypy Ice probes pass after workspace locking;
  IMK/controller and bundle-startup regressions pass **25/25 build steps** in
  isolated diagnostic carriers. The expected contained `ClientUnavailable`
  diagnostic remains present; these probes do not repeat external-app acceptance.
- Test Verified: a process-level CLI fixture rejects maintenance and a second
  runtime while the first is alive, then passes offline status, archive, exact
  restore, missing/invalid archive guards, existing-database refusal and
  no-deploy reopening. Both custom-phrase files remain usable and configuration
  hashes stay unchanged. The first attempt timed out because the test driver
  mixed pipe buffering with readiness polling; the corrected direct-read driver
  completed. No production user directory was used.
- Implemented: strict version-1 startup JSON, full/Flypy schema selection and
  per-client traditional/Emoji/ASCII defaults through core. Normal service reads
  Inkora's own `ime.json`; missing configuration keeps bootstrap. Invalid personal
  configuration or unavailable Ice can recover into a separate bootstrap
  workspace. Explicit configuration parse errors and strict mode fail clearly.
  The generator verifies prepared data, can check a temporary deployment, writes
  reviewable JSON exclusively with mode 0600 and never installs a source.
- Build Verified / Test Verified: the configuration milestone's default install
  and unit run completes **23/23 build steps**. The combined default
  engine/controller/bundle suite completes **37/37 steps**, with **21/21 tests**
  passing across debug and safe (17 unit, 2 bootstrap, 2 Ice). Safe configured
  full-pinyin controller/bundle checks also pass **25/25 steps** in a separate prefix.
- Test Verified: nine explicit bundle configuration cases cover full pinyin,
  Flypy/traditional, ASCII defaults, missing-data fallback/strict rejection,
  malformed/unknown/duplicate JSON and a missing explicit file. Three configured
  native-controller runs verify full/Flypy/ASCII defaults, Emoji, marked text,
  candidate panel, exact commits and per-client option isolation. Six generator
  guards, checked output, permissions, stdout JSON and overwrite refusal pass.
  These fixture checks do not establish installed-source Ice acceptance.
- Test Verified (authorized installed update, 2026-12-04): the signed safe build
  is installed with a validated full-pinyin Ice configuration. Prepared shared
  data lives in Inkora's own stable Application Support directory, separate
  from the new `rime-ice` user workspace and the retained bootstrap workspace.
  The new process owns the production endpoint, retains the Ice workspace lock,
  has a deployed Ice schema and starts with empty stderr. The previous app is
  preserved under `backups/20261204-152204-pre-phase4/Inkora.app`; there was no
  previous personal JSON configuration. Update evidence is retained under
  `updates/20261204-152204-phase4-ice-config/`. No source was enabled or selected
  programmatically.
- Test Verified / Manually Verified (2026-12-04): the installed Ice full-pinyin
  service passes the real Cocoa client probe with exit code 0: composition,
  visible candidate window and exact commit all pass. The user confirms the
  test passed and the window closed automatically. One previously observed
  macOS `IMKCFRunLoopWakeUpReliable` diagnostic accompanies the successful run.
  This accepts the basic installed full-pinyin path; it does not repeat the
  six-app editing baseline with Ice or manually accept Flypy/traditional modes.
- Pending: broader installed Ice schema/app acceptance and distribution review.
  The later compatibility gate below adds repeatable plugin/schema evidence.
  The [Ice acceptance ledger](phase4-acceptance.md) tracks these results
  independently of the accepted bootstrap baseline.
  These isolated development milestones do not mark all of Phase 4 complete.
- Implemented (schema-menu milestone): macOS F4 reaches Rime's existing
  switcher; Control+grave also opens the menu. Numeric selection and the guarded
  candidate action select full pinyin/Flypy without committing menu labels.
  The existing Control+Shift+4 binding changes traditional output per client.
- Implemented: discard dismisses an active switcher after clearing its underlying
  composition. This fixes a reproduced protected-input cancellation failure.
  Explicit core schema changes also dismiss an old menu after validating the
  destination; a reproduced invalid-state regression now has a dedicated check.
  Invalid destinations preserve the existing menu/composition. Reviewed installed
  C headers and pinned librime sources establish the `.default` active-context
  behavior; no C++ interface or raw client characters are used for cleanup.
- Test Verified: the debug combined engine/UI/IMK/bundle run passes **40/40 build
  steps and 29/29 tests** (18 unit, 6 UI, 2 bootstrap, 3 Ice). Safe unit/bootstrap/
  Ice checks pass **23/23 tests**. Full/Flypy probes still submit the three exact
  Chinese fixtures. The new integration case exercises both schemas, F4 and
  Control+grave, with/without existing composition, independent-client retention,
  discard recovery, valid schema replacement and invalid-request preservation.
- Test Verified: all six configured native runs pass (full/Flypy/ASCII in debug
  and safe). They cover F4 from ASCII mode, numeric schema selection, guarded
  candidate-action selection, Control+grave, both native text forms of the
  traditional hotkey, Escape restoring composition, protected-input interruption,
  menu dismissal on deactivation and independent-client defaults. Safe bundle/
  controller checks complete **25/25 steps**. Mock and real-Rime candidate native
  regressions also pass; no external keys are synthesized by these fixtures.
- Test Verified (authorized installed correction, 2026-12-04): the new signed safe
  build is installed and the production endpoint/Ice workspace lock are verified.
  Startup stderr is empty and the active full-pinyin configuration's hash is
  unchanged. The previous app and a configuration snapshot are preserved under
  `backups/20261204-162549-pre-switcher/`; update evidence is retained under
  `updates/20261204-162549-phase4-switcher/`. No new physical schema-menu or
  cross-application acceptance is inferred from this update.
- Operator decision (2026-12-04): the Ice Zed app-switch run was skipped at the
  user's request. Its probe had timed out at the first stage, observed no
  composition/candidate window and exited. No successful checkpoint is inferred;
  this does not mark the app-switch case passed, failed for the IME, or blocked.
- Implemented (offline phrase-import milestone, 2026-12-04): `inkora-phrases`
  validates UTF-8 tables by default, fixes schema metadata and imports only with
  an explicit schema, marked inactive Ice workspace and apply action. It limits
  input/output size, validates codes/weights, refuses duplicate rows, symlinks
  and special files, and never prints phrase contents. Exact prior bytes are
  preserved before atomic publication; identical content creates no backup.
  Full/Flypy tables, configuration, learning and shared data remain independent.
- Build Verified / Test Verified: formatting and the default build pass
  (**22/22 steps**). Combined unit/bootstrap/Ice checks pass **28/28 tests in
  debug and safe**, each in **10/10 steps** (22 unit, 2 bootstrap, 4 Ice).
  Added real-engine coverage imports both schema tables, rejects live maintenance,
  preserves the previous table and reloads an offline update without deployment
  or learning reset. Full/Flypy and bootstrap conversion probes pass again.
- Test Verified: a process-level isolated CLI fixture passes default validation,
  argument/unmarked-workspace guards, active-runtime exclusion, dry-run,
  private 0600 publication, identical-content no-op, exact backups, invalid-import
  preservation, backup reimport and both no-deploy schema conversions. Separate
  command-line checks reject pipe/directory/symlink sources and a pipe destination
  without blocking or publishing a backup, and verify build-target help. It does
  not use the installed user directory or change the service. Manual Ice app
  acceptance and the skipped Zed case remain unchanged.

- Implemented (plugin compatibility gate): `zig build check-ice` checks 60 fixed
  cases across full pinyin and Flypy in fresh private data. Its optional 0600 JSON
  report contains only identifiers, status and error names; existing reports are
  never replaced. The same runner is included in Ice integration tests.
- Implemented (v3): a private-environment math adapter restores five calculator
  functions, and a Unicode translator rejects surrogate/NUL/out-of-range values
  in both direct and preview candidates. All 42 pinned upstream files remain
  unchanged. Foreign preedit, candidate text/comments and commits are also
  validated as UTF-8 before core copies/native conversion, retaining librime
  cleanup on rejection. Existing v1/v2 data is preserved.
- Test Verified: the v2 baseline reproduced 16 functional fixture failures and
  one incorrect Flypy date trigger in the diagnostic. After the fixes and the
  schema-specific trigger correction, the expanded matrix passes **60/60 in
  debug and safe**. Separate direct-Lua checks pass eight numerical references,
  global-math isolation and nine Unicode boundaries. This gate adds English
  casing, mixed entries, radical lookup, first/last-character selection, Unicode,
  calendar/UUID, number/money and calculator coverage to the earlier core checks.
- Build Verified / Test Verified: formatting/default build pass; the safe default
  build completes **24/24 steps**. The debug unit/UI/bootstrap/Ice suite passes
  **36/36 tests in 17/17 steps** (23 unit, 6 UI, 2 bootstrap, 5 Ice). Safe
  unit/bootstrap/Ice checks pass **30/30 tests in 10/10 steps**. All three real
  conversion probes pass. Five CLI argument guards, existing-report preservation,
  report permissions and absence of fixture text from reports also pass.
- Test Verified: all six configured native runs pass again (full/Flypy/ASCII,
  debug/safe). Each full-pinyin controller/bundle run completes **25/25 steps**;
  mock and real candidate native checks pass. The expected contained
  `ClientUnavailable` fixture diagnostic remains; these are isolated checks.
- Test Verified (authorized installed update, 2026-12-04): the signed safe v3
  build owns the production endpoint and exclusive Ice workspace lock, with empty
  startup stderr. Both deployed schemas contain the new adapters. Only the
  prepared shared-data path changes in personal configuration; schema/options
  stay unchanged. Prior app/configuration are retained under
  `backups/20261204-172554-pre-lua-unicode/`; evidence is under
  `updates/20261204-172554-phase4-lua-unicode/`. No source enable/select/register
  operation or new manual acceptance is inferred.
- Development gate reached: all requested Phase 4 engine/data features are
  Implemented and Test Verified, and plugin/source-license findings are recorded.
  Phase 5 implementation can proceed in order. The installed manual matrix and
  release redistribution audit remain explicitly Pending; this is not a claim
  that every Phase 4 acceptance or Phase 6 release condition has passed.

## Phase 5 — nanoui preferences (Development gate reached; manual acceptance Pending)

- General, Appearance, Input, Schemas, Dictionary, Advanced, About.
- Persistent configuration, theme previews, restore defaults.

- Implemented (2026-12-04): a native nanoui preferences companion with all seven
  functional pages, editable session defaults and full/Flypy/bootstrap selection,
  native file pickers, theme/layout/font/spacing/opacity sample previews, explicit
  Save/Reload and draft-only Restore Defaults. Close/quit protects unsaved drafts.
  Dictionary controls reuse offline phrase validation/import and recoverable
  learning archive/restore, with marked-workspace/runtime guards and confirmations.
- Implemented: platform-independent configuration version 2 with legacy version-1
  reads, validated finite appearance settings, independent draft/string ownership,
  nonblocking configuration locking, exact previous-file backups and atomic file
  publication. External-edit conflicts preserve the existing file. Save verifies
  pinned Ice data; appearance settings survive fallback and reach each candidate
  view. Saved settings apply on service restart, without a hot-apply/restart button.
- Implemented: the IMK text-input menu opens the bundled settings companion through
  public `menu`/`showPreferences:` callbacks. The companion starts no librime
  runtime and uses no real client data for previews. Bundle assembly signs the
  nested application first; verification checks both application signatures.
- Implemented / Test Verified: the new horizontal 24-point PingFang fixture
  reproduced a fractional-width resize loop (637.32 requested versus 638 native
  points). Candidate geometry now rounds to whole logical points; the configured
  full-pinyin regression verifies matching geometry and no further frames in a
  bounded 100 ms idle sample. This is not a CPU/GPU performance measurement.
- Build Verified: formatting and default Debug/ReleaseSafe builds pass
  **26/26 steps** each. Both combined controller/bundle/test suites pass
  **46/46 steps**. The outer IME and nested preferences signatures are verified.
- Test Verified: **40 tests** pass in each of Debug and ReleaseSafe (25 core/unit,
  8 UI, 2 bootstrap and 5 Ice). Coverage includes exact configuration backups,
  legacy migration, conflict/invalid-file preservation, actual preferences
  navigation and control clicks, deferred saves, reload/reset semantics, mock
  previews and offline maintenance guards/recovery. The Ice plugin matrix passes
  **60/60** again; fixed real conversion probes also pass.
- Test Verified: all six configured native runs pass (full/Flypy/ASCII in
  Debug/ReleaseSafe), including the saved appearance settings, menu selector and
  stable idle geometry. Native mock/real candidate checks and both seven-page
  preferences checks pass. Offscreen light/vertical, dark/horizontal and
  dictionary images were inspected for layout; this is not physical acceptance.
  Host evidence is in `.zig-cache/inkora-phase5/results.json` and its per-command
  logs; the initial carrier-registration and fractional-geometry failures were
  corrected and the affected matrix rerun successfully.
- Test Verified (authorized installed update, 2026-12-04): the signed safe app
  and settings companion are installed. The service owns its production endpoint
  and exclusive Ice workspace lock, with empty startup stderr. Personal
  configuration remains byte-identical and version 1. Old app/configuration are
  preserved under `backups/20261204-192948-pre-preferences/`; staged artifacts and
  startup/installed-companion evidence are under
  `updates/20261204-192948-phase5-preferences/`. The installed companion's seven-page
  native diagnostic passes without writing configuration. No input source was
  registered, enabled or selected by this update.
- Pending: physical text-input menu launch, native file-picker/confirmation and
  unsaved-close interactions, VoiceOver and broader display/Spaces acceptance.
  The earlier skipped Ice Zed test remains skipped, and no new installed Ice
  cross-application acceptance is inferred. See [preferences](phase5-preferences.md).
- Implemented (2026-12-04, Rime color presets): Appearance now has a nine-card
  gallery: Inkora plus Aqua, Azure, Luna, Ink, Apathy, Mojave Dark, Solarized Light
  and Solarized Dark. The eight palettes adapt the pinned public Squirrel data,
  retaining source credits, license, explicit alpha and distinct candidate/comment/
  label roles. Development-time Display P3 conversion targets nanoui's sRGB input.
  Selection previews immediately and preserves independent typography/layout.
  Configuration now writes version 3; versions 1 and 2 remain readable with the
  Inkora default. See [Rime color presets](rime-themes.md) for adaptation boundaries.
- Build Verified / Test Verified (color presets): Debug and ReleaseSafe default
  builds and combined 44-step gates pass. Each mode passes 37 tests (26 core/unit,
  9 UI, 2 bootstrap integration). Card clicks, save/reload/reset, legacy config,
  alpha/channel order and both layouts are covered. Native mock/real candidates,
  configured Ice/Solarized Dark IMK probes, bundle verification and seven-page
  preferences checks pass. All eight candidate snapshots and the light settings
  gallery with Aqua/Mojave Dark previews were inspected. This theme-only change
  does not claim a new run of the earlier 60-fixture Ice plugin matrix.
  Evidence: `.zig-cache/inkora-rime-themes/results.json` and its 25 command logs.
- Test Verified (authorized theme update): the signed safe app and companion are
  installed, the production endpoint is reachable, and the service exclusively
  owns the workspace for the currently saved bootstrap profile. The installed
  companion's seven-page diagnostic passes. Personal version-2 configuration is
  byte-identical before/after update and diagnostics. The initial updater's
  hardcoded Ice-lock assumption caused a rollback; the corrected profile-aware
  update passes. Both attempts and old artifacts are retained. Final evidence is
  under `updates/20261204-200353-phase5-rime-themes/`, with the previous app/config
  under `backups/20261204-200353-pre-rime-themes/`. Startup stderr is empty. No
  input source was registered, enabled or selected. Physical installed palette
  selection/typing acceptance remains Pending; prior manual results are unchanged.
- Development gate reached: all requested Phase 5 features are Implemented and
  the automated development matrix passes. Phase 6 engineering can proceed in order while
  the explicitly listed physical/manual and release conditions remain Pending.
- Implemented / Build Verified (2026-12-04, input-source naming): the source ID is
  now localized to the concise display name `Inkora` in English, Simplified and
  Traditional Chinese. Bundle assembly includes the three `InfoPlist.strings`
  localizations; internal source/connection identities are unchanged. The pinned
  Squirrel metadata and installed Carbon headers were reviewed for name lookup.
  Formatting, default build (26 steps), Debug/ReleaseSafe unit/IMK/bundle gates
  (38 steps each), plist lint and native NSBundle localization checks pass.
- Test Verified (authorized metadata update): the signed safe bundle is installed
  and its own source metadata refreshed using `TISRegisterInputSource`. Fresh
  TIS queries return `Inkora` for both the mode and parent source. Enabled/selected
  flags and the configuration bytes are unchanged. Executable code outside its
  updated embedded signature is identical; the running service was not restarted
  and the production endpoint remains reachable. Evidence/previous app are under
  `updates/20261204-203104-input-source-name/` and
  `backups/20261204-203104-pre-source-name/`. No enable/select API was called.
- Implemented (icon exploration only): three original vector directions, Inkfold,
  Lightpoint and Inkseal, were refined through two audit/render passes and visually
  inspected at 64/32/16 px. The brief and SVG iterations are under
  `resources/branding/concepts/`; the overview is in
  `.zig-cache/inkora-branding/concepts.png`. The logo-design skill's concept
  checkpoint requires the user's direction selection before production icon
  exports/integration. Icon selection and installed icon acceptance remain Pending;
  no app or menu icon is claimed as installed yet.
- Implemented (second icon exploration): after the user rejected the first set,
  three softer directions were drawn: Inkmoon, Script (custom 文) and Inkwell.
  Two audit/render passes cover grayscale 64/32/16 px silhouettes and colored
  app contexts; version-2 SVG audits report no issues. All renders were visually
  inspected. Sources are in `resources/branding/concepts/round2/`, with the
  overview in `.zig-cache/inkora-branding/round2/concepts.png`. These are reviewed
  proposals, not installed app/menu icons. Selection remains Pending; no runtime
  or bundle functionality changed in this exploration.
- Manually Selected / Implemented (2026-12-04): the user chose Script / Wenxin
  (文心). Its approved cream/ink-green app tile now ships as `Inkora.icns` in
  both the IME and preferences companion. The transparent 18-point menu PDF and
  parent-source 1x/2x TIFF use the original single-color 文 path. Vector masters,
  previews, usage notes and source/export hashes are in
  `resources/branding/wenxin/`; regeneration is explicit through
  `tools/generate_icons.py`. Ordinary Zig builds copy committed icons without
  requiring an additional image-generation dependency.
- Build Verified / Test Verified (Wenxin): formatting, default build (26 steps),
  Debug/ReleaseSafe unit/IMK/bundle gates (42 steps each), nested/outer signatures,
  native ICNS decoding across 16–1024 pixels, PDF logical size and native
  automatic template recognition pass. The initial TIFF concatenation reset the
  Retina DPI; the AppKit exporter now preserves 18-point size for both 18/36-pixel
  representations and the affected checks were rerun. Colored and black/white
  offscreen artwork was visually inspected. Final package evidence is in
  `.zig-cache/inkora-wenxin/results.json` and its logs; physical system menu
  rendering across displays is not inferred from these native/offscreen checks.
- Test Verified (authorized installed icons): the signed safe bundle and nested
  settings app are updated. Public LaunchServices/TIS registration refreshes
  only these existing Inkora bundles. Fresh TIS queries return `Inkora` and the
  reachable new PDF/TIFF icon URLs for mode and parent. Enabled/selected flags
  and personal configuration bytes are unchanged. Both executables' code outside
  the embedded signatures is identical; the running IME was not restarted and
  its production endpoint remains reachable. Update/previous app evidence is in
  `updates/20261204-205259-wenxin-icons/` and
  `backups/20261204-205259-pre-wenxin-icons/`. No enable/select API was called.
- Manually Verified (2026-12-04, installed input menu): the user initially still
  saw the old source ID and generic icon in both the status item and dropdown,
  despite successful fresh-process TIS queries. Therefore the earlier native
  metadata checks did not establish live system-menu acceptance. The existing
  current-user TextInputMenuAgent was precisely identified and sent SIGTERM;
  launchd restarted it (PID 1638 to 383). Configuration bytes, enabled/selected
  flags and the IME endpoint were verified unchanged. The user then confirmed
  that the actual menu displays `Inkora` and the 文 icon. This accepts the host
  input menu after cache refresh, not every display/theme configuration.
  Evidence is in `.zig-cache/inkora-menu-refresh/`. No other system UI process
  or input method was restarted; no input source was enabled/selected/removed.

## Phase 6 — performance and release (Current)

- Implemented (2026-12-06, preferences interface refresh): grouped navigation,
  branded sidebar, overview shortcuts, candidate preview, light/dark theme-card
  sections and explanatory setting panels replace the compact flat form. A
  persistent footer keeps save/reload/defaults available while pages scroll
  independently. The existing maximum-width setting is now editable. Preview
  appearance is view-only; explicit save, offline maintenance and candidate
  rendering behavior are preserved. No unavailable settings are presented.
- Build Verified / Test Verified (preferences interface refresh): formatting,
  Debug/ReleaseSafe builds, unit/UI/bundle gates, mock/real native candidates
  and bare/bundled native preferences checks pass. The 11 UI tests include
  visible hit testing of scrolled theme cards, preview-only appearance,
  independent saved appearance, deferred save and a visible footer on all
  seven pages. Evidence: `.zig-cache/inkora-preferences-redesign/results.json`.
- Test Verified (installed preferences build 4): the updated companion passes
  its native diagnostic. Interactive UI inspection confirms grouped navigation,
  theme cards, font/size panels, input explanations, independent page scroll and
  a fixed footer; preview mode changes retain a clean draft. Configuration bytes
  and main executable code payload are unchanged; production PID 89155 continues
  running. The outer signature was refreshed for the nested companion. Previous
  app: `backups/20261206-124406-pre-preferences-redesign/`; evidence:
  `updates/20261206-124406-preferences-redesign/` in Inkora's support directory.
  No input-source registration or system setting change occurred. User appearance
  acceptance and broader display/Spaces/VoiceOver coverage remain Pending.

- Implemented (2026-12-06, own-process memory attribution): benchmark report v3
  retains its existing counters and adds task internal/external/reusable,
  compression, device and purgeable observations. Optional `--memory-detail
  regions` descends only its own Mach VM submaps and records numeric tag totals,
  resident/dirty/swapped/reusable pages, overlapping external-pager aggregates
  and query duration. Caller-owned fixed storage, traversal/depth/progress guards
  and exclusive mode-0600 reports are retained. No PID/task-port input, mapped
  filename/address/content output or production-service inspection is added.
- Build Verified / Test Verified (memory attribution): formatting and Debug /
  ReleaseSafe builds pass all 30 steps; combined core/native diagnostic gates
  pass 8 steps and 33 tests in both modes. Native fixtures check process-owned
  touched tagged/file-backed mappings; serialization checks preserve unknown
  tags and counters-only omission. Six serial 1000-composition runs plus a
  prepared Ice full 10000-composition run validate 17600 main and four helper
  commits. All 56 snapshots pass traversal/tag accounting and page checks.
- Test Verified (bounded attribution): in-process Ice full/Flypy retain about
  505 MiB of task reusable memory, with about 484 MiB of reusable mapping pages
  in MALLOC_SMALL. Prepared full/Flypy end footprints are 40.19 / 38.55 MiB.
  The prepared stress run rises 1.20 MiB from warmup to its 43.09 MiB end, then
  reaches 22.45 MiB after runtime teardown. IOACCELERATOR pages decline from
  11.05 MiB at measurement end to 0.44 after runtime teardown. Counter and
  mapping views differ; these results do not establish unique private heap,
  source-stack ownership, complete GPU release or absence of leaks. Census
  queries cost 26.22–37.21 ms outside individual timing samples; the midpoint
  cost remains explicit in wall time. Default counters-only operation, existing
  report refusal and invalid-detail refusal pass; installed executable/config
  hashes are unchanged. Evidence: `.zig-cache/inkora-native-memory-20261206/`;
  see [performance.md](performance.md#own-process-mapping-attribution) and
  [native-memory-baseline.json](native-memory-baseline.json).
- Pending (native heap acceptance): per-allocation stacks/ownership and native
  Instruments analysis, residual-resource/growth attribution, long-duration and
  broader workloads, installed-service memory and the existing physical/release
  compatibility matrix. Production startup policy is unchanged.

- Implemented (2026-12-06, preferences Dock icon): the companion embeds the
  approved Wenxin ICNS and supplies it through nanoui's `Window.Options.icon`,
  explicitly setting the application image for bundled and bare launches.
  The bundle retains its icon metadata and advances the companion build to 3.
- Build Verified / Test Verified (preferences Dock icon): formatting, Debug and
  ReleaseSafe builds, unit/UI/bundle gates and bare Debug/bundled ReleaseSafe
  preferences diagnostics pass. The diagnostic checks the active application
  image's opacity, glyph and green accent in sRGB, allowing AppKit shading.
  Evidence is in `.zig-cache/inkora-settings-icon/final-results.json`.
- Test Verified (authorized installed companion update): the installed native
  diagnostic passes; the production IME process and endpoint remain running,
  configuration bytes and main executable code payload are unchanged. The outer
  signature was refreshed for the updated nested companion. The previous app
  is retained under `backups/20261206-091239-pre-settings-dock-icon/`, with update
  evidence under `updates/20261206-091239-settings-dock-icon/` in Inkora's support
  directory. The user authorized discarding the old draft; its process had
  already closed. The reopened window reports a clean disk-matching draft.
  Physical Dock appearance acceptance remains Pending; no system cache or
  input-source setting was changed.

- Implemented (2026-12-06, read-only release preflight): `zig build
  release-preflight -- STAGED.app` inspects every thin image's deployment
  command/platform/architecture, each app's dependency closure and declared OS
  floor, all image/app signatures and unreferenced Mach-O files. Explicit target
  OS/architecture assertions fail closed; reports cannot replace existing paths
  or write into the inspected/installed bundle. Local metadata success remains
  distinct from Pending license, signing/runtime, notarization and physical gates.
- Build Verified / Test Verified (release preflight): formatting, Debug build,
  core tests and 32 release-policy regressions pass. Original and relocated
  bootstrap artifacts each contain ten validly ad-hoc-signed arm64 macOS images
  and two valid app signatures, with effective minimum macOS 27.2.1. Real older-OS,
  other-architecture and strict-release assertions return 2 as intended; an
  isolated copy with damaged fmt bytes identifies the invalid image signature
  without executing it. Output refusals preserve existing evidence and the
  original artifact's complete file tree. Installed executable/configuration
  hashes and production endpoint reachability are unchanged. Evidence is in
  `.zig-cache/inkora-release-preflight-20261206/`; see
  [release-preflight.md](release-preflight.md) and its baseline.
- Pending (signing prerequisites and acceptance): the local count of valid
  Developer ID Application identities is zero. No production signing or
  notarization is attempted. The metadata floor does not establish older/clean
  OS runtime compatibility; complete license/source, signing entitlements,
  clean-machine/architecture and physical compatibility reviews remain open.

- Implemented (2026-12-06, portable material retention): a checked-in, hash-pinned
  inventory covers 13 component records, including the eight observed private
  libraries, native UI notices, bootstrap dictionary and adapted GPL palettes.
  The packager validates the exact library bytes/set, notice/build inputs and
  dictionary/theme resources before creating output, and retains 44 material
  files inside the app before signing. Explicit maintenance acquisition verifies
  eight upstream archives against installed recipe checksums; offline packaging
  can retain them as `Sources/` sidecars without extracting/executing them.
- Build Verified / Test Verified (portable material retention): formatting,
  Debug build, core tests and 21 release-policy regressions pass. The ReleaseSafe
  artifact passes strict dependency inventory and all six original/relocated
  loader, bootstrap/endpoint and seven-page native settings checks. Retained
  notice/source hashes verify; 23 notice files match eight source archives and
  ten further UI/dictionary notices match exact pinned Git blobs. A corrupt
  archive is refused before staging output exists; existing-output refusal
  preserves image/material/source bytes. Installed executable and personal
  configuration hashes are unchanged and the production endpoint is reachable.
  Evidence: `.zig-cache/inkora-release-materials-20261206/stage-v2/`; durable
  results: [release-materials-baseline.json](release-materials-baseline.json).
- Pending (complete source/license review): the retained evidence does not
  establish complete header/static/compiler-runtime coverage or source-to-binary
  reconstruction, including Homebrew build-time Boost provenance and patches.
  Squirrel GPL data compatibility/complete source and redistribution obligations
  remain open. Developer ID, notarization, clean-machine/architecture coverage
  and physical app/display/Spaces/VoiceOver acceptance remain separately Pending.

- Implemented (2026-12-06, portable bootstrap staging): `zig build
  portable-bundle` stages a new local test bundle with the eight static-rooted
  dynamic dependencies under `Contents/Frameworks`, loader-relative references,
  removed host RPATHs and fresh ad-hoc library/nested/outer signatures. Four
  automatically discovered Homebrew plugins and Ice shared data are excluded.
  Source images and personal/installed state are never rewritten. Output,
  symlink, schema, architecture, dependency-resolution and filename-collision
  guards fail closed; partial failures retain their owned staging evidence.
- Build Verified / Test Verified (portable bootstrap staging): formatting, Debug
  and ReleaseSafe builds and both 47-step core/UI/release-policy/IMK/bundle gates
  pass. Ten release-policy regressions cover closure, cycles, unresolved loads,
  architecture and case-insensitive filename conflicts, existing paths/symlinks,
  source containment, installation directories and unreviewed shared data.
  The staged artifact passes strict static inventory with ten arm64 images,
  zero external/unresolved images, zero external RPATHs and no adjacent plugins.
- Test Verified (bounded runtime relocation): all six original/relocated checks
  pass: actual IME loader startup, fixed bootstrap conversion with nanoui and
  owned diagnostic endpoint, and all seven native settings pages without saving.
  The second location includes spaces. Scrubbed child dyld traces contain only
  each diagnostic executable and eight staged non-system libraries. No installed
  service/client text is traced. The final existing-output refusal preserves all
  staged binary hashes. Installed executable/configuration hashes are unchanged
  and the production endpoint remains reachable. Evidence is in
  `.zig-cache/inkora-portable-bootstrap/stage-v3/` and its parent logs; durable
  results and scope are in [portable-bundle.md](portable-bundle.md) and
  [portable-bundle-baseline.json](portable-bundle-baseline.json).
- Pending (portable release acceptance): full native dependency license/source
  inventory and redistribution review, Developer ID signing/notarization,
  clean-machine and architecture/deployment checks, Ice/plugin coverage and the
  remaining physical compatibility matrix. No public release is approved by the
  passing local bootstrap staging gate.

- Implemented (2026-12-06, regular candidate text): removed the selected
  candidate's semibold weight at the user's request. All candidate text, labels
  and comments now use regular weight; selection uses foreground color only.
  Removed the unused semibold width reservation. Compact row heights, unfilled
  candidate backgrounds and readable Aqua/Ink accents remain in effect.
- Build Verified / Test Verified (regular candidate text): formatting and both
  Debug/ReleaseSafe builds and 45-step core/UI/IMK/bundle gates pass. The existing
  nine-palette/two-layout regression checks regular weight for all candidate
  text nodes and stable geometry while moving selection. Mock/real horizontal
  native checks and a visually inspected real `ll` snapshot pass. Evidence is
  in `.zig-cache/inkora-regular-candidates/`.
- Test Verified (authorized installed update, regular candidate text): the signed
  safe bundle and settings companion are installed. PID 89155 owns the production
  endpoint and bootstrap workspace lock; startup stderr is empty. Personal
  configuration, schemas, dictionary and branding hashes are unchanged. Previous
  app bytes are retained under `backups/20261206-001000-pre-regular-candidates/`; update evidence is in
  `updates/20261206-001000-regular-candidates/`. Physical appearance acceptance remains Pending; no source
  registration or system setting was changed.

- Implemented (2026-12-06, slimmer candidate panel): removed the inner fill and
  rounded selection surface from candidate rows. Selection uses accent text and
  semibold weight; Aqua/Ink reuse their old selection color as foreground to
  avoid white text on a light panel. Width measurement reserves both weights so
  selection changes do not resize or rewrap the panel. Compact rows keep the
  configured font size/outer padding and retain space for horizontal comments.
  At the current 16.022-point font and four-point outer padding, a single row
  without comments has a 36.022-point body instead of 60.022 points. Native
  shadow margins and deferred geometry/lifetime guards remain intact.
- Build Verified / Test Verified (slimmer candidate panel, development gate):
  formatting, Debug build and core/UI/IMK/bundle checks pass. All nine palettes
  in both layouts have unfilled candidate hit areas, selected semibold text,
  readable Aqua/Ink foregrounds and unclipped comment lines. Moving the selected
  candidate preserves requested geometry. ReleaseSafe build and the same 45-step
  gate also pass. Mock/real native checks in horizontal and vertical layouts
  retain coherent layout/view/Metal geometry, candidate clicks and zero idle
  frames. Offscreen real `ll`, Aqua/Ink comment rows and 36-point wrapped text
  were visually inspected. Evidence is in `.zig-cache/inkora-slim-candidates/`;
  external-client manual acceptance remains Pending.
- Test Verified (authorized installed update, slimmer candidate panel): the signed
  safe bundle and settings companion are installed. PID 86063 owns the expected
  production endpoint and bootstrap workspace lock; startup stderr is empty.
  Personal configuration, schemas, dictionary and branding resource hashes are
  unchanged. Previous application bytes are retained under
  `backups/20261206-000601-pre-slim-candidates/`; successful update evidence is in
  `updates/20261206-000601-slim-candidates/`. No input-source registration or
  system setting was changed. Physical appearance acceptance remains Pending.

- Implemented (2026-12-05, consecutive initials and capture shortcuts): bootstrap
  schema 0.1.3 adds single-initial and `zh/ch/sh` abbreviations. Consecutive `ll`
  previously had no candidates and rendered a small empty shell; untranslated
  preedit now stays inline without an empty candidate panel. Modifier-only
  Command/Option transitions reach Rime without finishing composition, and
  Control+Command+A passes through with candidates and marked text intact.
  Ordinary Command/Option key-down shortcuts and secure/focus cleanup retain
  their existing behavior. Shift hints still work without candidates.
- Build Verified / Test Verified (consecutive initials and capture shortcuts):
  formatting, Debug/ReleaseSafe builds and the complete core/UI/integration/
  Rime/IMK/bundle gates pass. A new offscreen empty-candidate regression and
  real-Rime successive `l/l/Backspace` checks pass. Native event fixtures cover
  horizontal geometry, both capture modifier orders, continued editing/commit,
  ordinary Command+A and secure-input interruption. Mock/real native panel
  diagnostics retain coherent layout/view/Metal geometry and idle behavior.
  Evidence is in `.zig-cache/inkora-composition-capture/`. These local fixtures
  do not establish a screenshot application's actual focus behavior; installed
  Zed/capture acceptance remains Pending user observation.

- Test Verified (authorized installed update, consecutive initials/capture): the
  signed safe bundle is installed and running as PID 82065, owning the expected
  production endpoint and private bootstrap runtime lock. Startup stderr is
  empty; the deployed bootstrap schema is 0.1.3 with both abbreviation rules.
  Personal configuration, dictionary/default schema and branding hashes are
  unchanged. Previous application bytes are retained under
  `backups/20261205-233522-pre-composition-capture/`; successful update evidence is
  in `updates/20261205-233522-composition-capture/`. The first update's overly
  strict quoted-version assertion rejected Rime's unquoted serialized YAML and
  automatically restored the previous bundle; its evidence is retained in
  `updates/20261205-233437-composition-capture/`. The corrected check validates
  the version value and abbreviation rules. No source registration or system
  setting was changed. Physical Zed/capture acceptance remains Pending.

- Implemented (2026-12-05, equals-key refinement): changed next-page input from
  literal `+` to unshifted `=` as requested; `-` remains previous-page input.
  Plus now follows ordinary backend symbol processing. Updated core, UI,
  real-Rime and native-event regressions, including boundaries, empty/ASCII input
  and the Shift-plus chord.
- Build Verified / Test Verified (equals-key refinement): formatting and both
  Debug/ReleaseSafe builds pass (29 steps each), followed by all 51 combined
  core/UI/integration/Rime/IMK/bundle steps and 44 tests (31 core, 10 UI, three
  integration). Native events use unshifted `=`; plus passes through the backend
  and does not cause a spurious Shift mode toggle. Existing candidate rendering
  is unchanged. Evidence is in `.zig-cache/inkora-equals-paging/`.
- Test Verified (authorized installed update, equals-key refinement): the signed
  safe bundle is installed with its previous version retained under
  `backups/20261205-101830-pre-equals-paging/`. Process PID 67117 owns the
  production endpoint and bootstrap workspace lock; startup stderr is empty.
  Configuration, punctuation schemas and branding resource hashes are unchanged.
  Evidence is under `updates/20261205-101830-equals-paging/`. No input source or
  system setting was changed. Physical external-client acceptance remains Pending
  user observation, separately from the passing native-event fixtures.

- Implemented (2026-12-05, keyboard paging): removed the bottom paging arrows and
  their empty footer space. Core maps literal `-`/`+` to PageUp/PageDown only for
  active Chinese candidates, consuming first/last-page boundary presses. The key
  still passes through Rime's regular processor pipeline, so Shift-plus disarms
  the Shift tap toggle. Empty/ASCII input and modified shortcuts/releases retain
  backend behavior. The mode-status row appears only while its hint is visible.
  Added core, real-Rime and physical-event IMK regressions; updated both offscreen
  layouts to page through core keys.
- Build Verified / Test Verified (keyboard paging): formatting and both
  Debug/ReleaseSafe builds pass (29 steps each). Combined core/UI/integration/
  Rime/IMK/bundle gates pass 51 steps each; ReleaseSafe reports 44 tests (31 core,
  10 UI, three integration). Native IMK fixtures verify shifted/keypad plus,
  minus, both page boundaries, unchanged language mode, return to the original
  composition and exact full-phrase commit. Rime can legitimately reformat
  preedit for a different partial-word candidate; the fixture checks restoration
  on return and stable text at a page boundary, not identical display formatting
  across different candidates. Safe mock/real native panel checks pass, including
  focus/click handling, deferred geometry/lifetime guards and zero extra frames
  in 250 ms. Horizontal/vertical snapshots were visually inspected. Evidence is
  in `.zig-cache/inkora-keyboard-paging/`.
- Test Verified (authorized installed update, keyboard paging): the signed safe
  bundle is installed with the prior app retained under
  `backups/20261205-101312-pre-keyboard-paging/`. Process PID 63583 owns the
  production endpoint and bootstrap workspace lock; startup stderr is empty.
  Personal configuration, punctuation schemas and branding hashes are unchanged.
  Evidence is under `updates/20261205-101312-keyboard-paging/`. No input source
  or system setting was changed. External-client physical-key acceptance remains
  Pending user observation, separately from the fixed native-event fixtures.

- Implemented (2026-12-05, compact candidates): removed the candidate panel's
  duplicate pinyin/preedit header and bottom numeric page counter. Removed the
  header's reserved height and its influence on panel width; candidate selection
  labels, paging arrows, inline client composition and the held-Shift mode hint
  remain available. Offscreen regressions check absent duplicate text/counters
  and the first candidate's position; a longer preedit does not change panel size.
- Build Verified / Test Verified (compact candidates): formatting and both
  Debug/ReleaseSafe builds pass (29 steps each), followed by unit/UI/IMK/bundle
  gates (45 steps each, 10 offscreen UI tests). Safe mock/real native checks pass:
  candidate click/continued composition, focus retention, n/ni/n and font-size
  geometry transitions, queued resize after close and zero extra frames during
  the 250 ms idle observation. Horizontal real-Rime Solarized Light and vertical
  dark mock snapshots were visually inspected. Evidence is in
  `.zig-cache/inkora-compact-candidates/`.
- Test Verified (authorized installed update, compact candidates): the signed safe
  bundle is installed, with the previous app retained under
  `backups/20261205-100240-pre-compact-candidates/`. Process PID 57690 owns the
  production endpoint and bootstrap workspace lock; startup stderr is empty.
  Configuration bytes, bootstrap punctuation schema and branding resource hashes
  are unchanged. Update evidence is under
  `updates/20261205-100240-compact-candidates/`. No input source or system setting
  was changed. External-client appearance acceptance remains Pending user
  observation; it is not inferred from the offscreen/native fixtures.

- Manually Verified (2026-12-05, installed caret input-source indicator): after
  precisely restarting the current-user CursorUIViewService, the user confirmed
  that switching to Inkora displays the approved 文 mark beside the caret. The
  stale service ignored SIGTERM and exited after a UID/executable-checked SIGKILL;
  macOS recreates the service on demand. Inkora bundle/configuration hashes, its
  input-source properties and production endpoint were unchanged. Evidence is in
  `.zig-cache/inkora-cursor-icon-refresh/`. This accepts the observed host caret
  indicator in addition to the previously accepted menu icon.
- Implemented (2026-12-05, bootstrap punctuation): the active bootstrap schema
  previously omitted the punctuation processor, segmentor and translator, so
  Chinese mode passed periods to the client unchanged. Schema 0.1.2 enables
  librime's punctuation pipeline and commits `。，？！；：` in Chinese mode while
  preserving ASCII mode and digit-following decimal/grouping/time separators.
  No platform text substitution or Ice data changes are involved. Added fixed
  real-Rime and IMK regressions; the real-Rime regression failed on the old schema.
- Build Verified / Test Verified (bootstrap punctuation): formatting and both
  Debug/ReleaseSafe builds pass (29 steps each). Combined unit/integration/
  Rime/IMK/bundle gates pass all 48 steps in each build. Three real-Rime tests
  include six punctuation mappings, English bypass, Chinese mode recovery,
  direct `nihao.` commit and digit-following decimal/grouping/time separators.
  Native IMK fixtures verify period/comma delivery, physical Shift mode changes,
  direct punctuation commit after composition and no leftover marked text/panel.
  Fixed diagnostic source/log evidence is in `.zig-cache/inkora-punctuation/`.
- Test Verified (authorized installed update, 2026-12-05): the signed safe app is
  installed with the previous app retained under
  `backups/20261205-004528-pre-bootstrap-punctuation/`. Process PID 52607 owns the
  production endpoint and bootstrap workspace lock; startup stderr is empty.
  The deployed bootstrap schema is 0.1.2 with the punctuation components/mappings;
  personal configuration bytes are unchanged. Evidence is under
  `updates/20261205-004528-bootstrap-punctuation/`. No input-source enable/select
  API or system preference was changed. Physical Zed punctuation acceptance is
  Pending user observation, separately from the passing native fixtures.

- Implemented (2026-12-04, requested Shift status): a themed `中文` / `English`
  caret indicator appears while Shift is held and retains the actual mode for
  800 ms after release. Empty composition uses a compact nonactivating panel;
  existing candidates retain their list with a status footer. Core reads the
  current per-session ASCII option through the public C ABI. Presentation state
  is pure/per-client, with one coalesced expiry and a retained native lifetime
  token. Typing, shortcuts, focus changes, palette hiding, protected input and
  close dismiss it. No status label is marked/inserted into client text.
  Bootstrap 0.1.1 adds explicit left/right Shift `commit_code` bindings; pinned
  Ice bindings remain unchanged, and the indicator does not force mode changes.
- Build Verified / Test Verified (Shift status): formatting, default and
  ReleaseSafe builds pass (29 steps each). The combined core/UI/integration/
  Rime/IMK/bundle gate passes all 51 steps; ReleaseSafe reports 42 tests (30 core,
  10 UI, two integration). The renewed-expiry/uppercase-chord IMK diagnostic also
  passes in Debug. Mock/real native candidate checks pass, including zero extra
  frames in the existing 250 ms idle observation. Light Chinese and dark English
  snapshots were visually inspected. Evidence records are in
  `.zig-cache/inkora-shift-hint/`.
- Test Verified (authorized installed update, Shift status): the signed safe
  bundle is installed with the prior app and current configuration retained in
  `backups/20261204-221129-pre-shift-mode-hint/`. New process PID 18150 owns the
  production endpoint and bootstrap workspace lock; startup stderr is empty.
  Personal configuration remains byte-identical to its pre-update bytes (current
  SHA256 `56351c09e1319f7c410713c8db3e809eeee0f7e0220f17833063f75741722f0f`).
  No input source was registered, enabled or selected. The update record is in
  `updates/20261204-221129-shift-mode-hint/` under Inkora's Application Support.
  Manually Verified: the user confirmed in Zed that holding Shift shows the
  caret status, release dismisses it automatically and tapping switches Chinese/
  English normally. This accepts the reported Zed behavior, not every app/display.

- Implemented (2026-12-15, held Shift recovery): pinned librime 1.18.0 expires
  modifier taps after 500 ms. A per-client pure physical gesture now defers the
  backend Shift press until a standalone release, then sends a balanced pair
  through core. Long holds retain the schema's existing action without forcing
  `ascii_mode`. Typing, modifier chords, overlapping Shift keys, focus changes,
  protected input, candidate actions and palette hiding disarm the gesture.
  Actual-mode status, native lifetime guards and pinned Ice bindings are retained.
- Build Verified (held Shift correction): Zig 0.17.1 formatting and default
  Debug/ReleaseSafe builds pass, each completing 30/30 steps. The separate
  ReleaseSafe IMK/bundle gate passes 39/39 steps; the signed developer bundle is
  available at `zig-out/shift-hold-safe/Inkora.app` and passes deep/strict
  signature verification.
- Test Verified (held Shift regression): the real-Rime native fixture failed
  before the correction when releasing left Shift after 650 ms in English.
  After correction, 650 ms left and 1.1 second right holds switch modes in both
  directions; composition follows `commit_code` exactly once and Chinese input
  recovers. Chords, overlapping keys, duplicate/orphan releases, two clients and
  protected/focus/palette interruption also pass. Core/UI/bootstrap integration,
  Rime/IMK probes, bundle verification and mock/real native panel checks pass.
  Native panel diagnostics again observed zero extra frames in 250 ms. Evidence
  is retained in `.zig-cache/shift-hold-*.log`; installed physical long-hold
  acceptance remains Pending. The installed app has not been replaced.

- Real P95 timing and memory measurements; do not present design targets as data.
- Native heap analysis, Unicode boundaries, multiple displays and app compatibility.
- Bundle librime/transitive dependencies, full license inventory, signing and
  release documentation; no Homebrew requirement for end users.

- Implemented (2026-12-04): `zig build benchmark` runs fixed bootstrap, Ice full
  and Flypy workloads in fresh private workspaces through core, the real Rime C
  ABI and the production candidate view. It records nearest-rank P50/P95/P99,
  min/max/mean for keys, snapshots, CPU layout, directly timed key-to-layout,
  synchronous offscreen rendering/readback and selection. Startup and eight
  own-process memory stages are separate. Bounded counts, exclusive private
  reports, per-composition autorelease pools and exact commit validation are
  implemented; no installed service/configuration is changed.
- Build Verified / Test Verified: formatting, default and ReleaseSafe builds
  pass (initially 28, later 29 build steps with the tracked deployment helper).
  Debug/ReleaseSafe unit checks pass (29 tests,
  including quantile/outlier/overflow and workload-confinement checks); the nine
  offscreen UI tests pass. Final Debug/ReleaseSafe combined unit/UI/bundle gates
  each pass all 39 build steps, including isolated bundle startup and signatures.
  Existing-report refusal, invalid workload/count refusal
  and completed report sample counts are checked separately.
- Test Verified (measured baseline): six serial ReleaseSafe profile/layout runs
  each completed 100 warmup plus 1000 measured conversions. A separate Ice run
  completed 1000 warmup plus 10000 measured conversions (63332 measured keys).
  All 17600 commits matched their selected candidate. Key-to-layout P95 ranged
  from 0.0416 to 0.6119 ms across the six normal runs; the stress run measured
  0.6103 ms. These fixed samples meet the core short-pinyin 5 ms design target,
  without accepting screen latency or other environments. Full results and
  boundaries are in [performance.md](performance.md) and its JSON baseline.
- Test Verified (bounded memory observation): stress-run physical footprint was
  107.83 MiB after warmup, 54.83 halfway, 55.38 after measurement and 36.97 after
  runtime teardown. RSS also includes substantial file-backed/native resources;
  these processes performed fresh dictionary deployment. Separate bootstrap
  and Ice `leaks --atExit` runs (110 conversions each, including UI teardown)
  reported zero leaks with restricted-process inspection warnings. This is not
  comprehensive native heap acceptance or a long-duration stability result.
- Implemented / Test Verified (separate-process memory comparison): benchmark
  version 2 adds `--deployment isolated`. A bounded, tracked helper prepares only
  this invocation's fresh private workspace and exits before the measured runtime
  initializes; no operator-provided user path is accepted. Three further serial
  ReleaseSafe runs (100 warmup plus 1000 measured compositions each) validate all
  3300 parent commits and three helper commits. End physical footprint is 30.78 MiB
  for bootstrap, 40.03 for Ice full and 38.11 for Flypy. Key-to-layout P95 is
  0.0500 / 0.5813 / 0.3090 ms respectively. This separates deployment retention
  from prepared-workspace input behavior, without measuring the installed IME
  service or changing its startup policy. Allocation/mapping attribution and
  long-duration analysis remain Pending.
- Implemented / Test Verified (release inventory): `zig build release-audit`
  inventories both executable roots, static load paths/RPATH inheritance,
  adjacent Rime plugin candidates, binary hashes, architectures and signatures
  without loading the bundle. The observed artifact has two bundled executable
  images and 15 external images, including four plugin candidates; no observed
  loads are unresolved on this host. Both signatures verify as ad-hoc. Strict
  portability mode correctly exits 2; existing reports are refused unchanged.
  [release-inventory.json](release-inventory.json) records exact observed binaries,
  not runtime pins or redistribution approval. Thin images are supported;
  universal-image graph validation is explicitly refused.
- Pending: per-allocation native stacks/ownership and residual-resource attribution, broader workloads
  and native Instruments analysis; remaining physical
  displays/Spaces/VoiceOver/manual compatibility checks; release dependency
  review, Ice plugin selection and complete license/source inventory; redistribution review,
  Developer ID signing, notarization and clean-machine release validation.
  No Phase 6 release acceptance is claimed.

## Mobile expansion — Android first, then iOS (2026-12-06)

The user explicitly prioritized Android, then iOS. Mobile work does not complete
desktop Phase 6 or supersede its pending manual/release acceptance.

- Implemented: shared-core mobile C ABI with thread confinement, generation
  handles, independent client sessions, owned bounded UTF-8 frames and retained
  workspace ownership through runtime finalization. Startup never enters fixtures.
- Implemented: native Android IME service, QWERTY/symbol/Shift keyboard,
  preedit/candidates/paging/commit, Chinese/ASCII switching, editor actions,
  interruption discard and direct-input privacy policy.
- Implemented: explicit setup worker, hash-pinned/versioned private bootstrap
  assets, preparation exclusion, existing-byte preservation and readiness only
  after deployment/finalization. No Ice, network permission or automatic enabling.
- Implemented: pinned, source-verified native dependency builder and offline APK
  packager, including prepared SDK jar-tool support, staged symbol stripping,
  ELF/JNI/dependency checks, retained notices and 16 KiB ELF/ZIP alignment.
- Build Verified: all Android Java sources compile against the pinned AOSP 16
  reference jar and the user-provided real API 33 SDK. The user's cached SDK
  resolves the earlier missing-toolchain blocker. Its NDK reports r28b /
  28.1.13356709 despite the 28.2 directory name; actual metadata is retained.
- Build Verified: librime 1.18.0 and its pinned static dependency closure cross-built
  for arm64/API 29 with NDK Clang. The Zig/JNI safe mobile core passed 5/5 steps.
- Build Verified / Test Verified: a roughly 6.1 MiB local debug APK was produced.
  Signature v3, manifest/package/arm64 metadata, minSdk 29 / targetSdk 36,
  dependency/source hashes, stored 16 KiB native ZIP offsets, ELF alignment,
  required notices and bootstrap-only assets passed inspection. No APK was installed.
- Test Verified: real-engine C ABI lifetime/thread/stale-handle checks and **62
  host JNI/editor/setup/wire checkpoints** passed in debug and safe modes. These
  include editor reentry, private/no-learning bypass, selection acknowledgements,
  Unicode fixture deletion, preparation hash/lock failures and prior-file retention.
- Build Verified / Test Verified: normal desktop build (30/30 steps), core tests,
  real integration tests (3/3) and Rime probe passed after the mobile changes.
- Pending: Bionic execution, installed IME/editor transport, startup performance
  and the Android device matrix. Binary metadata and host fixtures do not
  establish runtime acceptance. Redistribution review remains Pending.
- Pending: authorized Android install/enablement and the manual device matrix
  in [Android development](android.md). The user separately started iOS work on
  2026-12-07 after the Android build gate passed; Android manual acceptance
  remains open.

- Implemented (2026-12-07, Android nine-key pinyin): an independent digit-spelling
  prism shares the bootstrap dictionary; the touch grid provides 2–9 letter
  groups, explicit syllable separation, deletion and Chinese punctuation. A
  validated per-client schema action switches `九宫` / `26键` without inserting
  preedit. Candidate pinyin comments, literal digits/symbols and QWERTY English
  are available; private/direct fields suspend nine-key and bypass Rime.
  Mobile profile assets leave desktop schemas unchanged. Setup explicitly
  validates both schemas; earlier profile directories remain intact.
- Build Verified / Test Verified (nine-key): the normal desktop build passes
  30/30 steps; the combined core/UI/integration/Rime/mobile/SDK-Java gate passes
  28/28 steps. Debug and Safe host checks pass **92 checkpoints**, including
  real `64426`/`你好`, `94664486`/`中国`, ambiguous `64`/`你`/`米`, separation,
  paging, selection/space/punctuation, discard, schema refusal, full-pinyin
  recovery, independent clients and private-field interruption. The Safe
  arm64/API 29 core passes 5/5 cross-build steps; the updated debug APK passes
  signature and 16 KiB native alignment checks. Both desktop mock/real
  `--native-check` candidate regressions pass in their own diagnostic windows.
- Pending (nine-key): physical touch/visual/editor acceptance, layout sizing,
  device startup performance and the existing Android manual matrix. No
  separate spelling-disambiguation sidebar or next-word prediction is claimed.

- Implemented (2026-12-08, Android one-command deployment): the new
  `scripts/deploy_android_device.sh` / `zig build android-deploy` entry checks
  an authorized physical phone, builds the Safe core and debug APK, verifies
  source/package/signature/alignment metadata, installs with data-preserving
  `adb install -r` and opens setup. Check-only, build-only, cached installation,
  exact device selection and no-launch modes retain private per-run reports.
  No automatic download, uninstall, data clearing, keyboard enabling/selection
  or dictionary preparation is performed.
- Test Verified (Android deployment): 22 policy tests pass for SDK discovery,
  physical device authorization/API/ABI, ambiguity/refusal, complete source and
  APK integrity, staging, build/check boundaries, install arguments, partial
  failure and timeout evidence. These use fixture installs, not phone writes.
- Build Verified (Android deployment): `--build-only` discovers the existing
  SDK and builds a roughly 6.1 MiB APK; the Safe core passes 5/5 steps, real
  v3 signature, 16 KiB alignment and package/version/API/ABI/launcher checks
  pass. Evidence: `zig-out/android-dist/20261208-151804-1loy5zpo/`.
  A read-only preflight passes on an authorized API 37 / arm64 phone. Real
  installation/editor transport and the manual Android matrix remain Pending.
- Test Verified (deployment regressions): required formatting, normal desktop
  build (30/30 steps) and combined core/Android/iOS distribution checks (8/8
  steps, including the 22 Android and 18 existing iOS policy tests) pass.

- Implemented (2026-12-07, iOS): a UIKit containing App and custom-keyboard
  extension provide full/nine-key pinyin, candidates/paging/commit, literal
  symbols, ASCII/Shift, cancellation, system keyboard switching and dismissal.
  A platform-independent Foundation controller uses the existing mobile C ABI;
  document/trait checks and generation guards protect independent bindings.
  Preedit remains keyboard-local and no surrounding/selected text is read.
- Implemented (iOS storage/build): the host prepares only fixed bootstrap data
  at build time. Exact hash/version validation precedes runtime startup with no
  on-device deployment. Stable compiler timestamps preserve identical data's
  learning-workspace identity; old private workspaces are retained. No App Group,
  Full Access request, network feature or telemetry is added. A pinned static
  native builder, checked-in Xcode project and unsigned App builder retain source
  notices and verify SDK/platform/deployment/dependency/resource metadata. A
  workspace-local two-declaration overlay fixes Zig 0.17.1's iOS process
  capabilities without editing the installed compiler.
- Build Verified (iOS): Xcode 27.2 / SDK 27.2 builds both arm64 iOS 17.0+
  device and Simulator App/extension products, approximately 7 MiB each. Both
  Safe Zig cores pass 5/5 steps; runtime loads are Apple system libraries only.
  These are unsigned development bundles; no signed device IPA is claimed.
- Test Verified (iOS): **81 Foundation/core checkpoints** pass on macOS and in
  a standalone iOS 18.6 Simulator process linked to the real iOS static Rime/core
  closure. Tests cover nine-key ambiguity, full-pinyin recovery, candidate/space/
  punctuation, schema refusal, independent sessions, direct/private interruption,
  rejected/reentered editors, thread/handle/frame lifetime, damaged-profile
  refusal and prior-file preservation. Identical profile rebuilding retains its
  manifest identity. The Simulator uses a workspace-owned device set; no App or
  keyboard is installed or enabled. Details/evidence: [iOS development](ios.md).
- Build Verified / Test Verified (iOS regressions): formatting, default desktop
  build (30/30 steps), combined core/UI/integration/Rime/mobile/Android/iOS host
  gate (28/28 steps), Debug/Safe iOS host checks and both existing desktop
  mock/real native candidate diagnostics pass. Android retains 92 host checkpoints.
- Pending (iOS): additional signing/device coverage, installed extension sandbox and editor
  transport, physical phone/tablet input, touch/layout/accessibility acceptance,
  delayed callbacks, startup/memory/termination/recovery and release review.
  Standalone runtime checks do not establish installed keyboard acceptance.
- Implemented (2026-12-07, iOS distribution automation): `scripts/package_ios.sh`
  builds/packages the physical-device App and embedded keyboard; the matching
  `deploy_ios_device.sh` supports read-only preflight, build-only, cached builds,
  local profile/certificate discovery, nested signing, IPA generation, and
  explicit device install/launch. Optional Xcode provisioning updates require
  an explicit flag and team; keyboard enabling remains manual. Unique outputs,
  provenance, source/product validation and separate install/launch results are
  retained without deleting earlier artifacts.
- Test Verified (iOS distribution policy): 18 tests cover both-target profile
  authorization and signing order, minimal entitlements, ambiguous/invalid
  device and identity refusal, cached-source/product integrity, IPA structure,
  read-only/build-only isolation and partial install/launch failure. Mock signing
  does not establish physical-device deployment. The read-only local preflight
  reported an offline paired phone and no Inkora App/keyboard provisioning pair
  on 2026-12-07; the later physical installation is recorded separately below.
- Build Verified (iOS distribution automation): the default packaging command
  rebuilt the actual device App/extension and produced a verified unsigned IPA.
  The desktop build passes 30/30 steps and the core/distribution gate passes
  6/6 steps. Real device signing/deployment is not inferred from these results.
- Build Verified / Test Verified (2026-12-08, authorized physical iOS deployment):
  rebuilt the current device App/keyboard, obtained both development profiles
  through the existing Xcode account, and verified nested signatures and minimal
  entitlements. The deployment script installed and launched Inkora on the
  user's iPhone 17 / iOS 27.2.1. Independent device queries confirm version
  0.1.0, build 1, and a running containing-App process. Private evidence and the
  signed IPA are retained under `zig-out/ios-dist/20261208-145848-wmfnqc2k/`.
  The current profile pair expires on 2026-12-15. Keyboard enabling/selection,
  installed extension runtime/editor transport and manual input acceptance
  remain Pending; no system keyboard or Full Access setting was changed.

## 2026-12-17 — Spelling preferences, dictionary catalog and About

- Implemented: an eighth native settings page with eight independent fuzzy
  sound switches and per-row reset. Bootstrap and Ice full pinyin receive
  derived spellings at guarded startup; Flypy keeps its pinned mapping. Original
  spelling, per-client state, learned database identity and private phrases are
  preserved. Configuration v4 reads v1–v3 with their previous defaults.
- Implemented: the explicitly requested developer bundle includes pinned Ice
  data, verified at startup and bundle checks, with original notices. Explicit
  offline preparation creates profile v4; only provenance changes from v3.
  Existing verified v3 directories remain accepted. Public redistribution
  review and the installed Ice/manual matrix remain Pending.
- Implemented: three pinned optional packages (Ice extended characters, White
  Frost base and extended vocabulary), explicit background download, size/hash/
  UTF-8/license/provenance validation and separate enable/save actions. CLI
  downloads use the same catalog. No startup/key-path download or updater runs.
  Failed staging and replaced damaged packages are archived, never deleted.
- Implemented: About follows the supplied layout reference with Inkora's
  approved artwork, real plist version/build, source revision/date and mode,
  project/Rime/Ice links and retained licenses. No AIME artwork is included.
- Test Verified: the Debug combined gate passed **61/61 steps, 62/62 tests**
  (38 core, 12 UI, 4 bootstrap integration, 6 Ice and 2 dictionary integration),
  plus the Rime probe, isolated IMK probe and bundle verification. All eight
  fuzzy switches were exercised on/off through real librime; rapid reset exposed
  its whole-second source timestamp behavior. Archiving only derived compiled
  schemas before a changed patch now forces immediate rebuilds without touching
  learned data. Ice full/Flypy probes and all **60/60** plugin fixtures passed.
- Test Verified: configured Ice with no external shared-data path and `n_to_l`
  passed the production IMK-controller fixture and bundle check without fallback.
  These are isolated fixture carriers, not installed-client transport evidence.
- Test Verified: mock/real native candidate diagnostics passed; all eight native
  settings pages, icon, clean draft and teardown passed. An explicit native
  worker diagnostic downloaded and verified the rare-character package while
  running the event loop, without saving configuration. Offscreen fuzzy,
  dictionary and About snapshots were generated and visually inspected.
- Build Verified / Test Verified: Debug and ReleaseSafe builds each completed
  **33/33** steps, and both modes passed the **62** functional tests. After the
  final UI correction and reviewed material checksum updates, the Debug gate
  passed **24/24** steps (unchanged tests cached); all **32** portable policy
  tests passed. The final ReleaseSafe application/IMK/bundle/UI gate passed
  **72/72** steps. White Frost
  base and extended words were each observed enabled and absent after disabling,
  alongside the extended-character fixture. Explicit repair retained all three
  previous package directories before publishing revalidated versions.
- This change has not replaced the installed app, changed system settings or
  written personal configuration. Physical settings/download interaction,
  installed external-client acceptance and release compatibility remain Pending.
  Details and reproducible commands are in [dictionaries.md](dictionaries.md).

## 2026-12-17 — Installed macOS service restart

- Implemented: `scripts/restart_macos.sh` and `zig build restart-ime` restart
  only the installed user bundle. The tool validates signature/identity and
  every matching executable path before requesting normal termination. It
  serializes invocations, waits for the original PIDs, reuses an automatic macOS
  relaunch, and checks a new single PID plus the production Mach endpoint for
  500 ms. There is no forced termination, installation, input-source registration
  or selection, preference save, diagnostic typing or learned-data maintenance.
- Test Verified: `--dry-run` recognized installed PID **1139** and the endpoint,
  left the PID running and created no restart lock. The authorized actual script
  was invoked from `/tmp`; it completed normally with new PID **39794**, a
  ready endpoint and continued process liveness. The installed executable's
  SHA-256 remained unchanged. This restarted the existing build; the earlier
  spelling/catalog/About changes have not been installed by this operation.
- Build Verified / Test Verified: formatting, default build and core test gate
  passed. Installed typing, physical Shift behavior and external-client manual
  acceptance were not inferred from this bounded restart/readiness observation.

## 2026-12-17 — Explicit Applications copy restart

- Implemented: restart accepts `--bundle /Applications/Inkora.app` and the
  fixed user/system Input Methods and Applications locations. Without a target,
  it follows a single running installed copy. Known installed copies sharing
  the production identity can quit normally; unrecognized development paths
  remain refused before any quit. A replacement from the wrong location cannot
  satisfy readiness. No files are installed or input sources registered.
- Test Verified: the user's manually copied Applications bundle passed signature,
  executable loading and resource-presence checks. The explicit dry run identified
  old user-directory PID **39794**. Actual restart stopped it and observed only
  new PID **43060** from `/Applications/Inkora.app`, with the production endpoint
  present. This verifies the running location, not physical typing acceptance.
- Build Verified / Test Verified: formatting, **35/35** default build steps and
  the **4/4** core test gate passed. The default dry run followed the Applications
  copy; an explicit development bundle was refused without a quit request.
  Updating the original Input Methods bundle for future system launches remains
  a separate installation action; the old copy was retained.

## 2026-12-22 — macOS 27.3 recovery and duplicate Shift notifications

- Diagnosed on macOS **27.3 (26C62)**: the running service was the older
  `~/Library/Input Methods/Inkora.app`, rather than the newer Applications copy.
  Its settings companion rejects a fixed version-4 configuration with
  `UnknownField`; the newer companion accepts the same fixture. Both bundles
  pass signature checks. The old copy also predates the held-Shift correction.
  This identifies an installed-version mismatch; it does not establish an OS
  event-delivery regression. No personal configuration contents were logged.
- Implemented: a duplicate press notification for an already pending standalone
  Shift preserves that gesture. A chord or overlapping Shift still cancels it;
  duplicate presses cannot rearm a cancelled chord. Core continues to apply the
  schema's binding, preserving pinned Ice's left-Shift toggle/right-Shift noop.
  Main/settings build numbers are now **4/5** so this correction can be identified
  separately from older developer packages that reused build numbers.
- Test Verified: the new pure duplicate-press regression fails before the fix
  and passes after it (**39/39** core tests). Formatting, the **35/35** default
  build and the **54/54** Debug core/UI/bootstrap-integration/Rime/IMK/bundle
  gate pass. The final native IMK probe also passes (**12/12** steps), covering
  held duplicate presses on both keys, exactly one mode change, duplicate
  releases and an interrupted uppercase chord. These are in-process fixtures;
  external-client transport and physical keyboard acceptance remain separate.
- Build Verified / Test Verified: the safe build also passes **35/35** steps.
  Its core/IMK/bundle gate passes **45/45** steps and **39/39** core tests.
  Debug configured-Ice native probes pass for both `rime_ice` and
  `double_pinyin_flypy`, including held duplicate left-Shift presses in both
  directions and the unchanged right-Shift noop. All eight native settings
  pages accept the fixed version-4 configuration, render and close cleanly,
  without saving it. The staged safe bundle also passes the dedicated
  bundle-check carrier with that configuration and the eight-page native
  settings check. Main and nested settings signatures pass deep/strict checks.
- Test Verified (temporary recovery): the existing restart script stopped the
  old user-directory PID **1436** and observed only Applications PID **33667**
  with the production endpoint ready. The newer settings process also launched.
  No configuration, input-source registration, enabled/selected state or learned
  data was changed. Updating the original Input Methods bundle, with a complete
  old-bundle backup, remains Pending explicit installation authorization.
- Pending: authorized installation of the corrected bundle and user
  verification of the settings menu and physical Shift behavior on macOS 27.3.
  Phase 6 release compatibility and the
  remaining installed manual matrix are not inferred from these observations.

## 2026-12-23 — MSIME research and proposed adoption

- Source-reviewed official Windows/macOS/Android/iOS guides, CLI documentation,
  model documentation and selected pinned MSIME/model manifests and FFI headers.
  The comparison and acceptance criteria are in
  [msime-research.md](msime-research.md). No MSIME app was installed or exercised;
  documentation/source observations do not establish runtime compatibility.
- Planned only: the user chose comparison and staged proposals before deciding
  on implementation. Recommended order is current Phase 6 version/install
  visibility, feature discovery and isolated quality tooling; measured English/
  mixed-input controls and opt-in typo correction; offline candidate definitions;
  then a separately gated local-reranking experiment. Mobile ergonomics follow
  existing device acceptance, Android before iOS.
- Existing Ice English/casing/mixed-input and local utility fixtures are retained
  as implemented capabilities, not relabeled as missing or newly implemented.
  Model reranking needs a supported metadata path and selection identity before
  integration: current candidate snapshots do not supply the model's coverage
  and trusted-dictionary flags, and display-only reordering is unsafe.
- This research changes documentation only. No runtime feature, dependency,
  installation, registration, preferences or system settings changed. The
  earlier macOS corrected-bundle installation/manual checks and Phase 6 release
  gates retain their Pending status. No build/test result is claimed for this
  documentation-only research pass.

## Current limitations

- The repository produces terminal tools, a candidate UI and a developer IME
  bundle, installed and registered on the development host. Phase 3's six-app
  baseline is accepted: 18 automated round-trip checkpoints and 24 separately
  operator-verified editing/selection cases. Additional security, display and
  Spaces coverage remains pending; activation remains a user action.
- The system dynamic library and its transitive dependencies are not vendored;
  version pinning does not make the native binary distribution hermetic.
- A successful Zig allocator check cannot establish that every C++ allocation
  is leak-free. Native panel checks are bounded; the broader external-client
  focus and compatibility matrix remains pending.
- Phase 0/1/2 acceptance is user reported. Native Cocoa protected-field recovery,
  client switching and the keyboard protocol are separately verified. The
  [application ledger](phase3-acceptance.md) bounds six-app baseline acceptance;
  none of these observations establishes engine-call tracing or every client's
  protected-field behavior.
- No Phase 0/1 dependency blocker remains on the researched development host.
- No Phase 2 build/test dependency blocker remains. Hardware/manual validation
  remains pending and is not labeled Blocked without evidence of an obstacle.
- No Phase 3 local build/test or installation dependency blocker remains;
  remaining system-client cases still need manual verification.
- Phase 4 Ice is bundled in the requested local developer app; selecting it is
  explicit and missing configuration still selects bootstrap. Its earlier installed
  startup/basic Cocoa typing acceptance remains bounded; the current installed
  host configuration selects bootstrap. Broader Ice acceptance and redistribution
  review remain pending.

## Verification commands actually run

```sh
zig fmt --check build.zig build.zig.zon src tools tests
zig build --summary all
zig build test test-integration rime-probe --summary all
zig build prepare-ice -- --source .research/rime-ice-927e1cf
zig build prepare-ice -Doptimize=safe -- --source .research/rime-ice-927e1cf
zig build test-ice --summary all
zig build test-ice -Doptimize=safe --summary all
zig build test test-integration rime-probe test-ice --summary all
zig build test test-integration test-ice -Doptimize=safe --summary all
zig build test test-integration test-ice --summary all
zig build phrases -- --help
zig build check-ice -- --output .zig-cache/inkora-ice-v3-plugin-complete.json
zig build imk-probe verify-bundle --summary all
zig build rime-probe -- --profile ice
zig build rime-probe -- --profile ice --schema double_pinyin_flypy
zig build test test-ui test-integration rime-probe --summary all
zig build imk-probe --summary all
zig build test test-ui imk-probe verify-bundle --summary all
zig build imk-probe verify-bundle -Doptimize=safe --prefix zig-out/safe --summary all
zig build test test-ui test-integration rime-probe imk-probe verify-bundle --summary all
zig build -Doptimize=safe --prefix zig-out/shift-hold-safe --summary all
zig build imk-probe verify-bundle -Doptimize=safe --prefix zig-out/shift-hold-safe --summary all
zig build imk-client-probe -- --timeout 180
zig build imk-client-probe -- --click-and-continue --timeout 300
zig build imk-client-probe -- --switch-clients --timeout 300
zig build imk-client-probe -- --secure-input --timeout 300
zig build imk-client-probe -- --keyboard --timeout 600
zig build imk-client-probe -- --switch-apps --timeout 600
zig build imk-client-probe-files -Doptimize=safe --prefix zig-out/safe --summary all
zig build verify-bundle --summary all
zig build install verify-bundle --summary all
zig build install test test-ui imk-probe verify-bundle -Doptimize=safe --prefix zig-out/safe --summary all
zig build install-ime -- --dry-run
zig build install-ime -- --confirm-install
zig build install-ime -- --register-existing --dry-run
zig build ui-playground -- --native-check
zig build ui-playground -- --rime --native-check
zig build ui-playground -- --snapshot zig-out/candidate-light-vertical.png --theme light
zig build ui-playground -- --snapshot zig-out/candidate-dark-horizontal.png --theme dark --layout horizontal
zig build ui-playground -- --rime --snapshot zig-out/candidate-rime.png --theme light --input zhongguo
zig build -Doptimize=safe --prefix zig-out/safe --summary all
zig build install test test-ui -Doptimize=safe --prefix zig-out/safe --summary all
./zig-out/safe/bin/ui-playground --rime --native-check
./zig-out/bin/ui-playground --native-check
./zig-out/bin/ui-playground --rime --native-check
zig build -Drime-prefix=/opt/homebrew/opt/librime --prefix zig-out/prefix-check --summary all
leaks --atExit -- ./zig-out/bin/rime-probe --repeat 100
zig build benchmark -Doptimize=safe -- --cycles 1000 --warmup 100 --output .zig-cache/benchmark-bootstrap-vertical-1.json
zig build release-audit -Doptimize=safe --prefix zig-out/safe -- --output .zig-cache/inkora-performance-20261204/release-audit-v2.json
./zig-out/safe/bin/inkora-benchmark --profile ice --cycles 10000 --warmup 1000 --output .zig-cache/inkora-performance-20261204/rime_ice-stress.json
./zig-out/safe/bin/inkora-benchmark --deployment isolated --profile ice --schema rime_ice --cycles 1000 --warmup 100 --output .zig-cache/inkora-performance-20261204/rime_ice-prepared.json
```

The Phase 1 combined run reported **10/10 build steps, 7/7 tests passed**; the
Phase 2 combined run reported **17/17 build steps, 13/13 tests passed**. CLI
smoke checks used a subprocess script with `.zig-cache/cli-smoke` as dedicated
user data; they did not write the default user directory or install an input
source. Git remains local with no commit or push.
The earlier Phase 3 installer guard checks invoked no flags (expected refusal)
and conflicting dry-run/confirm flags (expected refusal). The later confirmed
installation ran only after the user explicitly authorized it on 2026-12-04.
The installer wording was then clarified to distinguish its API calls from
macOS default input-mode flags; formatting, default build and unit checks passed.

## 2026-12-24 — ordered MSIME-inspired implementation

The user authorized the full ordered proposal after the research-only checkpoint,
with final manual acceptance deferred until development is complete.

- Implemented: read-only installed-copy/configuration/endpoint health, feature
  search, isolated JSONL lookup and fixed quality probes; an explicit backed-up
  update/restart command retaining the previous bundle and configuration bytes.
- Implemented: v5 configuration with legacy reads, independent Ice English and
  mixed controls, four default-off typo policies using public spelling algebra,
  and up to eight explicit per-app language defaults. Original spelling/Flypy,
  core ownership, protected-input and per-client boundaries are preserved.
- Implemented: optional original MIT 50-entry offline starter glosses, with a
  reviewed catalog hash and comments-only decoration. Selection commits the
  original text exactly once; no translated commit or network path is added.
- Implemented: Android before iOS geometry preferences, current-page candidate
  expansion, nine-key syllable refinement, handedness and floating/tablet widths.
  Static syllable accessors are additive; mobile wire v1 remains compatible.
- Implemented / Test Verified: standalone pinned model experiment using explicit
  synthetic coverage/trusted facts and original selection identities. Twelve
  original pools: 5 to 10 correct leaders, 5 gains, 0 harms, gold in 11 pools.
  This is not Rime or real-user accuracy. No model is linked into normal input;
  approved production metadata remains a future integration decision.
- Build Verified: Debug and Safe desktop outputs, signed local macOS bundle,
  signed Android debug APK and unsigned arm64 Simulator/device App/keyboard/IPA.
  The update command's dry run passed; it did not replace or restart the installed
  source. The running Applications PID remained unchanged.
- Test Verified: 63 desktop tests in the combined gate; 60/60 Ice plugin fixtures,
  full/Flypy probes, mock/real native candidate diagnostics and eight native
  settings pages. Mobile C ABI and 97 Android / 84 iOS host checkpoints passed.
  Release-helper fixtures passed separately. None establishes installed transport.
- Pending: user's final desktop/device matrix and the existing Phase 6 release,
  distribution, security, display and Spaces audits. No new installed/manual pass,
  source registration, system setting change, user-data deletion or Git push is
  claimed. See [delivery and acceptance](msime-delivery.md) for commands/artifacts.

### 2026-12-24 — requested Wanxiang primary vocabulary

- Implemented: pinned Wanxiang character and base-word tables at
  `22fe0a7ce1cd2aba7bccb465149eb7d295b36c13`, 52,488,522 source bytes, retained
  CC-BY-4.0 license/provenance and joint companion verification. A private
  composite replaces the Chinese primary vocabulary; original table bytes and
  weights remain in the immutable package. Tone normalization precedes existing
  full/Flypy/fuzzy rules. Radical pronunciation annotations use Wanxiang too.
- Implemented: configuration v6, backward reads of v1–v5, settings primary
  vocabulary selection and explicit `dictionaries --use-default wanxiang|standard`.
  The command checks an isolated conversion before a backed-up save. Existing
  schema IDs, shortcuts, other configuration fields, private phrases and learning
  database identity remain. This switch does not add the Wanxiang grammar model.
- Build Verified: Debug and Safe outputs; signed main/settings builds 6/7;
  isolated IMK and bundle checks passed. No new system input-source registration.
- Test Verified: 62 core/UI/integration tests, four real dictionary integration
  tests, seven Ice integration tests, 60 base plugin fixtures and another 60
  plugin checks under the Wanxiang integration fixture. Full/Flypy probes,
  candidate selection/commit, fuzzy/typo combinations, radical annotation,
  missing/tampered companion refusal and switching back passed. Eight native
  settings pages and mock/real candidate diagnostics passed. The first candidate
  runs observed a changed foreground PID; serial reruns passed without code
  changes. External-client/manual acceptance is not inferred from these checks.
- Test Verified (installed maintenance): updated the existing user Input Methods
  bundle, retained its complete previous package, preserved the exact previous
  configuration and all existing configuration values, enabled Wanxiang and
  normally restarted. The single process/endpoint was ready at PID 19027.
  Both installed compiled schemas select `inkora_wanxiang` for primary and
  radical dictionaries. The Applications copy was not removed or replaced.
  See `zig-out/wanxiang/activation-report.json` for hashes, backups and results.
- Manually Verified: Pending user typing/selection acceptance of this vocabulary
  change. Existing Phase 6 distribution/security/display/Spaces audits remain
  Pending; no real-user accuracy or general ranking improvement is claimed.

### 2026-12-24 — automatic settings application and short scrollbars

- Implemented: `Save configuration` replaces the clean-disk status label and
  manual save label. Edits automatically save/apply after 450 ms of quiet time;
  successive edits coalesce and workers run serially. Preparation, validation,
  compilation/application and success/failure have visible header states and an
  indeterminate progress bar. An older generation cannot confirm newer edits.
- Implemented: worker-owned document/configuration snapshots preserve exact
  backups and stale-write refusal. Native objects/editor text stay on the main
  thread. Close/reload guards retain active worker state. Explicit dictionary
  downloads and offline learning/phrase maintenance retain their own actions.
- Implemented: signed installed maintenance helper with the existing normal
  restart/lock policy, plus exact startup-byte digest/PID/fallback acknowledgement.
  Success requires endpoint/PID readiness and the matching acknowledgement;
  fallback, stale receipts and saved-only failures cannot report application.
  Normal IME startup performs no synthetic typing. Configuration remains v6.
- Implemented: 24 logical-pixel vertical thumbs on every settings page, with a
  wider hit rail, drag/end-point/rail-click/accessibility/wheel behavior and
  per-page offsets. Dependency bytes, candidate clipping/geometry and the queued
  native geometry/lifetime guards are unchanged.
- Build Verified: Debug outputs and signed Safe main/settings builds 7/8;
  isolated IMK and bundle diagnostics passed. Standalone helpers are included in
  dependency inventories and portable re-signing. The reviewed existing Wanxiang
  notices addition is repinned in the development materials manifest; this is
  not a redistribution approval.
- Test Verified: 64 desktop tests (47 core, 13 UI, four real integration), three
  real Rime conversions, mock/real native candidate checks, eight native settings
  pages and 33 packaging-helper fixtures passed. An explicit marked native
  worker fixture passed debounce, edits during work, responsive frames, close
  lifetime, backup/save, external conflict and saved-but-not-applied failure.
  The ordinary native/snapshot diagnostics remain read-only. A settings snapshot
  was visually inspected for layout and the short thumb.
- Test Verified (installed maintenance): updated the existing user Input Methods
  bundle with the complete previous package retained, normally restarted and
  checked the bundled apply helper against unchanged personal configuration.
  New PID 33065, the production endpoint and exact startup digest agreed with no
  fallback. Main/settings builds are 7/8. Personal configuration bytes remain
  identical; the old Applications copy was not replaced or removed. Evidence is
  in `zig-out/auto-apply/activation-report.json` and `health.json`.
- Manually Verified: Pending user acceptance of the new automatic flow and
  physical scrolling/typing. Existing external-client, release, security,
  display and Spaces gates remain bounded/Pending as previously recorded.
  See [automatic preferences](preferences.md) for behavior and diagnostics.

### 2026-12-24 — passive applied status

- Implemented: the header's applied checkmark/text has no background, button
  semantics or click action. Clicking it cannot queue a save, restart the service
  or re-enter progress. Other explicit save/retry controls retain their behavior.
- Build Verified / Test Verified: formatting, Debug build/core test gate, 13 UI
  tests (including clicking the applied label without queuing an action), signed
  Safe bundle verification and eight read-only native settings pages passed.
- Test Verified (installed maintenance): normally closed the existing settings
  companion, updated the current user bundle with the old package retained, and
  reopened settings build 9. The service/endpoint was ready at PID 37349 and the
  personal configuration bytes remained identical. Evidence is retained under
  `zig-out/applied-status/` and `.zig-cache/applied-status-*.log`.
- Manually Verified: Pending user acceptance of this visual/click refinement;
  existing external-client and release audit scope remains unchanged.

### 2026-12-24 — README screenshot gallery

- Implemented: five local 2x PNG captures near the front of the README, before
  build instructions: appearance, light/dark real candidates, spelling controls
  and dictionary management. Full-resolution links and descriptive alt text
  accompany a large preview and compact comparison grid.
- Implemented: `scripts/capture_readme_screenshots.sh` regenerates the actual
  views with a fixed demo profile and real bootstrap `nihao` conversion in
  isolated workspaces. Capture provenance is documented beside the assets.
- Build Verified / Test Verified: regeneration, shell syntax, Zig formatting,
  default build and core test gate passed (core tests reused their valid cache).
  All five images were visually inspected; PNG chunk checksums, dimensions,
  relative links and placement before Build passed. Assets total about 1 MB.
  No installed configuration or service was changed for these captures. Existing
  installed/manual/release acceptance remains separate.

### 2026-12-24 — approved original light palette families

- Implemented: Blue Sail and Sea Salt Rose each have clean and soft-gradient
  styles (A1/A2/B1/B2), exposed first in the appearance gallery. Original themes
  keep light settings chrome, coordinated sidebar/controls and light candidate
  panels even on a dark desktop. No dark variants were added. Existing classic
  presets, configuration values, fonts and layout settings remain available.
- Implemented: allocation-free core palettes and process-lifetime horizontal
  BGRA ramps cached by nanoui. Texel-center sampling avoids transparent-atlas
  edge dimming. Candidate text stays regular, selection uses accent text only,
  and thin borders/opacity remain. Decoration adds no animation or geometry
  scheduling; the deferred native resize and owner guards are unchanged.
- Implemented: automatic save/apply uses four additive version-6 scheme IDs.
  The passive green applied status retains its transparent background and no
  action. Main/settings builds are 8/10 and must be updated together before
  using the new IDs. No installed app or personal configuration was changed.
- Build Verified: formatting, default Debug build and signed Safe bundle passed;
  the isolated bundle verification completed 39/39 steps with no input-source
  registration. The reviewable package is `zig-out/palette-safe/Inkora.app`.
- Test Verified: 48 core and 14 UI tests passed, including legacy preset
  compatibility, original-theme save/reload, light rendering on a dark system,
  4.5:1 text contrast at gradient endpoints, distinct pixels in both layouts,
  horizontal ramps and absence of vertical atlas-edge dimming.
- Test Verified: all four themes passed mock and real native candidate checks
  (eight runs), preserving targeted clicks, activation, 100-update geometry,
  deferred-close lifetime and zero extra frames in each 250 ms idle observation.
  All four passed the read-only eight-page native settings diagnostic.
- Test Verified: eight actual 2x settings/candidate PNGs were captured and
  visually inspected. The repeatable capture script uses public demo settings
  and real bootstrap candidates in private workspaces; see [themes](rime-themes.md).
  Host logs are `.zig-cache/palette-{build,tests,safe-bundle,captures}.log` and
  `.zig-cache/palette-native/`.
- Manually Verified: Pending installed-theme acceptance and physical typing/
  selection by the user. Existing external-client, security, display, Spaces
  and release audit gates retain their previous bounded/Pending status.

### 2026-12-24 — compact settings window

- Implemented: default/minimum settings content size is 840 × 640 logical
  points, reduced from 1040 × 750; users can enlarge the window. Host windows,
  offscreen captures and UI fixtures share the same size. Sidebar rows/group
  spacing, page/card padding and fixed-width editor controls fit the compact
  layout. Footer actions remain fixed while longer pages scroll.
- Implemented: candidate preview width accounts for the sidebar, rail and card
  insets. The preview container fits the candidate's measured height plus padding
  before layout/painting. Live candidate geometry, font sizes, queued native
  resize policy and input handling are unchanged. Settings build is 11; main
  remains 8. No installed app, input source or personal configuration was changed.
- Build Verified: formatting, Debug build and signed Safe bundle verification
  passed (39/39 bundle steps). The package is `zig-out/compact-settings/Inkora.app`.
- Test Verified: 48 core tests retain their valid cache; 15 UI tests passed,
  including navigation/footer/text bounds through every page's scroll range at
  compact and enlarged sizes with both classic and original themes. Existing
  theme persistence, passive status and short-thumb interaction checks passed.
- Test Verified: all four original themes passed eight-page native checks at
  840 × 640, 1040 × 750 and back (96 page/size checkpoints). Serial mock/real
  candidate diagnostics passed focus, geometry and zero extra frames during the
  bounded idle observations. An initial mock run observed a changed foreground
  PID while another native diagnostic was running; the serial rerun passed.
- Test Verified: settings screenshot assets were regenerated at 1680 × 1280
  pixels. Appearance, spelling and dictionary views were visually inspected;
  capture scripts remain isolated/read-only with respect to the installed app.
  Logs are `.zig-cache/compact-settings-*.log` and `.zig-cache/compact-settings/`.
- Manually Verified: Pending user acceptance of the installed window size and
  physical interaction. Existing release/external-client/security/display/
  Spaces acceptance remains bounded/Pending as previously recorded.

### 2026-12-24 — themed header and single-column settings gallery

- Implemented: the selected Blue Sail or Sea Salt Rose family colors the full
  content header, including title, page heading and application status. Gradient
  variants use the same family's pale header color. The heading stays above the
  scrolling controls; applied status remains passive, transparent and green.
- Implemented: every original and classic theme example occupies one full-width
  72-point row, with its candidate sample beside its label and swatches. Default
  and minimum window size is now 740 × 640 logical points, with a 172-point
  sidebar. Users can enlarge it. Settings build is 12; main remains 8.
- Build Verified: formatting, the default Debug build and signed Safe bundle
  verification passed (39/39 bundle steps). The reviewable package is
  `zig-out/single-column-settings/Inkora.app`.
- Test Verified: the core test gate retained its valid cache and all 15 UI tests
  passed. Theme persistence now also verifies all four tinted headers, fixed
  heading bounds and all 13 full-width, non-overlapping gallery rows. The full
  page-scroll text/footer/navigation bounds checks passed at compact and enlarged
  sizes with classic and original themes.
- Test Verified: screenshot scripts regenerated the actual settings views at
  1480 × 1280 pixels and the real bootstrap candidate samples in isolated
  workspaces. The compact appearance, spelling and dictionary renders were
  visually inspected. README assets and capture provenance use the new size.
- Test Verified: four original themes passed eight-page native settings checks
  at 740 × 640, 1040 × 750 and back (96 page/size checkpoints). Standalone mock
  and real native candidate checks passed focus/click/geometry/lifetime checks
  and zero extra frames during each 250 ms idle observation. An initial mock
  run observed a changed foreground PID at its post-click checkpoint; the
  standalone rerun passed. Logs are `.zig-cache/single-column-settings-*.log`,
  `.zig-cache/single-column-readme-captures.log` and
  `.zig-cache/single-column-settings-native/`.
- Manually Verified: Pending installed layout acceptance by the user. No installed
  application, input source or personal configuration was changed. Existing
  external-client, security, display, Spaces and release gates remain bounded/
  Pending as previously recorded.

### 2026-12-24 — compact theme picker and solid candidate swatches

- Implemented: the 67-point content header replaces the application/page titles
  and introductory copy with the full selected theme name and four clickable
  color circles. Original theme labels use their family and Clean/Gradient
  treatment, without prototype codes. Header, passive applied status and footer
  remain fixed while the single-column gallery scrolls.
- Implemented: a header circle selects one exact family color for the live
  candidate panel, Shift badge and miniature samples. Clean/Gradient changes
  settings decoration only; the candidate renderer has no image-ramp dependency.
  All four colors per family have tested 4.5:1 text/label/comment contrast. The
  first Blue Sail color uses light text; other choices use dark text. Font,
  opacity, accent-only selection and deferred native geometry remain intact.
- Implemented: configuration version 7 persists `candidate.background_swatch`.
  Older configurations default to the second swatch and retain their other
  values; normal saves retain exact backups. Main/settings builds are 9/13 and
  their configuration compatibility metadata is 7. The matching bundle must be
  updated together. Playground exposes `--background-swatch 1..4` for diagnostics.
- Build Verified: formatting, Debug build and signed Safe bundle verification
  passed (39/39 steps). The package is `zig-out/solid-palette/Inkora.app`.
- Test Verified: all 48 core and 16 UI tests passed. Coverage includes swatch
  click/save/reload across all four themes, legacy defaults and invalid values,
  compact header/card bounds, first-frame text pixels, every candidate swatch
  in both layouts, solid Shift badges, and identical candidate pixels for the
  clean/gradient versions of each family. Existing automatic-apply/passive-status
  and short-scrollbar checks passed.
- Test Verified: four themes passed read-only eight-page native settings checks
  at compact/enlarged/restored sizes (96 checkpoints). Screenshot scripts
  regenerated actual settings and real bootstrap candidate PNGs in isolated
  workspaces. README now demonstrates the named picker and solid rose background.
- Test Verified: all eight family/swatch combinations passed mock and real
  native candidate diagnostics (16 runs), including clicks, focus retention,
  geometry transitions, queued-close lifetime and zero extra candidate frames
  during each bounded 250 ms idle observation. Four integration tests and the
  real Rime probe passed. Real candidate PNG checksums match between each
  family's clean/gradient settings treatments. Logs are
  `.zig-cache/solid-palette-*.log`, `.zig-cache/solid-readme-captures.log` and
  `.zig-cache/solid-palette-native/`.
- Manually Verified: Pending installed theme/swatch acceptance and physical input
  by the user. No installed app, personal configuration or input source was
  changed. Existing external-client/security/display/Spaces/release acceptance
  retains its previous bounded/Pending scope.
