"""Package the locally compiled official-SDK probe. Never sign, run or install it."""
import hashlib
import json
import plistlib
from pathlib import Path
import subprocess
import sys
import zipfile

EXPECTED_SDK_REVISION = "e632f79513909cfd4e250f050fbccf0bf6392ea1"


def main():
    app = Path(sys.argv[1]).resolve(strict=True)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert app.name == "NoraGlassNative.app"
    assert info["CFBundleIdentifier"] == "com.example.noraglassnative"
    assert (info["CFBundleShortVersionString"], info["CFBundleVersion"]) == ("0.2.0", "2")
    assert info["MWDAT"]["MetaAppID"] == "0" and not info["MWDAT"].get("ClientToken")
    assert info["MWDAT"]["Analytics"]["OptOut"] is True
    assert not (app / "embedded.mobileprovision").exists()
    assert not (app / "_CodeSignature").exists()
    assert "NSMicrophoneUsageDescription" not in info and "NSCameraUsageDescription" not in info
    resolution = Path("NoraGlassNative.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
    pins = json.loads(resolution.read_text())["pins"]
    sdk = [pin for pin in pins if pin["identity"] == "meta-wearables-dat-ios"]
    assert len(sdk) == 1 and sdk[0]["state"]["version"] == "1.2.0"
    assert sdk[0]["state"]["revision"] == EXPECTED_SDK_REVISION
    tracked = subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0")
    assert not any(Path(p).name.lower() in {"local.xcconfig", "secrets.xcconfig"} for p in tracked if p)
    out = Path("dist")
    out.mkdir(exist_ok=True)
    ipa = out / "NoraGlassNative-0.2.0-build2-unsigned.ipa"
    with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as archive:
        for file in sorted(app.rglob("*")):
            assert not file.is_symlink()
            if file.is_file():
                archive.write(file, "Payload/" + app.name + "/" + file.relative_to(app).as_posix())
    with zipfile.ZipFile(ipa) as archive:
        assert archive.testzip() is None
    manifest = dict(
        app="NoraGlass Native", version="0.2.0", build="2",
        source_revision=subprocess.check_output(["git", "rev-parse", "HEAD"]).decode().strip(),
        sdk_version="1.2.0", sdk_revision=EXPECTED_SDK_REVISION,
        developer_mode_only=True, analytics_opt_out=True,
        ipa_sha256=hashlib.sha256(ipa.read_bytes()).hexdigest(),
        signed_by_this_workflow=False, installed=False, device_compatibility_verified=False,
        registration_verified=False, session_verified=False,
        microphone_capture=False, camera_access=False, experimental_inputs=False,
    )
    (out / "build-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (out / "sdk-resolution.json").write_text(json.dumps(sdk[0], indent=2) + "\n")
    print(json.dumps(manifest))


if __name__ == "__main__":
    main()
