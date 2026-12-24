# MSIME-inspired implementation and final acceptance

Authorized on 2026-12-23 UTC (2026-12-24 local time): implement the ordered
proposal, then let the user perform final acceptance. This ledger supplements
[the original research](msime-research.md), without closing the outstanding
Phase 6 installed/device/release matrix.

## Delivered behavior

1. **Reliability.** Read-only health inspection reports installed locations,
   executable hashes, running PIDs/paths, disk builds, configuration compatibility
   and the production endpoint. Missing metadata remains unknown. Settings expose
   this inspection and searchable scheme-specific feature help. A backed-up
   update command validates signatures and configuration support, stages the new
   bundle, normally terminates known processes, preserves the full previous
   package, publishes without overwriting the backup and checks restart readiness.
   The shared restart lock covers the transaction. No registration, input-source
   selection, forced kill, personal configuration or learning changes occur.
2. **Input efficiency.** Configuration v5 reads v1–v4 and adds independent Ice
   English-word, completion and mixed-term controls. Four separate typo policies
   are off by default: adjacent transposition, QWERTY neighbor substitution,
   missing letter and bounded extra letter. Anchored public Rime spelling algebra
   expands 3–6-letter syllables, rejects complete valid spelling segmentations,
   retains original input and shows canonical spelling hints. Eight additional
   pinned Ice syllables participate in validity checking. Flypy keeps its original
   mapping. Up to eight explicitly entered application IDs can have a Chinese or
   English default; only foreground application metadata is read, never text.
3. **Offline glosses.** The optional, built-in MIT `inkora-starter-1` package has
   50 original concise Chinese/English definitions. Its catalog SHA-256 is checked
   at compile time, and its provenance/version appear in settings. Core decorates
   owned comments only: candidate text, order, page/index and commit are unchanged.
   Unknown words keep their original comments. This is a starter package, not a
   comprehensive translation dictionary. No translated-commit action or network
   lookup is introduced.
4. **Android, then iOS.** Both native keyboards have height/spacing preferences,
   current-page candidate expansion, explicit nine-key syllable choices and
   full/left/right/floating widths. Floating drag stays inside the IME area, with
   tablet width limits. Preferences remain in each host's private storage. Syllable
   choices preserve unresolved digits and do not commit. Core validates the
   current spelling before clearing anything; view callbacks reject stale frames.
   Bootstrap's 415 static syllables use an additive C API while wire v1 remains
   compatible. Direct/protected fields still bypass Rime; iOS needs no Full Access.
5. **Independent local-model experiment.** Pinned standalone C FFI and 4M weights
   run against 12 original fixed candidate pools. Explicit whole-input coverage,
   trusted-hit facts and original selection identities are supplied by the fixture,
   never inferred from character count or librime's reserved pointer. The runner
   checks trusted/partial gating, stale client/generation/page rejection and
   malformed-model refusal. Model failure retains the original leader. The normal
   IME and mobile bundles have no model dependency. Production reranking remains
   a future decision because librime's public candidate snapshot lacks these facts.

## Review and installation commands

Run from the repository root with Zig 0.17.1:

```sh
zig build doctor -- --json
zig build lookup -- --profile ice --input nihao --input Hello
zig build quality-probe -- --profile ice
zig build quality-probe -- --profile ice --schema double_pinyin_flypy
zig build update-ime -Doptimize=safe -p zig-out/msime-delivery -- --dry-run
```

The prepared macOS bundle is `zig-out/msime-delivery/Inkora.app` (main build 5,
settings build 6, supported configuration v5). The update preview has no side
effects. When the user chooses to install this version, the explicit action is:

```sh
zig build update-ime -Doptimize=safe -p zig-out/msime-delivery -- --confirm-update
```

The shorthand `./scripts/update_macos.sh --confirm-update` builds Safe into the
default `zig-out` prefix and uses the same update transaction. Its arguments are
maintenance options, for example `--dry-run` or `--bundle /Applications/Inkora.app`.

The default destination is the existing `~/Library/Input Methods/Inkora.app`.
`--bundle /Applications/Inkora.app` explicitly chooses that copy instead. The
previous full bundle stays under `~/Library/Application Support/Inkora/updates/`.
Read-only doctor can continue to flag another old copy; it does not delete it.
Settings saves independently preserve exact previous configuration bytes. A
bundle rollback does not automatically downgrade a subsequently saved v5 config.

Phone workflows retain their existing explicit deployment actions:

```sh
./scripts/deploy_android_device.sh --build-only
./scripts/package_ios.sh
./scripts/deploy_android_device.sh
./scripts/deploy_ios_device.sh
```

Build-only/package commands do not install. Actual deployment is explicit;
keyboard enabling and initial dictionary preparation remain user actions. The
updated nine-key profile has its own versioned private workspace; older learning
workspaces remain intact.

The experiment requires a separate explicit download/build, then runs offline:

```sh
zig build prepare-reranker
zig build rerank-experiment
```

Preparation verifies pinned source/weight/license/notice hashes and uses Cargo's
locked dependency graph. Modified source/cache files are refused, not replaced.
Source is `b51c40196a962b1242addc0744b23ff945e75e93`; weights are
`9b1234ccf92e1033ce4b77af0b96e04cfbbd53e7`, SHA-256
`86ac529510cb3b4968a5e6ade83ec8080f5b34a0a681e75c362accbbd387d1c1`.
The code and weights declare Apache-2.0. The downloaded notice and embedded
corpus attribution remain with the local experiment; it is not a bundle asset.
Sources: [standalone FFI](https://github.com/metasequoiaime/chinese-ime-lm/tree/b51c40196a962b1242addc0744b23ff945e75e93/reference/ffi),
[weights](https://huggingface.co/msime/pinyin-ime-reranker-4M/tree/9b1234ccf92e1033ce4b77af0b96e04cfbbd53e7).

## Verification and measurement

The final automated gates passed:

| Check | Result |
| --- | --- |
| Format, whitespace, Debug build and Safe build | Passed |
| Combined core, UI, lookup and engine integration gate | 63/63 tests |
| Real Ice integration, including combined fuzzy/typo settings | 7/7 tests |
| Fixed Ice schema/plugin diagnostics | 60/60 fixtures |
| Full-pinyin and Flypy real conversion probes | Passed |
| IMK endpoint ownership and signed bundle verification | Passed in Debug and Safe |
| Mock/real native candidate checks and eight settings pages | Passed |
| Mobile C ABI ownership, sessions, frames and thread guard | Passed |
| Android JNI/editor host checks | 97 checkpoints |
| iOS Foundation/core host checks | 84 checkpoints |
| Android / iOS release-helper fixtures | 22 / 18 tests |
| Android signed debug APK and iOS unsigned device/Simulator builds | Passed |
| Update preview, including the shell wrapper | Passed; no installed update |

The Android host run emitted five nonfatal `-Xcheck:jni` diagnostics about object
method calls. It completed its checkpoints; this observation remains recorded
separately from device acceptance.

Review artifacts are local development outputs:

- macOS Safe bundle: [`Inkora.app`](../zig-out/msime-delivery/Inkora.app), main
  build 5, settings build 6, supported configuration v5.
- Android APK: [`Inkora-debug.apk`](../zig-out/android-dist/20261224-005751-wspnomyt/Inkora-debug.apk).
- iOS unsigned device IPA: [`Inkora-iOS-arm64-0.1.0-unsigned.ipa`](../zig-out/ios-dist/20261224-005842-hus0z26b/Inkora-iOS-arm64-0.1.0-unsigned.ipa).
  Device installation still requires signing through the existing deployment flow.
- [Verification ledger and hashes](../zig-out/msime-delivery/verification.json),
  [quality baseline](../zig-out/msime-delivery/quality-baseline.json),
  [quality with corrections](../zig-out/msime-delivery/quality-enhanced.json),
  [Flypy quality](../zig-out/msime-delivery/quality-flypy.json) and
  [model experiment](../zig-out/msime-delivery/rerank-experiment.json).

Ten synthetic full-pinyin cases improved from 7 to 9 correct top-1/top-5 results
when corrections were enabled: two gains and zero harms. Bounded pool recall
improved from 9 to 10. The mixed-term fixture is present on a later page under
unchanged upstream ranking. Three supported Flypy fixtures passed top-1/top-5
and pool recall. These counts describe only these fixed cases, not general input
accuracy or an installed typing session.

No diagnostic types fixtures during normal startup or key handling. Quality
reports contain fixed case IDs/counters, with no personal input or learned data.
The query CLI uses fresh workspaces, returns page-relative candidate JSON and
never commits or attaches to an installed session.

The model experiment improved these **12 fixed pools** from 5 to 10 correct
leaders (5 gains, 0 harms; gold present in 11 pools). It cannot fix the fixture
whose gold is outside the pool, and conservatively retains a partial leader.
Reports separate cold model load, cold-pool latency and warm repeated calls.
Process RSS includes Python/FFI overhead; it is not isolated model memory or an
extension memory measurement. These fixtures establish neither real typing
accuracy nor performance on a phone.

## Final manual acceptance — Pending

The user performs this once development and automated gates are complete:

- Install/restart the chosen copy, inspect its path/build, open settings from the
  input menu, and verify settings reopening after a login/reboot. Retain the old
  bundle/configuration backups until acceptance.
- In the six desktop apps, verify standalone/held/repeated left Shift, Shift
  letter chords, focus switches and secure interruptions. Pinned Ice right Shift
  remains a no-op. Confirm no mode label is inserted as text.
- Toggle each typo policy independently and off again. Check standard `nihao`,
  `shagn`, `shabg`, `shng`, `sjhang`, identifiers in ASCII mode and Flypy. Check
  English case/completion and mixed `qqhao` (full) / `qqhc` (Flypy); mixed terms
  can be on later pages under the unchanged upstream ranking.
- Verify explicit app defaults with two application IDs, then remove a rule.
  Confirm composition and pending Shift never transfer between clients.
- Toggle Starter glosses; select/click/page and commit `Hello`/`你好`. Confirm
  comments can change while the actual text and single commit stay unchanged.
- On Android and iPhone, prepare the new profile, test `64426`, choose `ni` then
  `hao`, expand/collapse/page candidates and commit once. Test all heights/gaps,
  handedness/floating drag, portrait/landscape/tablet widths, secure/ASCII fields,
  repeated focus callbacks, deletion and switching layouts mid-composition.

Existing release licensing/signing/notarization/security/display/Spaces audits
remain Pending. No final installed or physical-device acceptance is inferred
from a successful build, fixture carrier or simulator run.
