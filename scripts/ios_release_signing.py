#!/usr/bin/env python3
"""Validate iOS device builds, Ad Hoc signing profiles and exported IPAs."""

import argparse
from datetime import datetime, timezone
import hashlib
from pathlib import Path
import plistlib
import re

BUNDLE_ID = "com.blueokanna.arcadiaplus"


def plist(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def certificate_fingerprint(certificate):
    return hashlib.sha256(certificate).hexdigest().upper()


def keychain_fingerprints(listing):
    # `security find-certificate -a -Z` prints both hashes for each certificate.
    # Xcode still uses the 40-character value as an identity selector.
    result = {}
    for digest, selector in re.findall(
        r'^SHA-256 hash: ([0-9A-F]{64})\nSHA-1 hash: ([0-9A-F]{40})$', listing, re.MULTILINE
    ):
        if result.setdefault(selector, digest) != digest:
            raise ValueError("Ambiguous distribution identity in the signing keychain")
    return result


def distribution_identity(work, profile):
    fingerprints = keychain_fingerprints((work / "certificates.txt").read_text(encoding="utf-8"))
    certificates = {
        certificate_fingerprint(certificate)
        for certificate in profile.get("DeveloperCertificates", [])
    }
    available = re.findall(
        r'^\s*\d+\) ([A-F\d]{40}) "(?:Apple Distribution|iPhone Distribution):',
        (work / "identities.txt").read_text(encoding="utf-8"),
        re.MULTILINE,
    )
    matches = [identity for identity in available if fingerprints.get(identity) in certificates]
    if len(matches) != 1:
        raise ValueError("Use exactly one valid distribution identity listed in the profile")
    return matches[0], fingerprints[matches[0]]


def profile_identity(profile):
    teams = profile.get("TeamIdentifier", [])
    team = teams[0] if len(teams) == 1 else ""
    entitlements = profile.get("Entitlements", {})
    app_identifier = entitlements.get("application-identifier", "")
    prefixes = profile.get("ApplicationIdentifierPrefix", [])
    uuid = profile.get("UUID", "")
    expiration = profile.get("ExpirationDate")
    if not re.fullmatch(r"[A-Z0-9]{10}", team) or not re.fullmatch(
        r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", uuid
    ):
        raise ValueError("Invalid team identifier or provisioning profile UUID")
    if (
        "iOS" not in profile.get("Platform", [])
        or app_identifier not in {f"{prefix}.{BUNDLE_ID}" for prefix in prefixes}
        or entitlements.get("com.apple.developer.team-identifier") != team
    ):
        raise ValueError(f"Expected an explicit iOS profile for {BUNDLE_ID}")
    if (
        not profile.get("ProvisionedDevices")
        or profile.get("ProvisionsAllDevices")
        or entitlements.get("get-task-allow") is not False
    ):
        raise ValueError("Expected an Ad Hoc distribution profile with registered devices")
    if not isinstance(expiration, datetime) or expiration.replace(
        tzinfo=timezone.utc
    ) <= datetime.now(timezone.utc):
        raise ValueError("The provisioning profile has expired")
    return team, uuid, app_identifier


def prepare(work, signing_config):
    profile = plist(work / "profile.plist")
    team, uuid, _ = profile_identity(profile)
    identity, _ = distribution_identity(work, profile)
    (work / "ExportOptions.plist").write_bytes(plistlib.dumps({
        "destination": "export",
        "method": "release-testing",
        "manageAppVersionAndBuildNumber": False,
        "provisioningProfiles": {BUNDLE_ID: uuid},
        "signingCertificate": identity,
        "signingStyle": "manual",
        "teamID": team,
    }))
    with signing_config.open("x", encoding="utf-8") as output:
        output.write(
            f"CODE_SIGN_STYLE = Manual\nDEVELOPMENT_TEAM = {team}\n"
            f"CODE_SIGN_IDENTITY[sdk=iphoneos*] = {identity}\n"
            f"PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*] = {uuid}\n"
        )
    return uuid


def verify(work, app, version, build_number):
    profile = plist(work / "profile.plist")
    embedded = plist(work / "embedded.plist")
    team, uuid, application = profile_identity(embedded)
    if uuid != profile["UUID"] or set(embedded["ProvisionedDevices"]) != set(
        profile["ProvisionedDevices"]
    ):
        raise ValueError("The IPA does not embed the selected Ad Hoc profile")
    certificate = (work / "signer0").read_bytes()
    identity, digest = distribution_identity(work, profile)
    if (
        certificate not in profile.get("DeveloperCertificates", [])
        or certificate not in embedded.get("DeveloperCertificates", [])
        or certificate_fingerprint(certificate) != digest
        or identity != plist(work / "ExportOptions.plist")["signingCertificate"]
    ):
        raise ValueError("The IPA is not signed with the selected distribution certificate")
    entitlements = plist(work / "entitlements.plist")
    if (
        entitlements.get("application-identifier") != application
        or entitlements.get("com.apple.developer.team-identifier") != team
        or entitlements.get("get-task-allow", False) is not False
    ):
        raise ValueError("The IPA signing entitlements do not match the selected profile")
    verify_build(app, version, build_number)
    print("Verified the signed iOS release and embedded Ad Hoc provisioning profile")


def verify_build(app, version, build_number):
    info = plist(app / "Info.plist")
    if (
        info.get("CFBundleIdentifier") != BUNDLE_ID
        or info.get("CFBundleShortVersionString") != version
        or info.get("CFBundleVersion") != build_number
        or info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]
    ):
        raise ValueError("The application has the wrong release identity or platform")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    preparation = commands.add_parser("prepare")
    preparation.add_argument("work", type=Path)
    preparation.add_argument("signing_config", type=Path)
    verification = commands.add_parser("verify")
    verification.add_argument("work", type=Path)
    verification.add_argument("app", type=Path)
    verification.add_argument("version")
    verification.add_argument("build_number")
    device_build = commands.add_parser("verify-build")
    device_build.add_argument("app", type=Path)
    device_build.add_argument("version")
    device_build.add_argument("build_number")
    arguments = parser.parse_args()
    try:
        if arguments.command == "prepare":
            print(prepare(arguments.work, arguments.signing_config))
        elif arguments.command == "verify":
            verify(arguments.work, arguments.app, arguments.version, arguments.build_number)
        else:
            verify_build(arguments.app, arguments.version, arguments.build_number)
            print("Verified the iOS device app release identity")
    except (ValueError, OSError) as error:
        parser.exit(1, f"iOS release signing: {error}\n")


if __name__ == "__main__":
    main()
