"""Package a token-free compile checkpoint; never sign or install it."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import zipfile

TOKEN_FIELDS = ("ReGlassMetaHwToken", "ReGlassMetaArToken", "ReGlassMetaFrlToken")


def validate_app(app: Path, minimal: bool) -> dict:
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if any(info.get(field, "") != "" for field in TOKEN_FIELDS):
        raise ValueError("Build contains Meta configuration; refusing public artifact")
    if any(app.rglob("bloks-functions.txt")):
        raise ValueError("Build contains private sign-in data; refusing public artifact")
    if any(app.rglob("nora-meta-config*.json")) or any(app.rglob("configuration.sealed")):
        raise ValueError("Build contains private runtime data; refusing public artifact")
    if minimal and (app / "PlugIns").exists():
        raise ValueError("Minimal build unexpectedly embeds extensions")
    if info.get("MinimumOSVersion") is None:
        raise ValueError("Build is missing deployment metadata")
    return info


def package(app: Path, output: Path, minimal: bool) -> Path:
    info = validate_app(app, minimal)
    output.mkdir(parents=True, exist_ok=True)
    ipa = output / "NoraGlass-unsigned.ipa"
    with zipfile.ZipFile(ipa, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(app.rglob("*")):
            if path.is_file():
                archive.write(path, Path("Payload") / app.name / path.relative_to(app))
    digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
    (output / (ipa.name + ".sha256")).write_text(f"{digest}  {ipa.name}\n", encoding="utf-8")
    source = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    manifest = {
        "source_revision": source,
        "upstream_revision": "d760ae52440d49a259d8f2787841fc11e7e5c8de",
        "profile": "minimal" if minimal else "full",
        "minimum_ios": info["MinimumOSVersion"],
        "sha256": digest,
        "signed": False,
        "meta_configuration_embedded": False,
        "device_verified": False,
    }
    (output / "build-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    for notice in ("LICENSE", "THIRD_PARTY.md", "docs/NORAGLASS-UPSTREAM.txt"):
        shutil.copyfile(notice, output / Path(notice).name)
    return ipa


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--output", type=Path, default=Path("dist"))
    parser.add_argument("--minimal", action="store_true")
    args = parser.parse_args()
    print(package(args.app, args.output, args.minimal).name)
