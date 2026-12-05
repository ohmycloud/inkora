#!/usr/bin/env python3
"""Regenerate committed macOS icons from the approved Wenxin vector sources.

Maintainer-only: requires librsvg's rsvg-convert, macOS iconutil and Xcode clang.
Normal Zig builds copy the generated files and do not need these tools.
"""

import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


def run(*args):
    subprocess.run([str(arg) for arg in args], check=True, capture_output=True)


def main():
    repo = Path(__file__).resolve().parent.parent
    source = repo / "resources/branding/wenxin"
    output = repo / "resources/macos/icons"
    output.mkdir(parents=True, exist_ok=True)
    renderer = shutil.which("rsvg-convert")
    if not renderer:
        raise SystemExit("rsvg-convert is required to regenerate icons")

    with tempfile.TemporaryDirectory(prefix="inkora-wenxin-") as temporary:
        work = Path(temporary)
        iconset = work / "Inkora.iconset"
        iconset.mkdir()
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                pixels = size * scale
                suffix = "@2x" if scale == 2 else ""
                target = iconset / f"icon_{size}x{size}{suffix}.png"
                run(renderer, "--width", pixels, "--height", pixels,
                    "--output", target, source / "app-icon.svg")
        run("/usr/bin/iconutil", "--convert", "icns", "--output",
            output / "Inkora.icns", iconset)
        shutil.copyfile(iconset / "icon_512x512@2x.png", source / "app-icon-1024.png")
        shutil.copyfile(iconset / "icon_256x256.png", source / "app-icon-256.png")

        # PDF keeps the small mark vector-based, with an explicit 18-point canvas.
        run(renderer, "--format", "pdf", "--dpi-x", 72, "--dpi-y", 72,
            "--width", 18, "--height", 18, "--output",
            output / "InkoraTemplate.pdf", source / "symbol-black.svg")

        # The legacy parent input-source key specifies TIFF/ICNS. Give it 1x/2x
        # representations at the same logical size, rather than the app tile.
        pngs = []
        for scale in (1, 2):
            pixels = 18 * scale
            png = work / f"menu-{scale}.png"
            run(renderer, "--width", pixels, "--height", pixels,
                "--output", png, source / "symbol-black.svg")
            pngs.append(png)
        # tiffutil resets the 2x representation to 72 dpi on the development
        # host. AppKit retains 18-point size for both 18/36-pixel images.
        exporter = work / "icon-tiff"
        run("/usr/bin/xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa",
            repo / "tools/icon_tiff.m", "-o", exporter)
        run(exporter, *pngs, output / "InkoraSourceTemplate.tiff")

    files = [source / name for name in
             ("symbol.svg", "symbol-black.svg", "symbol-white.svg", "app-icon.svg")]
    files += [output / name for name in
              ("Inkora.icns", "InkoraTemplate.pdf", "InkoraSourceTemplate.tiff")]
    manifest = {str(path.relative_to(repo)): hashlib.sha256(path.read_bytes()).hexdigest()
                for path in files}
    (source / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print("Generated Wenxin app ICNS, 18-point menu PDF and 1x/2x source TIFF.")


if __name__ == "__main__":
    main()
