"""Reject obsolete runtime files in packaged applications."""

import argparse
from pathlib import Path
from zipfile import BadZipFile, ZipFile


REMOVED = {'profile-js.wasm', 'quickjs-license.txt', 'wintun.dll'}


def verify(bundle):
    if bundle.is_dir():
        names = [file.relative_to(bundle).as_posix() for file in bundle.rglob('*') if file.is_file()]
    else:
        with ZipFile(bundle) as archive:
            names = archive.namelist()
    if sum(name.endswith('flutter_assets/AssetManifest.bin') for name in names) != 1:
        raise ValueError('Expected a single Flutter asset manifest')
    for name in names:
        if name.replace(chr(92), '/').rsplit('/', 1)[-1].lower() in REMOVED:
            raise ValueError(f'Obsolete native or policy asset in {bundle}: {name}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundles', type=Path, nargs='+')
    args = parser.parse_args()
    for bundle in args.bundles:
        try:
            verify(bundle)
        except (BadZipFile, OSError, ValueError) as error:
            parser.exit(1, f'Profile asset check failed: {error}\n')
        print(f'{bundle} passed policy and Windows backend asset checks')


if __name__ == '__main__':
    main()
