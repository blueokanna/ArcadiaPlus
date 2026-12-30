"""Verify a complete Flutter ABI build and optionally stage its public APKs."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
from zipfile import BadZipFile, ZipFile

if __package__:
    from . import check_android_page_sizes as native, check_profile_assets as profiles
else:
    import check_android_page_sizes as native
    import check_profile_assets as profiles


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / 'build/app/outputs/flutter-apk'
CLASSIFIERS = ROOT / 'build/app/generated/arcadia-classifier'
PUBLIC = ('armeabi-v7a', 'arm64-v8a', None)


def version_info(pubspec):
    [(base, build)] = re.findall(r'^version:[ \t]*(\d+\.\d+\.\d+)(?:\+(\d+))?[ \t]*$', pubspec, re.M)
    major, minor, patch = map(int, base.split('.'))
    revision = int(build or 1)
    code = major * 100_000_000 + minor * 1_000_000 + patch * 10_000 + revision
    if minor > 99 or patch > 99 or revision > 9999 or not 1 <= code <= 2_100_000_000:
        raise ValueError('Version does not fit the Android version code')
    return base, revision, code


def build_tools():
    sdk = Path(os.environ.get('ANDROID_HOME') or os.environ['ANDROID_SDK_ROOT'])
    versions = [d for d in (sdk / 'build-tools').iterdir() if re.fullmatch(r'\d+\.\d+\.\d+', d.name)]
    return max(versions, key=lambda d: tuple(map(int, d.name.split('.'))))


def verify_identity(badging, mode, version, code):
    package = f"package: name='com.blueokanna.arcadiaplus' versionCode='{code}' versionName='{version}'"
    if not badging.startswith(package) or ('application-debuggable' in badging.splitlines()) != (mode == 'debug'):
        raise ValueError(f'Expected {package} ({mode})')


def verify_flutter(archive, abis, mode):
    entries = archive.namelist()
    required = [f'lib/{abi}/libflutter.so' for abi in abis]
    if mode == 'release':
        required.extend(f'lib/{abi}/libapp.so' for abi in abis)
    else:
        required.append('assets/flutter_assets/kernel_blob.bin')
    for path in required:
        if entries.count(path) != 1 or not archive.getinfo(path).file_size:
            raise ValueError(f'Expected one nonempty {path}')


def signing_certificate(report):
    # Build Tools 37 labels certificates by signature scheme. Earlier versions
    # label them by signer. Do not confuse a public key or source stamp with a signer.
    if re.findall(r'^Number of signers: (\d+)$', report, re.M) != ['1']:
        raise ValueError('Expected exactly one APK signer')
    digests = {
        digest.lower() for digest in re.findall(
            r'^(?:Signer #1|V\d+(?:\.\d+)? Signer:) certificate SHA-256 digest: ([a-fA-F0-9]{64})$',
            report, re.M,
        )
    }
    if len(digests) != 1:
        raise ValueError('Expected a single SHA-256 signing certificate across APK signature schemes')
    return digests.pop()


def verify_apk(apk, abis, mode, version, code, tools, nm):
    aapt = tools / ('aapt2.exe' if os.name == 'nt' else 'aapt2')
    badging = subprocess.check_output([aapt, 'dump', 'badging', apk], encoding='utf8', errors='replace')
    verify_identity(badging, mode, version, code)
    signature = subprocess.check_output([
        'java', '-jar', tools / 'lib/apksigner.jar', 'verify', '--verbose', '--print-certs', apk,
    ], encoding='utf8', errors='replace')
    signer = signing_certificate(signature)
    with ZipFile(apk) as archive:
        verify_flutter(archive, abis, mode)
    profiles.verify(apk)
    native.check_apk(apk, nm, CLASSIFIERS, expected_abis=abis)
    print(f'PASS {apk.name} {version} ({code}), SHA-256 signing certificate {signer}')
    return signer


def verify_set(modes, nm, tag=None, destination=None, release_certificate=None):
    if release_certificate is not None:
        if 'release' not in modes or not re.fullmatch('[0-9a-fA-F]{64}', release_certificate):
            raise ValueError('Expected a release build and a SHA-256 certificate digest')
        release_certificate = release_certificate.lower()
    version, revision, code = version_info((ROOT / 'pubspec.yaml').read_text('utf8'))
    if tag and not (tag == f'v{version}+{revision}' or (revision == 1 and tag == f'v{version}')):
        raise ValueError('Release tag does not match pubspec.yaml')
    tools = build_tools()
    staged = {}
    for mode in modes:
        certificates = set()
        for abi in (*native.ABI_HEADERS, None):
            suffix = f'-{abi}-{mode}.apk' if abi else f'-{mode}.apk'
            apk = OUTPUT / f'app{suffix}'
            abis = {abi} if abi else set(native.ABI_HEADERS)
            certificates.add(verify_apk(apk, abis, mode, version, code, tools, nm))
            if tag and abi in PUBLIC:
                staged[f'ArcadiaPlus-{tag}-android{suffix}'] = apk
        if len(certificates) != 1:
            raise ValueError(f'Inconsistent signing keys across {mode} APKs')
        if release_certificate is not None and (release_certificate in certificates) != (mode == 'release'):
            raise ValueError(f'Unexpected signing certificate for {mode} APKs')
    if staged:
        destination.mkdir(parents=True, exist_ok=True)
        for name, source in staged.items():
            shutil.copyfile(source, destination / name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--llvm-nm', type=Path, required=True)
    parser.add_argument('--mode', choices=('debug', 'release'), action='append')
    parser.add_argument('--stage-tag', help='Stage public APKs after verifying all variants')
    parser.add_argument('--release-certificate-sha256', help='Require this signer on release APKs only')
    parser.add_argument('--destination', type=Path, default=ROOT / 'dist')
    args = parser.parse_args()
    try:
        verify_set(args.mode or ('debug', 'release'), args.llvm_nm, args.stage_tag, args.destination,
                   args.release_certificate_sha256)
    except (BadZipFile, KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f'Android APK verification failed: {error}\n')


if __name__ == '__main__':
    main()
