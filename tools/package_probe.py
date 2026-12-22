"""Package the original Bluetooth audio app. Never sign, run or install it."""
import hashlib
import json
import plistlib
from pathlib import Path
import subprocess
import sys
import zipfile


def main():
    app = Path(sys.argv[1]).resolve(strict=True)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert app.name == "NoraGlassNative.app"
    assert info["CFBundleIdentifier"] == "com.example.noraglassnative"
    assert (info["CFBundleShortVersionString"], info["CFBundleVersion"]) == ("0.2.1", "3")
    assert not (app / "embedded.mobileprovision").exists()
    assert not (app / "_CodeSignature").exists()
    assert info.get("NSMicrophoneUsageDescription")
    assert not any(key in info for key in ("MWDAT", "NSCameraUsageDescription", "NSBluetoothAlwaysUsageDescription", "UIBackgroundModes", "CFBundleURLTypes"))
    assert info.get("LSApplicationQueriesSchemes") == ["shortcuts"]
    assert not any("mwdat" in p.name.lower() or "reglass" in p.name.lower() for p in app.rglob("*"))
    tracked = subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0")
    assert not any(Path(p).name.lower() in {"local.xcconfig", "secrets.xcconfig"} for p in tracked if p)
    assert not any(Path(p).suffix.lower() in {".p12", ".mobileprovision", ".ipa", ".dpapi"} for p in tracked if p)
    out = Path("dist")
    out.mkdir(exist_ok=True)
    ipa = out / "NoraGlassNative-0.2.1-build3-unsigned.ipa"
    with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as archive:
        for file in sorted(app.rglob("*")):
            assert not file.is_symlink()
            if file.is_file():
                archive.write(file, "Payload/" + app.name + "/" + file.relative_to(app).as_posix())
    with zipfile.ZipFile(ipa) as archive:
        assert archive.testzip() is None
    manifest = dict(
        app="NoraGlass Native", version="0.2.1", build="3",
        source_revision=subprocess.check_output(["git", "rev-parse", "HEAD"]).decode().strip(),
        connection="Apple AVAudioSession Bluetooth headset audio",
        third_party_sdk=False, private_pairing=False, background_audio=False,
        ipa_sha256=hashlib.sha256(ipa.read_bytes()).hexdigest(),
        signed_by_this_workflow=False, installed=False, audio_route_device_verified=False,
        microphone_capture_on_explicit_action=True, recording_device_verified=False,
        camera_access=False, physical_button_trigger=False,
    )
    (out / "build-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(json.dumps(manifest))


if __name__ == "__main__":
    main()
