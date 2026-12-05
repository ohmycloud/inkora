# Wenxin identity

The user selected Wenxin (文心) on 2026-12-04. Its custom four-stroke 文 symbol
expresses Chinese writing. The artwork is original path geometry, independent of
fonts or third-party logo artwork, under the repository's license.

## Files and colors

- `symbol.svg`: ink-green master, `#225347` (RGB 34, 83, 71).
- `symbol-black.svg` / `symbol-white.svg`: transparent single-color variants.
- `app-icon.svg`: the approved rounded cream tile, with `#FBF5E8` to `#ECE2CE`
  shading. A subtle edge/shadow belongs only to the app tile, not the symbol.
- `app-icon-256.png` / `app-icon-1024.png`: raster previews.
- `manifest.json`: SHA-256 hashes of vector masters and shipped icon formats.

Keep proportions, the four-stroke arrangement and transparent clear space intact.
Use the symbol at 18 logical points or larger for system menus; its 16-pixel
exploration rendering is a small-size inspection, not a recommendation to reduce
the system menu canvas. Keep at least 24 source units of clear space around an
uncontained symbol. Do not add fine text, a keyboard outline or a colored tile
to the menu glyph. Avoid recoloring the symbol with the candidate-window palette.

## macOS integration

Both the IME and settings companion declare `Inkora.icns` through
`CFBundleIconFile`. The ICNS includes 16/32/64/128/256/512/1024-pixel images.
Input-mode menu/alternate/palette keys use the transparent vector
`InkoraTemplate.pdf`, on an 18-point canvas. The parent input method uses
`InkoraSourceTemplate.tiff` with 18/36-pixel representations at 18 logical points.
Separate filenames avoid basename caching between PDF and TIFF in AppKit.
The `Template` suffix is natively recognized by `NSBundle.imageForResource:`;
native checks verify this metadata, not just the filename.

Regenerate the committed platform assets with:

```sh
python3 tools/generate_icons.py
```

This maintainer command needs librsvg, Xcode clang and macOS iconutil. Normal Zig
builds copy the committed files and require no new generation dependency.
`tools/icon_tiff.m` preserves each bitmap representation's logical size through
AppKit; the development host's tiffutil concatenation reset the 2x DPI metadata.
The native resource check catches this mismatch.

Native AppKit decoding, automatic template recognition and bitmap/vector sizes
are checked separately from physical menu appearance. Offscreen black/white and
colored previews were visually inspected. Physical menu rendering across all
display configurations remains a manual acceptance case.

## Installed menu cache

On this host, fresh TIS queries returned the correct name/icon URLs while the
long-running TextInputMenuAgent still displayed the original source ID and generic
icon. Reopening the dropdown and restarting Inkora alone were insufficient.
During the user-requested repair, the exact current-user TextInputMenuAgent was
restarted with SIGTERM and automatically relaunched by launchd. Source state and
configuration were preserved. The user then confirmed the visible `Inkora` name
and 文 icon on 2026-12-04.

Treat native resource decoding, TIS metadata and the live menu as separate checks.
Do not claim a visible menu update from a successful TIS query. A menu-agent restart
belongs to explicitly authorized installation/repair, never startup or key handling.
It is unnecessary for ordinary candidate palette changes. Do not clear system
preferences or caches, remove/re-add sources or restart unrelated UI processes to
perform this refresh. Broader display/theme acceptance remains separate.
