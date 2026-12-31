import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'exit_ip_service.dart';
import 'speed_test_endpoint.dart';

enum SpeedTestPhase {
  idle,
  connecting,
  measuring,
  downloading,
  uploading,
  identifying,
  complete,
  unavailable,
  memoryLimit,
  cancelled,
}

typedef SpeedTestIdentity = ({ExitIpReport report, bool sameServer});

enum SpeedPath { direct, proxy, current }

final class SpeedTestReading {
  const SpeedTestReading(
    this.phase, {
    this.server,
    this.latency,
    this.downloadMbps,
    this.uploadMbps,
    this.identity,
    this.tag,
    this.site,
  });

  final SpeedTestPhase phase;
  final SpeedTestEndpoint? server;
  final Duration? latency;
  final double? downloadMbps, uploadMbps;
  final SpeedTestIdentity? identity;
  final String? tag, site;
}

/// Probe latency first, then compare short downloads without competing for
/// bandwidth. The samples and final transfer share the same time and byte limits.
final class NetworkSpeedTest {
  NetworkSpeedTest({
    required this.createClient,
    required this.hasHeadroom,
    this.parallelProbes = 3,
  });

  static const downloadLimitBytes = 12 << 20;
  static const uploadLimitBytes = 4 << 20;
  static const _downloadFloor = 8 << 10;
  static const _sampleBytes = 1 << 20;
  static const _sampleTimeout = Duration(seconds: 2);
  static const _downloadTimeout = Duration(seconds: 7);
  static const _uploadSeed = 64 << 10;
  static const _total = Duration(seconds: 29);
  // Allow time for the HTTPS response after the three-second connect limit.
  // Every request still shares the transfer's overall deadline.
  static const _identifyTimeout = Duration(seconds: 4);
  static final _range = RegExp(r'^bytes 0-(\d+)/(\d+)$');
  static final _firstToken = RegExp(r'^([^\s]+)');

  final HttpClient Function() createClient;
  final bool Function() hasHeadroom;
  final int parallelProbes;
  final _probes = <HttpClient>{};
  final _runtime = Stopwatch();
  HttpClient? _client;
  String? _origin;
  int _downloaded = 0;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    for (final client in _probes) {
      client.close(force: true);
    }
    _closeClient();
  }

  void _closeClient() {
    _client?.close(force: true);
    _client = null;
    _origin = null;
  }

  Future<void> run(
    List<SpeedTestEndpoint> candidates,
    void Function(SpeedTestReading) publish,
  ) async {
    if (_runtime.isRunning) {
      throw StateError('This speed test has already been used.');
    }
    _runtime.start();
    try {
      _checkActive();
      final ranked = await _rank(candidates, publish);
      _checkActive();
      for (final (server, latency) in ranked) {
        _checkActive();
        if (downloadLimitBytes - _downloaded < _downloadFloor ||
            _runtime.elapsed >= _total) {
          break;
        }
        publish(
          SpeedTestReading(
            SpeedTestPhase.downloading,
            server: server,
            latency: latency,
          ),
        );
        final download = await _attempt(
          () => _download(
            server,
            update: (rate) {
              publish(
                SpeedTestReading(
                  SpeedTestPhase.downloading,
                  server: server,
                  latency: latency,
                  downloadMbps: rate,
                ),
              );
            },
          ),
        );
        if (download == null) continue;
        double? upload;
        if (server.supportsUpload) {
          publish(
            SpeedTestReading(
              SpeedTestPhase.uploading,
              server: server,
              latency: latency,
              downloadMbps: download,
            ),
          );
          upload = await _attempt(() => _upload(server));
        }
        publish(
          SpeedTestReading(
            SpeedTestPhase.identifying,
            server: server,
            latency: latency,
            downloadMbps: download,
            uploadMbps: upload,
          ),
        );
        final identity = await _identity(server);
        _checkActive();
        publish(
          SpeedTestReading(
            SpeedTestPhase.complete,
            server: server,
            latency: latency,
            downloadMbps: download,
            uploadMbps: upload,
            identity: identity,
          ),
        );
        return;
      }
      publish(const SpeedTestReading(SpeedTestPhase.unavailable));
    } on _MeasurementStopped catch (stop) {
      publish(SpeedTestReading(stop.phase));
    } finally {
      _closeClient();
    }
  }

  Future<List<(SpeedTestEndpoint, Duration)>> _rank(
    List<SpeedTestEndpoint> candidates,
    void Function(SpeedTestReading) publish,
  ) async {
    final manual = candidates.length == 1;
    publish(
      SpeedTestReading(
        SpeedTestPhase.connecting,
        server: manual ? candidates.single : null,
      ),
    );
    final samples = <(int, Duration)>[];
    var next = 0;
    Future<void> worker() async {
      while (next < candidates.length && _runtime.elapsed < _total) {
        _checkActive();
        final index = next++;
        final latency = await _attempt(
          () => _ping(candidates[index], separate: !manual),
        );
        if (latency != null) samples.add((index, latency));
      }
    }

    await Future.wait(
      List.generate(
        math.min(candidates.length, parallelProbes.clamp(1, 3)),
        (_) => worker(),
      ),
    );
    int byLatency((int, Duration) a, (int, Duration) b) {
      final order = a.$2.compareTo(b.$2);
      return order != 0 ? order : a.$1.compareTo(b.$1);
    }

    samples.sort(byLatency);
    if (samples.length > 1) {
      // Compare up to three low-latency endpoints in sequence. Reserve enough
      // time for a full download, even when all latency probes ran serially.
      final rates = <int, double>{};
      for (final (index, _) in samples.take(3)) {
        if (_total - _runtime.elapsed < _sampleTimeout + _downloadTimeout) {
          break;
        }
        final rate = await _attempt(
          () => _download(candidates[index], sample: true),
        );
        _closeClient();
        // Unmeasured nodes remain eligible for fallback ahead of failed ones.
        rates[index] = rate ?? -1;
      }
      samples.sort((a, b) {
        final speed = (rates[b.$1] ?? 0).compareTo(rates[a.$1] ?? 0);
        return speed != 0 ? speed : byLatency(a, b);
      });
    }
    return [
      for (final (index, latency) in samples) (candidates[index], latency),
    ];
  }

  void _checkActive() {
    if (_cancelled) throw const _MeasurementStopped(SpeedTestPhase.cancelled);
    if (!hasHeadroom()) {
      throw const _MeasurementStopped(SpeedTestPhase.memoryLimit);
    }
  }

  Future<T?> _attempt<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on Exception catch (error) {
      _checkActive();
      if (error is IOException ||
          error is TimeoutException ||
          error is FormatException) {
        return null;
      }
      rethrow;
    }
  }

  Future<T> _usingClient<T>(
    Uri uri,
    Duration timeout,
    Future<T> Function(HttpClient) action, {
    bool separate = false,
  }) async {
    _checkActive();
    final remaining = _total - _runtime.elapsed;
    if (remaining <= Duration.zero) {
      throw TimeoutException('Speed test deadline');
    }
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@')) {
      throw const FormatException('Expected a credential-free HTTPS endpoint');
    }
    if (!separate && _origin != uri.origin) {
      _closeClient();
      _origin = uri.origin;
    }
    final client = (separate ? createClient() : (_client ??= createClient()))
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 3)
      ..maxConnectionsPerHost = 1
      ..userAgent = 'ArcadiaPlus/1.0 network-test';
    if (separate) _probes.add(client);
    try {
      final result = await action(client)
          .timeout(remaining < timeout ? remaining : timeout);
      _checkActive();
      return result;
    } catch (_) {
      if (!separate) _closeClient();
      rethrow;
    } finally {
      if (separate) {
        _probes.remove(client);
        client.close(force: true);
      }
    }
  }

  Uri _fresh(Uri uri, [Map<String, String> query = const {}]) => uri.replace(
    queryParameters: {
      ...query,
      'arcadia': '${DateTime.now().microsecondsSinceEpoch}',
    },
  );

  Future<HttpClientRequest> _request(
    HttpClient client,
    String method,
    Uri uri,
  ) async {
    _checkActive();
    return await client.openUrl(method, uri)
      ..followRedirects = false
      ..headers.set(HttpHeaders.acceptEncodingHeader, 'identity')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  }

  Future<Duration> _ping(SpeedTestEndpoint server, {required bool separate}) {
    final uri = server.rangeDownload
        ? server.base
        : _fresh(server.base.resolve('empty.php'));
    return _usingClient(uri, const Duration(milliseconds: 2800), (
      client,
    ) async {
      final clock = Stopwatch()..start();
      final request = await _request(client, 'GET', uri);
      if (server.rangeDownload) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      }
      final response = await request.close();
      final latency = clock.elapsed;
      if (server.rangeDownload) {
        _payloadLength(response, 1, range: true);
        if ((await _readBounded(response, 1)).length != 1) {
          throw const FormatException('Invalid latency payload');
        }
      } else {
        await _assertEmpty(response);
      }
      return latency;
    }, separate: separate);
  }

  Future<double?> _download(
    SpeedTestEndpoint server, {
    bool sample = false,
    void Function(double)? update,
  }) async {
    // LibreSpeed requests whole MiB. Mirror requests carry an explicit byte range.
    final remaining = downloadLimitBytes - _downloaded;
    final available = sample ? math.min(_sampleBytes, remaining) : remaining;
    final count = server.rangeDownload ? available : available >> 20 << 20;
    if (count < _downloadFloor) return null;
    final clock = Stopwatch();
    var received = 0;
    var lastUpdate = Duration.zero;
    final uri = server.rangeDownload
        ? server.base
        : _fresh(server.base.resolve('garbage.php'), {
            'ckSize': '${count >> 20}',
          });
    try {
      final timeout = sample ? _sampleTimeout : _downloadTimeout;
      await _usingClient(uri, timeout, (client) async {
        final request = await _request(client, 'GET', uri);
        if (server.rangeDownload) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${count - 1}');
        }
        final response = await request.close();
        final expected = _payloadLength(
          response,
          count,
          range: server.rangeDownload,
        );
        clock.start();
        await for (final chunk in response) {
          if (chunk.length > expected - received) {
            _downloaded += expected - received;
            throw const FormatException('Oversized download');
          }
          received += chunk.length;
          _downloaded += chunk.length;
          if (clock.elapsed - lastUpdate >= const Duration(milliseconds: 250)) {
            _checkActive();
            lastUpdate = clock.elapsed;
            update?.call(_rate(received, lastUpdate));
          }
        }
        clock.stop();
        if (received != expected) {
          throw const FormatException('Truncated download');
        }
      });
    } on TimeoutException {
      // The deadline ended a valid in-flight stream. A small or absent body
      // cannot establish a rate for this endpoint.
      clock.stop();
      if (received < _downloadFloor ||
          clock.elapsed < const Duration(milliseconds: 300)) {
        rethrow;
      }
    }
    return _rate(received, clock.elapsed);
  }

  int _payloadLength(
    HttpClientResponse response,
    int limit, {
    required bool range,
  }) {
    final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
    if (response.statusCode != (range ? 206 : 200) ||
        response.headers.contentType?.mimeType != 'application/octet-stream' ||
        (encoding != null && encoding.toLowerCase() != 'identity')) {
      throw const FormatException('Unexpected speed test response');
    }
    var expected = limit;
    if (range) {
      final match = _range.firstMatch(
        response.headers.value(HttpHeaders.contentRangeHeader) ?? '',
      );
      final end = match == null ? null : int.tryParse(match[1]!);
      final total = match == null ? null : int.tryParse(match[2]!);
      if (end == null || total == null || end >= total || end >= limit) {
        throw const FormatException('Unexpected speed test range');
      }
      expected = end + 1;
      if (expected < math.min(limit, _downloadFloor)) {
        throw const FormatException('Insufficient range');
      }
    }
    if (response.contentLength >= 0 && response.contentLength != expected) {
      throw const FormatException('Unexpected test payload length');
    }
    return expected;
  }

  Future<double> _upload(SpeedTestEndpoint server) async {
    final block = Uint8List(32 << 10);
    final random = math.Random();
    for (var index = 0; index < block.length; index++) {
      block[index] = random.nextInt(256);
    }
    final seed = await _uploadSample(server, _uploadSeed, block);
    final sample = (seed * 125000).round().clamp(
      _uploadSeed,
      uploadLimitBytes - _uploadSeed,
    );
    if (sample < 2 * _uploadSeed) return seed;
    return await _attempt(() => _uploadSample(server, sample, block)) ?? seed;
  }

  Future<double> _uploadSample(
    SpeedTestEndpoint server,
    int bytes,
    Uint8List block,
  ) {
    final uri = _fresh(server.base.resolve('empty.php'));
    return _usingClient(uri, const Duration(seconds: 5), (client) async {
      final request = await _request(client, 'POST', uri)
        ..bufferOutput = false
        ..contentLength = bytes
        ..headers.contentType = ContentType.binary;
      final clock = Stopwatch()..start();
      await request.addStream(_payload(bytes, block));
      final reply = await request.close();
      final elapsed = clock.elapsed;
      await _assertEmpty(reply);
      return _rate(bytes, elapsed);
    });
  }

  Stream<Uint8List> _payload(int bytes, Uint8List block) async* {
    for (var remaining = bytes; remaining > 0; remaining -= block.length) {
      if (_cancelled) throw const _MeasurementStopped(SpeedTestPhase.cancelled);
      yield remaining >= block.length
          ? block
          : Uint8List.sublistView(block, 0, remaining);
    }
  }

  Future<void> _assertEmpty(HttpClientResponse response) async {
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw const FormatException('Speed test endpoint rejected the request');
    }
    final data = await _readBounded(response, 512);
    if (utf8.decode(data).trim().isNotEmpty) {
      throw const FormatException('Unexpected speed test acknowledgement');
    }
  }

  Future<Uint8List> _readBounded(HttpClientResponse response, int limit) async {
    if (response.contentLength > limit) {
      throw const FormatException('Oversized test response');
    }
    final output = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (output.length + chunk.length > limit) {
        throw const FormatException('Oversized test response');
      }
      output.add(chunk);
    }
    return output.takeBytes();
  }

  Future<SpeedTestIdentity?> _identity(SpeedTestEndpoint server) async {
    ExitIpReport? first;
    if (!server.rangeDownload) {
      first = await _attempt(() async {
        final data = await _json(
          _fresh(server.base.resolve('getIP.php'), {'isp': 'true'}),
        );
        final summary = data['processedString'];
        final address = summary is String
            ? _firstToken.firstMatch(summary)?.group(1)
            : null;
        final raw = data['rawIspInfo'];
        final info = _ispFields(raw);
        return ExitIpReport.parse({
          'ip': address,
          'organization': info['isp'] ?? info['org'] ?? info['as_name'],
          'city': info['city'],
          'country': info['country_name'] ?? info['country'],
          'country_code': info['country_code'] ?? info['country'],
        }, source: server.name);
      });
      if (server.id == SpeedTestEndpoint.custom) {
        return first == null ? null : (report: first, sameServer: true);
      }
    }
    // A mirror and an IP service may use different policy routes. Preserve
    // the original observation and only enrich the same address.
    final sameServer = first != null;
    for (final url in [
      'https://api.ip.sb/geoip',
      'https://api.ipquery.io/?format=json',
    ]) {
      if (first?.organization != null && first?.location != null) break;
      final uri = Uri.parse(url);
      final report = await _attempt(
        () async => ExitIpReport.parse(await _json(uri), source: uri.host),
      );
      if (report == null) continue;
      if (first == null) {
        first = report;
        continue;
      }
      // Both reports contain validated literals. IPv6 spelling can differ
      // between providers, but the first spelling stays visible and copyable.
      if (first.ip != report.ip &&
          InternetAddress(first.ip) != InternetAddress(report.ip)) {
        continue;
      }
      if ((first.organization != null || report.organization == null) &&
          (first.location != null || report.location == null) &&
          (first.countryCode != null || report.countryCode == null)) {
        continue;
      }
      first = ExitIpReport(
        ip: first.ip,
        source: '${first.source} · ${report.source}',
        checkedAt: first.checkedAt,
        organization: first.organization ?? report.organization,
        location: first.location ?? report.location,
        countryCode: first.countryCode ?? report.countryCode,
      );
    }
    return first == null ? null : (report: first, sameServer: sameServer);
  }

  static Map<String, dynamic> _ispFields(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is String && raw.trimLeft().startsWith('{')) {
      try {
        final data = jsonDecode(raw);
        if (data is Map<String, dynamic>) return data;
      } on FormatException {
        // Some backends return a plain status string in this field.
      }
    }
    return const {};
  }

  Future<Map<String, dynamic>> _json(Uri uri) => _usingClient(
    uri,
    _identifyTimeout,
    (client) async {
      final request = await _request(client, 'GET', uri);
      final response = await request.close();
      if (response.statusCode != 200) {
        throw const FormatException('IP information unavailable');
      }
      final data = jsonDecode(utf8.decode(await _readBounded(response, 8192)));
      if (data is! Map<String, dynamic>) {
        throw const FormatException('Invalid IP information');
      }
      return data;
    },
  );

  static double _rate(int bytes, Duration duration) =>
      bytes * 8 / math.max(1, duration.inMicroseconds);
}

final class _MeasurementStopped implements Exception {
  const _MeasurementStopped(this.phase);
  final SpeedTestPhase phase;
}
