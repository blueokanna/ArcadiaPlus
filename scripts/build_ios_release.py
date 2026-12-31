"""Build an unsigned iOS device app or export and verify an Ad Hoc IPA."""

import argparse
import base64
from contextlib import ExitStack
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
import tempfile

from check_profile_assets import verify as verify_assets
from ios_release_signing import plist, prepare, verify, verify_build


ROOT = Path(__file__).resolve().parents[1]
CERTIFICATE = 'IOS_DISTRIBUTION_CERTIFICATE_BASE64'
PASSWORD = 'IOS_DISTRIBUTION_CERTIFICATE_PASSWORD'
PROFILE = 'IOS_AD_HOC_PROFILE_BASE64'
SIGNING_SECRETS = (CERTIFICATE, PASSWORD, PROFILE)


def run(env, *command, capture=False, private=False):
    result = subprocess.run(command, cwd=ROOT, env=env, check=False,
                            stdout=subprocess.PIPE if capture else subprocess.DEVNULL if private else None,
                            stderr=subprocess.DEVNULL if private else None)
    if result.returncode:
        # The security CLI takes passwords in arguments. Keep them out of errors.
        description = ' '.join(map(str, command[:2] if private else command))
        raise ValueError(f'{description} failed with exit status {result.returncode}')
    return result.stdout


def verify_device(env, app):
    verify_assets(app)
    name = plist(app / 'Info.plist').get('CFBundleExecutable')
    if not isinstance(name, str) or not name or Path(name).name != name or name in ('.', '..'):
        raise ValueError('Invalid iOS device executable name')
    executable = app / name
    if not executable.is_file() or not executable.stat().st_size:
        raise ValueError('Expected a non-empty iOS device executable')
    if run(env, 'lipo', '-archs', executable, capture=True).split() != [b'arm64']:
        raise ValueError('Expected an arm64 iOS device executable')


def require(env, name):
    value = env.get(name)
    if not value:
        raise ValueError(f'Missing release setting {name}')
    return value


def install_profile(path, data, cleanup):
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        # Exclusive creation preserves an existing profile owned by the user.
        with path.open('xb') as stream:
            cleanup.callback(path.unlink, missing_ok=True)
            stream.write(data)
    except FileExistsError:
        if path.read_bytes() != data:
            raise ValueError('The installed provisioning profile has different contents') from None


def restore_keychains(env, keychain, previous):
    for args in (('list-keychains', '-d', 'user', '-s', *previous), ('delete-keychain', keychain)):
        try:
            run(env, 'security', *args)
        except (OSError, ValueError) as error:
            print(f'iOS temporary keychain cleanup: {error}', file=sys.stderr)


def signed_build(env, signing, version, build, build_args):
    tag = require(env, 'RELEASE_TAG')
    if tag not in (f'v{version}', f'v{version}+{build}'):
        raise ValueError('The iOS artifact tag must match the requested release version')
    config = ROOT / 'ios/Flutter/ReleaseSigning.xcconfig'
    if config.exists() or config.is_symlink():
        raise ValueError(f'Refusing to replace {config}')
    with tempfile.TemporaryDirectory(prefix='arcadia-ios-', dir=require(env, 'RUNNER_TEMP')) as folder, ExitStack() as cleanup:
        work = Path(folder)
        keychain = work / 'signing.keychain-db'
        cert = work / 'certificate.p12'
        mobileprovision = work / 'profile.mobileprovision'
        cert.write_bytes(base64.b64decode(''.join(signing[CERTIFICATE].split()), validate=True))
        profile_data = base64.b64decode(''.join(signing[PROFILE].split()), validate=True)
        mobileprovision.write_bytes(profile_data)

        listed = run(env, 'security', 'list-keychains', '-d', 'user', capture=True)
        previous = re.findall(r'^\s*"(.*)"\s*$', os.fsdecode(listed), re.MULTILINE)
        password = secrets.token_hex(24)
        run(env, 'security', 'create-keychain', '-p', password, keychain, private=True)
        cleanup.callback(restore_keychains, env, keychain, previous)
        run(env, 'security', 'set-keychain-settings', '-lut', '7200', keychain)
        run(env, 'security', 'unlock-keychain', '-p', password, keychain, private=True)
        run(env, 'security', 'import', cert, '-k', keychain, '-P', signing[PASSWORD],
            '-T', '/usr/bin/codesign', private=True)
        cert.unlink()
        run(env, 'security', 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:',
            '-s', '-k', password, keychain, private=True)
        run(env, 'security', 'list-keychains', '-d', 'user', '-s', keychain, *previous)
        (work / 'identities.txt').write_bytes(run(env, 'security', 'find-identity', '-v', '-p',
                                                 'codesigning', keychain, capture=True))
        (work / 'certificates.txt').write_bytes(run(env, 'security', 'find-certificate', '-a', '-Z',
                                                   keychain, capture=True))
        (work / 'profile.plist').write_bytes(run(env, 'security', 'cms', '-D', '-i', mobileprovision,
                                                capture=True))
        uuid = prepare(work, config)
        cleanup.callback(config.unlink, missing_ok=True)
        profiles = Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles'
        install_profile(profiles / f'{uuid}.mobileprovision', profile_data, cleanup)

        run(env, 'flutter', 'build', 'ipa', *build_args, '--export-options-plist', work / 'ExportOptions.plist')
        packages = list((ROOT / 'build/ios/ipa').glob('*.ipa'))
        if len(packages) != 1 or not packages[0].stat().st_size:
            raise ValueError('Flutter did not export exactly one non-empty IPA')
        ipa = packages[0]
        exported = work / 'export'
        run(env, 'ditto', '-x', '-k', ipa, exported)
        apps = list((exported / 'Payload').glob('*.app'))
        if len(apps) != 1:
            raise ValueError('IPA must contain exactly one top-level application')
        app = apps[0]
        run(env, 'codesign', '--verify', '--deep', '--strict', app)
        verify_device(env, app)
        run(env, 'codesign', '-d', f'--extract-certificates={work / "signer"}', app)
        (work / 'entitlements.plist').write_bytes(run(env, 'codesign', '-d', '--entitlements', '-', app,
                                                     capture=True))
        (work / 'embedded.plist').write_bytes(run(env, 'security', 'cms', '-D', '-i',
                                                 app / 'embedded.mobileprovision', capture=True))
        verify(work, app, version, build)
        dist = ROOT / 'dist'
        dist.mkdir(exist_ok=True)
        destination = dist / f'ArcadiaPlus-{tag}-ios-arm64-ad-hoc.ipa'
        # Publish the local artifact atomically after verification and copying.
        with tempfile.TemporaryDirectory(dir=dist) as staging:
            part = Path(staging) / destination.name
            shutil.copyfile(ipa, part)
            part.chmod(0o644)
            part.replace(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--signing-mode', action='store_true')
    mode.add_argument('--unsigned', action='store_true')
    args = parser.parse_args()
    env = os.environ.copy()
    signing = {name: env.pop(name, '') for name in SIGNING_SECRETS}
    missing = [name for name, value in signing.items() if not value]
    if args.signing_mode:
        for name in missing:
            print(f'Missing iOS signing secret: {name}', file=sys.stderr)
        if missing and env.get('REQUIRE_SIGNED_IOS') == 'true':
            return 1
        print('compile-only' if missing else 'signed')
        return 0
    if not args.unsigned and missing:
        for name in missing:
            print(f'Missing required iOS release secret: {name}', file=sys.stderr)
        return 1
    try:
        os.umask(0o077)
        version = require(env, 'RELEASE_VERSION')
        build = require(env, 'RELEASE_BUILD_NUMBER')
        if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version) or not re.fullmatch(r'[0-9]+', build):
            raise ValueError('Expected a stable release version and a numeric build number')
        build_args = ('--release', '--no-pub', '--build-name', version, '--build-number', build)
        if args.unsigned:
            run(env, 'flutter', 'build', 'ios', *build_args, '--no-codesign')
            app = ROOT / 'build/ios/iphoneos/Runner.app'
            verify_build(app, version, build)
            verify_device(env, app)
        else:
            signed_build(env, signing, version, build, build_args)
    except (OSError, ValueError) as error:
        parser.exit(1, f'iOS release build: {error}\n')
    return 0


if __name__ == '__main__':
    sys.exit(main())
