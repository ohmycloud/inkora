#!/usr/bin/env python3
"""Run the real core/JNI boundary on this host without an Android SDK or device."""
import argparse
import os
from pathlib import Path
import platform
import subprocess
import tempfile
from android_profile import stage


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core-library", required=True, type=Path)
    parser.add_argument("--java-home", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    java_home = args.java_home or Path(os.environ.get("JAVA_HOME", ""))
    if not (java_home / "bin/javac").is_file():
        parser.error("provide --java-home for a host-architecture JDK; nothing is downloaded")
    if not (java_home / "include/jni.h").is_file() or not (java_home / "include/darwin/jni_md.h").is_file():
        parser.error("host JNI diagnostic needs a full JDK with JNI headers; a trimmed SDK JDK can still package Android")
    if platform.system() != "Darwin":
        parser.error("this bounded host diagnostic currently supports macOS")
    # A fresh directory belongs to this invocation. Failure evidence is retained.
    work = Path(tempfile.mkdtemp(prefix="android-host-", dir=root / ".zig-cache"))
    core = args.core_library.resolve(strict=True)
    shim = work / "libinkora_android_jni.dylib"
    subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-dynamiclib",
        "-I" + str(root / "include"), "-I" + str(java_home / "include"),
        "-I" + str(java_home / "include/darwin"),
        str(root / "src/platform/android/jni.c"), str(core),
        "-Wl,-rpath," + str(core.parent), "-o", str(shim)], check=True)
    classes = work / "classes"
    classes.mkdir()
    names = ["Frame", "KeyboardController", "NativeEngine", "EditorPolicy", "SelectionTracker", "BootstrapProfile", "KeyboardGeometry"]
    sources = [root / ("android/src/dev/inkora/android/" + name + ".java") for name in names]
    sources.append(root / "tests/android/HostChecks.java")
    subprocess.run([str(java_home / "bin/javac"), "-encoding", "UTF-8", "-Xlint:-options", "-source", "8",
        "-target", "8", "-d", str(classes), *map(str, sources)], check=True)
    user = work / "rime"
    user.mkdir()
    shared = work / "shared"
    stage(shared)
    subprocess.run([str(java_home / "bin/java"), "-Xcheck:jni", "-cp", str(classes),
        "dev.inkora.android.HostChecks", str(shim), str(shared),
        str(user)], check=True)


if __name__ == "__main__":
    main()
