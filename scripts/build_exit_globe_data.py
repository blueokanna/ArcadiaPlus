"""Generate the dashboard's offline land grid from Natural Earth 1:110m land."""

from base64 import b64encode
from hashlib import sha256
from math import cos, radians
import json
from pathlib import Path
import sys
from textwrap import wrap


SOURCE_SHA256 = '9e0729ee253ca7d7a5c4ae9395fb1902264c5377c52e224d13dd85010e2835d9'
OUTPUT = Path(__file__).resolve().parents[1] / 'lib/src/widgets/exit_globe_land.dart'


def in_ring(x, y, ring):
    inside = False
    for (ax, ay), (bx, by) in zip(ring, ring[1:]):
        if (ay > y) != (by > y) and x < ax + (bx - ax) * (y - ay) / (by - ay):
            inside = not inside
    return inside


def main(source):
    data = Path(source).read_bytes()
    if sha256(data).hexdigest() != SOURCE_SHA256:
        raise ValueError('Expected the Natural Earth v5.1.2 ne_110m_land GeoJSON')
    polygons = []
    for feature in json.loads(data)['features']:
        outer, *holes = feature['geometry']['coordinates']
        xs, ys = zip(*outer)
        polygons.append((min(xs), min(ys), max(xs), max(ys), outer, holes))
    grid = bytearray()
    for row in range(60):
        latitude = -88.5 + row * 3
        columns = max(1, round(120 * cos(radians(latitude))))
        for col in range(columns):
            longitude = -180 + (col + 0.5) * 360 / columns
            if any(left <= longitude <= right and bottom <= latitude <= top
                   and in_ring(longitude, latitude, outer)
                   and not any(in_ring(longitude, latitude, hole) for hole in holes)
                   for left, bottom, right, top, outer, holes in polygons):
                grid.extend((row, col))
    lines = ["// Generated from Natural Earth v5.1.2 1:110m land (public domain).",
             "// Regenerate with scripts/build_exit_globe_data.py and ne_110m_land.geojson.",
             'const exitGlobeLand =']
    lines.extend(f"    '{line}'" for line in wrap(b64encode(grid).decode(), 72))
    lines[-1] += ';'
    OUTPUT.write_text('\n'.join(lines) + '\n', encoding='utf-8', newline='\n')
    print(f'{len(grid) // 2} land points, {len(grid)} bytes')


if __name__ == '__main__':
    main(sys.argv[1])
