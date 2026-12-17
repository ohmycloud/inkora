# Phase 4: isolated Rime Ice data

Phase 3's six-application baseline was accepted on 2026-12-04. Phase 4's
engine/data development gate and Phase 5 preferences are implemented and verified;
Phase 6 performance/release work is current. Ice preparation, offline phrase import, learning maintenance and versioned IME startup
configuration are implemented. Ice has its own Inkora workspace; neither
preparation nor configuration generation changes another input method's data.

## Reproducible preparation

The data revision is `927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6` from
[iDvel/rime-ice](https://github.com/iDvel/rime-ice/tree/927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6).
Download or check out that revision into a directory you own. For example:

```sh
git clone https://github.com/iDvel/rime-ice .research/rime-ice-927e1cf
git -C .research/rime-ice-927e1cf checkout --detach 927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6
zig build prepare-ice -- --source .research/rime-ice-927e1cf
zig build test-ice
zig build rime-probe -- --profile ice
zig build rime-probe -- --profile ice --schema double_pinyin_flypy
```

`prepare-ice` performs no network requests. It copies 42 unchanged upstream
files (49,787,804 bytes) into `.zig-cache/inkora-ice-927e1cf1d3eeb9b-v4`,
checking every SHA-256 against `src/data/ice_manifest.zig`. Existing v3
directories remain accepted without rewriting their provenance.
The selected closure
includes full pinyin, Flypy, their English/radical dictionaries, default presets,
symbols, Emoji/OpenCC data, active Lua scripts, the lunar database, LICENSE and
Credits. The optional `cold_word_drop` logger and `debuger.lua` are not included.
This is a curated closure for these two schemas, not the entire Ice repository.

Inkora adds eight separate files: `default.custom.yaml` selecting these two schemas,
an empty commented `custom_phrase_double.txt`, an `INKORA_DATA` provenance
marker, two schema patches, `opencc/inkora_emoji.json` and two Inkora Lua adapters.
The patches select the compatibility translators and Emoji configuration
described below. The original upstream files stay unchanged; v1/v2 preparations
are preserved. Preparation writes into a
unique staging directory and publishes the result without replacing an existing
directory. A failure preserves its own staging data for inspection. A repeated
run verifies an existing cache instead of overwriting it. `--dest PATH` supports
an alternative new destination; pass it as `--shared-data PATH` to Ice CLI tools.

Ordinary builds do not fetch or prepare Ice. Since the explicit 2026-12-17 request,
the developer app bundle copies the prepared Ice data as well as bootstrap;
public redistribution review remains Pending. See [package ownership](dictionaries.md).
Ice profile startup verifies all source
hashes before creating its private user workspace. A missing, partial or modified
cache fails explicitly, as do extra files, unexpected directories and symlinks.
These hashes identify reviewed bytes; they are not a
license grant or a sandbox for Lua code.

## Runtime and ownership

The host uses librime 1.18.0. Its Homebrew formula pins librime-lua to
`40a921789af817afbd8691a2f2a08b63812f1cc0`; the resource archive SHA-256 is
recorded in `dependencies.lock.json`. The installed plugin links Lua 5.5.1.
The pinned librime and librime-lua sources and installed public headers were
read before implementing this profile. librime's default external-plugin loader
loads the installed plugin; Inkora checks the public C ABI `find_module("lua")`
after initialization. Missing required modules fail before deployment/sessions,
finalize the runtime and release the one-owner guard. The integration test also
requires a real Lua calculation result; a registered module name alone is not
treated as successful schema execution.

The formula revision and the observed local plugin hash are development-host
evidence, not runtime cryptographic enforcement or a portable plugin package.
No C++ plugin ABI is called by Inkora. Required module names are borrowed only
during initialization; paths and returned contexts remain allocator-owned as
documented in the engine. Every client owns a separate Rime session.

```sh
zig build cli -- --profile ice --input nihao
zig build cli -- --profile ice --schema double_pinyin_flypy --input nihc
zig build cli -- --profile ice
```

The interactive Ice CLI accepts `:schema rime_ice`,
`:schema double_pinyin_flypy`, and `:traditional on` / `:traditional off`.
Example Flypy encodings are `nihc` (你好), `vsgo` (中国), and `uijp` (世界).
Schema/option changes go through the platform-independent application core.

### Session-local schema menu

The installed Ice profile's default hotkeys are F4 and Control+grave
(the backtick key). Inkora translates macOS F4's virtual code and private-use text
to librime's F4 symbol. Control+grave is also available when a keyboard assigns
F4 to a system function; Inkora does not change system key bindings.

The candidate panel displays the real Rime schema menu. Select `雾凇拼音` for
full pinyin or `小鹤双拼` for Flypy using its displayed number or candidate
action. Control+Shift+4 toggles traditional output using Ice's existing binding.
These changes apply to the current session; newly attached clients still start
with the schema and options in Inkora's startup configuration. There is no
deployment or restart in the key path.

Escape closes the menu and restores an existing composition. A discard operation
instead clears both that composition and the menu, including when protected
input suppresses a queued selection. In pinned librime 1.18.0,
`clear_composition` only aborts the underlying engine composition; its switcher
has a separate active context. Inkora checks `get_current_schema` through the
public C ABI, clears the underlying composition first, and sends a fixed Escape
control event only when the active context reports `.default`. This cleanup
reads no client characters and cannot select a menu item. The metadata buffer
belongs to the caller and is compared with its NUL within fixed bounds.

Explicit core schema selection validates the requested schema before discarding
the old composition/menu. An invalid schema preserves both. Another client's
composition and options remain independent. This behavior follows reviewed
pinned `service.cc`, `switcher.cc`, `schema.cc`, `engine.cc` and
`rime_api_impl.cc`; it is not an assumption about other librime versions.

Ice CLI user data defaults to `~/Library/Application Support/Inkora/rime-ice`;
bootstrap data remains under `.../Inkora/rime`. Probes use fresh temporary
Inkora workspaces, and tests use their own disposable directories. Startup
deployment finishes before key processing. No install or schema deployment is
performed in the key handling path.

## IME startup configuration

Normal service startup loads `~/Library/Application Support/Inkora/ime.json`.
An absent file keeps the bundled bootstrap profile. Versions 1 through 4 select
`bootstrap` or `ice`, the schema, a shared-data source, and
per-client defaults for traditional characters, Emoji and ASCII mode. Ice
supports `rime_ice` and `double_pinyin_flypy`; bootstrap supports only
`inkora_pinyin` and rejects the unavailable traditional conversion setting.
Configuration is read on restart, not on each key. The native preferences
companion writes version 4 with candidate appearance/palette settings, fuzzy
sounds, optional packages and a previous-file
backup; it does not live-apply changes to the service. See
[preferences persistence](phase5-preferences.md#persistence-and-ownership).

```sh
zig build ime-config -- --profile ice --schema rime_ice --check --output .zig-cache/inkora-ime-reviewed.json
zig build verify-bundle -- --config .zig-cache/inkora-ime-reviewed.json
zig build imk-probe -- --config .zig-cache/inkora-ime-reviewed.json
```

`ime-config` verifies the pinned shared data and emits reviewable JSON. `--check`
deploys and verifies only temporary user data before publishing the output.
`--output` creates a new file exclusively with mode 0600; existing files are
never replaced. Without it, JSON goes to stdout. Options include
`--traditional on|off`, `--emoji on|off`, `--ascii on|off`, and `--strict`. Generating a file
does not install or select an input source. Activation is a separate authorized
maintenance operation, with the prior bundle and configuration preserved.

Parsing rejects unsupported versions, unknown/duplicate fields, symlinks,
non-regular files, files over 16 KiB and inconsistent profile/schema/path
combinations. An invalid personal configuration falls back to bootstrap with an
error-name-only diagnostic. An explicit `--config PATH` instead requires a valid
existing file and reports parsing failures directly. A valid Ice configuration
whose data, module or deployed schema is unavailable falls back by default;
`fallback_to_bootstrap: false` (`--strict`) makes that startup fail instead.
Recovery starts a separate bootstrap workspace after releasing any failed Ice
runtime. It does not migrate, clear or reuse the failed Ice user directory.

The startup owner validates the deployed schema and closes its validation
session before transferring engine ownership. Each newly attached IMK client
then receives its own core session with the configured defaults. One client's
option changes cannot change another client's defaults. Bundle diagnostics
ignore personal configuration unless `--config` is explicit and always use
temporary user data; normal startup never types diagnostic fixtures.

## OpenCC compatibility

OpenCC 1.4.2's group-dictionary JSON schema requires `match_policy`; the pinned
Ice Emoji configuration omits it. Its parser otherwise defaults to
`short_circuit`. The v2 adapter spells out that same policy in a separate file,
preserving dictionary order and upstream bytes. Both schema patches point only
the Emoji filter to this adapter. The installed headers and pinned
[parser](https://github.com/BYVoid/OpenCC/blob/025f371dc76b598d77384fbdab90c937471844d8/src/Config.cpp)
and [schema](https://github.com/BYVoid/OpenCC/blob/025f371dc76b598d77384fbdab90c937471844d8/data/config/opencc_config.schema.json)
were reviewed; the version, revision and archive hash are in
`dependencies.lock.json`. Inkora calls no OpenCC C++ API.

Real full/Flypy integration and configured native-controller checks verify the
actual `👋` candidate for the fixed greeting and its absence when Emoji is off.
The v2 runs emit no former OpenCC schema-validation warning. Private schema
patches can override the shared patches; customizations must retain the adapter
selection to keep this measured compatibility behavior.

## Plugin compatibility gate

Run the complete plugin matrix with one command:

```sh
zig build check-ice -- --output .zig-cache/ice-report.json
zig build check-ice -Doptimize=safe -- --output .zig-cache/ice-report-safe.json
```

An existing output file is refused. `--shared-data PATH` can select another
verified v3 profile; a user-data override is deliberately unavailable. The tool
deploys a fresh marked fixture, closes every session before finalization and
never reads personal configuration or changes an installed input source.
Its 0600 JSON report contains schema/check identifiers, status, error names and
the profile revision/version. It prints no input, candidate or commit contents.
The same diagnostic runs in `test-ice`, keeping the command and test matrix
consistent. Reports distinguish engine fixtures from installed manual checks.

The 60 checks cover both schemas: English and automatic casing, mixed-language
entries, radical lookup, first/last-character selection, BMP/supplementary Unicode,
surrogate/NUL/range rejection, preview boundaries, numbers, money, fixed-date lunar
lookup, invalid dates, UUID-v4 shape, date shape, calculator arithmetic, percentage,
factorial, invalid expressions and five legacy math functions. Dates and UUIDs
use structural checks rather than hard-coded current values. Full pinyin uses
`rq` for dates while Flypy uses `date`, following their pinned configuration.
Every selected candidate must exactly match one single commit; UTF-8 is checked
across every inspected page.

The v2 baseline reproduced 16 functional failures: five unavailable math functions
and three Unicode boundary cases in each schema. One additional failure was an
incorrect date trigger in the first diagnostic, corrected to Flypy's `date`.
The Unicode failures also caused the downstream long-word filter to compare a
missing character count with a number. These are recorded failures, not inferred
from module availability.

The v3 profile preserves the 42 upstream files and adds two original adapters.
`inkora_calc.lua` loads the pinned shared calculator into a private environment
with replacements for missing `sinh`, `cosh`, `tanh`, `atan2` and `log10`; it does
not modify the global math table. The wrapper uses the plugin's reviewed
`rime_api.get_shared_data_dir` and Lua's
[explicit load environment](https://www.lua.org/manual/5.5/manual.html#pdf-loadfile).
The two-argument [math.atan](https://www.lua.org/manual/5.5/manual.html#pdf-math.atan)
preserves quadrant handling. Separate numerical reference checks cover nonzero
values, tiny inputs and saturation as well as unchanged global math bindings.

`inkora_unicode.lua` admits only nonzero Unicode scalar values, including every
generated preview. It refuses surrogates, values above U+10FFFF and NUL, which
cannot pass through librime's NUL-terminated text interface. Valid supplementary
characters remain available. Both pinned schemas use translator index 9 for
Unicode and 11 for the calculator; separate schema patches replace exactly those
entries. Private schema overrides must preserve these adapters to retain the
measured behavior.

The public-C-ABI adapter additionally rejects malformed UTF-8 in preedit,
candidate text/comments and commits before allocating snapshots or passing
text to native APIs. Error paths still release librime memory with its own
free functions. This protects other backend/plugin output as well as the fixed
Ice translators; it does not inspect external applications' text.

## Private phrase import

Private stable tables are separate from the learned user dictionary:
`custom_phrase.txt` belongs to full pinyin and `custom_phrase_double.txt` to Flypy.
Use `inkora-phrases` to validate and explicitly replace one table. It never merges
tables, starts Rime, claims an unmarked directory or edits the hash-verified
shared profile. The default action only validates; without `--user-data`, it
does not open a workspace:

```sh
zig build phrases -- --schema rime_ice --import /absolute/path/phrases.tsv --dry-run
zig build phrases -- --schema rime_ice --import /absolute/path/phrases.tsv --user-data "$HOME/Library/Application Support/Inkora/rime-ice" --dry-run
```

Stop every runtime using that workspace and close external editors before an
explicit import. `--apply` requires `--user-data`, an existing Inkora Ice marker
and the same exclusive lock held by the runtime. It refuses a busy workspace:

```sh
zig build phrases -- --schema rime_ice --import /absolute/path/phrases.tsv --user-data "$HOME/Library/Application Support/Inkora/rime-ice" --apply
```

Use `--schema double_pinyin_flypy` to select the independent Flypy table. Restart
the IME after applying changes; redeployment is unnecessary. The tool does not
stop or restart the installed service. Output contains counts, fixed filenames
and backup IDs/paths, never phrase contents or codes.

The accepted UTF-8 format is `phrase<TAB>code[<TAB>weight]`, one row per line.
Codes contain 1–64 ASCII letters only; this deliberately supports a subset of
Rime's table format. Phrases must be nonempty, at most 4096 UTF-8 bytes and free
of ASCII control characters. An optional or empty weight defaults to zero;
otherwise it must be a decimal integer from 0 through 2147483646, matching the
pinned table loader's integer conversion and increment. Different phrases may
share a code. Duplicate phrase/code pairs, empty or comment-only input, invalid
UTF-8, additional fields and comments after the first data row are refused.
The source and normalized output are limited to 1 MiB and 10,000 entries.
Leading `#` comments, including source metadata, are stripped; a UTF-8 BOM and
CRLF line endings are normalized. Output receives fixed schema metadata and an
explicit integer weight on every row. Symlinks and nonregular files are refused.

Before replacement, the tool creates a unique 0700 directory under
`.inkora-phrase-backups/<16-hex-ID>/`. Its 0600 `INKORA_PHRASE_BACKUP` marker
records the schema and whether a previous table existed. `previous.txt`, also
0600, preserves the exact old bytes when present. A first import into an absent
private table has no `previous.txt`. The new file is staged and synced as
`next.txt`, then atomically renamed into the selected fixed filename. Identical
canonical bytes are a no-op and create no backup. Source files, the other
schema's table, configuration, learned data and sync snapshots stay unchanged.

To recover a previous canonical table, first validate its `previous.txt`, then
use it as the explicit `--import` source with the same schema and workspace.
Applying that import creates another backup of the current table. Old files in
formats outside the accepted subset remain available byte-for-byte for manual
recovery; the tool does not promise automatic import of arbitrary legacy bytes.
No backup is deleted. Interrupted or failed imports retain any staged backup
files for inspection. Files are synced before publication, but the operation is
not a complete power-loss transaction. The advisory lock cannot prevent an
unrelated editor from writing; the final destination recheck catches some such
changes and is not a substitute for keeping those editors closed.

## Learning maintenance

Ice startup adds an `.inkora-workspace` identity marker to a fresh/config-only
directory or a previous deployment identifying itself as Inkora. It refuses a
foreign installation identity or unknown initial contents before creating a
lock or marker. The marker is an ownership guard, not an authentication secret.
Every updated Inkora runtime holds `.inkora-runtime.lock` exclusively from
initialization through finalization, even when it has no active sessions.
The offline maintenance tool uses the same nonblocking advisory lock. A busy
workspace is rejected rather than waiting or moving a live LevelDB database.
All clients using that workspace must exit before maintenance. Older binaries
and unrelated programs do not participate in this new advisory-lock protocol.

The new tool requires an explicit user directory and defaults to status:

```sh
zig build learning -- --user-data "$HOME/Library/Application Support/Inkora/rime-ice" --dry-run
zig build learning -- --user-data "$HOME/Library/Application Support/Inkora/rime-ice" --archive
```

`--archive` clears active learning by atomically renaming only `rime_ice.userdb`
into `.inkora-learning-backups/<ID>/rime_ice.userdb` inside the same workspace.
The tool prints the random 16-character backup ID and its path, never phrases or
codes. It deletes no files and leaves custom phrases, schema patches, options,
compiled dictionaries and historical sync snapshots intact. The next runtime
creates an empty learning database; redeployment is unnecessary. Full pinyin and
Flypy share this learned database, while their custom-phrase files stay separate.

Restore the exact database with `--restore ID`, replacing ID with the reported
value. Restore moves the database out of that archive; the ID is then spent.
It does not merge or overwrite current learning. If Inkora has created a new
database since the clear, archive that one first, retain its new ID, and then
restore the original ID. An interrupted operation leaves its archive directory
and metadata for inspection; this is not a power-loss durability guarantee.
Top-level database, backup and marker symlinks are rejected. Backup IDs accept
only 16 lowercase hexadecimal characters, preventing path traversal.

Historical synchronization snapshots are deliberately retained. A later explicit
Rime sync/import may merge those old entries again; this operation resets the
active local dictionary, not every historical copy. It is not secure erasure.
The measured reset/reopen test does not run sync or import. The maintenance tool
never starts librime, exports dictionary text, changes an input source, accesses
other input methods' data, or touches the installed bootstrap workspace.

## License inventory and distribution boundary

The root Ice LICENSE is GPL-3.0. Its file headers and Credits identify additional
sources with separate notices; treating every data file as simply MIT or GPL
would lose that information. Preparation retains their original headers and
Credits. The root GPL text and librime-lua BSD-3-Clause text are also retained
under `third_party/licenses/` for review.

| Source identified by Ice | Upstream notice / review result |
|---|---|
| Ice schemas and aggregation | Root GPL-3.0; retain per-file notices |
| Chinese lexicon inputs | Credits identify government character/word lists, Huayu Yefeng, essay-simp (LGPL-3.0), THUOCL (MIT), and Tencent word vectors (CC BY 3.0). These are source attributions, not completed per-entry redistribution clearance. |
| English lexicon | `en.dict.yaml` cites first20hours/google-10000-english. Its source LICENSE discusses educational, personal and research use and cautions about commercial use without an LDC license. Release redistribution review remains unresolved. |
| melt_eng and long-word script | Credits identify Apache-2.0 sources |
| Radical lookup | Credits identify GPL-3.0 |
| Unicode / number Lua scripts | Headers/Credits identify MIT / LGPL-3.0 respectively |
| librime-lua | BSD-3-Clause, pinned to the installed formula's source revision |

Primary evidence:

- [Pinned Ice LICENSE](https://github.com/iDvel/rime-ice/blob/927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6/LICENSE)
- [Pinned Ice Credits](https://github.com/iDvel/rime-ice/blob/927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6/others/docs/Credits.md)
- [English source notice](https://github.com/first20hours/google-10000-english/blob/master/LICENSE.md)
- [essay-simp license](https://github.com/rime/rime-essay-simp/blob/master/LICENSE)
- [THUOCL license](https://github.com/thunlp/THUOCL/blob/master/LICENSE)
- [rime-melt license](https://github.com/tumuyan/rime-melt/blob/master/LICENSE)
- [Pinned librime-lua license](https://github.com/hchunhui/librime-lua/blob/40a921789af817afbd8691a2f2a08b63812f1cc0/LICENSE)

Because this audit is incomplete, Ice remains an explicit local development
preparation step and is excluded from the default distributable bundle. The
MIT license for original Inkora code does not relicense any of these inputs.

## Verification and remaining work

Test Verified on 2026-12-04: real deployment, full/Flypy conversions of fixed
Chinese fixtures, exact candidate/commit equality, private phrases for both
schemas, Lua calculation, simplified/traditional conversion, independent session
options, ASCII bypass/recovery, schema switching without clearing another
client's composition, missing-module cleanup, invalid-module rejection, runtime
reopening without deployment, and unchanged shared source hashes afterwards.
The test asserts expected words rather than accepting arbitrary candidates.
Both debug and safe integration runs pass; the final suite includes a separate
rejection test for an unreviewed `rime.lua`. Scripted CLI checks cover private
phrases, full/Flypy switching, traditional toggling, invalid-schema preservation
and reopening without deployment. Five preparation/startup guard checks pass;
invalid data is not published and an existing unrelated fixture stays unchanged.

The learning milestone also passes in debug and safe: a public-C-ABI export of
only the test's fixed-fixture dictionary contains committed entries, matches
after complete runtime finalization/reinitialization, becomes empty after the
archive/reset, and matches its original content after exact restoration.
Custom phrases remain usable without redeployment. Unit tests check concurrent
maintenance refusal, missing/invalid backup IDs, overwrite refusal, configuration
preservation, symlink rejection, and unmarked/foreign-workspace refusal.
A completed process-level CLI fixture separately verifies live-runtime exclusion,
duplicate-start refusal and the full offline archive/restore workflow. Reopening
needs no deployment, both custom-phrase files remain usable, and their files and
the private schema patch retain their original hashes. This check uses a new
private cache workspace, not the installed IME's data.

The configuration milestone passes **21/21 tests in debug and safe** (17 unit,
2 bootstrap, 2 Ice). The combined default engine/IMK/bundle run completes
**37/37 build steps** (cached unit results included). A process-level matrix
passes nine bundle cases: full pinyin, Flypy/traditional, ASCII defaults,
missing-data fallback, strict missing-data rejection, malformed JSON, unknown
fields, duplicate fields and a missing explicit file. Three configured native
IMK runs pass for full pinyin, Flypy and ASCII defaults, including real
marked-text/panel/commit behavior, Emoji defaults and two-client option isolation.
Safe full-pinyin bundle/controller checks also pass (25/25 build steps).
These local fixture carriers do not establish cross-process system-client Ice
acceptance. Six generator argument/profile guards, verified file generation,
0600 permissions, stdout JSON and existing-output preservation also pass.

The subsequent schema-menu regression milestone passes **29/29 debug tests**
(18 unit, 6 UI, 2 bootstrap, 3 Ice) in **40/40 build steps**, and **23/23 safe
unit/engine tests**. The added engine case exercises full/Flypy menus via both
hotkeys with and without composition, full discard, recovery, other-client
retention and explicit valid/invalid schema changes. Three observed failures
before their fixes were F4 not reaching Rime, protected-input cleanup leaving
the menu visible, and explicit schema replacement retaining the old menu.

All six configured native runs pass for full pinyin, Flypy and ASCII defaults
in debug and safe. They verify real menu snapshots and panel geometry,
keyboard/candidate-action schema selection, no menu-label commit, traditional
hotkeys, ASCII-mode access, Escape restoration, protected-input suppression and
deactivation cleanup. Safe bundle/controller checks pass 25/25 build steps.
Mock/real-Rime candidate native regressions and both Ice conversion probes pass.
These are isolated native fixtures, not new physical/external-client acceptance.

The offline phrase-import milestone passes **28/28 unit/engine tests** in debug
and safe (22 unit, 2 bootstrap, 4 Ice), with **10/10 steps** in each combined run.
The default build completes **22/22 steps**. New unit cases cover canonical
ownership, format rejection, exact backups, no-op imports, dry-run behavior,
schema/configuration/learning preservation and symlink rejection. Real Ice tests
load imported full/Flypy phrases, update only the full-pinyin table offline and
reload it after complete finalization without deployment; the learned database,
Flypy table and shared data remain present/unchanged as asserted by each check.
Full/Flypy and bootstrap conversion probes pass again.

A process-level fixture separately passes live-runtime exclusion, unmarked-path
and invalid-argument rejection, dry-run, 0600 publication, identical-content
no-op, exact prior-file backup, invalid-import preservation and backup reimport.
Both schemas commit the imported fixed fixture after reopening without
deployment. A separate command-line check refuses pipe, directory and symlink
sources, refuses a pipe destination before opening it or creating a backup, and
verifies the build target's help. No installed user data is used. These results add no manual Ice
application acceptance and do not require an installed-service update.

## Installed development checkpoint

Under the existing installation authorization, the safe build and reviewed
full-pinyin configuration were activated on 2026-12-04. Shared data is prepared
at `~/Library/Application Support/Inkora/data/rime-ice-927e1cf1d3eeb9b-v2`;
the personal `ime.json` points there with simplified output, Emoji enabled and
ASCII disabled. The production endpoint, retained `rime-ice` workspace lock,
deployed Ice schema and empty startup stderr are verified. Bootstrap user data
is retained unchanged; the new Ice directory has its own ownership marker.

The previous app is preserved at
`~/Library/Application Support/Inkora/backups/20261204-152204-pre-phase4/Inkora.app`.
There was no previous personal configuration. The staged configuration, prior
process metadata, executable hashes and result are retained in
`~/Library/Application Support/Inkora/updates/20261204-152204-phase4-ice-config/`.
Recovery must stop only the matching service, preserve the new app/configuration,
restore the prior app from that backup and restart it; do not delete either Rime
workspace. No enable/select/register API was used during this same-path update.
The subsequent real Cocoa client probe exits successfully after observing
composition, a visible candidate window and an exact commit. The user confirms
the test passed and its window closed automatically on 2026-12-04. The run also
emits one previously observed macOS `IMKCFRunLoopWakeUpReliable` diagnostic.
This is basic installed full-pinyin acceptance. It does not establish Ice's
six-app editing matrix, manual Flypy/traditional behavior or additional display
compatibility. Emoji on/off remains covered by the automated tests; its visual
appearance was not separately confirmed in the user's short reply.

The schema-menu correction was subsequently installed under the same authorization.
Its production endpoint, retained Ice workspace lock and empty startup stderr
are verified. The active configuration is byte-for-byte unchanged. The prior app
and a configuration snapshot are preserved under
`~/Library/Application Support/Inkora/backups/20261204-162549-pre-switcher/`;
new executable hashes and startup evidence are retained in
`~/Library/Application Support/Inkora/updates/20261204-162549-phase4-switcher/`.
The earlier basic Cocoa acceptance and the skipped Zed run keep their bounded
scope; no physical schema-menu acceptance was performed for this correction.

The v3 correction is now installed under the same authorization. Its stable
shared data is at
`~/Library/Application Support/Inkora/data/rime-ice-927e1cf1d3eeb9b-v3`; v2 data
is retained. Only that path changes in personal configuration; full pinyin,
simplified output, Emoji and ASCII defaults remain unchanged. The signed safe
executable, public endpoint and exclusive Ice workspace lock are verified;
startup stderr is empty. Both deployed schema configurations select the new
Unicode and calculator adapters. This startup check types no fixtures.

The prior app and exact configuration are retained under
`~/Library/Application Support/Inkora/backups/20261204-172554-pre-lua-unicode/`.
The staged bundle, previous/next configuration, hashes and startup results are
under `~/Library/Application Support/Inkora/updates/20261204-172554-phase4-lua-unicode/`.
No input source was enabled, selected or registered programmatically.

The final automated milestone passes **36/36 debug tests** (23 unit, 6 UI,
2 bootstrap, 5 Ice) and **30/30 safe unit/engine tests**. Both plugin runs pass
**60/60**; six configured native cases and mock/real candidate checks pass again.
Safe default compilation completes **24/24 steps** and the full-pinyin
controller/bundle run completes **25/25 steps** in each mode. CLI argument and
report guards pass. Source/license findings remain recorded with the unchanged
development-only distribution boundary.

All Phase 4 engine/data features now have implementation and automated evidence,
so Phase 5 development can proceed. Broader installed manual schema/app acceptance
and the release redistribution audit remain Pending. The earlier Cocoa pass
belongs to its v2 build; no v3 external-client manual pass is inferred and the
skipped Zed test remains skipped.
