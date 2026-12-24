# Candidate color themes

## Original light designs

Two original families offer clean and soft-gradient settings treatments. The
compact header shows the complete theme name and four clickable color circles;
the gallery places each theme on its own row. Candidate windows, miniature
previews and Shift badges always use a solid color selected from those circles.
The cream/green brand icon keeps its colors.

| ID | Settings label | Settings treatment |
|---|---|---|
| `blue_sail` | 蓝帆入港 · 清爽 | Pale blue header and warm accents |
| `sea_salt_rose` | 海盐玫瑰 · 清爽 | Pale blush header and mint accents |
| `blue_sail_gradient` | 蓝帆入港 · 渐变 | Pale blue to warm pink decoration |
| `sea_salt_rose_gradient` | 海盐玫瑰 · 渐变 | Pale blush to mint decoration |

Blue Sail uses `#1572A1`, `#9AD0EC`, `#EFDAD7` and `#E3BEC6`.
Sea Salt Rose uses `#3AA6B9`, `#FFD0D0`, `#FF9EAA` and `#C1ECE4`.
Each background uses one of these exact colors, with the second selected by
default. Candidate text, selected text, labels and comments meet a 4.5:1 contrast
floor for every choice. The first Blue Sail swatch uses light text; the remaining
swatches use dark text. The clean and gradient versions of one family produce
identical candidate pixels when the same swatch is selected.

| Blue Sail | Sea Salt Rose |
|---|---|
| ![Solid blue real candidates](screenshots/themes/blue_sail-candidates.png) | ![Solid rose real candidates](screenshots/themes/sea_salt_rose-candidates.png) |

Actual settings captures: [Blue Sail clean](screenshots/themes/blue_sail.png),
[Sea Salt Rose clean](screenshots/themes/sea_salt_rose.png),
[Blue Sail gradient](screenshots/themes/blue_sail_gradient.png),
[Sea Salt Rose gradient](screenshots/themes/sea_salt_rose_gradient.png).
These are native offscreen renders, not the earlier generated concept boards.
Settings use public mock candidates; the compact panels use real bootstrap
`nihao` candidates from an isolated workspace. Regenerate all eight with
`./scripts/capture_palette_screenshots.sh`; it does not access installed data.

Select a card under **Appearance → Color themes**, then click a header circle.
Both changes use the existing automatic save/apply flow. Configuration version
7 stores the solid choice in `candidate.background_swatch` as `first`, `second`,
`third` or `fourth`; older configurations retain their other preferences and
default to `second`. Existing scheme IDs are preserved. Install the matching
main/settings package together before saving the new field. Building and
capturing previews do not change personal configuration.

Settings gradients are process-lifetime 256×1 BGRA ramps cached by nanoui's image
atlas. Sampling texel centers prevents transparent-atlas edge dimming. No ramp
is available to the candidate renderer. Regular-weight text, accent-only selection,
thin borders, opacity, both layouts and deferred native geometry remain. The
ramps do not schedule animation or access platform/engine state. No dark variants
of these families are included. Existing classic themes remain available below.

## Classic Rime presets

Appearance offers Inkora plus eight adapted presets from the official
[Squirrel configuration](https://github.com/rime/squirrel/blob/5304e300cf5c57eb25b0541440aaf3c9921168b6/data/squirrel.yaml):

| ID | Gallery label | Upstream author |
|---|---|---|
| `aqua` | 碧水 | 佛振 |
| `azure` | 青天 | 佛振 |
| `luna` | 明月 | 佛振 |
| `ink` | 墨池 | 佛振 |
| `apathy` | 冷漠 | LIANG Hai |
| `mojave_dark` | 沙漠夜 | xiehuc |
| `solarized_light` | 晒经·日 | 雪齋 |
| `solarized_dark` | 晒经·月 | 雪齋 |

Click a card for an immediate mock preview. Edits automatically persist
`candidate.color_scheme` and apply through the installed settings helper with
visible progress; see [automatic preferences](preferences.md). Versions 1 and 2
remain readable and default to `inkora`. Theme selection preserves font, font size,
layout, corner radius, spacing and opacity. The Inkora palette follows system or
explicit light/dark appearance; named Rime palettes use fixed colors.

The source subset with names, full author credits and original color values is
retained in `resources/themes/squirrel-presets.json`. The upstream YAML SHA-256 is
`0c563e988cacc8bcc5383a84417a5a6dbf095e73c8e9b394d075c18a3af75fea`.
Dependency metadata pins the revision and hashes of the extracted and adapted
data. The GPL license and modification notice ship in the developer bundle;
original Inkora source licensing does not relicense this upstream data.

`core/candidate_theme.zig` resolves value-owned palettes without allocation or
platform calls. `core/rime_palette_data.zig` contains the adapted color data in
the same stable ID order. Upstream ABGR values are converted to RGBA, preserving
explicit zero-alpha highlights. Six-digit values are opaque. Missing candidate
colors fall back to preedit text; missing highlighted comments use highlighted
text. Missing labels use a 2:1 foreground/background RGB blend, following the
reviewed pinned `SquirrelTheme.swift` loader. Missing borders stay transparent.

Solarized Light declares Display P3. Its source colors were converted using
AppKit `NSColor.usingColorSpace(.sRGB)` and clipped/rounded to 8-bit sRGB during
development, matching nanoui's SDR color input. This conversion is stored in the
data table and never runs during startup or key processing. Other selected
presets declare no color space and use Squirrel's sRGB default. Background alpha
is multiplied by Inkora's user-selected opacity; highlight alpha is preserved.

Preedit, candidate text, comments, labels and highlighted roles are distinct in
both candidate layouts. These adaptations reproduce the palettes within Inkora's
renderer; they retain Inkora's candidate layout, preedit display, font selection,
geometry and interaction behavior. They do not reproduce Squirrel's entire
AppKit renderer or import a user's Rime configuration.

```sh
zig build test
zig build test-ui
zig build ui-playground -- --color-scheme aqua --snapshot .zig-cache/aqua.png
zig build ui-playground -- --color-scheme luna --native-check
zig build ui-playground -- --rime --color-scheme mojave_dark --native-check
```

Core tests check channel order, alpha, highlighted roles, fixed-palette behavior,
legacy loading and invalid IDs. UI tests click every card, save/reload/reset the
selection, preserve independent font/layout settings, and verify all
palettes produce distinct rendered pixels in both candidate layouts. Native
checks retain the existing focus, viewport, geometry and idle-frame guards.
Physical selection of these presets through the installed system menu remains a
separate manual acceptance case.

The 2026-12-04 development gate passed 37 tests in each of Debug and ReleaseSafe
(26 core/unit, 9 UI and 2 bootstrap integration), both combined 44-step gates,
native mock/real candidate checks, configured Ice/Solarized Dark IMK checks and
seven-page preferences diagnostics. All eight candidate images and both settings
gallery images were visually inspected. The signed safe update is installed;
the installed companion diagnostic passes, the production endpoint and current
bootstrap workspace lock are verified, and personal version-2 configuration was
preserved byte-for-byte. Host evidence is in `.zig-cache/inkora-rime-themes/` and
`~/Library/Application Support/Inkora/updates/20261204-200353-phase5-rime-themes/`.
This automated/offscreen evidence does not establish physical installed-theme
acceptance or new Ice plugin-matrix coverage.
