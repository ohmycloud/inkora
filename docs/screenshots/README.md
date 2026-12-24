# README screenshots

These PNGs are unedited 2x captures of Inkora's own nanoui views. Regenerate on
macOS with the documented Zig/librime build prerequisites:

Settings captures use the compact 740 × 640 logical-point window (1480 × 1280
pixels). Real candidate panels retain their own content-driven dimensions.

```sh
./scripts/capture_readme_screenshots.sh
```

- `appearance.png`: horizontal candidate preview and appearance controls.
- `fuzzy.png`: spelling correction and directional fuzzy-pinyin preferences.
- `dictionary.png`: built-in dictionaries and explicit optional downloads.
- `candidates-light.png` / `candidates-dark.png`: actual librime bootstrap
  candidates for the public sample `nihao`, using independent diagnostic
  workspaces and Inkora's light/dark palettes.

The settings pages use a fixed demonstration configuration and their normal
fixed candidate preview. No personal configuration, application rules, typed
text or account information is captured. The capture command never saves or
applies preferences, starts an installed service, downloads a dictionary, or
registers/selects an input source. Temporary demo files and engine workspaces
remain in the ignored `.zig-cache` directory for inspection.

## Original light palette captures

The `themes/` subdirectory contains four actual settings views and four real
bootstrap candidate panels for the clean and gradient Blue Sail/Sea Salt Rose
settings treatments. Candidate backgrounds use the second solid swatch. Run
`./scripts/capture_palette_screenshots.sh` from the repository to regenerate them
in isolated workspaces. See [theme details](../rime-themes.md#original-light-designs).
