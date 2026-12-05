# Portable development artifact materials

`materials.json` records the observed **arm64 bootstrap development** dependency
set collected on 2026-12-06. It is evidence for release review, not redistribution
approval, a complete corresponding-source offer, or a reproducible-build claim.
Inkora's original MIT license does not relicense the upstream material.

## Retained native dependencies

| Component | Installed package | Upstream declared license |
|---|---|---|
| librime | 1.18.0 | BSD-3-Clause |
| yaml-cpp | 0.9.0 | MIT |
| LevelDB | 1.23_2 (upstream 1.23) | BSD-3-Clause |
| Snappy | 1.3.1 | BSD-3-Clause |
| marisa | 0.3.1 | BSD-2-Clause OR LGPL-2.1-or-later |
| OpenCC | 1.4.2 | Apache-2.0 |
| spdlog | 1.17.0 | MIT |
| fmt | 12.2.1 | MIT |

Each record pins the actual source-library bytes, exact upstream archive URL and
SHA-256, the installed Homebrew formula's SHA-256, and the retained notice bytes.
Every top-level installed license/AUTHORS file was compared byte-for-byte with
the matching verified source archive. The full source archives are optional
sidecars; they are never extracted or executed by the collection/packaging tools.
Unmodified upstream archives do not capture Homebrew patches or build options;
the observed Snappy formula has an embedded patch. Original recipes and archive
acquisition evidence are retained in the local development evidence directory.

The binary load graph is insufficient for a source/notice inventory. The
retained material also includes librime's Darts license, unmodified copyright
and permission prefixes from its UTF8-CPP/X11 headers, OpenCC's vendored Darts
license and RapidJSON header, and RapidJSON 1.1.0's full upstream notice catalog.
That catalog describes JSON-checker and Windows-only components too; OpenCC's
vendored RapidJSON directory contains headers, not the `bin/jsonchecker` suite.
Retention of this broader catalog does not assert that all its components are
compiled into Inkora. Exact source/build reconstruction remains Pending.

## Compiled UI, runtime and data

The pinned nanoui license and upstream notice catalog are retained, together
with the mygo, Unicode, GPUI, gpui-motion, GPUI Kit and Brotli notices. They are
conservative coverage for the imported native UI package, not proof that every
optional UI module survives linking. The upstream catalog also discusses HTTP
on Linux/Windows, Windows Terminal blending, separate CodeGraff apps, example
fonts and test-only Lato data. Those apps, example/test fonts and other-platform
HTTP dependencies are not added to this macOS artifact by material collection.

The bootstrap dictionary's license and AUTHORS are retained. Adapted Squirrel
color data retain their GPL notice, original pinned `squirrel.yaml`, extracted
colors/credits, modification notice and current adapted Zig color-table source.
The retained Zig 0.17.1 MIT notice covers that notice's source, not a completed
inventory of all compiler-emitted runtime code. The manifest lists remaining
source/license reviews explicitly, including build-time Boost provenance,
compiler/runtime notices and Squirrel data compatibility/complete source.

## Offline packaging and explicit acquisition

```sh
python3 tools/release_materials.py check
python3 tools/release_materials.py fetch --output .zig-cache/new-source-cache
zig build portable-bundle -Doptimize=ReleaseSafe --prefix zig-out/safe -- --output .zig-cache/new-portable --source-cache .zig-cache/new-source-cache --verify
```

The parent directories must already exist. `fetch` is an explicit maintenance
operation using only the checked-in archive URLs/checksums; it refuses existing
output paths and retains failure evidence. Packaging performs no network access.
With `--source-cache`, all eight archives must be present and hash-correct; they
are copied to `Sources/` beside the test app. Without it, the app retains pinned
source references and notices but includes no source archives.

The packager requires the exact reviewed dynamic-library set/bytes and pinned
dictionary/theme resources before creating output. Missing/changed notices,
source/build inputs, extra libraries and symlink/traversal paths fail closed.
Notices and the material manifest are copied under
`Contents/Resources/release-materials` before signing. The outer staging manifest
records all retained hashes, optional source sidecars and remaining reviews.

Nothing here installs an input source, accesses personal input-method data,
modifies the installed app, or establishes physical/clean-machine acceptance.
