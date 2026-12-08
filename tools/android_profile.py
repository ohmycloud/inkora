"""Stage the exact Android bootstrap assets for packaging and host diagnostics."""
import hashlib
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent.parent
SOURCES = {
    "default.yaml": ROOT / "android/bootstrap/default.yaml",
    "inkora_pinyin.schema.yaml": ROOT / "resources/schemas/inkora_pinyin.schema.yaml",
    "inkora_t9.schema.yaml": ROOT / "android/bootstrap/inkora_t9.schema.yaml",
    "pinyin_simp.dict.yaml": ROOT / "resources/schemas/pinyin_simp.dict.yaml",
}


def stage(destination):
    """Caller owns a fresh directory; never overwrite existing profile bytes."""
    destination.mkdir()
    lines = []
    for name, source in SOURCES.items():
        output = destination / name
        with output.open("xb") as stream, source.open("rb") as original:
            shutil.copyfileobj(original, stream)
        lines.append(hashlib.sha256(output.read_bytes()).hexdigest() + "  " + name)
    return "\n".join(lines) + "\n"
