# Spelling preferences and dictionary packages

The macOS settings window has a **Fuzzy sounds and spelling** page and a
dictionary catalog. Changes stay in the draft until Save and apply when Inkora
next starts. Opening settings never downloads a package or changes an input
source. Bootstrap remains the default for an absent configuration.

## Fuzzy spelling

Eight independent switches support zh/ch/sh to z/c/s, the reverse direction,
n to l, l to n, f to h, h to f, en/eng plus in/ing, and an/ang including
ian/iang and uan/uang. Arrows describe the dictionary spelling to accepted input:
n to l lets `lihao` find `你好`. Original spellings remain valid. All switches
default off. These settings apply to bootstrap and Ice full pinyin; Flypy keeps
its pinned key mapping. Existing abbreviation, correction and u/v rules remain.

The pure preferences produce Rime `derive` rules, inserted before the existing
speller algebra. There is no per-key rewriting. Startup writes only marked,
fixed customization files while holding the runtime workspace guard, before
librime initialization/deployment. User-authored custom files are refused rather
than replaced. Changed managed files retain exact previous bytes under
`.inkora-customization-backups`. Disabling all switches restores the base rules.

Pinned Rime compares source timestamps at whole-second precision. When a managed
schema patch changes, Inkora archives only its derived `build/*.schema.yaml`
before publishing the new patch. This makes immediate enable/disable cycles
recompile reliably. It neither deletes caches nor archives a learned database.
The guard remains held through librime finalization.

## Built-in Ice

The developer macOS bundle includes the 42 pinned upstream files at
`927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6`, unchanged, plus the existing isolated
OpenCC/Lua adapters. Select Ice in Settings without choosing an external path.
The bundle source is `Contents/Resources/ice`; startup and bundle verification
validate its manifest. A nonempty custom path remains available as an advanced
override. A null path selects bundled data, with the prepared cache used by bare
developer tools. Learning and private phrases remain in the separate Inkora
workspace, never in bundled resources.

Prepare explicitly before assembling the developer bundle; builds never fetch:

```sh
zig build prepare-ice -- --source .research/rime-ice-927e1cf
zig build bundle verify-bundle
```

Profile v4 changes the provenance marker to describe this requested local bundle
inclusion. All original files and adapters retain the v3 bytes. Existing verified
v3 directories remain accepted and are not rewritten. The new cache is
`.zig-cache/inkora-ice-927e1cf1d3eeb9b-v4`. Upstream LICENSE, Credits and source
notices are retained, alongside Inkora and dependency licenses. This explicitly
requested developer inclusion does not complete public redistribution review.
In particular the per-source dictionary/English data review remains Pending;
do not label this a public release or infer license approval from hashes.

## Optional downloads

The pinned catalog currently offers:

| Package ID | Content | Download size | Source revision |
| --- | --- | ---: | --- |
| `rare_characters` | Ice extended character table | 387,353 bytes | `927e1cf1` |
| `frost_base` | White Frost base vocabulary | 9,937,947 bytes | `28f189bf` |
| `frost_ext` | White Frost extended vocabulary | 7,711,375 bytes | `28f189bf` |
| `wanxiang` | Wanxiang character and base-word tables (primary replacement) | 52,488,522 bytes | `22fe0a7c` |

The White Frost source is `gaboolic/rime-frost`, pinned at
`28f189bfb922fc8d9d6a1ab7d43a6f97d1311fab`. These packages add vocabulary to
the chosen schema, preserving Ice's base vocabulary and its precedence. They
are not a replacement White Frost input schema or a sentence language model.
The catalog records the complete revision, HTTPS URL, exact byte count and
SHA-256 in `src/data/dictionaries.zig`; updates require a reviewed code change.

Click Download and Verify, then enable the downloaded entry and Save. Download
alone does not enable it. An explicit background worker handles network and
package publication. Availability is revalidated between frames, never during
painting. Closing is deferred until that
bounded worker finishes. Only explicit clicks/CLI commands use the network;
there is no subscription timer, background update or input-path networking.

Packages live beside the selected configuration in
`dictionaries/<id>/<sha256>/`, containing the original table, upstream LICENSE
and exact `SOURCE.json`. HTTPS-only redirects, bounded sizes, full hashes,
UTF-8 checks and a nonblocking download lock guard publication. Incomplete
staging directories survive errors. An explicitly retried damaged package is
archived as `.rejected-*`, never deleted; validated versions are reused.
Symlink package directories and nonregular files are refused.

Save and engine startup revalidate enabled packages. A missing or damaged enabled
package can be disabled offline, or explicitly downloaded again to repair it.
Startup copies only selected
tables into marked private files and generates a composite dictionary, retaining
the original `user_dict` identity. Disabling a package switches back to the base
dictionary; downloaded files, learned data and custom phrases are preserved.
Every runtime retains its private lock. No maintenance writes another IME's
workspace, installs a system input source or changes keyboard settings.

```sh
zig build dictionaries -- --list
zig build dictionaries -- --download rare_characters
zig build dictionaries -- --root /absolute/private/store --download frost_base
```

For a repeatable, isolated development gate, explicitly download all four
packages into `.zig-cache/inkora-dictionary-fixtures`, then run:

```sh
zig build test-dictionaries
zig build test-ice
zig build check-ice -- --output /absolute/new/ice-report.json
zig build rime-probe -- --profile ice
zig build rime-probe -- --profile ice --schema double_pinyin_flypy
```

The tests never download. `-Ddictionary-store=/absolute/private/store` selects
an already verified fixture store. Native download-worker testing is a separate,
explicit network action in the configuration-adjacent fixture directory:

```sh
zig build preferences -- --native-check --config /absolute/fixture/ime.json --check-download-worker rare_characters
```

## About

The About page follows the supplied AIME layout reference while retaining
Inkora's approved Wenxin artwork, name and colors. It presents version/build
metadata from the actual settings plist, source revision/date, build mode,
project/Rime/Ice links and licenses. Source date is labeled as source date,
not fabricated as a build timestamp. The bundled license action opens retained
local notices; bare developer launches can open the repository instead.

Automated fixtures and native diagnostics establish only their recorded scope.
Installed physical switching, operator-driven network UI interaction, external
applications and release compatibility still require separate acceptance. The
explicit native worker diagnostic covers only the isolated window/event loop.

## Original offline starter glosses

`inkora-starter-1` is a built-in, independently hashed 50-entry MIT package of
original concise English/Chinese definitions. Its source is
`src/data/gloss.tsv`; it uses no downloaded MSIME dictionary. Settings shows the
version/hash and an opt-in display toggle. Core only replaces owned candidate
comments; text, order, indexes and committed bytes stay unchanged. Unknown words
are unchanged. This package is intentionally small; it is not a general
translation dictionary and has no translated-commit or online lookup action.
See [the delivery ledger](msime-delivery.md) for tests and acceptance boundaries.

## Wanxiang as the default Chinese vocabulary

The requested default on this development host uses the character table and
base vocabulary from `amzxyz/rime-wanxiang`, pinned at
`22fe0a7ce1cd2aba7bccb465149eb7d295b36c13`:

| Material | Bytes | SHA-256 |
| --- | ---: | --- |
| `dicts/jichu.dict.yaml` | 51,871,927 | `44b1c395196dd25c8ae04b6d42ddd5fa96df839c903d5fb1d32d35696d77b25e` |
| `dicts/zi.dict.yaml` | 616,595 | `72d19be950e11a71688b1991534f35ddc9a56fcbf6692baa7524cdf8be478777` |
| `LICENSE` (CC-BY-4.0) | 18,656 | `9e5f1b3c610b9c2da5c313bf81d577a7d1acec686bdb0384edefa6df0f90cd94` |

Both tables, the complete license and immutable provenance are verified together
before publication or activation. This package contains 51,053 character rows
and 1,574,677 base-word rows; counts include alternate pronunciations, not unique
words. It is a vocabulary replacement, not an additional Ice base/extended word
list. Optional vocabulary packages remain independently selectable.

Original source bytes and weights stay in the package. Startup creates a marked
private `inkora_wanxiang` composite importing only the Wanxiang tables and any
explicitly selected supplements. Public Rime spelling algebra normalizes tone
marks before existing full-pinyin/Flypy and fuzzy rules; no key is rewritten.
The radical annotation filter uses the same Wanxiang reverse dictionary.
Current schema IDs, Shift bindings, English/mixed helpers and the original
learning-database identity are retained. Private phrases and learned data are
neither cleared nor copied from another input method. The Wanxiang grammar
model and its Lua/schema feature set are outside this vocabulary-only switch.

In Settings, download **Wanxiang · Default vocabulary**, then select **Set as
default vocabulary**, save and restart. The general page identifies the primary
vocabulary separately from the full/Flypy input scheme. A missing/corrupt table
or companion refuses activation; it can still be disabled offline.

The equivalent explicit maintenance command downloads/verifies, checks a fixed
conversion in a fresh isolated workspace, then saves with exact prior bytes
retained under `.inkora-preferences-backups`:

```sh
zig build update-ime -Doptimize=safe -- --confirm-update
zig build dictionaries -- --use-default wanxiang
./scripts/restart_macos.sh --timeout 180
```

Use `--config /absolute/fixture/ime.json` for a separate review configuration.
The package store must be the adjacent `dictionaries` directory so startup reads
the same verified version. `--use-default standard` restores the schema's own
primary vocabulary while retaining downloaded packages and learning. An absent
configuration still has the accepted bootstrap default; explicit existing
configuration is not silently migrated to Wanxiang.

Configuration v6 adds `dictionaries.wanxiang`; v1–v5 remain readable with this
replacement disabled. Older application bundles must be updated before saving
v6. The new main/settings builds are 6/7. External Wanxiang data is downloaded
only by an explicit action and is not added to the default redistributable bundle.
Rolling back to an older app also requires restoring its compatible saved
configuration; switching vocabulary off alone still saves configuration v6.
Original headers, CC-BY-4.0 attribution and source provenance remain with it;
the existing public-release audit remains separate.
