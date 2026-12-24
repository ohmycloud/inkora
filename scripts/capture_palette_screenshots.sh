#!/usr/bin/env bash
# Capture actual light-only palette views using isolated public demo data.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
zig build
capture_root="$(mktemp -d "$repo_root/.zig-cache/palette-screenshots.XXXXXX")"
destination="$repo_root/docs/screenshots/themes"
mkdir -p "$destination"

for scheme in blue_sail sea_salt_rose blue_sail_gradient sea_salt_rose_gradient; do
    cat > "$capture_root/$scheme.json" <<JSON
{
  "version": 7,
  "candidate": {
    "color_scheme": "$scheme",
    "background_swatch": "second",
    "layout": "horizontal",
    "font_size": 22
  }
}
JSON
    zig-out/bin/inkora-preferences --config "$capture_root/$scheme.json" \
        --page appearance --snapshot "$destination/$scheme.png" \
        > "$capture_root/$scheme-settings.log" 2>&1
    zig-out/bin/ui-playground --rime --input nihao --layout horizontal \
        --color-scheme "$scheme" --background-swatch 2 --font-size 22 \
        --user-data "$capture_root/$scheme-rime" \
        --snapshot "$destination/$scheme-candidates.png" \
        > "$capture_root/$scheme-candidates.log" 2>&1
done
printf 'Captured four settings views and four real candidate panels in %s\n' "$destination"
printf 'Isolated fixtures and logs: %s\n' "$capture_root"
