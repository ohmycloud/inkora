# Inkora engineering instructions

Read `/Users/ohmycloud/.codex/RTK.md` when present on the development host.

- Communicate with the user in Chinese. Write code, comments, and documentation in English.
- Use Zig 0.17.1, Zig Build, librime's public C ABI, nanoui, and InputMethodKit.
- Implement the phases in `docs/roadmap.md` in order. Phase 6 performance/release engineering is current after Phase 5's implemented features and automated development gate. The installed manual matrix and release audit remain Pending, not inferred from fixtures. Phase 0/1/2 has user-reported acceptance; Phase 3's six-app baseline was accepted on 2026-12-04 after 18 automated app-switch checkpoints and user confirmation of all four editing/selection checks in every target app. Additional security, display, Spaces and release compatibility coverage remains pending; do not infer it from baseline acceptance.
- Read installed headers and pinned upstream source before using third-party APIs.
- Keep application state independent of platform APIs. UI must access the engine through core.
- Document allocator ownership. Release librime memory only with librime's free functions.
- A process has one librime runtime owner. Every client has its own session.
- Deployment belongs to startup/maintenance, never the key handling path.
- Never record raw input, enable telemetry, or access another input method's user data.
- Never install an input source, change system settings, delete user files, or push Git without explicit authorization.
- Do not add empty placeholder modules or expose unimplemented build targets.
- After functional changes run `zig fmt build.zig src tools tests`, `zig build`, and `zig build test`.
- For engine changes also run `zig build test-integration` and `zig build rime-probe`.
- For Ice profile/data changes also run `zig build test-ice` after explicit `prepare-ice`, plus full/Flypy Ice probes. Keep the local Ice cache and user workspace separate from the accepted bootstrap profile; do not include Ice in the default bundle while redistribution review remains pending.
- Every Rime runtime must retain its private workspace guard through finalization. Learning maintenance is offline and limited to marked Inkora Ice workspaces; archive rather than delete the active learned database, and refuse restoration over a current database. Keep custom phrases, configuration and historical sync snapshots intact.
- Private phrase import is also offline: validate before writing, require an explicit schema and apply action, preserve exact previous bytes, and replace only that schema's fixed private table. Never print phrase contents or import into shared data or another input method's workspace.
- The v3 Ice profile retains upstream bytes and adds isolated math/Unicode adapters. Preserve the private Lua math environment and reject surrogate/NUL/out-of-range Unicode previews. Run `zig build check-ice` for its 60 fixed schema/plugin fixtures; no diagnostic fixture may run during normal IME startup or key handling. Foreign text must validate as UTF-8 before core snapshots/native conversion.
- Keep full discard distinct from Escape menu cancellation. Pinned librime's clear_composition does not dismiss its active switcher; clear the underlying composition before dismissing that separate context. Validate an explicit schema destination before clearing any existing menu/composition. Preserve independent client state and test protected-input interruption while a schema menu is open.
- For candidate UI changes also run `zig build test-ui` and the mock/real `--native-check` diagnostics. Record external-client manual checks separately.
- The 2026-12-04 deferred candidate geometry correction is installed. Native regressions passed, and the user verified normal Zed positioning/rendering for n/i/Backspace/i. Keep queued geometry outside painting and preserve the delegate lifetime guard.
- The installed Shift status indicator reads the actual per-session mode through core, never inserts its label, and dismisses on input/focus/secure interruptions. Preserve its per-client pure state and retained-native-owner expiry guard. Bootstrap explicitly binds both Shift keys; retain pinned Ice bindings. Physical Shift acceptance is tracked separately from fixture results.
- For InputMethodKit changes also run `zig build imk-probe` and `zig build verify-bundle`. Local fixture carriers do not establish system-client transport compatibility.
- Startup requires ownership of the expected local Mach endpoint. IMK and bundle-check diagnostics use dedicated bundle identities; do not reuse the production namespace or treat a non-null IMKServer as registration success.
- IME startup configuration is versioned and applied through core per client. Keep explicit diagnostic configuration failures distinct from personal-config recovery, release a failed Ice runtime before bootstrap fallback, and never reuse Ice's user path for fallback. Normal startup must never type test fixtures. The authorized 2026-12-04 safe-build update selects Ice full pinyin with stable Inkora-owned shared data; the real Cocoa probe and user confirmation accept basic installed full-pinyin composition, candidates and commit. Broader Ice app/schema acceptance remains pending.
- Cocoa round trips through all six target apps (TextEdit, Notes, Safari, Terminal, Zed and VS Code) passed all three checkpoints and user confirmation on 2026-12-04. The user separately verified pinyin deletion, Escape cancellation, number selection and physical candidate click with continued typing in all six apps. Track the bounded scope in docs/phase3-acceptance.md.
- Update the roadmap with actual results; distinguish Implemented, Build Verified, Test Verified, Manually Verified, and Blocked.
- Keep changes focused; do not overwrite unrelated work.
