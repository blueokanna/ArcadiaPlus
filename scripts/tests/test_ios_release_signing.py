import contextlib
from datetime import datetime, timedelta, timezone
import hashlib
import io
from itertools import product
import os
from pathlib import Path
import plistlib
import re
import ssl
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_ios_release import install_profile
from ios_release_signing import (
    BUNDLE_ID, distribution_identity, keychain_fingerprints, prepare, profile_identity, verify, verify_build,
)


class IosReleaseSigningTest(unittest.TestCase):
    def test_provisioning_profile_cleanup_only_removes_owned_files(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'profiles' / 'test.mobileprovision'
            with contextlib.ExitStack() as cleanup:
                install_profile(path, b'fixture', cleanup)
                self.assertEqual(path.read_bytes(), b'fixture')
            self.assertFalse(path.exists())
            path.write_bytes(b'existing')
            with contextlib.ExitStack() as cleanup:
                install_profile(path, b'existing', cleanup)
                with self.assertRaisesRegex(ValueError, 'different contents'):
                    install_profile(path, b'changed', cleanup)
            self.assertEqual(path.read_bytes(), b'existing')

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
            selector = 'B' * 40
            digest = hashlib.sha256(profile["DeveloperCertificates"][0]).hexdigest().upper()
            (work / "certificates.txt").write_text(f'SHA-256 hash: {digest}\nSHA-1 hash: {selector}\n')
            (work / "identities.txt").write_text(f'  1) {selector} "Apple Distribution: Test"\n')
            self.assertEqual(prepare(work, work / "Signing.xcconfig"), profile["UUID"])
            options = plistlib.loads((work / "ExportOptions.plist").read_bytes())
            self.assertEqual(options["method"], "release-testing")
            self.assertEqual(options["provisioningProfiles"], {BUNDLE_ID: profile["UUID"]})
            self.assertEqual(options["signingCertificate"], selector)
            self.assertIn(f'= {selector}\n', (work / "Signing.xcconfig").read_text())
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
            (work / "ExportOptions.plist").write_bytes(plistlib.dumps({**options, "signingCertificate": 'A' * 40}))
            with self.assertRaisesRegex(ValueError, "selected distribution certificate"):
                verify(work, work, "1.2.3", "4")
            (work / "ExportOptions.plist").write_bytes(plistlib.dumps(options))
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

    def test_identity_must_match_a_unique_keychain_certificate_and_profile_digest(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            profile = self.profile()
            digest = hashlib.sha256(profile["DeveloperCertificates"][0]).hexdigest().upper()
            selector = 'B' * 40
            (work / 'identities.txt').write_text(f'  1) {selector} "iPhone Distribution: Test"\n')
            valid = f'SHA-256 hash: {digest}\nSHA-1 hash: {selector}\n'
            other = f'SHA-256 hash: {"F" * 64}\nSHA-1 hash: {selector}\n'
            for listing in ('', other, valid + other, valid.replace('\nSHA-1', '\nkeychain:\nSHA-1')):
                (work / 'certificates.txt').write_text(listing)
                with self.subTest(listing=listing), self.assertRaisesRegex(ValueError, 'distribution identity'):
                    distribution_identity(work, profile)
            (work / 'certificates.txt').write_text(other.replace(selector, 'A' * 40) + valid)
            self.assertEqual(distribution_identity(work, profile), (selector, digest))

    @unittest.skipUnless(sys.platform == 'darwin', 'macOS system keychain required')
    def test_macos_security_reports_paired_hashes_for_system_certificates(self):
        roots = '/System/Library/Keychains/SystemRootCertificates.keychain'
        command = ['security', 'find-certificate', '-a']
        listing = subprocess.check_output([*command, '-Z', roots], text=True, timeout=30)
        pem = subprocess.check_output([*command, '-p', roots], text=True, timeout=30)
        certificates = re.findall(r'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----', pem, re.S)
        self.assertTrue(certificates)
        digests = {hashlib.sha256(ssl.PEM_cert_to_DER_cert(item)).hexdigest().upper() for item in certificates}
        self.assertEqual(set(keychain_fingerprints(listing).values()), digests)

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

    def test_compile_only_checks_the_device_bundle_identity(self):
        info = {
            "CFBundleIdentifier": BUNDLE_ID,
            "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": "4",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
        }
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory)
            (app / "Info.plist").write_bytes(plistlib.dumps(info))
            verify_build(app, "1.2.3", "4")
            for change in (
                {"CFBundleIdentifier": "com.example.other"},
                {"CFBundleShortVersionString": "1.2.4"},
                {"CFBundleVersion": "5"},
                {"CFBundleSupportedPlatforms": ["iPhoneSimulator"]},
            ):
                (app / "Info.plist").write_bytes(plistlib.dumps({**info, **change}))
                with self.subTest(change=change), self.assertRaisesRegex(ValueError, "wrong release"):
                    verify_build(app, "1.2.3", "4")

    def test_signing_mode_handles_each_combination_without_exposing_values(self):
        script = Path(__file__).resolve().parents[1] / "build_ios_release.py"
        names = (
            "IOS_DISTRIBUTION_CERTIFICATE_BASE64",
            "IOS_DISTRIBUTION_CERTIFICATE_PASSWORD",
            "IOS_AD_HOC_PROFILE_BASE64",
        )
        for available in product((False, True), repeat=len(names)):
            for required in (False, True):
                with self.subTest(available=available, required=required):
                    env = os.environ.copy()
                    env["REQUIRE_SIGNED_IOS"] = "true" if required else "false"
                    for name, present in zip(names, available):
                        env[name] = "private-fixture-value" if present else ""
                    result = subprocess.run(
                        [sys.executable, script, "--signing-mode"],
                        cwd=script.parent, env=env, capture_output=True, text=True, timeout=10,
                    )
                    fails = required and not all(available)
                    self.assertEqual(result.returncode, int(fails))
                    mode = "signed" if all(available) else "compile-only"
                    self.assertEqual(result.stdout.strip(), "" if fails else mode)
                    self.assertNotIn("private-fixture-value", result.stdout + result.stderr)
                    for name, present in zip(names, available):
                        self.assertEqual(name in result.stderr, not present)
