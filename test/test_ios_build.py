"""Reject wrong or stale-version bundles before an iOS artifact is handed out."""
import importlib.util
import json
import plistlib
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("build_ios", Path(__file__).resolve().parents[1] / "tools/build_ios.py")
build_ios = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build_ios)


class IosReleaseVersionTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "pubspec.yaml").write_text("version: 0.1.42+43\n")
        self.bundle = self.root / "Runner.app"
        self.bundle.mkdir()

    def bundle_info(self, name="0.1.42", build="43"):
        with (self.bundle / "Info.plist").open("wb") as file:
            plistlib.dump({"CFBundleShortVersionString": name, "CFBundleVersion": build,
                           "CFBundleDisplayName": "CrossChAPP"}, file)

    def test_artifact_must_match_both_version_components(self):
        for name, build in [("0.1.41", "43"), ("0.1.42", "42")]:
            self.bundle_info(name, build)
            with self.assertRaises(ValueError):
                build_ios.verify_bundle(self.root, self.bundle)
        self.bundle_info()
        self.assertEqual(build_ios.verify_bundle(self.root, self.bundle)["versionCode"], 43)

    def test_published_android_pairing_cannot_drift(self):
        ios = self.root / "ios/Runner"
        ios.mkdir(parents=True)
        with (ios / "Info.plist").open("wb") as file:
            plistlib.dump({"CFBundleShortVersionString": "$(FLUTTER_BUILD_NAME)",
                           "CFBundleVersion": "$(FLUTTER_BUILD_NUMBER)"}, file)
        releases = self.root / "releases"
        releases.mkdir()
        (releases / "bni-app-update.json").write_text(json.dumps({"versionName": "0.1.42", "versionCode": 42}))
        with self.assertRaises(ValueError):
            build_ios.check_sources(self.root)


if __name__ == "__main__":
    unittest.main()
