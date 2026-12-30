"""Compare two wallpaper providers in one isolated Windows Release executable."""

import hashlib
import json
from pathlib import Path
import shutil
from statistics import median
import struct
import subprocess
import tempfile
import zlib


ROOT = Path(__file__).resolve().parents[1]
BASE = '3cc128544057f08c2471966ca05401bd8b02fdc7'
PROVIDER = 'lib/src/services/wallpaper_image.dart'
RUNNER = ROOT / 'build/windows/x64/runner/Release'
SIZE = 1536


def fixture():
    """Produce deterministic RGB noise outside the measured process."""
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data))

    header = struct.pack('>IIBBBBB', SIZE, SIZE, 8, 2, 0, 0, 0)
    rows = (b'\0' + hashlib.shake_256(f'arcadia-{row}'.encode()).digest(3 * SIZE) for row in range(SIZE))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header)
            + chunk(b'IDAT', zlib.compress(b''.join(rows), 0)) + chunk(b'IEND', b''))


def prepare(directory):
    (directory / 'previous.dart').write_bytes(subprocess.check_output(
        ['git', 'show', f'{BASE}:{PROVIDER}'], cwd=ROOT))
    shutil.copyfile(ROOT / 'scripts/benchmark_wallpaper.dart', directory / 'measure.dart')
    # Match the benchmark-only storage and mutex check in windows/runner/CMakeLists.txt.
    entry = directory / 'scripts/verify_memory_budget.dart'
    entry.parent.mkdir()
    entry.write_text('''import 'package:arcadiaplus/src/services/wallpaper_image.dart' as current;
import '../previous.dart' as previous;
import '../measure.dart';

Future<void> main(List<String> args) {
  final before = args[0] == 'before';
  final blur = double.parse(args[1]);
  final extent = before
      ? (blur == 0 ? previous.WallpaperImage.sharpExtent : previous.WallpaperImage.blurredExtent)
      : (blur == 0 ? current.WallpaperImage.sharpExtent : current.WallpaperImage.blurredExtent);
  return measureWallpaper(
    before ? previous.WallpaperImage(args[2], extent) : current.WallpaperImage(args[2], extent),
    extent: extent, blur: blur,
  );
}
''', encoding='utf-8')
    return entry.relative_to(ROOT).as_posix()


def measure(image, sigma):
    samples = []
    for pair in range(4):
        for version in (('before', 'after') if pair % 2 == 0 else ('after', 'before')):
            result = subprocess.run([RUNNER / 'arcadiaplus.exe', version, str(sigma), image],
                                    cwd=RUNNER, capture_output=True, timeout=40)
            if result.returncode:
                raise RuntimeError(result.stderr.decode('utf-8', errors='replace'))
            rows = [json.loads(line.split(b' ', 1)[1]) for line in result.stdout.splitlines()
                    if line.startswith(b'ARCADIA_DECODE ')]
            if len(rows) != 1 or (version == 'after' and rows[0]['cachedAfterReleaseBytes']):
                raise RuntimeError('Missing decoder measurement or stale image')
            samples.append({'pair': pair + 1, 'provider': version, **rows[0]})
    summary = {version: {field: median(s[field] for s in samples if s['provider'] == version)
                         for field in ('peakRssBytes', 'peakGrowthBytes', 'decodedBytes', 'cachedAfterReleaseBytes')}
               for version in ('before', 'after')}
    print(f'Sigma {sigma}, median bytes', summary, flush=True)
    return {'sigma': sigma, 'medians': summary, 'samples': samples}


def main():
    flutter = shutil.which('flutter')
    if not flutter or not (ROOT / '.dart_tool/package_config.json').exists():
        raise SystemExit('Install Flutter and run flutter pub get first')
    build = [flutter, 'build', 'windows', '--release', '--no-pub', '--target']
    with tempfile.TemporaryDirectory(dir=ROOT / '.dart_tool', prefix='wallpaper-') as stage:
        directory = Path(stage)
        entry = prepare(directory)
        image = directory / 'input.png'
        data = fixture()
        image.write_bytes(data)
        try:
            subprocess.run([*build, entry], cwd=ROOT, check=True)
            if 'ArcadiaPlusMemoryBenchmark'.encode('utf-16le') not in (RUNNER / 'arcadiaplus.exe').read_bytes():
                raise RuntimeError('Expected an isolated benchmark executable')
            results = {
                'baseRevision': BASE, 'sourcePx': [SIZE, SIZE], 'encodedBytes': len(data),
                'fixtureSha256': hashlib.sha256(data).hexdigest(),
                'dartAotSha256': hashlib.sha256((RUNNER / 'data/app.so').read_bytes()).hexdigest(),
                'workloads': [measure(image, sigma) for sigma in (0, 18)],
            }
            output = ROOT / 'build/wallpaper-memory.json'
            output.write_text(json.dumps(results, indent=2) + '\n', encoding='utf-8')
            print(output, flush=True)
        finally:
            subprocess.run([*build, 'lib/main.dart'], cwd=ROOT, check=True)


if __name__ == '__main__':
    main()
