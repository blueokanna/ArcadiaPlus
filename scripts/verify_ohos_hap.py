#!/usr/bin/env python3
"""Check the ARM64 release HAP against the engine staged for the Flutter build."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

if __package__:
    from .mobile_version import project_version
else:
    from mobile_version import project_version


ABI = 'libs/arm64-v8a/'
BRIDGE = 'librust_lib_arcadiaplus.so'
STATIC = Path('ohos/entry/src/main/cpp/thirdparty/arm64-v8a/librust_lib_arcadiaplus.a')
ARCHIVE_ID = b'arcadia-rust-archive-sha256='
CHANNEL = b'com.arcadiaplus/profile_documents'
SPEED_COMMANDS = (b'speed-tags', b'speed-prepare', b'speed-run', b'speed-cancel')
SYSTEM_CA_DIRECTORY = b'/etc/security/certificates'
VPN = {'arcadia_ohos_start', 'arcadia_ohos_stop', 'arcadia_ohos_set_protect_callback',
       'arcadia_ohos_set_proxy_mode', 'arcadia_ohos_archive_id',
       'arcadia_ohos_running', 'arcadia_ohos_query', 'arcadia_ohos_selector', 'arcadia_network_changed',
       'arcadia_ohos_network_changed'}
FRB = {'frbgen_arcadiaplus_wire__crate__api__' + name for name in
       ('profile_scripts_available', 'transform_profile', 'generate_age_key', 'preview_qx_resources',
        'speed_proxy_tags', 'SpeedProbe_new', 'SpeedProbe_measure', 'SpeedProbe_cancel')}


def tool(name):
    filename = name + ('.exe' if os.name == 'nt' else '')
    ndk = os.environ.get('OHOS_NDK')
    path = Path(ndk) / 'llvm' / 'bin' / filename if ndk else shutil.which(filename)
    if not path or not Path(path).is_file():
        raise ValueError(f'Set OHOS_NDK to the native SDK containing {filename}')
    return path


def require_markers(data, name, markers):
    for marker in markers:
        if marker not in data:
            raise ValueError(f'{name} is missing {marker.decode()}')


def check_elf(data, name):
    # ELF64 little endian, ET_DYN, EM_AARCH64.
    if len(data) < 64 or data[:7] != b'\x7fELF\x02\x01\x01' or data[16:20] != b'\x03\0\xb7\0':
        raise ValueError(f'Expected an ARM64 shared library in {name}')


def check_exports(path, required):
    output = subprocess.check_output(
        [tool('llvm-nm'), '--defined-only', '--dynamic', path], text=True
    )
    symbols = {line.split()[-1] for line in output.splitlines() if line.strip()}
    missing = required - symbols
    if missing:
        raise ValueError(f'{path.name} is missing exports {sorted(missing)}')


def stripped_digest(library, directory):
    # Hvigor strips the staged library. Use the same SDK on both inputs so the
    # comparison also covers constants, dynamic symbols and relocation data.
    stripped = directory / 'stripped.so'
    stripped.unlink(missing_ok=True)
    subprocess.run([tool('llvm-objcopy'), '--strip-all', library, stripped], check=True)
    with stripped.open('rb') as stream:
        header = stream.read(64)
        check_elf(header, library)
        digest = hashlib.sha256(header)
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    return digest.digest()


def check_archive(data, static):
    digest = hashlib.sha256()
    with static.open('rb') as source:
        for block in iter(lambda: source.read(1024 * 1024), b''):
            digest.update(block)
    marker = ARCHIVE_ID + digest.hexdigest().encode('ascii') + b'\0'
    if data.count(ARCHIVE_ID) != 1 or marker not in data:
        raise ValueError('HAP VPN extension differs from the staged Rust archive')


def verify_identity(app):
    version, _, code = project_version()
    if (app.get('bundleName') != 'com.blueokanna.arcadiaplus' or app.get('versionName') != version
            or type(app.get('versionCode')) is not int or app['versionCode'] != code):
        raise ValueError(f'Expected com.blueokanna.arcadiaplus {version} with versionCode {code}, '
                         f"got {app.get('bundleName')} {app.get('versionName')} with versionCode {app.get('versionCode')}")


def verify(hap, staged, static=STATIC):
    with zipfile.ZipFile(hap) as archive, tempfile.TemporaryDirectory() as work:
        directory = Path(work)
        names = archive.namelist()
        if len(set(names)) != len(names) or archive.testzip() is not None:
            raise ValueError('HAP contains duplicate entries or invalid checksums')
        manifest = json.loads(archive.read('module.json'))
        verify_identity(manifest['app'])
        extensions = manifest['module'].get('extensionAbilities', [])
        if not any(e.get('name') == 'ArcadiaPlusVpnAbility' and e.get('type') == 'vpn'
                   and e.get('exported') is False for e in extensions):
            raise ValueError('Missing private VPN extension')
        require_markers(archive.read('ets/modules.abc'), 'ArkTS',
                        (CHANNEL, b'DocumentViewPicker', b'pickModule', b'pickRules', b'scanRules',
                         b'networkChanged', b'netConnectionPropertiesChange', b'getDefaultNet',
                         b'Previous VPN cleanup failed', b'VPN worker stop failed',
                         b'measureSpeed', *SPEED_COMMANDS))
        assets = 'resources/rawfile/flutter_assets/'
        with archive.open(assets + 'assets/profile-js.wasm') as guest:
            if guest.read(8) != b'\x00asm\x01\x00\x00\x00':
                raise ValueError('Missing or invalid WASM policy runtime')
        if not archive.getinfo(assets + 'assets/QuickJS-LICENSE.txt').file_size:
            raise ValueError('Empty QuickJS notice')
        if not archive.getinfo(assets + 'AssetManifest.bin').file_size:
            raise ValueError('Empty Flutter asset manifest')
        for name in ('libflutter.so', 'libapp.so', BRIDGE, 'libarcadia_core.so'):
            data = archive.read(ABI + name)
            check_elf(data, name)
            if name == 'libapp.so':
                require_markers(data, name, (CHANNEL, b'pickModule', b'WebDAV', b'pickRules', b'scanRules',
                                             b'/age-key', b'/sniffer-settings', b'qx-filter', *SPEED_COMMANDS))
            if name in (BRIDGE, 'libarcadia_core.so'):
                require_markers(data, name, (SYSTEM_CA_DIRECTORY,))
                path = directory / name
                path.write_bytes(data)
                check_exports(path, FRB if name == BRIDGE else VPN)
                if name == BRIDGE and stripped_digest(path, directory) != stripped_digest(staged, directory):
                    raise ValueError('HAP bridge differs from the staged Rust engine')
                if name == 'libarcadia_core.so':
                    # Only speed-run has a dedicated async NAPI handler. Other
                    # commands go through query and Rust may inline the match.
                    require_markers(data, name, (b'networkChanged', b'measureSpeed', b'speed-run'))
                    check_archive(data, static)
        return manifest['app'], sum(n.startswith(assets) and not n.endswith('/') for n in names)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('hap', type=Path)
    parser.add_argument('--staged', type=Path, default=Path('ohos/entry') / ABI / BRIDGE)
    parser.add_argument('--static', type=Path, default=STATIC)
    args = parser.parse_args()
    try:
        app, assets = verify(args.hap, args.staged, args.static)
        print(f"{app['bundleName']} {app['versionName']}+{app['versionCode']}, ARM64, "
              f'{assets} Flutter assets. Document channel, speed commands, VPN archive and Rust bridge checks passed.')
    except (OSError, KeyError, ValueError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, f'HAP verification failed. {error}\n')


if __name__ == '__main__':
    main()
