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


if __name__ == "__main__":
    unittest.main()
