"""Synthetic artifact tests; no signing profiles, network, or store credentials."""

import contextlib
import io
import plistlib
import tempfile
import unittest
import warnings
import zipfile
from pathlib import Path

from check_release_ipa import APP_ID, WIDGET_ID, PreflightError, check_ipa, main, validate_intent

APP = "Payload/PoemOfTheDay.app"
WIDGET = APP + "/PlugIns/PoemOfTheDayWidget.appex"


class ReleasePreflightTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.ipa = Path(self.scratch.name) / "fixture.ipa"

    def make_ipa(self, app_changes=None, widget_changes=None, omit_widget=False,
                 omit_binary=False, duplicate_plist=False, additional_app=False,
                 malformed_plist=False, extra_extension=False):
        def metadata(bundle_id, package_type, executable, changes):
            result = {
                "CFBundleIdentifier": bundle_id,
                "CFBundlePackageType": package_type,
                "CFBundleShortVersionString": "2.3",
                "CFBundleVersion": "456",
                "CFBundleSupportedPlatforms": ["iPhoneOS"],
                "DTPlatformName": "iphoneos",
                "CFBundleExecutable": executable,
            }
            result.update(changes or {})
            return plistlib.dumps(result, fmt=plistlib.FMT_BINARY)

        with zipfile.ZipFile(self.ipa, "w") as archive:
            app = metadata(APP_ID, "APPL", "PoemOfTheDay", app_changes)
            archive.writestr(APP + "/Info.plist", b"not a plist" if malformed_plist else app)
            archive.writestr(APP + "/PoemOfTheDay", b"synthetic executable")
            if not omit_widget:
                archive.writestr(WIDGET + "/Info.plist",
                                 metadata(WIDGET_ID, "XPC!", "PoemOfTheDayWidget", widget_changes))
                if not omit_binary:
                    archive.writestr(WIDGET + "/PoemOfTheDayWidget", b"synthetic widget")
            if duplicate_plist:
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore", UserWarning)
                    archive.writestr(APP + "/Info.plist", app)
            if additional_app:
                archive.writestr("Payload/Other.app/Info.plist", app)
            if extra_extension:
                archive.writestr(APP + "/PlugIns/Other.appex/Info.plist", app)

    def test_valid_app_and_widget(self):
        self.make_ipa()
        check_ipa(self.ipa, "2.3", "456")

    def test_wrong_requested_version(self):
        self.make_ipa()
        with self.assertRaisesRegex(PreflightError, "CFBundleShortVersionString"):
            check_ipa(self.ipa, "2.4", "456")

    def test_wrong_requested_build(self):
        self.make_ipa()
        with self.assertRaisesRegex(PreflightError, "CFBundleVersion"):
            check_ipa(self.ipa, "2.3", "457")

    def test_widget_version_does_not_match(self):
        self.make_ipa(widget_changes={"CFBundleShortVersionString": "2.2"})
        with self.assertRaisesRegex(PreflightError, r"Widget\.appex.*CFBundleShortVersionString"):
            check_ipa(self.ipa, "2.3", "456")

    def test_widget_build_does_not_match(self):
        self.make_ipa(widget_changes={"CFBundleVersion": "455"})
        with self.assertRaisesRegex(PreflightError, r"Widget\.appex.*CFBundleVersion"):
            check_ipa(self.ipa, "2.3", "456")

    def test_simulator_app_rejected(self):
        self.make_ipa(app_changes={"CFBundleSupportedPlatforms": ["iPhoneSimulator"],
                                  "DTPlatformName": "iphonesimulator"})
        with self.assertRaisesRegex(PreflightError, "CFBundleSupportedPlatforms"):
            check_ipa(self.ipa, "2.3", "456")

    def test_simulator_widget_rejected(self):
        self.make_ipa(widget_changes={"DTPlatformName": "iphonesimulator"})
        with self.assertRaisesRegex(PreflightError, "DTPlatformName"):
            check_ipa(self.ipa, "2.3", "456")

    def test_wrong_bundle_ids(self):
        for kwargs in ({"app_changes": {"CFBundleIdentifier": "other.app"}},
                       {"widget_changes": {"CFBundleIdentifier": "other.widget"}}):
            with self.subTest(kwargs=kwargs):
                self.make_ipa(**kwargs)
                with self.assertRaisesRegex(PreflightError, "CFBundleIdentifier"):
                    check_ipa(self.ipa, "2.3", "456")

    def test_widget_missing(self):
        self.make_ipa(omit_widget=True)
        with self.assertRaisesRegex(PreflightError, "embedded widget"):
            check_ipa(self.ipa, "2.3", "456")

    def test_widget_executable_missing(self):
        self.make_ipa(omit_binary=True)
        with self.assertRaisesRegex(PreflightError, "executable is missing"):
            check_ipa(self.ipa, "2.3", "456")

    def test_ambiguous_app_and_widget(self):
        for kwargs in ({"duplicate_plist": True}, {"additional_app": True}, {"extra_extension": True}):
            with self.subTest(kwargs=kwargs):
                self.make_ipa(**kwargs)
                with self.assertRaisesRegex(PreflightError, "exactly one"):
                    check_ipa(self.ipa, "2.3", "456")

    def test_wrong_package_type(self):
        self.make_ipa(widget_changes={"CFBundlePackageType": "APPL"})
        with self.assertRaisesRegex(PreflightError, "CFBundlePackageType"):
            check_ipa(self.ipa, "2.3", "456")

    def test_bad_or_missing_archive(self):
        for data in (None, b"not an archive"):
            with self.subTest(data=data):
                if data:
                    self.ipa.write_bytes(data)
                with self.assertRaisesRegex(PreflightError, "valid ZIP"):
                    check_ipa(self.ipa, "2.3", "456")

    def test_malformed_plist(self):
        self.make_ipa(malformed_plist=True)
        with self.assertRaisesRegex(PreflightError, "Invalid Info.plist"):
            check_ipa(self.ipa, "2.3", "456")

    def test_invalid_release_intent(self):
        for value in ("", "2.3 ", "v2.3", "2..3", "2.3.4.5", "2.3; echo unsafe", "2.3\n"):
            with self.subTest(value=value):
                with self.assertRaises(PreflightError):
                    validate_intent(value, "456")
                with self.assertRaises(PreflightError):
                    validate_intent("2.3", value)

    def test_cli_success_and_failure(self):
        self.make_ipa()
        args = ["ipa", str(self.ipa), "--version", "2.3", "--build", "456"]
        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(main(args), 0)
        self.assertIn("match 2.3 (456)", out.getvalue())
        with contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertEqual(main(args[:-1] + ["999"]), 1)
        self.assertIn("CFBundleVersion", err.getvalue())


if __name__ == "__main__":
    unittest.main()
