#!/usr/bin/env python3
"""Run Foundation/controller tests through the real core without installing a keyboard."""
import argparse
from pathlib import Path
import subprocess
import tempfile
from prepare_ios_profile import prepare


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core-library", required=True, type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    work = Path(tempfile.mkdtemp(prefix="ios-host-", dir=root / ".zig-cache"))
    core = args.core_library.resolve(strict=True)
    profile = prepare(core, work)
    repeated = work / "repeated-build"
    repeated.mkdir()
    same = prepare(core, repeated)
    if (profile / "profile.json").read_bytes() != (same / "profile.json").read_bytes():
        raise ValueError("Identical profile rebuild changed the learning-workspace identity")
    executable = work / "ios-host-checks"
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-fblocks", "-Wall", "-Wextra", "-Werror",
        "-I", root / "include", "-I", root / "ios/Shared", root / "ios/Shared/IKMobile.m", root / "tests/ios/HostChecks.m",
        core, "-Wl,-rpath," + str(core.parent), "-framework", "Foundation", "-o", executable], check=True)
    subprocess.run([executable, profile, work / "private"], check=True)
    print("PASS: identical profile rebuild retains its learning-workspace identity")


if __name__ == "__main__":
    main()
