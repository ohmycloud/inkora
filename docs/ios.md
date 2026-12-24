# iOS keyboard development

The user explicitly started iOS development on 2026-12-07 after Android's build
gate passed. Android's physical device matrix remains Pending and does not block
this separately authorized implementation. Desktop Phase 6 remains open.

## Implemented scope

`ios/Inkora.xcodeproj` contains a UIKit containing App and a real custom-keyboard
extension, with bundle identities `dev.inkora.ios` and `dev.inkora.ios.keyboard`.
The initial targets are arm64 iPhone/iPad, iOS 17.0 or later, and an arm64
Simulator. This deployment setting is not a physical-device compatibility claim.

The keyboard implements QWERTY, one-shot Shift, Chinese/ASCII switching,
`九宫` / `26键`, a literal digits/symbols page, candidate pinyin comments,
paging/selection, space, newline, deletion, cancellation, dismissal and the
system input-mode list. Nine-key uses Android's fixed bootstrap schema/dictionary:
`64426` resolves to `你好`, `94664486` to `中国`; `64` retains both `你`/`ni`
and `米`/`mi`. The separator sends an apostrophe only during composition.
Preedit stays in the keyboard until selection/space commits it.

The containing App explains manual enabling and offers empty normal, password
and numeric sample fields. It never fills fixtures, saves sample text, opens
keyboard settings automatically, or enables/selects a keyboard. There is no
App Group, network feature, telemetry or request for Full Access.

The implementation uses Apple's public keyboard-extension/view APIs. The
desktop nanoui/InputMethodKit adapter remains separate; neither is an iOS
keyboard-extension host. See Apple's [custom keyboard guide](https://developer.apple.com/documentation/uikit/creating-a-custom-keyboard),
[text interactions](https://developer.apple.com/documentation/uikit/handling-text-interactions-in-custom-keyboards),
and [open-access model](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard).

## Core, storage and editor boundaries

```text
UIKit UIInputViewController -> Foundation IKController / IKRuntime
    -> include/inkora_mobile.h -> core.App(RimeEngine) -> public librime C ABI
```

`IKRuntime` owns one thread-confined native runtime and copied Foundation frames.
The C ABI retains the private workspace guard through finalization; clients
have independent sessions. The native frame is freed exactly once, including
Foundation conversion failure. Wire decoding enforces bounds, flags, version,
candidate indexes, strict UTF-8 and complete consumption. No native pointer or
librime allocation escapes into a view.

`IKController` has no UIKit dependency. Field/focus/hide interruption discards
preedit without committing it. Explicit layout selection validates the schema
through core first. Generation checks protect commits from synchronous editor
reentry. A rejected write ends the session; writes are never retried.

The UIKit editor captures one `UITextDocumentProxy` and document identity. Before
writing, it checks the active identity and keyboard/security traits. An event
from a changed binding is consumed while rebinding and is never replayed into
the new field. The extension never reads surrounding or selected text. A proxy
write returns no acknowledgement, so successful transport cannot be inferred
from a method returning. Deletion delegates to the system's `deleteBackward`;
newline handling belongs to the host.

Synchronous callbacks during an owned write are guarded. Other text/selection
callbacks conservatively discard local preedit. Delayed callbacks may therefore
cancel newly started composition; real editor timing remains a manual gate.
Password/security and ASCII/URL/email/numeric/phone field traits bypass Rime.
iOS normally replaces custom keyboards for secure and some phone fields, and
apps can reject custom keyboards. There is no Android-style universal
no-personalized-learning flag exposed by this adapter. See Apple's
[keyboard restrictions](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html).

## Build-time dictionary preparation

`prepare_ios_profile.py` uses the host's pinned real core to deploy only the
fixed bootstrap assets into a fresh build workspace, without entering any keys.
It packages the four original assets and seven compiled schema/dictionary
artifacts with an exact SHA-256 manifest. Source timestamps are fixed for this
compiler workspace: repeated builds with identical assets produce the same
manifest and learning-workspace identity. No user learning enters the bundle.

The extension verifies the manifest/version, exact manifest file list, file size and
hashes before opening the runtime with `prepare=0`. It creates only its own
versioned Application Support user directory, excludes it from backup, and
reads shared assets from the signed extension bundle. No deployment, source
copy or diagnostic typing occurs during extension startup or key handling.
New data versions retain old directories; learning migration/export is not yet
implemented. Startup hashing/runtime initialization currently occur on the main
thread and require device latency/memory measurements.

The native builder reuses the six archive pins in
`android/native/sources.json`, but independently builds iOS static libraries:
librime 1.18.0, yaml-cpp 0.9.0, LevelDB 1.23, marisa 0.3.1, OpenCC 1.4.2 and
header-only Boost 1.85.0. Logging, optional Snappy/crc32c, external plugins and
Ice are excluded. CMake uses the installed Apple SDK, arm64, an iOS 17.0 floor
and extension-safe compilation. The pinned no-logging header needs an empty
`RIME_DLL` definition, supplied without modifying upstream files. Only the
library targets are built; no cross-built dictionary tool is executed.

Zig 0.17.1 enables a broken process-replacement path on iOS. This pulls
an unsupported `NullFile.fd` branch into `std.Io.Threaded`. `ios_zig_lib.py`
creates a hash-identified workspace-local standard-library overlay changing
the iOS process-replacement declaration and disables unused subprocess support
for this keyboard build. The installed compiler is unchanged;
an unexpected source pattern fails closed. No process-spawning path is used by
the keyboard. The production Zig core still has a single-threaded I/O backend
and retains the workspace lock until native finalization.

## Build and verification

Required local tools are Zig 0.17.1, Xcode with Apple SDKs, CMake, make, a pinned
host librime 1.18.0 and the six verified source archives. The native/unsigned
builders do not download SDKs, accept licenses, provision, install or enable a
keyboard. The separate distribution commands below offer explicit provisioning
and device deployment.

```sh
python3 tools/build_ios_native.py --sdk iphonesimulator \
  --source-cache .zig-cache/android-source-archives
python3 tools/build_ios_native.py --sdk iphoneos \
  --source-cache .zig-cache/android-source-archives

zig build test-ios-host
zig build ios
zig build ios -Dios-platform=iphoneos
zig build test-ios-simulator
```

`zig build ios` builds a Safe static Zig core, prepares the dictionary on the
host and invokes the checked-in Xcode project with signing disabled. Native
archive hashes/platforms and final executable architecture/platform/minimum OS,
system-only dependencies, extension privacy metadata and profile hashes are
verified. The extension force-loads static Rime registration objects. Dependency
notices and build reports are retained. Previous generated products/resources
are archived rather than deleted; unmarked output directories are refused.

Artifacts:

- `zig-out/ios-iphonesimulator/Inkora.app`
- `zig-out/ios-iphoneos/Inkora.app`
- Each output's `build-report.json` records inputs, native archives and all
  product hashes. Current Xcode resources live under
  `zig-out/ios-resources-PLATFORM/Content`; the project finds them after a CLI build.

Build Verified (2026-12-07): Xcode 27.2 / SDK 27.2 builds both complete App and
embedded extension targets. Both cores pass 5/5 Safe cross-build steps. The
local products are approximately 7 MiB each, unsigned, and contain no private
dynamic libraries. They are development bundles, not installable signed device
IPAs or release artifacts. Opening `ios/Inkora.xcodeproj` allows signing setup
after the relevant native/core/resource prerequisites above are built; device
running/keyboard enabling remains an explicit operator action.

## Automated packaging and device deployment

The workflow follows the reference project's `scripts/package_ios.sh` and
`scripts/deploy_ios_device.sh`, adapted to Inkora's two executable bundles.
Both wrappers call `tools/ios_release.py`; equivalent Zig targets are
`ios-package` and `ios-deploy`, with arguments after `--`.

```sh
# Build missing native dependencies from the local verified archive cache,
# build the Safe core and Debug UIKit targets, and create an unsigned device IPA.
./scripts/package_ios.sh

# Repackage only a current, hash-verified device build.
./scripts/package_ios.sh --skip-build

# Read-only device/certificate/profile inspection. Never renews or installs.
./scripts/deploy_ios_device.sh --check

# Sign with existing matching local profiles, without installing.
./scripts/package_ios.sh --sign \
  --cert CERTIFICATE_SHA1 \
  --app-profile /absolute/path/Inkora.mobileprovision \
  --keyboard-profile /absolute/path/InkoraKeyboard.mobileprovision

# With an existing Xcode developer account and a paired, connected device:
# explicitly allow Xcode to obtain/update BOTH targets' profiles, then sign,
# install the App with its keyboard extension, and launch the containing App.
./scripts/deploy_ios_device.sh --device DEVICE_UDID --team TEAM_ID \
  --bundle-id org.example.inkora --allow-provisioning-updates --ipa

# Later deployments can discover the matching local profiles automatically.
./scripts/deploy_ios_device.sh --device DEVICE_UDID \
  --bundle-id org.example.inkora --install-only --no-launch --ipa

# Build/stage only; no device, certificate, signing or installation needed.
./scripts/deploy_ios_device.sh --build-only
zig build test-ios-release
```

`--device` accepts an exact CoreDevice ID, hardware UDID or device name. Without
it, one paired physical device is selected; multiple equally eligible devices
require an explicit selection. Both current and legacy CoreDevice JSON are
supported. A connected device, iOS 17+ and manually enabled Developer Mode are
required for installation. Pairing, Developer Mode, account sign-in, certificate
creation prompts and device trust are handled by the operator.

The default App ID is `dev.inkora.ios`; the extension always uses the App ID plus
`.keyboard`. `--bundle-id` changes both together in fresh staging copies. The
Xcode project exposes the same per-target identifiers for automatic provisioning.
Local profile discovery checks expiration, iOS platform, bundle patterns, team,
target device and certificate membership. Both profiles must allow the same
valid Keychain identity, team and development/ad-hoc signing mode; ambiguous
identities require `--cert`/`--team`. The App ID prefix is kept distinct from the
Team ID. Only application identity, team and `get-task-allow` entitlements are
requested: profile capabilities, App Groups and keychain groups are not copied.
The keyboard is signed first, the App last, with DER entitlements and strict
signature/entitlement verification. See Apple's
[profile model](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)
and [nested signing guidance](https://developer.apple.com/documentation/xcode/using-the-latest-code-signature-format).

`--allow-provisioning-updates` explicitly permits the existing Xcode account to
update both App IDs/profiles with `xcodebuild`; it requires `--team` and a
connected device. It never adds the device to the developer portal automatically.
`--check` and `--build-only` reject this option. Without it, missing or expired
profiles fail with actionable instructions. No unrelated Xcode project or
another App's identity is reused.

Environment equivalents are `INKORA_IOS_DEVICE`, `INKORA_IOS_BUNDLE_ID`,
`INKORA_IOS_TEAM`, `INKORA_IOS_CODESIGN_IDENTITY`, `INKORA_IOS_APP_PROFILE` and
`INKORA_IOS_KEYBOARD_PROFILE`. `--native-prefix` and `--source-cache` override
the existing device-native prefix and local archive cache. There is no automatic
dependency download. These commands produce development/debugging or ad-hoc
device packages; they do not submit to the App Store.

Each run retains a unique directory under `zig-out/ios-dist/` with the staged
`Payload/Inkora.app`, optional `Inkora-iOS-arm64-VERSION-signed|unsigned.ipa`,
logs and `release-report.json`. The report records input/product/IPA hashes,
signing-profile provenance and separate install/launch outcomes. If launch fails
after installation, `installed` stays true and the launch log is retained;
manual profile trust may be required on the device. Profiles contain development
device identifiers: keep these ignored local artifacts private.

An unsigned IPA requires signing before installation. Repeat runs retain earlier
artifacts; no generated or user data is deleted. An exclusive workspace lock
prevents overlapping distribution runs. `--skip-build`/`--install-only` refuse
changed/missing source or product hashes, new source files and unreported App
files. The scripts never enable/select the keyboard or grant Full Access. After
an authorized installation, add/select Inkora manually in iOS keyboard settings.

Test Verified (2026-12-07): **18 distribution-policy tests** cover minimal
entitlements, profile/device/certificate refusal, current/legacy device JSON,
nested signing order, source preservation, IPA structure/executable permissions,
stale build rejection, provisioning boundaries, read-only checks, unsigned
package/build-only isolation and partial install/launch outcomes. Signed
operations in these tests use fixtures, not real developer credentials.
At that date, real signing and installation were Pending. A read-only local check found an
offline paired iPhone and no matching Inkora App/keyboard profiles; the existing
unrelated App profile is not accepted or modified.

Build Verified (2026-12-07): the default packaging command rebuilt the complete
device App/extension and produced a verified unsigned IPA under
`zig-out/ios-dist/20261207-112329-yb7i_yoh/`. The normal desktop build passes
30/30 steps; the core/distribution gate passes 6/6 steps. These results establish
local packaging and policy behavior, not real signing or installed transport.

Test Verified: **81 Foundation/core checkpoints** pass on macOS through the real
C ABI. They cover full/nine-key selection, ambiguity, schema refusal, literal
entry, cancellation, per-client isolation, private interruption, editor rejection
and reentry, wrong-thread/stale handles, copied-frame lifetime, corrupted profile
refusal and previous-file retention. A separate identical-profile rebuild check
passes. `test-ios-simulator` compiles the same fixtures against the actual iOS
static closure, runs a standalone Foundation process on iOS 18.6 in a
workspace-owned device set, and passes all **81 checkpoints**. It then shuts down
the device it booted. No App or keyboard is installed by that diagnostic.

Regression Verified: formatting, the normal desktop build (30/30 steps), and the
combined core/UI/integration/Rime/mobile/Android/iOS host gate (28/28 steps) pass.
The iOS host gate passes in Debug and Safe modes; Android retains its 92 host
checkpoints. Existing desktop mock/real `--native-check` diagnostics also pass
using only their own windows. None of these desktop results accepts iOS UI.

Simulator evidence is retained in `.zig-cache/ios-simulator-check-*/result.json`;
other local build/test logs use `.zig-cache/ios-*`. A standalone process proves
neither extension sandbox behavior nor system-client transport/UI appearance.

## Pending acceptance

### Physical installation verified (2026-12-08)

The user authorized installation on their connected iPhone 17 running iOS 27.2.1.
The complete device App and keyboard were rebuilt from the current source, and
the existing Xcode account obtained matching App/keyboard development profiles.
Both bundles passed nested signing and strict signature/entitlement verification.
The deployment script installed `dev.inkora.ios` with its embedded keyboard and
launched the containing App. A separate device query confirmed version 0.1.0,
build 1, and the running Inkora process. No enabling, selection or Full Access
setting was changed.

Evidence, signed IPA and source/product hashes are retained privately under
`zig-out/ios-dist/20261208-145848-wmfnqc2k/`, including `release-report.json`,
`install-result.json`, `launch-result.json`, `installed-app.json` and
`running-app.json`. The current App profile expires on 2026-12-15 at 06:53:32 UTC
(14:53:32 Asia/Singapore); continued use after expiry requires renewed signing
and installation. This verifies deployment and containing-App launch, not
keyboard runtime or manual typing acceptance.

### Remaining manual checks

Keyboard enabling/selection and manual verification are Pending. Add Inkora in
Settings → General → Keyboard → Keyboards → Add New Keyboard, then select it
with the globe key. Full Access is not required. Additional iPhone/iPad and
installed Simulator coverage remains Pending.
Check real candidate taps and continued typing, QWERTY/nine-key/ASCII/literal
transitions, text/selection callback timing, secure/email/numeric/app changes,
globe tap/hold, dismissal/reappearance, rotation, safe areas, large text and
VoiceOver. Measure cold start, extension memory/termination/recovery and battery
behavior. Additional account/device signing, App Store assets/privacy/release review and
broader compatibility remain Pending. No host or standalone Simulator fixture
is recorded as installed or physical manual acceptance.

## Ergonomics and explicit syllables (2026-12-24)

The native extension adds an explicit Layout menu for height, spacing, full/left/
right/floating widths, plus a floating drag handle bounded to the IME area.
Geometry preferences use the extension's private defaults; no App Group, Full
Access or network permission is required. Expanded candidates show the current
page, keep engine indexes and close after commit or field interruption. Button
callbacks retain a frame identity and refuse selection after the frame changes.
Nine-key syllable choices use the shared static core table and validated refine
action; the unresolved digit suffix survives and choices do not commit.

84 Foundation/core host checkpoints and unsigned arm64 Simulator/device App and
keyboard builds passed. The package script produces a device IPA without
installing. These results do not establish extension UIKit appearance, real proxy
callback timing, rotation, memory limits or device input acceptance. Those remain
Pending for [final acceptance](msime-delivery.md).
