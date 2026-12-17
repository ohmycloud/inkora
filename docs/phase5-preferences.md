# Native preferences

The macOS preferences companion uses the pinned nanoui revision
`29bd2f37b347a8cc9f81b0c38b52580d73eeb92c`. It owns editable buffers and a mock
candidate model, and never starts librime. The IME retains the only production
librime runtime and creates independent sessions for its clients.

## Opening the window

```sh
zig build preferences
zig build preferences -- --config /absolute/path/ime.json
zig build preferences -- --page appearance --snapshot .zig-cache/preferences.png
zig build preferences -- --native-check
```

Opening, rendering, closing and both diagnostics do not save configuration.
The default path is `~/Library/Application Support/Inkora/ime.json`. A missing
file opens with bootstrap defaults; invalid existing configuration fails explicitly
without replacing it. `--config` must be absolute. The bundled companion is
`Inkora.app/Contents/Applications/Inkora Settings.app`; the IMK text-input menu
provides **Inkora 设置…** through the public `menu`/`showPreferences:` contract.
The service passes its explicit startup configuration path when opening the
companion. An already-running companion keeps its existing draft/window.

The companion embeds the approved Wenxin `Inkora.icns` and supplies it through
nanoui's `Window.Options.icon`. This explicitly sets the application image for
both bundled and bare developer launches; bundle icon metadata remains present.

## Pages and application

- Overview: effective draft schema, configuration path, save/reload behavior and
  shortcuts into appearance, input defaults and schemas.
- Appearance: system/light/dark themes, horizontal/vertical candidates, optional
  font family, font size, corner radius, padding, opacity and maximum width. The live preview
  uses fixed Chinese, English and Emoji samples, independently of client text.
  A nine-card gallery includes Inkora plus eight fixed Rime palettes: Aqua, Azure,
  Luna, Ink, Apathy, Mojave Dark and Solarized Light/Dark. Selecting a palette
  preserves independent font/layout/spacing settings and updates the sample
  immediately. Inkora continues to follow the selected light/dark/system mode;
  Rime palettes keep their original fixed colors. See [theme sources](rime-themes.md).
- Input: new-session ASCII and Emoji defaults, plus traditional Chinese for Ice.
  Read-only shortcut explanations cover Shift, candidate paging and selection.
- Fuzzy sounds: eight directional/paired sound preferences for bootstrap/Ice
  full pinyin, with draft-only toggles and individual reset actions.
- Schemas: bootstrap, built-in Ice full pinyin and Flypy. A null Ice path selects
  bundled data; optional external data is verified against the pinned manifest.
- Dictionary: the built-in Ice card and three pinned optional downloads, plus
  select/validate a UTF-8 phrase table, back up and replace the chosen
  schema's private phrases, or archive/restore learning by its 16-character ID.
  These reuse the existing offline maintenance implementations.
- Advanced: bootstrap fallback, configuration location and backup behavior.
- About: approved brand artwork, actual plist version/build, source revision/date,
  build mode, project/dependency links and retained local licenses.

The 2026-12-17 extension adds the eighth page, bundled Ice and explicit background
dictionary downloads. See [spelling and packages](dictionaries.md) for ownership,
checksums, startup deployment and the separate installed/manual boundaries.

The 2026-12-06 interface refresh groups these seven implemented pages under
Input, Personalization, Data and System, with an overview above the groups.
The Wenxin mark, green navigation accent, explanatory setting rows and grouped
panels provide a consistent layout. The footer stays visible while each page
keeps its own scroll position. Theme cards show miniature candidates, with one
adaptive Inkora choice and four light/four dark Rime choices. The sample and
thumbnails retain regular candidate text and omit inner selection fills.

Light/dark preview is view-only state: it does not change the draft, system
appearance or configuration. It is separate from the saved candidate appearance
setting, and the settings chrome continues to follow the system. This design
draws on observed AIME settings navigation and previews without copying its
assets, adding unavailable options or adopting automatic writes.

Restore Defaults changes only the draft, including the selected profile. Reload
replaces the draft with validated disk data. Save is explicit. Closing or quitting
with unsaved changes offers Continue Editing or Discard; pending work prevents
closing until its queued action finishes. Maintenance has a separate native
confirmation before changing dictionary data.

Saved configuration applies when the IME next starts. There is no live-apply or
automatic restart action. Existing sessions and the active production process do
not read preferences while handling keys. The service copies the selected font
family into its startup owner; UI settings therefore do not borrow a freed JSON
arena. Fallback to bootstrap retains candidate appearance settings.

## Persistence and ownership

`core/preferences.zig` owns the absolute path, exact previous bytes and parsed
configuration. The UI owns its TextBuffers and borrows the document/model. Save
and reload invalidate document-owned strings; the draft reconstructs strings
from its independent buffers. Config parsing, validation, conflict detection and
publication are independent of AppKit and nanoui.

Version 2 adds `candidate` settings; version 3 adds `candidate.color_scheme`;
version 4 adds `fuzzy`, `dictionaries` and built-in Ice selection without a path.
Readers accept versions 1 through 4, with earlier defaults preserved. Save
upgrades to version 4. Older IME binaries must be updated before using Save;
older readers do not understand the new fields.
Unknown versions, invalid UTF-8/font names, non-finite or out-of-range sizes,
inconsistent profiles and configuration files over 16 KiB are refused.

Save takes a nonblocking advisory `.inkora-preferences.lock`, rejects a changed
disk snapshot, verifies Ice data when selected, and preserves exact previous
bytes under `.inkora-preferences-backups/<id>/previous.json`. Each private backup
directory also has an ownership marker. Files are created as 0600, backup
directories as 0700. Missing-file saves record `previous: absent`. The new file
is synced before atomic rename; the in-memory replacement is allocated and
validated before publication. An identical canonical file creates no backup.
Symlinks and nonregular configuration files are refused.

Advisory locking cannot exclude unrelated editors. A second comparison narrows
the publication race but does not implement compare-and-swap against arbitrary
external writers. This is not a power-loss transaction. Configuration backups
are not deleted automatically. To restore one, stop editing, inspect its marker
and exact `previous.json`, and replace only the intended configuration file with
those bytes before restarting the IME. Do not restore a newer configuration to
an older binary that cannot read its version/fields.

## Dictionary boundaries

The preferences window derives its maintenance workspace as `rime-ice` beside
the configuration file; `--config` fixtures therefore remain confined to their
own directory. Maintenance refuses an unmarked workspace or a live runtime lock.
It does not stop a service automatically. Format validation alone never imports.
Imports preserve exact previous phrase tables. Learning archive/restore moves
the database without reading or printing its text; restore refuses to overwrite
new learning. See [Phase 4 maintenance](phase4-data.md#learning-maintenance) and
[phrase format/recovery](phase4-data.md#private-phrase-import).

UI construction queues actions. Native file pickers, confirmations, disk IO and
maintenance run through `App.soon` after painting. No application session is
used to implement the preview. No raw keys, phrase contents or learning records
are emitted in diagnostics.

## Verification boundaries

Two core persistence tests cover version migration, exact backups, stale writers,
no-op saves, reload, missing files, invalid settings and symlink preservation.
Two preferences UI tests cover navigation, actual segmented/toggle/button clicks,
theme/layout preview, deferred publication, saved values, draft-only defaults,
reload, invalid external edits, phrase validation/import, runtime exclusion and
learning archive/restore, using disposable directories.
The refreshed navigation test also clicks scrolled theme cards through visible
hit testing, checks preview-only appearance against independent saved appearance,
and requires the save footer to remain in the viewport on all eight pages.

The native diagnostic builds all eight pages, verifies their frame dimensions,
clean draft, active application icon and teardown, without saving. Its icon check
compares opacity, the glyph mask and green accent in sRGB while allowing AppKit's
display-profile conversion and shading. This does not establish physical Dock
appearance. Configured IMK probes additionally
check candidate font/layout/theme/geometry settings reaching the production view
and the menu selector, using real Rime full/Flypy/ASCII fixtures. These do not
assert physical interaction with the system text-input menu, native file pickers,
confirmations or VoiceOver. Those cases, multiple displays/Spaces, and installed
Ice cross-application acceptance remain Pending until separately observed.

The horizontal 24-point PingFang fixture exposed fractional text advances
requesting a 637.32-point window while AppKit returned 638 points. The native
geometry comparison repeatedly resized/repainted that window. Candidate desired
sizes now round up to whole logical points before native publication; configured
probes require matching geometry and zero further frames during a bounded
100 ms idle observation. This is a correctness check, not a performance benchmark.

On 2026-12-04 the Debug and ReleaseSafe matrices covered 40 tests each (25 core,
8 UI, 2 bootstrap, 5 Ice), six configured IMK modes, native mock/real candidates,
both seven-page preferences diagnostics and the 60-case Ice plugin gate. The
safe installed update preserves the previous application/configuration under
`backups/20261204-192948-pre-preferences/` in Inkora's support directory. Its
evidence is under `updates/20261204-192948-phase5-preferences/`; the installed
companion's native diagnostic passed with personal configuration byte-identical.
No system input-source registration, enable or selection was performed.

On 2026-12-06 the explicit application-icon fix passed formatting, Debug and
ReleaseSafe builds, unit/UI/bundle gates, bare Debug and bundled ReleaseSafe
native diagnostics, and the installed companion diagnostic. The authorized
update preserved configuration bytes and the running production IME; reopening
the companion showed a clean disk-matching draft. The previous application is
retained under `backups/20261206-091239-pre-settings-dock-icon/`, with evidence in
`updates/20261206-091239-settings-dock-icon/` in Inkora's support directory.
Physical Dock appearance acceptance remains Pending.

The interface refresh passed the Debug/ReleaseSafe unit/UI/bundle gates, both
mock/real native candidate checks, bare/bundled native preferences checks and
the installed build-4 diagnostic. Interactive inspection of the installed
window confirmed theme cards, font/dimension forms, input explanations, retained
page scroll and the fixed save footer. Preview mode changes kept a clean draft;
personal configuration bytes and the production process remained unchanged.
The prior app and evidence are retained under
`backups/20261206-124406-pre-preferences-redesign/` and
`updates/20261206-124406-preferences-redesign/` in Inkora's support directory.
This bounded inspection does not accept the broader manual matrix.
