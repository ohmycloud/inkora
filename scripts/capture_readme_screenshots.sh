#!/usr/bin/env bash
# Render the actual views with public demo data, without touching installed apps.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

zig build
mkdir -p docs/screenshots .zig-cache
capture_root="$(mktemp -d "$repo_root/.zig-cache/readme-screenshots.XXXXXX")"
cat > "$capture_root/ime.json" <<'JSON'
{
  "version": 7,
  "profile": "ice",
  "schema": "rime_ice",
  "candidate": { "color_scheme": "sea_salt_rose", "background_swatch": "second", "layout": "horizontal", "font_size": 22 },
  "defaults": { "offline_glosses": true },
  "fuzzy": {
    "retroflex_to_flat": true,
    "flat_to_retroflex": true,
    "n_to_l": true,
    "l_to_n": true,
    "en_eng": true,
    "an_ang": true
  },
  "typos": { "transposition": true, "neighbor": true }
}
JSON

for page in appearance fuzzy dictionary; do
    zig-out/bin/inkora-preferences \
        --config "$capture_root/ime.json" \
        --page "$page" \
        --snapshot "$repo_root/docs/screenshots/$page.png" \
        > "$capture_root/$page.log" 2>&1
done

for theme in light dark; do
    zig-out/bin/ui-playground --rime --input nihao \
        --layout horizontal --theme "$theme" --font-size 22 \
        --snapshot "$repo_root/docs/screenshots/candidates-$theme.png" \
        > "$capture_root/candidates-$theme.log" 2>&1
done

printf 'Captured five screenshots in docs/screenshots. Diagnostic fixtures: %s\n' "$capture_root"
