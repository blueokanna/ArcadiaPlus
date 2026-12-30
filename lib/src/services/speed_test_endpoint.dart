/// A public LibreSpeed node or an HTTPS mirror with byte-range support.
final class SpeedTestEndpoint {
  const SpeedTestEndpoint.libreSpeed(
    this.id,
    this.name,
    this.url,
    this.country, {
    this.supportsUpload = true,
  }) : rangeDownload = false;

  const SpeedTestEndpoint.mirror(this.id, this.name, this.url, this.country)
    : supportsUpload = false,
      rangeDownload = true;

  static const automatic = 'auto';
  static const custom = 'custom';

  // Public LibreSpeed nodes published for the web and CLI clients. The two
  // mirrors supply bounded download samples when a full test node is unreachable.
  static const public = [
    SpeedTestEndpoint.libreSpeed(
      'prague',
      'CESNET · Prague',
      'https://speedtest.cesnet.cz/backend/',
      'CZ',
    ),
    SpeedTestEndpoint.libreSpeed(
      'tokyo',
      'A573 · Tokyo',
      'https://librespeed.a573.net/backend/',
      'JP',
    ),
    SpeedTestEndpoint.libreSpeed(
      'new-york',
      'Clouvider · New York',
      'https://nyc.speedtest.clouvider.net/backend/',
      'US',
    ),
    SpeedTestEndpoint.libreSpeed(
      'intercon',
      'Intercon · Voronezh',
      'https://speedtest.intercon.ru/backend/',
      'RU',
      supportsUpload: false,
    ),
    SpeedTestEndpoint.mirror(
      'aliyun',
      'Aliyun Open Source Mirror',
      'https://mirrors.aliyun.com/debian/ls-lR.gz',
      'CN',
    ),
    SpeedTestEndpoint.mirror(
      'tuna',
      'Tsinghua Open Source Mirror',
      'https://mirrors.tuna.tsinghua.edu.cn/debian/ls-lR.gz',
      'CN',
    ),
  ];

  final String id, name, url, country;
  final bool supportsUpload, rangeDownload;

  Uri get base => Uri.parse(url);

  static SpeedTestEndpoint? customServer(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535)) ||
        text.length > 512 ||
        RegExp(r'[\x00-\x20\x7f-\x9f\\]').hasMatch(text) ||
        uri.pathSegments.any(
          (segment) => segment.contains('/') || segment.contains('\\'),
        )) {
      throw const FormatException('Expected a LibreSpeed HTTPS base URL.');
    }
    final base = uri.path.endsWith('/')
        ? uri
        : uri.replace(pathSegments: [...uri.pathSegments, '']);
    return SpeedTestEndpoint.libreSpeed(
      custom,
      uri.authority,
      base.toString(),
      '',
    );
  }

  static SpeedTestEndpoint? savedCustomServer(String input) {
    try {
      return customServer(input);
    } on FormatException {
      return null;
    }
  }
}
