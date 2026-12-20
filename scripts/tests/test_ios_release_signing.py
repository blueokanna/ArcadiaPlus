import contextlib
from datetime import datetime, timedelta, timezone
import hashlib
import io
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ios_release_signing import BUNDLE_ID, prepare, profile_identity, verify


class IosReleaseSigningTest(unittest.TestCase):
    def profile(self):
        return {
            "ApplicationIdentifierPrefix": ["TEAM123456"],
            "TeamIdentifier": ["TEAM123456"],
            "UUID": "58501000-dc78-4210-aaf9-ffd582f80000",
            "Platform": ["iOS"],
            "ExpirationDate": datetime.now(timezone.utc).replace(tzinfo=None) + timedelta(days=1),
            "ProvisionedDevices": ["test-device"],
            "DeveloperCertificates": [b"certificate-fixture"],
            "Entitlements": {
                "application-identifier": f"TEAM123456.{BUNDLE_ID}",
                "com.apple.developer.team-identifier": "TEAM123456",
                "get-task-allow": False,
            },
        }

    def test_prepare_and_verify_select_the_same_release_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            profile = self.profile()
            (work / "profile.plist").write_bytes(plistlib.dumps(profile))
            fingerprint = hashlib.sha1(b"certificate-fixture", usedforsecurity=False).hexdigest().upper()
            (work / "identities.txt").write_text(f'  1) {fingerprint} "Apple Distribution: Test"\n')
            with contextlib.redirect_stdout(io.StringIO()):
                prepare(work, work / "Signing.xcconfig")
            options = plistlib.loads((work / "ExportOptions.plist").read_bytes())
            self.assertEqual(options["method"], "release-testing")
            self.assertEqual(options["provisioningProfiles"], {BUNDLE_ID: profile["UUID"]})
            self.assertEqual(options["signingCertificate"], fingerprint)
            (work / "signer0").write_bytes(profile["DeveloperCertificates"][0])
            (work / "embedded.plist").write_bytes(plistlib.dumps(profile))
            (work / "entitlements.plist").write_bytes(plistlib.dumps(profile["Entitlements"]))
            (work / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": BUNDLE_ID,
                "CFBundleShortVersionString": "1.2.3",
                "CFBundleVersion": "4",
                "CFBundleSupportedPlatforms": ["iPhoneOS"],
            }))
            with contextlib.redirect_stdout(io.StringIO()):
                verify(work, work, "1.2.3", "4")
            with self.assertRaisesRegex(ValueError, "wrong release identity"):
                verify(work, work, "1.2.3", "5")
            embedded = {**profile, "ProvisionedDevices": ["unexpected-device"]}
            (work / "embedded.plist").write_bytes(plistlib.dumps(embedded))
            with self.assertRaisesRegex(ValueError, "selected Ad Hoc profile"):
                verify(work, work, "1.2.3", "4")
            (work / "embedded.plist").write_bytes(plistlib.dumps(profile))
            entitlements = profile["Entitlements"]
            for mutation in ({"get-task-allow": True}, {"application-identifier": "TEAM123456.other"},
                             {"com.apple.developer.team-identifier": "OTHER12345"}):
                (work / "entitlements.plist").write_bytes(plistlib.dumps({**entitlements, **mutation}))
                with self.subTest(mutation=mutation), self.assertRaisesRegex(ValueError, "signing entitlements"):
                    verify(work, work, "1.2.3", "4")
            (work / "entitlements.plist").write_bytes(plistlib.dumps(entitlements))
            (work / "signer0").write_bytes(b"different-certificate")
            with self.assertRaisesRegex(ValueError, "selected distribution certificate"):
                verify(work, work, "1.2.3", "4")
            (work / "identities.txt").write_text('  1) ' + 'A' * 40 + ' "Apple Distribution: Other"\n')
            with self.assertRaisesRegex(ValueError, "distribution identity"):
                prepare(work, work / "Invalid.xcconfig")

    def test_rejects_development_app_store_and_expired_profiles(self):
        profile = self.profile()
        for mutation in (
            {"ProvisionedDevices": []},
            {"ProvisionsAllDevices": True},
            {"ExpirationDate": datetime(2020, 1, 1)},
            {"Entitlements": {**profile["Entitlements"], "get-task-allow": True}},
        ):
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                profile_identity({**profile, **mutation})
