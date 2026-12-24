# Automatic preferences application

The settings content opens at **740 × 640 logical points** and can be enlarged.
The same compact size is used for offscreen captures and the native diagnostic.
Sidebar spacing and page/card padding fit all eight navigation entries; longer
pages scroll while the theme picker, status and save/reload controls remain
fixed. The 67-point header contains the selected theme's full name and four
clickable color circles. Application/page titles and introductory copy are
omitted from this header. Clean and gradient treatments affect settings
decoration only. Every theme example occupies its own full-width row. Candidate
previews use their measured size plus an inset, calculated before layout and
painting, so the compact window neither crops them nor reserves excess height.

Clicking a header color circle selects an exact solid candidate background and
automatically saves/applies it. Candidate windows, Shift status badges and
miniature previews never use gradients. Text contrast is checked for every
swatch, including light text on the first Blue Sail color. The choice is stored
as `candidate.background_swatch` (`first`, `second`, `third`, `fourth`) in
configuration version 7; version 1–6 files default to `second`. Update the main
application and settings companion together before saving the new field.

The installed settings companion saves and applies edits automatically after a
450 ms quiet interval. Continuous edits are coalesced. The `Save configuration`
control remains available to apply immediately or retry a failed application.
The header's applied checkmark/text is passive, has no background, and clicking
it does not save, restart, or start progress again. The footer save control
remains available for an explicit application request.
View-only navigation, search and candidate appearance previews do not save.
Package downloads and offline phrase/learning maintenance still require their
explicit actions; editing preferences never downloads a package.

The header reports preparation, validation/save, compilation/application, success
or failure. The moving progress bar is indeterminate: no compiler percentage is
invented. Success requires a new installed service PID, its production endpoint,
and a startup acknowledgement matching the exact saved configuration bytes.
Bootstrap fallback and a stale PID/digest cannot produce an applied indication.

Saving, package verification and the normal service restart run in a worker with
an owned document snapshot. The window continues to render and accept edits; a
newer edit waits for the active operation and supersedes its success indication.
The worker never accesses native objects or mutable editor text. Closing/reloading
is held while a worker is active so its state remains alive. Idle settings do not
animate the progress bar.

Configuration changes restart the installed service normally to deploy Rime data
during startup, outside key handling. The signed helper at
`Inkora.app/Contents/Helpers/inkora-restart` follows the existing maintenance lock
and known installation locations. It never registers/selects an input source,
forces termination, or removes learning data. It applies only the standard
Inkora configuration path. The acknowledgement records only a digest, PID and
fallback flag beside that configuration (`ime.json.applied.json`), with private
file permissions. No input or phrase contents are recorded.

Every successful save retains exact prior bytes under
`.inkora-preferences-backups`. External edits are refused rather than overwritten.
Invalid or incomplete text stays in the editor until corrected; failures do not
retry endlessly. If saving succeeded but activation failed, the header remains a
failure and offers an explicit retry through `Save configuration`. Unbundled
development settings can save, but report a missing activation helper instead
of claiming the installed service applied their draft.

All visible vertical scrollers in settings use a 24 logical-pixel thumb and a
14-pixel hit rail. Dragging, rail clicks, accessibility stepping and wheel/
trackpad scrolling share nanoui's bounded offset. Each page retains its own
scroll identity. The custom decoration disables only the preferences retained
scroll shortcut; candidate rendering, clipping and geometry are unchanged.

## Verification

```sh
zig fmt build.zig src tools tests
zig build
zig build test
zig build test-ui
zig build imk-probe
zig build verify-bundle
zig build preferences -- --native-check --config /absolute/private/ime.json
```

An explicit native worker diagnostic writes only a marked fixture using the
unbundled tool. Create a private directory containing `ime.json` and the marker
`INKORA_PREFERENCES_FIXTURE`, then run:

```sh
zig build preferences -- --native-check --check-auto-apply-worker \
  --config /absolute/private/ime.json
```

It exercises debounce, concurrent edits, worker lifetime, responsive frames,
saved configuration, external-edit refusal and activation failure. It never
restarts the installed service. Ordinary `--native-check` and `--snapshot`
remain read-only. These fixtures do not establish physical input acceptance in
external applications; that remains a separate manual check.
