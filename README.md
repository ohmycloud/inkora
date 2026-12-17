# Inkora · 持光

A Chinese input method for macOS, built with Zig, librime, nanoui and
InputMethodKit. Input processing and learning stay on your device.

- Native candidate panel, configurable appearance and Rime color presets.
- Native settings with configuration backups and previews.
- Independent client sessions and protected-input handling.
- Built-in Rime Ice full pinyin/Flypy, fuzzy spelling and optional dictionary downloads.

## Build

Requires Zig **0.17.1**, librime **1.18.0**, `pkg-config` and the macOS SDK.
The current developer bundle targets **Apple Silicon / macOS 27.2.1**.
Obtain the pinned Ice checkout using the [data preparation guide](docs/phase4-data.md#reproducible-preparation),
then run the offline preparation before building the app.

```sh
zig build prepare-ice -- --source .research/rime-ice-927e1cf
zig build
zig build test test-ui
zig build bundle verify-bundle
```

The developer app is written to `zig-out/Inkora.app`. Building does not install
or enable an input source. See the development guide for installation and
dependency setup.

Restart the already installed macOS service with `./scripts/restart_macos.sh`
or `zig build restart-ime`. Add `--dry-run` to the script to preview only.
Restarting does not update the installed bundle or change an input source.
For a manually copied Applications package, use
`./scripts/restart_macos.sh --bundle /Applications/Inkora.app`.

## Status

Active development; Phase 6 performance and release work is in progress.
The six-app input baseline is accepted, and local bootstrap packaging and
release metadata checks pass. Public release review, production signing,
notarization and broader manual compatibility checks remain pending.

Android development started on 2026-12-06. The
keyboard service, QWERTY/nine-key pinyin UI and shared-core JNI boundary are
implemented; host checks pass. The arm64 Android debug APK builds and passes
signature/alignment checks; device acceptance remains pending.
See the [Android development gate](docs/android.md).
Use `./scripts/deploy_android_device.sh --check` to check an authorized phone,
then `./scripts/deploy_android_device.sh` to build/sign/install and open setup.
`--build-only` never invokes adb; keyboard preparation/enabling/selection remain
manual. See the [deployment workflow](docs/android.md#one-command-phone-deployment).

iOS development started on 2026-12-07. The UIKit App and keyboard extension
include full/nine-key pinyin through the shared core. Unsigned device/Simulator
builds and standalone iOS runtime fixtures pass; installed keyboard and physical
device acceptance remain pending. See [iOS development](docs/ios.md).
Use `./scripts/package_ios.sh` to build a device IPA and
`./scripts/deploy_ios_device.sh --check` to inspect signing/device prerequisites.
The deployment script automates signing/install/launch when invoked for deployment;
keyboard enabling remains manual. See the [workflow](docs/ios.md#automated-packaging-and-device-deployment).

Ice requires explicit local preparation before bundling. The requested developer
bundle now includes its pinned data and notices; public redistribution review
continues. Settings can download and verify optional vocabulary without installing
another input source. See [spelling and dictionaries](docs/dictionaries.md).

## Documentation

- [Development and installation](docs/development.md)
- [Architecture](docs/architecture.md)
- [Android keyboard development](docs/android.md)
- [iOS keyboard development](docs/ios.md)
- [Rime Ice setup](docs/phase4-data.md)
- [Roadmap and verification status](docs/roadmap.md)
- [Portable test bundles](docs/portable-bundle.md) · [Release preflight](docs/release-preflight.md)

Original code: [MIT](LICENSE). Dependencies and data retain their own licenses;
see [third-party notices](THIRD_PARTY_NOTICES.md).
