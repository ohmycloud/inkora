# Portable bootstrap development bundle

`portable-bundle` stages a separate local test artifact with private dynamic
libraries. It copies and rewrites the developer bundle; it never changes the
installed input source, personal configuration or original dependency files.
This is a bootstrap development artifact, not an approved public release.

```sh
zig build test-release
python3 tools/release_materials.py check
python3 tools/release_materials.py fetch --output .zig-cache/sources-new
zig build portable-bundle -Doptimize=ReleaseSafe --prefix zig-out/safe -- --output .zig-cache/portable-new --source-cache .zig-cache/sources-new --verify
python3 tools/release_audit.py .zig-cache/portable-new/Inkora.app --require-portable --output .zig-cache/portable-new-audit.json
```

The output's parent directory must exist. Every output path is new: existing
files/directories and dangling symlinks are refused unchanged. Source/output
containment and input-source installation directories are refused. Source
resource symlinks, additional shared data, invalid signatures, unresolved loads,
mixed architectures and external-library filename collisions fail closed.
Partial staging or verification failures retain their owned output and logs.

## Third-party material identity

Packaging is offline. It checks the reviewed native dependency set and original
binary hashes against [the materials manifest](../third_party/portable/materials.json),
along with every notice and the pinned dictionary/theme resources. Changed or
missing materials fail before staging output is created. Notices and source
references are retained inside the app before signing; with `--source-cache`,
all eight hash-verified upstream archives are retained in the output's `Sources/`
sidecar directory. Omitting that option retains references only and fetches
nothing. Source archives are never extracted or executed. See
[the collection scope](../third_party/portable/README.md) for compiled UI,
vendored-header, compiler-runtime and GPL palette source details and open reviews.

These identity checks do not approve license compatibility or establish
source-to-binary reproducibility. They intentionally pin the observed arm64
development libraries; replacing/rebuilding a dependency requires renewed
material review instead of silently accepting the same filename/version.

After staging, [release preflight](release-preflight.md) checks each image's
platform/deployment version/signature and both apps' advertised minimum OS.
It can reject an older intended OS or other architecture without modifying or
loading the app. Its strict release gate preserves outstanding manual reviews.

## Dependency and plugin policy

The packager follows static Mach-O load edges from both Inkora executables.
Each external dependency is copied once to `Contents/Frameworks`; load commands
use paths relative to their loader, and inherited host RPATHs are removed.
Both candidate and settings executables share that private dependency directory.
Copied libraries, the nested settings app and the outer app are ad-hoc signed
and individually verified. No installed libraries are rewritten.

Pinned librime's plugin loader scans a directory next to its own image. Observed
Homebrew plugin candidates are not static dependency roots and are excluded
unless an actual load command requires them. The source and destination hashes,
excluded plugin candidates, architecture and remaining release gates are recorded
in `manifest.json`; `inventory.json` contains the resulting static graph.
Only `default.yaml`, `inkora_pinyin.schema.yaml` and the accepted
`pinyin_simp.dict.yaml` may appear in the bootstrap shared-data directory.
Prepared Ice data in the separate `Resources/ice` directory is retained and
recorded in the manifest. Its public redistribution review and portable
Lua/plugin feature matrix remain Pending; inclusion is not runtime acceptance.

## Runtime verification

`--verify` performs three bounded checks in the original location, copies the
artifact to `Relocated With Spaces/Inkora Test.app`, then repeats all three:

1. The actual staged IME executable loads its libraries and prints `--help`.
2. An explicitly identified, unregistered BundleCheck carrier uses the same
   controller executable and the staged libraries/resources. It performs a fixed
   bootstrap conversion in a private guarded Rime workspace, initializes nanoui,
   and verifies ownership of the dedicated diagnostic Mach endpoint. The carrier
   never uses the production endpoint or selects an input source.
3. The actual staged settings executable renders its eight native pages and
   checks clean draft/window teardown against a dedicated bootstrap configuration.
   The configuration is checked byte-for-byte afterward.

Child loader overrides are scrubbed before enabling `DYLD_PRINT_LIBRARIES`.
Only these fixed diagnostic processes are traced. A non-system image outside
the staged artifact/carrier fails verification; a missing Rime image trace also
fails. The six results and observed image paths are in `runtime-checks.json`.
No real client text, global key stream or installed IME session is traced.

## Observed development result — 2026-12-06

The final local artifact has **10 arm64 images: two executables and eight private
libraries**, with zero observed external images, unresolved loads, external
RPATHs or adjacent Rime plugins. The libraries are librime, yaml-cpp, LevelDB,
Snappy, marisa, OpenCC, spdlog and fmt. Both bundle signatures and all library
signatures verify. All six original/relocated runtime checks pass; each observes
only its executable and eight staged non-system libraries. Both conversion
checks report bootstrap, no fallback and owned diagnostic endpoints. Both
settings checks render all seven pages without saving configuration.

The installed executable and personal configuration hashes are unchanged, and
the production endpoint remains reachable. The existing-output refusal is
separately checked. Exact observed binary hashes and bounded results are in
[portable-bundle-baseline.json](portable-bundle-baseline.json); full development
evidence is under `.zig-cache/inkora-portable-bootstrap/`.

This closes local bootstrap dependency staging and relocation testing. Full
third-party license/source inventory and redistribution review, Developer ID
signing, notarization, deployment/architecture coverage and clean-machine tests
remain Pending. Runtime image tracing does not prove every optional plugin,
OpenCC data path or configuration's future `dlopen` behavior. Physical app,
multi-display, Spaces and VoiceOver acceptance remains separately tracked.

The subsequent 2026-12-06 material-retention gate adds **13 component records,
44 retained material files and eight verified source archive sidecars**. The
final artifact is in `.zig-cache/inkora-release-materials-20261206/stage-v2/`.
Formatting, Debug build/core tests and 21 release-policy regressions pass; the
ReleaseSafe artifact repeats all six native/relocation checks and strict static
inventory successfully. All retained hashes match in both app locations; a
corrupt cache is rejected before staging output exists, and existing-output
refusal preserves all staged bytes. Installed state remains unchanged. Exact
results and remaining review boundaries are recorded in
[release-materials-baseline.json](release-materials-baseline.json).
