# Read-only release preflight

`release-preflight` inspects an explicit staged application. It never builds or
installs that application, loads its code, signs it, submits it to a service,
performs an online notarization/trust query, or changes system settings.

```sh
zig build release-preflight -- .zig-cache/portable-new/Inkora.app --architecture arm64 --minimum-macos 27.2.1 --output .zig-cache/preflight-new.json
python3 tools/release_preflight.py .zig-cache/portable-new/Inkora.app --require-release --output .zig-cache/preflight-release-new.json
zig build test-release
```

Output files must be new, with an existing parent directory outside the inspected
bundle and input-source installation directories. Existing files and symlinks
are refused without replacement. Reports may also be printed to stdout.

## Metadata and code integrity

The tool uses the existing dependency inventory, installed Mach-O tooling and
`codesign --verify --strict`. It reads every observed image's
`LC_BUILD_VERSION`, or legacy `LC_VERSION_MIN_MACOSX`, and records the minimum OS,
SDK and platform. Versions are compared numerically, including patch releases;
missing, malformed or ambiguous deployment commands fail closed. Universal
images remain unsupported and must be audited as separate thin slices.

Each executable's dependency closure must fit its app's explicit
`LSMinimumSystemVersion`. The outer app must cover every packaged image and
companion. An optional intended oldest OS/architecture is checked against this
effective floor and every image. Specifying an older version does not rewrite
load commands or lower the application's requirements. Static metadata does not
prove older-system API availability or runtime compatibility.

External/unresolved dependencies, host RPATHs, unaccepted Rime plugins, symlinks,
unreferenced Mach-O files, platform/architecture mismatches and invalid code/app
signatures prevent a successful local result. Every dependency signature is
verified individually, alongside both app signatures. Checking only the outer
app is insufficient to establish each nested image's integrity.

## Distribution boundaries

The report separates local metadata/integrity success from release readiness.
It records ad-hoc signatures, Developer ID Application authority, secure
timestamps, common team fingerprints and hardened runtime on executables. A
local `security find-identity -v -p codesigning` probe records only the count of
valid Developer ID Application identities. It does not select an identity,
export a key, request credentials or retain account/certificate names.

Even suitable signature metadata would leave entitlement/runtime review,
complete source/license review, notarization/Gatekeeper, clean-machine/supported
OS testing and physical app/display/Spaces/VoiceOver acceptance Pending. These
manual/service gates are never promoted from metadata or previous fixtures.
This tool does not accept a command-line switch to mark those reviews complete.

The direct Python command returns:

- **0:** local metadata/dependency/signature-integrity checks passed; release
  gates may still be Pending.
- **2:** local compatibility failed, or `--require-release` encountered any
  Failed/Pending release condition. The completed report is retained.
- **1:** invalid/unsupported input, a tool failure, or output refusal.

Zig Build reports its own failed-step exit when the child returns nonzero.

## Observed result — 2026-12-06

The retained bootstrap test artifact and its copy under a path containing spaces
both pass the local checks. All **10 arm64 macOS images** and both app signatures
verify; there are no uninventoried Mach-O images. The effective minimum is
**macOS 27.2.1**: the IME and settings executable both require 27.2.1, fmt requires
27.2, and the other seven libraries require 27.0. Both apps declare 27.2.1.
These are observed artifact requirements, not expanded runtime acceptance.

All ten images are ad-hoc signed. The local keychain probe reports **zero valid
Developer ID Application identities**, so production signing prerequisites are
absent. No signing/notarization was attempted and release readiness is false.

Formatting, Debug build, core tests and **32 release-policy regressions** pass.
Real negative checks reject a 27.2 target, x86_64 target and strict release gate
with exit 2. An isolated artifact copy with one flipped byte in fmt is rejected
and identifies that image's invalid signature; the modified code is never
executed. Existing-output and inside-bundle output checks refuse with exit 1.
The original artifact's entire file tree, installed IME executable and personal
configuration retain their hashes; the production endpoint remains reachable.

Evidence is in `.zig-cache/inkora-release-preflight-20261206/`; durable results
and exact implementation/image hashes are in
[release-preflight-baseline.json](release-preflight-baseline.json). Full
physical/clean-machine and release acceptance remain separately tracked in
[the roadmap](roadmap.md).
