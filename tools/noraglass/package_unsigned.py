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


def extension_info(app: Path) -> list[tuple[Path, dict]]:
    return [(path, plistlib.loads((path / "Info.plist").read_bytes()))
            for path in sorted((app / "PlugIns").glob("*.appex"))]


def validate_app(app: Path, minimal: bool, lockscreen: bool = False) -> dict:
    if minimal and lockscreen:
        raise ValueError("Choose one build profile")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    extensions = extension_info(app)
    if any(bundle.get(field, "") != "" for bundle in [info, *(item[1] for item in extensions)]
           for field in TOKEN_FIELDS):
        raise ValueError("Build contains Meta configuration; refusing public artifact")
    if any(app.rglob("bloks-functions.txt")):
        raise ValueError("Build contains private sign-in data; refusing public artifact")
    if any(app.rglob("nora-meta-config*.json")) or any(app.rglob("configuration.sealed")):
        raise ValueError("Build contains private runtime data; refusing public artifact")
    if minimal and (app / "PlugIns").exists():
        raise ValueError("Minimal build unexpectedly embeds extensions")
    if info.get("MinimumOSVersion") is None:
        raise ValueError("Build is missing deployment metadata")
    if lockscreen:
        if len(extensions) != 1 or extensions[0][0].name != "NoraGlassWidgets.appex":
            raise ValueError("Lock Screen build must embed exactly the NoraGlass widget")
        path, widget = extensions[0]
        if widget.get("CFBundleIdentifier") != info.get("CFBundleIdentifier", "") + ".norawidgets":
            raise ValueError("Widget identifier must be prefixed by the containing app identifier")
        for key in ("CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"):
            if not info.get(key) or widget.get(key) != info[key]:
                raise ValueError("Widget version and deployment metadata must match the app")
        if widget.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.widgetkit-extension":
            raise ValueError("Lock Screen extension must be a WidgetKit extension")
        if widget.get("CFBundleExecutable") != "NoraGlassWidgets" or not (path / "NoraGlassWidgets").is_file():
            raise ValueError("Lock Screen widget executable is missing")
    return info


def package(app: Path, output: Path, minimal: bool, lockscreen: bool = False) -> Path:
    info = validate_app(app, minimal, lockscreen)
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
        "profile": "lockscreen" if lockscreen else "minimal" if minimal else "full",
        "minimum_ios": info["MinimumOSVersion"],
        "version": info.get("CFBundleShortVersionString"),
        "build": info.get("CFBundleVersion"),
        "extensions": [{"name": path.name, "bundle_id": bundle.get("CFBundleIdentifier"),
                        "version": bundle.get("CFBundleShortVersionString"),
                        "build": bundle.get("CFBundleVersion")}
                       for path, bundle in extension_info(app)],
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
    profiles = parser.add_mutually_exclusive_group()
    profiles.add_argument("--minimal", action="store_true")
    profiles.add_argument("--lockscreen", action="store_true")
    args = parser.parse_args()
    print(package(args.app, args.output, args.minimal, args.lockscreen).name)
