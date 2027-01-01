"""Recompute Android navigation measurements from the published PNG crops."""

import hashlib
import json
from pathlib import Path
from statistics import median
import struct
import subprocess


ROOT = Path(__file__).resolve().parents[1]
RECORD = ROOT / 'docs/benchmarks/2026-12-29-navigation-effects.json'
PHONE_RECORD = ROOT / 'docs/benchmarks/2027-01-01-import-and-glass.json'
IMAGES = ROOT / 'docs/images/navigation'


def check(actual, expected, label):
    if actual != expected:
        raise ValueError(f'{label}: expected {expected}, measured {actual}')


class Capture:
    def __init__(self, entry, size):
        path = (ROOT / entry['file']).resolve()
        if path.parent != IMAGES.resolve() or path.suffix != '.png':
            raise ValueError('Expected a navigation PNG in the gallery')
        png = path.read_bytes()
        check(hashlib.sha256(png).hexdigest(), entry['sha256'], path.name)
        check(png[:8], b'\x89PNG\r\n\x1a\n', 'PNG signature')
        self.width, self.height = struct.unpack_from('>II', png, 16)
        check((self.width, self.height), tuple(size), 'PNG dimensions')
        self.rgb = subprocess.check_output([
            'ffmpeg', '-v', 'error', '-f', 'image2pipe', '-c:v', 'png', '-i', 'pipe:0',
            '-frames:v', '1', '-pix_fmt', 'rgb24', '-f', 'rawvideo', 'pipe:1',
        ], input=png, timeout=20)
        check(len(self.rgb), 3 * self.width * self.height, 'Decoded byte count')

    def rows(self, rect, dx=0, dy=0):
        x, y, width, height = rect
        x, y = x + dx, y + dy
        if not (0 < width <= self.width - x and 0 < height <= self.height - y and x >= 0 and y >= 0):
            raise ValueError(f'Region outside the published crop: {rect}')
        for row in range(y, y + height):
            start = 3 * (row * self.width + x)
            yield self.rgb[start:start + 3 * width]


def verify_finishes(pixels):
    crops = pixels['publishedCrops']
    x, y, width, height = crops['regionXYWH']
    blur = pixels['liquidBlur']
    labels = ['Liquid-Glass', 'Gaussian-blur', 'Aero-Glass', 'Solid', 'liquid-0', 'liquid-16']
    check([entry['screenshot'] for entry in crops['files']], labels, 'Preview order')
    rows = strip_regions(pixels['navigationBarRegionXYWH'], pixels['barCrops'], labels)
    bars = dict(zip(labels, rows, strict=True))
    previews = {}
    for entry in crops['files']:
        name = entry['screenshot']
        capture = Capture(entry, (width, height))
        previews[name] = b''.join(capture.rows(pixels['navigationPreviewRegionXYWH'], -x, -y))
        if name in ('liquid-0', 'liquid-16'):
            peaks = []
            for row in capture.rows(blur['sampleRegionXYWH'], -x, -y):
                channel = [r - b for r, b in zip(row[::3], row[2::3])]
                peaks.append(max(abs(a - b) for a, b in zip(channel, channel[10:])))
            check(sorted(peaks)[len(peaks) // 2], blur['sigma' + name.split('-')[1]], name)

    def compare(pair, preview, bar):
        title = ' / '.join(pair)
        for region, images, expected in [('preview', previews, preview), ('bar', bars, bar)]:
            changed = changed_pixels(*(images[name] for name in pair))
            check(changed, expected, f'{title} {region}')
            check(changed > 0, True, f'Distinct {title} {region}')
        print(title, f'{preview:,} changed preview pixels and {bar:,} changed bar pixels')

    check([pair['pair'] for pair in pixels['changedPixels']],
          [labels[i:i + 2] for i in range(3)], 'Finish comparisons')
    check(blur['sigma0'] > blur['sigma16'], True, 'Liquid Glass softens the colour transition')
    for item in pixels['changedPixels']:
        compare(item['pair'], item['preview'], item['bar'])
    compare(('liquid-0', 'liquid-16'), blur['changedPreviewPixels'], blur['changedBarPixels'])
    return bars


def verify_drag(drag):
    crops = drag['publishedCrops']
    capture = Capture(crops, crops['sizePx'])
    tx, ty, title_width, _ = crops['sourceTitleXYWH']
    nx, ny, _, height = crops['sourceNavigationXYWH']
    gap = crops['dividerPx']
    masks = {}
    check(crops['rows'], ['start', 'move1', 'move2', 'move3', 'move4', 'released', 'tapped'], 'Row order')
    for index, name in enumerate(crops['rows']):
        top = index * (height + gap)
        # The title and button coordinates refer to the original emulator screen.
        title = capture.rows((35, 90, 420, 105), -tx, top + crops['titlePaddingTopBottomPx'] - ty)
        masks[name] = bytes(g < 120 for row in title for g in row[1::3])
        changes = sum(a != b for a, b in zip(masks['start'], masks[name]))
        check(changes, drag['changedHomeTitleMaskPixels'][name], f'{name} title')
        check(changes == 0, index < 5, f'{name} still on Home')
        counts = []
        for left, upper, right, lower in drag['buttonBoundsLTRB']:
            rect = left + 8, upper + 4, right - left - 16, lower - upper - 8
            rows = capture.rows(rect, title_width + gap - nx, top - ny)
            counts.append(sum(g < 112 and b < 128 and g - r > 20 for row in rows
                              for r, g, b in zip(row[::3], row[1::3], row[2::3])))
        check(counts, drag['selectedColourCounts'][name], f'{name} button colours')
        check([i for i, count in enumerate(counts) if count], [min(index, 4)], f'{name} highlight')
    check(masks['released'] == masks['tapped'], True, 'Matching release and tap titles')
    print('Verified seven title masks and navigation highlights')


def strip_regions(region, crops, labels):
    _, _, width, height = region
    gap = crops['dividerPx']
    check(crops['rows'], labels, 'Sample order')
    size = [width, len(labels) * (height + gap) - gap]
    check(crops['sizePx'], size, 'Strip dimensions')
    capture = Capture(crops, size)
    return [b''.join(capture.rows((0, i * (height + gap), width, height)))
            for i in range(len(labels))]


def changed_pixels(first, second):
    check(len(first), len(second), 'Pixel buffer length')
    return sum(first[i:i + 3] != second[i:i + 3] for i in range(0, len(first), 3))


def measure_phone(crops):
    labels = ['solid', 'gaussian', 'aeroGlass', 'liquidGlass', 'sharp',
              'aeroSharp', 'lens', 'pressure', 'resumed']
    region = crops['barXYWH']
    _, _, width, height = region
    bars = dict(zip(labels, strip_regions(region, crops['finishes'], labels), strict=True))
    differences = {name: changed_pixels(bars['solid'], bars[name]) for name in labels[1:4]}
    check(len(set(bars[name] for name in labels[:4])), 4, 'Distinct phone finishes')
    check(bars['pressure'] == bars['solid'], True, 'Low memory fallback')
    # A few pixels on the antialiased rim may vary across frames. Check the
    # exact recorded difference as well as the match across the whole crop.
    recovered = changed_pixels(bars['resumed'], bars['liquidGlass'])
    check(recovered * 1000 < width * height, True, 'Restored Liquid Glass')

    def chroma(rgb, x, y, stride):
        start = 3 * (y * stride + x)
        return rgb[start] - rgb[start + 2]

    # The vertical boundary is at 40% width, between two button labels.
    def edge_delta(name):
        x = width * 2 // 5
        return median(abs(chroma(bars[name], x - 4, y, width) - chroma(bars[name], x + 4, y, width))
                      for y in range(height // 2 - 18, height // 2 + 19))

    blur = {}
    for finish, control in zip(labels[1:4], labels[4:7], strict=True):
        sharp, blurred = edge_delta(control), edge_delta(finish)
        check(0 < blurred < sharp * 0.6, True, f'{finish} background blur')
        blur[finish] = {'sigma0': sharp, 'sigma12': blurred}

    # Swap the two background colours and subtract, cancelling fixed highlights.
    chart = crops['refraction']
    names = ['edge', 'bend', 'middle', 'centre', 'bottom', 'lower']
    order = [name + suffix for name in names for suffix in ('', 'Rev')]
    strips = strip_regions(chart['regionXYWH'], chart, order)
    stride, rows = chart['regionXYWH'][2:]
    check(rows, height, 'Refraction crop height')
    edges = []
    for forward, reverse in zip(strips[::2], strips[1::2], strict=True):
        delta = [chroma(forward, stride // 2, y, stride) - chroma(reverse, stride // 2, y, stride)
                 for y in range(3, rows - 3)]
        check(delta[0] > 0 > delta[-1], True, 'Correct orientation of the backdrop')
        crossings = [y + 3 for y in range(1, len(delta)) if delta[y - 1] >= 0 > delta[y]]
        check(len(crossings), 1, 'Single horizontal boundary')
        edges.append(crossings[0])
    straight, bent = edges[::2], edges[1::2]
    check(straight, [round(height * f) for f in (.18, .5, .82)], 'Unfiltered positions')
    check(bent[0] < straight[0] and bent[2] > straight[2] and abs(bent[1] - straight[1]) <= 1,
          True, 'Outward refraction at both rims')
    return {'changedFromSolid': differences, 'changedAfterRecovery': recovered,
            'redMinusBlueEdgeDelta': blur,
            'straightRows': straight, 'refractedRows': bent}


def verify_scroll(emulator, bars):
    scroll = emulator['scrollAndTrim']
    check(scroll['regionXYWH'], emulator['pixelChecks']['navigationBarRegionXYWH'], 'Bar region')
    regions = strip_regions(scroll['regionXYWH'], scroll['publishedCrops'], [
        'Liquid-Glass', 'in-motion', 'during-scroll', 'after-scroll', 'memory-low',
        'memory-recovered', 'Solid', 'picker-return', 'imported',
    ])

    def difference(a, b):
        return changed_pixels(regions[a], regions[b])

    for index, name in [(0, 'Liquid-Glass'), (6, 'Solid')]:
        check(changed_pixels(regions[index], bars[name]), 0, f'{name} scroll reference')
    for a, b, field in [(0, 1, 'changedDuringSwipe'), (1, 6, 'swipeDifferenceFromSolid'),
                        (0, 2, 'changedAfterScrollingDown'), (0, 3, 'changedAfterReturningToTop'),
                        (3, 6, 'differenceFromSolid'), (0, 4, 'changedAfterTrim'),
                        (4, 6, 'trimDifferenceFromSolid'), (0, 5, 'changedAfterRecovery')]:
        check(difference(a, b), scroll[field], field)
    check(difference(7, 8), emulator['pickerReturn']['navigationChangedAfter11Seconds'], 'Picker return')
    check(scroll['changedDuringSwipe'] > 0 and scroll['swipeDifferenceFromSolid'] > 0,
          True, 'Changing translucent backdrop')
    check(scroll['trimDifferenceFromSolid'] < scroll['swipeDifferenceFromSolid'], True, 'Memory warning')
    check(scroll['changedAfterReturningToTop'], 0, 'Return to top')
    check(scroll['changedAfterRecovery'], 0, 'Recovery')
    check(emulator['pickerReturn']['navigationChangedAfter11Seconds'], 0, 'Stable picker return')
    print('Verified scrolling, memory warning, recovery and picker return on', emulator['impellerBackend'])


if __name__ == '__main__':
    validation = json.loads(RECORD.read_text(encoding='utf-8'))['validation']
    emulator = validation['androidX64']['emulator']
    for build, backend in [('androidX64', 'OpenGLES'), ('androidVulkanProfile', 'Vulkan')]:
        device = validation[build]['emulator']
        check(device['impellerBackend'], backend, f'{build} backend')
        bars = verify_finishes(device['pixelChecks'])
        verify_scroll(device, bars)
    verify_drag(emulator['navigationDrag'])
    earlier = validation['previousBuilds']['androidX64BeforeTrimFix']['pickerReturn']
    check(earlier['regionXYWH'], emulator['scrollAndTrim']['regionXYWH'], 'Same sample area')
    pair = strip_regions(earlier['regionXYWH'], earlier['publishedCrops'], ['picker-return', 'imported'])
    check(changed_pixels(*pair), earlier['navigationChangedAfter11Seconds'], 'Previous picker return')
    print('Verified file picker comparison across both Release builds')
    phone = json.loads(PHONE_RECORD.read_bytes())['phone']
    check(measure_phone(phone['crops']), phone['measurements'], 'PLK110 navigation')
    print('Verified PLK110 blur, refraction, memory warning and recovery')
