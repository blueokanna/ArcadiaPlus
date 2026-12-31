"""Record or verify the dimensions and hashes of the README dashboard previews."""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TARGETS = {
    'android': (412, 915), 'ios': (390, 844),
    'windows': (1440, 960), 'macos': (1440, 960),
    'linux': (1440, 960), 'tablet': (1024, 1792),
}


def dashboard_images():
    images = []
    for target, expected in TARGETS.items():
        for language in ('en', 'zh'):
            for theme in ('light', 'dark'):
                path = ROOT / 'docs/images' / f'{target}-{language}-{theme}.png'
                data = path.read_bytes()
                if len(data) < 24 or data[:8] != b'\x89PNG\r\n\x1a\n' or data[12:16] != b'IHDR':
                    raise ValueError(f'Not a PNG: {path.name}')
                dimensions = struct.unpack('>II', data[16:24])
                if dimensions != expected:
                    raise ValueError(f'Unexpected dimensions: {path.name}: {dimensions}')
                images.append({'file': path.name, 'width': dimensions[0],
                               'height': dimensions[1],
                               'sha256': hashlib.sha256(data).hexdigest()})
    return images


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true',
                        help='Check the PNGs against their capture manifest without rewriting it')
    args = parser.parse_args()
    output = ROOT / 'docs/images/manifest.json'
    images = dashboard_images()
    if args.check:
        recorded = json.loads(output.read_bytes())['images']
        if recorded != images:
            changed = sorted({item['file'] for item in images if item not in recorded} |
                             {item['file'] for item in recorded if item not in images})
            parser.error(f'Preview manifest mismatch in {", ".join(changed) or "image order"}')
        print(f'Verified {len(images)} README image dimensions and SHA-256 digests.')
        return

    sources = sorted({
        *ROOT.glob('lib/**/*.dart'), *ROOT.glob('packages/**/*.dart'),
        *ROOT.glob('assets/fonts/*'), ROOT / 'assets/liquid_lens.frag',
        ROOT / 'assets/AcadiaPlusDark.jpg', ROOT / 'assets/AcadiaPlusLight.jpg',
        *ROOT.glob('assets/service_marks/*.png'),
        ROOT / 'pubspec.yaml', ROOT / 'pubspec.lock',
        ROOT / 'test/readme_showcase_test.dart',
        ROOT / 'test/support/test_fonts.dart',
    }, key=lambda path: path.relative_to(ROOT).as_posix())
    digest = hashlib.sha256()
    for path in sources:
        digest.update(path.relative_to(ROOT).as_posix().encode())
        digest.update(b'\0')
        data = path.read_bytes()
        if path.suffix in {'.dart', '.yaml', '.lock', '.frag', '.txt', '.json', '.md'}:
            data = data.replace(b'\r\n', b'\n')
        digest.update(hashlib.sha256(data).digest())
    revision = subprocess.check_output(
        ['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    manifest = {
        'kind': 'Flutter widget render on Windows',
        'state': 'Offline, stopped service, untested service and speed cards, zero traffic, synthetic IPv4 and IPv6 reports',
        'appearance': 'Material 3 Expressive dashboard with reduced motion and default navigation',
        'base_revision': revision,
        'render_sources_sha256': digest.hexdigest(),
        'source_files': len(sources),
        'images': images,
    }
    output.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(f'Validated and recorded {len(images)} README images.')


if __name__ == '__main__':
    main()
