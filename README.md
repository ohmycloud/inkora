# Inkora · 持光

A Chinese input method for macOS, built with Zig, librime, nanoui and
InputMethodKit. Input processing and learning stay on your device.

- Native candidate panel, configurable appearance and Rime color presets.
- Native settings with configuration backups and previews.
- Independent client sessions and protected-input handling.
- Optional Rime Ice profile with full pinyin, Flypy and private phrases.

## Build

Requires Zig **0.17.1**, librime **1.18.0**, `pkg-config` and the macOS SDK.
The current developer bundle targets **Apple Silicon / macOS 27.2.1**.

```sh
zig build
zig build test test-ui
zig build bundle verify-bundle
```

The developer app is written to `zig-out/Inkora.app`. Building does not install
or enable an input source. See the development guide for installation and
dependency setup.

## Status

Active development; Phase 6 performance and release work is in progress.
The six-app input baseline is accepted, and local bootstrap packaging and
release metadata checks pass. Public release review, production signing,
notarization and broader manual compatibility checks remain pending.

Ice data requires explicit local preparation and is excluded from the default
bundle while redistribution review continues.

## Documentation

- [Development and installation](docs/development.md)
- [Architecture](docs/architecture.md)
- [Rime Ice setup](docs/phase4-data.md)
- [Roadmap and verification status](docs/roadmap.md)
- [Portable test bundles](docs/portable-bundle.md) · [Release preflight](docs/release-preflight.md)

Original code: [MIT](LICENSE). Dependencies and data retain their own licenses;
see [third-party notices](THIRD_PARTY_NOTICES.md).
