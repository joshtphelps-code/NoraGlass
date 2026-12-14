"""Verify that the public artifact guard rejects private runtime inputs."""
from pathlib import Path
import plistlib
import tempfile
import unittest

from package_unsigned import TOKEN_FIELDS, validate_app


class ArtifactPrivacyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app = Path(self.temp.name) / "ReGlass.app"
        self.app.mkdir()
        self.info = {"MinimumOSVersion": "27.0", **dict.fromkeys(TOKEN_FIELDS, "")}
        self.write_info()

    def write_info(self):
        (self.app / "Info.plist").write_bytes(plistlib.dumps(self.info))

    def test_token_free_minimal_build_accepted(self):
        self.assertEqual(validate_app(self.app, True)["MinimumOSVersion"], "27.0")

    def test_each_meta_value_rejected_without_echoing(self):
        for field in TOKEN_FIELDS:
            with self.subTest(field=field):
                self.info[field] = "private-placeholder"
                self.write_info()
                with self.assertRaisesRegex(ValueError, "refusing public artifact") as error:
                    validate_app(self.app, False)
                self.assertNotIn("private-placeholder", str(error.exception))
                self.info[field] = ""

    def test_sign_in_resource_rejected(self):
        (self.app / "bloks-functions.txt").write_text("private-placeholder")
        with self.assertRaisesRegex(ValueError, "private sign-in data"):
            validate_app(self.app, False)

    def test_extension_rejected_in_minimal_profile(self):
        (self.app / "PlugIns").mkdir()
        with self.assertRaisesRegex(ValueError, "embeds extensions"):
            validate_app(self.app, True)

    def test_runtime_import_never_bundled(self):
        (self.app / "nora-meta-config.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "private runtime data"):
            validate_app(self.app, True)

    def make_widget(self):
        self.info.update(CFBundleIdentifier="com.example.noraglass",
                         CFBundleShortVersionString="0.1.2", CFBundleVersion="4")
        self.write_info()
        path = self.app / "PlugIns" / "NoraGlassWidgets.appex"
        path.mkdir(parents=True)
        widget = {**{key: self.info[key] for key in ("MinimumOSVersion", "CFBundleShortVersionString", "CFBundleVersion")},
                  "CFBundleIdentifier": self.info["CFBundleIdentifier"] + ".norawidgets",
                  "CFBundleExecutable": "NoraGlassWidgets",
                  "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}}
        (path / "Info.plist").write_bytes(plistlib.dumps(widget))
        (path / "NoraGlassWidgets").write_bytes(b"test executable")
        return path, widget

    def test_lockscreen_requires_embedded_widget(self):
        with self.assertRaisesRegex(ValueError, "exactly the NoraGlass widget"):
            validate_app(self.app, False, True)
        self.make_widget()
        self.assertEqual(validate_app(self.app, False, True)["CFBundleVersion"], "4")
        with self.assertRaisesRegex(ValueError, "embeds extensions"):
            validate_app(self.app, True)

    def test_widget_private_meta_values_rejected(self):
        path, widget = self.make_widget()
        for field in TOKEN_FIELDS:
            with self.subTest(field=field):
                widget[field] = "private-widget-placeholder"
                (path / "Info.plist").write_bytes(plistlib.dumps(widget))
                with self.assertRaisesRegex(ValueError, "refusing public artifact") as error:
                    validate_app(self.app, False, True)
                self.assertNotIn("private-widget-placeholder", str(error.exception))
                widget.pop(field)

    def test_widget_bundle_identity_versions_and_type_must_match(self):
        path, widget = self.make_widget()
        for key, wrong in [("CFBundleIdentifier", "com.unrelated.widget"),
                           ("CFBundleVersion", "3"), ("CFBundleShortVersionString", "0.1.1"),
                           ("MinimumOSVersion", "28.0"),
                           ("NSExtension", {"NSExtensionPointIdentifier": "wrong"})]:
            with self.subTest(key=key):
                modified = {**widget, key: wrong}
                (path / "Info.plist").write_bytes(plistlib.dumps(modified))
                with self.assertRaises(ValueError):
                    validate_app(self.app, False, True)

    def test_widget_requires_its_executable_and_no_extra_extensions(self):
        path, _ = self.make_widget()
        executable = path / "NoraGlassWidgets"
        executable.unlink()
        with self.assertRaisesRegex(ValueError, "executable is missing"):
            validate_app(self.app, False, True)
        executable.write_bytes(b"test executable")
        extra = path.parent / "Unexpected.appex"
        extra.mkdir()
        (extra / "Info.plist").write_bytes(plistlib.dumps({}))
        with self.assertRaisesRegex(ValueError, "exactly the NoraGlass widget"):
            validate_app(self.app, False, True)


if __name__ == "__main__":
    unittest.main()
