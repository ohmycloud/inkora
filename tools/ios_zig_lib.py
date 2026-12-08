"""Create a workspace-local overlay for Zig 0.17.1's iOS process capabilities.

The shipped replacement path pulls unsupported /dev/null fields into Threaded
I/O. Also disable unused subprocess support for this keyboard build. Never edit
the installed compiler.
"""
import hashlib
from pathlib import Path
import re
import subprocess


def overlay(root):
    env = subprocess.check_output(["zig", "env"], text=True)
    match = re.search(r'\.lib_dir = "([^"]+)"', env)
    if not match or '.version = "0.17.1"' not in env:
        raise ValueError("The iOS overlay requires the pinned Zig 0.17.1")
    original = Path(match.group(1))
    source = (original / "std/process.zig").read_text()
    replacements = {
        "    .windows, .haiku, .wasi, .tvos, .watchos => false,": "    .windows, .haiku, .wasi, .tvos, .watchos, .ios => false,",
        "    .wasi, .tvos, .watchos => false,": "    .wasi, .tvos, .watchos, .ios => false,",
    }
    for before, after in replacements.items():
        if source.count(before) != 1:
            raise ValueError("Unexpected Zig process capability source; overlay refused")
        source = source.replace(before, after)
    digest = hashlib.sha256((str(original) + source).encode()).hexdigest()
    output = root / ".zig-cache" / ("ios-zig-lib-" + digest)
    if not output.exists():
        (output / "std").mkdir(parents=True)
        for path in original.iterdir():
            if path.name != "std": (output / path.name).symlink_to(path, target_is_directory=path.is_dir())
        for path in (original / "std").iterdir():
            if path.name != "process.zig": (output / "std" / path.name).symlink_to(path, target_is_directory=path.is_dir())
        (output / "std/process.zig").write_text(source)
    if (output / "std/process.zig").read_text() != source:
        raise ValueError("Existing local iOS overlay differs; preserved for inspection")
    return output
