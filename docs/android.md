# Android keyboard development

The user authorized mobile work on 2026-12-06 in this order: Android, then iOS.
Android is the current mobile implementation. Desktop Phase 6 and its pending
manual/release checks remain open. The user separately started
[iOS development](ios.md) on 2026-12-07 after the Android build gate passed;
Android's device acceptance remains Pending.

## Implemented scope

`android/` contains a native `InputMethodService`, setup activity and touch
keyboard. Its profile includes the existing standalone bootstrap full-pinyin
schema and an Android-only nine-key schema sharing the unchanged Apache-2.0
pinyin-simp dictionary. Ice is excluded.
The declared initial target is arm64, Android 10/API 29 or later, targeting API 36.
These are build settings, not a tested device compatibility claim.

The keyboard has QWERTY, nine-key pinyin, one-shot Shift, a digits/symbols page,
candidates with comments, paging, Chinese/ASCII mode, space/Enter, cancellation, backspace and a
next-keyboard control. Preedit stays in the keyboard; it is not marked text in
the host editor. Selecting a candidate or space delivers the actual Rime commit.
Field/restart/focus/hide interruptions discard preedit without inserting it.
Hardware keyboard composition, swipe input, voice input, emoji browsing, inline
preedit, theme preferences and Ice are outside this initial implementation.

The service captures the current `InputConnection` for each binding, never reads
host surrounding text and never looks up a new connection during a commit.
Generation checks protect the portable controller from editor reentry during
delivery. Expected UTF-16 selection offsets distinguish acknowledgements of
commits from cursor movement, including coalesced callbacks. Unknown offsets,
deletion callbacks or editor-side text transformations conservatively cancel a
local composition. Real editor callback timing still requires device validation.

Password/visible-password/web-password, URI/email, numeric/phone/date and
`IME_FLAG_NO_PERSONALIZED_LEARNING` fields use direct ASCII input with no Rime
session. Rime is not initialized for a direct-only binding. Selected-text
deletion uses empty replacement; other deletion requests remove one Unicode
code point through the public connection API. Editor actions use the advertised
action or a newline. Failed editor operations are never retried automatically.

## Nine-key pinyin (2026-12-07)

The `九宫` / `26键` control switches Chinese layouts through core's validated
schema action. The nine-key grid has a syllable-separator key followed by
2/ABC, 3/DEF, 4/GHI, 5/JKL, 6/MNO, 7/PQRS, 8/TUV and 9/WXYZ. The separator
sends an apostrophe during composition and does nothing when empty. Backspace
and Chinese comma/period are beside the grid; candidate buttons, paging, space
and Enter remain available.
The `123` page emits literal digits/symbols, including 0 and 1, without treating
them as spelling or candidate-selection keys. Entering that page discards local
preedit. `返回` restores the current letter/nine-key layout.

`android/bootstrap/inkora_t9.schema.yaml` maps dictionary spellings to digits
with Rime's [spelling algebra](https://github.com/rime/home/wiki/SpellingAlgebra).
It uses a separate prism, preventing nine-key deployment from replacing the
full-pinyin prism. Digit keys enter spelling before selection; candidate buttons
select through core. Preedit shows the segmented digit sequence, while candidate
comments show original pinyin to distinguish ambiguous readings. This initial
version has no separate pinyin-disambiguation sidebar or predictive next-word UI.

Switching layouts discards preedit without committing it and enters Chinese
mode. Invalid/unavailable destinations preserve composition. An ASCII toggle
shows QWERTY and retains the chosen Chinese layout for the next toggle. The
service retains only the layout choice across editor bindings; sessions and
composition never cross fields. The choice is in memory and resets after service
recreation. Private/direct fields suspend nine-key and bypass Rime entirely.

The Android default/schema overlay is separate from desktop resources.
`tools/android_profile.py` stages the same four assets for APK packaging and
real-engine host checks, so diagnostics exercise the packaged schema bytes.
Setup validates both schemas without typing fixtures. The new asset manifest
requires explicit preparation after upgrading an earlier prototype; previous
version directories and learning files remain intact, with no automatic migration.

Implemented / Test Verified: real Rime resolves `64426` to `你好`, `94664486` to
`中国`, and the ambiguous `64` to both `你`/`ni` and `米`/`mi`. Fixed checks cover
explicit syllable separation, candidate comments and selection, paging, space,
punctuation, deletion, Escape/full cancellation, literal number/symbol entry,
full-pinyin recovery, per-client isolation and private-field interruption.
Build Verified: the arm64 debug APK includes both layouts. Manual verification
is Pending; no phone touch/visual/editor acceptance is inferred from host checks.

## Core boundary and ownership

```text
Android InputMethodService + native Java views
        -> KeyboardController -> JNI byte arrays
        -> include/inkora_mobile.h -> core.App(RimeEngine)
```

The desktop nanoui panel is retained. nanoui's pinned Android NativeActivity
entry is an application window, not an input-method service; this keyboard uses
the public Android IME service/view APIs. Neither Java nor JNI calls librime.

`src/mobile/bridge.zig` owns one stable heap runtime, an embedded synchronous
`std.Io.Threaded.init_single_threaded` backend and per-client Apps. This backend
installs no process signal handlers. Runtime/session handles are monotonic
generation IDs, never addresses. Calls are confined to the opening thread;
an atomic gate also rejects concurrent calls. Rime's private workspace guard
outlives finalization, and runtime close destroys outstanding sessions.

The C ABI copies borrowed absolute UTF-8 paths. It returns an independently
allocated, bounded wire frame with owned UTF-8 preedit/commit/candidate copies.
The caller must release it exactly once with `inkora_mobile_buffer_free`, even
when Java allocation fails. JNI uses byte arrays and standard UTF-8, not JNI
modified UTF-8. Java's strict decoder rejects malformed, oversized or trailing
data. Rime-owned objects are released only inside the existing Rime adapter.
The header documents the versioned little-endian wire layout and action values.

An allocation/transport failure can occur after Rime has consumed a commit.
The caller treats this as a failed binding and discards it; it does not replay
the key or promise exactly-once delivery across an allocation failure.

## Private setup

The launcher offers explicit dictionary preparation, system keyboard settings
and the keyboard picker. It never enables or selects Inkora automatically.
Setup sample fields start empty, disable state saving/autofill and type no
fixtures. The manifest requests no network, storage, microphone or telemetry
permission; backup is disabled.

The packager includes exactly four bootstrap assets and a SHA-256 manifest.
`BootstrapProfile` derives a versioned profile directory under Android's
`getNoBackupFilesDir()`, separating shared assets and writable user data.
Preparation validates hashes, serializes cooperating preparation jobs, syncs
staged files and refuses to replace differing existing bytes. It retains
interrupted staging evidence. It does not clear databases, custom phrases or
historical files. Different asset manifests use different directories; migration
or export of earlier learning is not implemented.

Only the explicit setup worker opens the native runtime with `prepare=1` and
deploys. It writes the readiness marker after schema validation and finalization.
The service uses `prepare=0`; neither startup nor key handling types diagnostics,
and key handling never copies assets or deploys. If another runtime owns Rime,
preparation fails without publishing readiness. Missing/broken setup falls back
to direct input with a fixed settings message. Service runtime initialization
currently occurs on its main thread after readiness; startup latency and memory
must be measured on a device before release.

## Host verification

```sh
zig build mobile-core test-mobile
zig build test-android-host -Djava-home=/absolute/host-jdk
zig build check-android \
  -Djava-home=/absolute/jdk-21 \
  -Dandroid-jar=/absolute/android.jar
```

`test-mobile` runs the wire test and a real-engine C ABI executable: independent
sessions, invalid/stale handles, wrong-thread rejection, retained frames after
runtime close, runtime cleanup and reopen without deployment.
`test-android-host` compiles JNI against the installed JDK and exercises real
Rime through Java, including editor transitions, reentry, commits, privacy bypass,
Unicode deletion, preparation locking/hash failures and preservation of prior
files. It does not run an Android service or an Android `InputConnection`.

On 2026-12-06, debug host checks passed all **62 JNI/editor/setup/wire
checkpoints** in debug and safe modes, plus the real C ABI diagnostic in both.
The normal desktop build, core tests, real integration tests and Rime probe
also passed. All production Android Java files
compiled against the AOSP reference jar
`org.robolectric:android-all:16-robolectric-13921718` (SHA-256
`8b74a0a137330658d2f33f0dc715d42734f74ba8b2d7014fc2e95aa40d3f682d`),
using a locally extracted ARM64 Corretto 21 JDK. This is Java type checking,
not SDK APK building, Robolectric execution, emulator validation or device
transport acceptance. Reference downloads remain outside the source package.

On 2026-12-07, the nine-key expansion passed **92 JNI/editor/setup/wire
checkpoints** and the real C ABI diagnostic in Debug and Safe modes. Formatting,
the normal desktop build (30/30 steps), the combined core/UI/integration/Rime/
mobile/SDK-Java gate (28/28 steps), and the 5/5-step Safe Android cross-build
passed. Android runtime and touch acceptance remain Pending.
The desktop mock and real-Rime `--native-check` candidate regressions also pass;
they send events only to their own diagnostic windows and establish no Android
touch/editor acceptance. Local evidence is retained in `.zig-cache/android-t9-*`.

The reviewed Android framework source is pinned to
[`android-16.0.0_r4`, commit `45034f0663f960d9ee5fb0a101a4732b71f6e2f4`](https://android.googlesource.com/platform/frameworks/base/+/45034f0663f960d9ee5fb0a101a4732b71f6e2f4/).
Reviewed files include InputMethodService, InputConnection, EditorInfo, InputType,
Context, Activity, assets, view/widget and input-method manager APIs. Host JNI
headers and pinned librime public headers/source were read before integration.

## Android native and APK build gate

**Build Verified (2026-12-06):** the user supplied a working SDK in a Makepad
cache. The previously reported missing-toolchain blocker is resolved. The SDK
contains platform `android-33-ext4`, Build Tools 33.0.1, D8/apksigner jars and a
trimmed runnable ARM64 OpenJDK 17.0.2. Although the NDK directory is named
`28.2.13676358`, its installed `source.properties` reports **28.1.13356709 / r28b**;
the native build report retains the actual metadata instead of trusting the name.
No SDK installation, license acceptance or system environment changes were made.

The native builder verifies the six archive hashes in
[`android/native/sources.json`](../android/native/sources.json), extracts into
marked private build directories and builds arm64/API 29 code with the supplied
NDK CMake toolchain. It retains source/dependency notices and a hash report.
Only explicit `--fetch` permits downloading missing source archives; it never
downloads an SDK/NDK. Reuse refuses unmarked or differently configured outputs.

```sh
python3 tools/build_android_native.py \
  --ndk /absolute/android-ndk \
  --source-cache /absolute/pinned-source-archives

zig build mobile-core -Dtarget=aarch64-linux-android.29 -Doptimize=safe \
  -Dandroid-sysroot=/absolute/ndk/toolchains/llvm/prebuilt/HOST/sysroot \
  -Drime-prefix=/absolute/inkora/zig-out/android-rime \
  --prefix zig-out/android-native
```

The built closure is librime 1.18.0 with static yaml-cpp 0.9.0, LevelDB 1.23,
marisa 0.3.1, OpenCC 1.4.2 and header-only Boost 1.85.0, plus the NDK's shared
libc++ runtime. Optional LevelDB Snappy/crc32c and Rime logging/external plugins
are disabled; threading remains enabled for explicit deployment. OpenCC's
bundled header dependencies and all retained notices remain in the native
prefix. No OpenCC dictionary/config data or Ice plugins enter the bootstrap APK.
The pinned no-logging Rime header omits its empty ELF export annotation;
`rime_options.cmake` supplies the same `RIME_DLL=` definition and a flat Android
SONAME without editing upstream files. This is a documented build adaptation,
not a change to librime's public C ABI.

The mobile-only Zig target includes JNI, links to the NDK libc and excludes
macOS nanoui/IMK. It passed **5/5 cross-build steps** in safe mode. Every shared
library has arm64 ELF load alignment of at least 16 KiB, a flat SONAME and no
development RPATH. Only `librime.so`, `libc++_shared.so` and Bionic system
libraries are needed. This verifies compilation/linkage and binary metadata;
actual Bionic execution, filesystem guards and service transport still need a
device. The normal desktop build does not install the mobile library.

The APK packager defaults to SDK Platform 36 and Build Tools 36.0.0; explicit
options also support the supplied earlier SDK. Its API 33 Java/resource compile
succeeded while keeping **minSdk 29 / targetSdk 36** in the APK. No API 36-only
framework calls are used. Target-36 behavior and older-device compatibility
remain runtime test items.

```sh
python3 tools/build_android.py \
  --sdk /absolute/android-sdk --ndk /absolute/android-ndk \
  --java-home /absolute/android-sdk/openjdk \
  --platform android-33-ext4 --build-tools 33.0.1 \
  --native-dir zig-out/android-rime/lib \
  --core-library zig-out/android-native/lib/libinkora_mobile.so \
  --output zig-out/android/Inkora-debug.apk
```

A trimmed SDK JDK can run javac/D8/signing without `ct.sym` or JNI headers.
SDK compilation emits Java 8 bytecode with the host bootstrap and real Android
framework stubs; the separate full-JDK host diagnostic also checks the portable
code on Java 8. Host JNI diagnostics require a full JDK with `include/jni.h` and
Darwin JNI headers, rather than this trimmed SDK JDK.

The packager type-checks Java, compiles AAPT2 resources, runs D8 and bundles only
fixed bootstrap assets. It checks the ELF dependency closure, JNI exports,
source/build reports and hashes before staging. It strips only staged copies,
retaining original debug symbols in both native build prefixes, then checks
exports and dependencies again. It aligns every uncompressed entry to 16 KiB,
which also works with the supplied zipalign version lacking `-P`; the resulting
stored native entry offsets are independently inspected. It signs with a local
debug key and verifies the signature and final alignment. D8/apksigner jar
fallbacks use the explicitly supplied JDK; no global Java settings are changed.

**Build Verified / Test Verified:** `zig-out/android/Inkora-debug.apk` was produced
at about 6.1 MiB with its companion hash/source report
`zig-out/android/Inkora-debug.json`. `apksigner verify` accepted APK Signature
Scheme v3 for its declared minimum SDK. AAPT2 inspection confirmed package
`dev.inkora.android`, arm64 only, minSdk 29, targetSdk 36 and no requested
permissions. Archive inspection confirmed exactly three native libraries,
bootstrap manifest hashes, Boost/NDK/dependency notices and no Ice profile.
This is a local debug artifact, not a released or device-accepted keyboard.
The debug key stays in `.zig-cache`; unstripped symbols stay outside the APK.

The native/APK builders do not invoke adb, install/enable an input source or change settings.
Redistribution review and production signing remain Pending. See the public
[AAPT2](https://developer.android.com/tools/aapt2),
[apksigner](https://developer.android.com/tools/apksigner) and
[zipalign](https://developer.android.com/tools/zipalign) references.

## One-command phone deployment

`scripts/deploy_android_device.sh` calls `tools/android_release.py`. The default
command checks one authorized physical phone, builds missing native dependencies
from the local pinned archive cache, builds the Safe arm64 core, packages and
signs a debug APK, verifies it, installs with `adb install -r`, queries the installed
package and opens Inkora's setup activity. It never enables/selects a keyboard,
prepares a user's dictionary, types fixtures, clears data, uninstalls an App,
forces a downgrade or grants runtime permissions. Signature conflicts are
reported without removing the existing installation or its data.

Connect/unlock the phone and manually authorize USB debugging first. See the
[Android adb guide](https://developer.android.com/tools/adb#Enabling). An existing
authorized wireless adb connection is also usable; this script does not pair,
connect, change debug settings or restart an existing adb server. An adb query
can start the host's adb server if it is not already running.

```sh
# Check existing tools, device authorization, API 29+ and arm64 support only.
./scripts/deploy_android_device.sh --check

# Build, verify, install and open Inkora setup on the only authorized phone.
./scripts/deploy_android_device.sh

# Multiple phones require an exact adb serial.
./scripts/deploy_android_device.sh --device PHONE_SERIAL

# Build/verify only; never invoke adb or install anything.
./scripts/deploy_android_device.sh --build-only

# Reuse the last current, verified APK instead of rebuilding.
./scripts/deploy_android_device.sh --install-only
./scripts/deploy_android_device.sh --install-only --apk /absolute/Inkora-debug.apk --no-launch

# Equivalent Zig targets.
zig build android-deploy -- --check
zig build test-android-release
```

The script discovers an existing SDK from `--sdk`, `INKORA_ANDROID_SDK`,
`ANDROID_HOME`, `ANDROID_SDK_ROOT`, the NDK location in Inkora's existing native
build report, or the standard local SDK directories. No personal absolute path
is embedded in the script. On this development host it finds the user-provided
Makepad SDK via that native report. It selects the newest installed numeric
platform/build-tools version unless explicitly overridden. Prepared SDK JDKs
without d8/apksigner wrappers use the existing jar fallbacks.

```sh
./scripts/deploy_android_device.sh \
  --sdk /absolute/android-sdk --ndk /absolute/android-ndk \
  --java-home /absolute/android-sdk/openjdk \
  --platform android-33-ext4 --build-tools 33.0.1
```

Other configuration is available through `--native-prefix`, `--source-cache`,
`INKORA_ANDROID_NDK`, `INKORA_ANDROID_JAVA_HOME`, `INKORA_ANDROID_PLATFORM`,
`INKORA_ANDROID_BUILD_TOOLS` and `INKORA_ANDROID_DEVICE` (or `ANDROID_SERIAL`).
The workflow uses the existing local debug key. It never downloads SDKs/native
sources, accepts licenses or changes global environment settings. A missing
archive must be supplied to the local cache or fetched separately with the
native builder's explicit `--fetch` option.

Every build/deployment retains its own directory under `zig-out/android-dist/`,
including the APK, adjacent build report, signature/alignment/metadata logs,
install/launch logs when attempted, and `release-report.json`. Device serials
and local artifacts stay in ignored directories. `--install-only` copies a
cached APK/report into fresh staging before verification and refuses changed
APK bytes, changed/new source files, old report formats, a different package,
version, launcher, API or ABI. Rebuild older APKs to generate the complete
version-2 source inventory. Previous products are retained; a workspace lock
prevents overlapping deployment runs.

Installation and launch are recorded separately. If installation succeeds but
launch fails, `installed` remains true; a timed-out or unsuccessful install is
not reported as confirmed. Setup's dictionary preparation, keyboard enabling
and keyboard selection are always manual. These commands produce local debug
packages, not release-signing or input-compatibility acceptance.

Test Verified (2026-12-08): **22 deployment-policy tests** pass, covering tool
discovery, exact physical-device selection, unauthorized/offline/multiple-phone
refusal, API/ABI checks, complete source inventory, stale/tampered APK rejection,
signature/metadata/alignment calls, cached-copy isolation, build/check boundaries,
data-preserving install arguments, install/launch failures and timeout logs.
Device writes in these tests are fixtures, not real phone installations.

Build Verified (2026-12-08): the default `--build-only` invocation discovered the
user-provided SDK and rebuilt a roughly 6.1 MiB APK with its version-2 report.
The Safe arm64 core passed 5/5 steps; real apksigner v3 verification, 16 KiB ZIP
alignment, package/version/API/ABI/launcher checks passed. Evidence is retained
under `zig-out/android-dist/20261208-151804-1loy5zpo/`. A separate `--check`
passed on a connected authorized arm64 / API 37 phone without installing or
launching Inkora. Real installation, startup and manual input remain Pending.
Regression Verified: required Zig formatting, the normal desktop build (30/30
steps), and the combined core/Android/iOS distribution gate (8/8 steps) pass.

## Android device acceptance

Pending, with explicit installation/enablement authorization:

- Install the built debug APK only on an explicitly authorized test device.
- Prepare while another keyboard is selected; verify repeat/failure recovery and
  process/workspace exclusion without changing prior data.
- Manually enable/select Inkora, then test real candidate paging/selection,
  punctuation, space/Enter actions, editing and continued typing.
- Switch `九宫` / `26键`; test `64426`, `94664486`, ambiguous `64`, syllable
  separation, candidate pinyin hints and literal digits via `123`. Confirm layout
  switching never inserts preedit and private fields suspend nine-key. Recreate
  the service to verify its documented in-memory layout reset.
- Test normal/password/email/numeric/no-learning transitions, field restart,
  app switching, cursor/selection movement, hide/show and process recreation.
- Verify selected-text and emoji-adjacent deletion, rejected/stale connections,
  rapid callbacks and no insertion on cancellation or focus loss.
- Check portrait/landscape, navigation/gesture insets, dark mode, large fonts,
  accessibility, 4 KiB/16 KiB devices, cold start, memory and battery behavior.

No item in this device gate is inferred from host fixtures or Java compilation.

## Ergonomics and explicit syllables (2026-12-24)

The current keyboard adds private height/gap choices, full/left/right/floating
widths, a floating drag handle inside the IME area and a bounded tablet width.
The Layout menu selects explicit values. Candidate expansion presents the current
page as a grid, preserving page-relative engine indexes and ordinary paging.
It closes after commit or protected/direct-field interruption.

Nine-key input now accepts explicit canonical syllable choices alongside digits.
For `64426`, choose `ni` then `hao`, then select the word. Core checks that each
choice matches the current unresolved digit prefix before replacing composition;
choosing a syllable never commits. Stale view callbacks do nothing. The public
static syllable accessor shares bootstrap's 415 codes with iOS without changing
wire v1. No host surrounding text is read.

Java compilation, a signed Safe arm64 APK, 97 JNI/editor host checkpoints and the
mobile C ABI gate passed. The host JDK emitted five `-Xcheck:jni` warnings around
object-method calls; the diagnostic continued to its successful result. This is
recorded as an observed host diagnostic warning, not a claim about device JNI.
Touch/editor/rotation and physical-device acceptance remain Pending. See
[final acceptance](msime-delivery.md).
