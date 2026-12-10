"""Fetch an HLS playlist and its first segment through an explicit proxy.

This checks HTTP delivery through the local inbound. Confirm the selected remote
outbound in ArcadiaPlus connection diagnostics; a successful download alone does
not establish whether the engine selected DIRECT or a proxy node.
"""

import argparse
import hashlib
import json
import re
from urllib.parse import urljoin, urlsplit
from urllib.request import ProxyHandler, Request, build_opener


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--proxy', required=True, help='ArcadiaPlus HTTP/mixed inbound URL')
    parser.add_argument('--url', default='https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
                        help='HTTPS master or media playlist')
    args = parser.parse_args()
    proxy = urlsplit(args.proxy)
    if proxy.scheme != 'http' or not proxy.hostname or not proxy.port:
        parser.error('--proxy must be an HTTP proxy URL with an explicit port')
    opener = build_opener(ProxyHandler({'https': args.proxy}))

    def fetch(url, limit, kind):
        if urlsplit(url).scheme != 'https':
            raise ValueError('Only HTTPS HLS resources are accepted')
        request = Request(url, headers={'User-Agent': 'ArcadiaPlus-HLS-Validation/1.0'})
        with opener.open(request, timeout=20) as response:
            if response.status != 200 or urlsplit(response.url).scheme != 'https':
                raise ValueError('Unexpected HLS response or HTTPS downgrade')
            data = response.read(limit + 1)
            if not data or len(data) > limit:
                raise ValueError('Empty response or resource exceeds validation limit')
            content_length = response.getheader('Content-Length')
            if content_length is not None and len(data) != int(content_length):
                raise ValueError(f'Incomplete {kind}: expected {content_length} bytes, received {len(data)}')
            record = {'resource': kind, 'host': urlsplit(response.url).hostname, 'bytes': len(data)}
            if kind != 'key':
                record['sha256'] = hashlib.sha256(data).hexdigest()
            print(json.dumps(record))
            return response.url, data

    url = args.url
    for _ in range(4):
        url, data = fetch(url, 1024 * 1024, 'playlist')
        manifest = data.decode('utf-8-sig')
        if not manifest.startswith('#EXTM3U'):
            raise ValueError('Expected an HLS manifest')
        for line in map(str.strip, manifest.splitlines()):
            if line.startswith(('#EXT-X-KEY:', '#EXT-X-SESSION-KEY:', '#EXT-X-MAP:')):
                uri = re.search(r'(?:[:,])URI="([^"]+)"', line)
                if uri:
                    kind = 'init' if line.startswith('#EXT-X-MAP:') else 'key'
                    fetch(urljoin(url, uri[1]), 16 * 1024 * 1024 if kind == 'init' else 65536, kind)
            elif line and not line.startswith('#'):
                url = urljoin(url, line)
                if '#EXT-X-STREAM-INF:' not in manifest:
                    fetch(url, 16 * 1024 * 1024, 'segment')
                    return
                break
        else:
            raise ValueError('Manifest has no media resources')
    raise ValueError('Too many nested playlists')


if __name__ == '__main__':
    main()
