"""Check the actual Flutter bundle against the reviewed, import-free JS guest."""

import argparse
from pathlib import Path
from zipfile import BadZipFile, ZipFile


ASSETS = Path(__file__).resolve().parents[1] / 'assets'
GUEST = 'profile-js.wasm'
NOTICE = 'QuickJS-LICENSE.txt'


def read_u32(data, offset):
    value = 0
    for shift in range(0, 35, 7):
        if offset == len(data):
            raise ValueError('Truncated WASM integer')
        octet = data[offset]
        offset += 1
        if shift == 28 and octet > 15:
            raise ValueError('Invalid WASM u32')
        value |= (octet & 127) << shift
        if octet < 128:
            return value, offset
    raise ValueError('Invalid WASM u32')


def check_exports(data):
    expected = {b'memory': 2, b'alloc': 0, b'transform': 0}
    count, offset = read_u32(data, 0)
    if count != len(expected):
        raise ValueError('Expected exactly memory, alloc and transform exports')
    for _ in range(count):
        length, start = read_u32(data, offset)
        end = start + length
        if end >= len(data):
            raise ValueError('Truncated WASM export')
        name, kind = data[start:end], data[end]
        if expected.pop(name, None) != kind:
            raise ValueError('Unexpected WASM export name or kind')
        index, offset = read_u32(data, end + 1)
        if kind == 2 and index != 0:
            raise ValueError('Expected the first WASM memory export')
    if offset != len(data):
        raise ValueError('Unexpected trailing bytes in WASM exports')


def check_guest(data):
    if data[:8] != b'\0asm\x01\0\0\0':
        raise ValueError('Invalid WebAssembly header')
    offset = 8
    sections = set()
    while offset < len(data):
        section = data[offset]
        size, offset = read_u32(data, offset + 1)
        end = offset + size
        if end > len(data):
            raise ValueError('Truncated WASM section')
        if section == 2:
            raise ValueError('QuickJS WASM must have no import section')
        if section != 0:
            if section in sections:
                raise ValueError('Duplicate WASM section')
            sections.add(section)
        if section == 7:
            check_exports(data[offset:end])
        offset = end
    if not {5, 7, 10}.issubset(sections):
        raise ValueError('Missing WASM memory, exports or code')


def verify(bundle):
    expected = {name: (ASSETS / name).read_bytes() for name in (GUEST, NOTICE)}
    check_guest(expected[GUEST])
    if not expected[NOTICE].strip():
        raise ValueError('Empty QuickJS notice')
    if bundle.is_dir():
        roots = [d for d in bundle.rglob('flutter_assets') if d.is_dir()]
        if len(roots) != 1:
            raise ValueError(f'Expected one Flutter asset directory in {bundle}')
        for name, data in expected.items():
            if (roots[0] / 'assets' / name).read_bytes() != data:
                raise ValueError(f'{bundle} contains a stale {name}')
    else:
        with ZipFile(bundle) as archive:
            for name, data in expected.items():
                entries = [entry for entry in archive.infolist()
                           if entry.filename.endswith('/flutter_assets/assets/' + name)]
                if len(entries) != 1 or entries[0].file_size != len(data) or archive.read(entries[0]) != data:
                    raise ValueError(f'{bundle} needs one matching {name}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundles', type=Path, nargs='+')
    args = parser.parse_args()
    for bundle in args.bundles:
        try:
            verify(bundle)
        except (BadZipFile, OSError, ValueError) as error:
            parser.exit(1, f'Profile asset check failed: {error}\n')
        print(f'{bundle} contains the reviewed QuickJS WASM guest and its license')


if __name__ == '__main__':
    main()
