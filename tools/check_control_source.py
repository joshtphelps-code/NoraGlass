"""Reject changed vendored files and private build inputs. Never read local secrets."""
import hashlib
import json
from pathlib import Path
import subprocess


def main():
    root = Path(__file__).resolve().parents[1]
    pin = json.loads((root / "Vendor/source-pin.json").read_text())
    vendor = root / "Vendor/ReGlassKit"
    actual = {}
    for path in sorted(vendor.rglob("*")):
        assert not path.is_symlink(), "Vendored symlink refused"
        if path.is_file():
            actual[path.relative_to(vendor).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    assert actual == pin["files"], "Vendored library differs from reviewed source"
    assert (root / "LICENSE").is_file() and (root / "THIRD_PARTY_NOTICES.md").is_file()
    names = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
    for name in filter(None, names):
        path = Path(name)
        assert path.name.lower() not in {"local.xcconfig", "secrets.xcconfig", "nora-meta-config.json", "bloks-functions.txt"}
        assert path.suffix.lower() not in {".p12", ".mobileprovision", ".ipa", ".dpapi"}
        assert not any(part.lower() in {"private-meta", "private-config"} for part in path.parts)
    print("Pinned library bytes and public build inputs verified.")


if __name__ == "__main__":
    main()
