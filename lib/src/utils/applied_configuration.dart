import 'dart:convert';
import 'dart:io' show File, GZipCodec;

import 'package:crypto/crypto.dart';

import '../services/config_converter.dart';
import '../services/ip_probe_client.dart';

/// Keeps configuration identity, database requirements and the local probe endpoint.
final class AppliedConfiguration {
  const AppliedConfiguration.fromFingerprint(
    this._fingerprint, {
    this.probeListener,
  }) : _rollback = null,
       _needsGeoIp = true;

  AppliedConfiguration(String source, {bool keepRollback = false})
    : this._(jsonDecode(source), _snapshot(source, keepRollback));

  /// Serialize once in the conversion isolate. Only the exact wire string and
  /// the small snapshot cross back to the UI, never the full configuration tree.
  static (String, AppliedConfiguration) encode(
    Map<String, dynamic> config, {
    required bool keepRollback,
  }) {
    final source = jsonEncode(config);
    return (
      source,
      AppliedConfiguration._(config, _snapshot(source, keepRollback)),
    );
  }

  AppliedConfiguration._(Map config, (String, List<int>?) snapshot)
    : _fingerprint = snapshot.$1,
      _rollback = snapshot.$2,
      _needsGeoIp = _requiresDatabase(config),
      probeListener = _listener(config);

  final String _fingerprint;
  final List<int>? _rollback;
  final bool _needsGeoIp;
  final ProbeListener? probeListener;

  // Earlier routers discover files at construction and reuse the same manager
  // on reload. They must see the database even for an initially local profile.
  static bool supportsLazyGeoIp(String version) =>
      ConfigConverter.supportsCorduit048(version);

  bool needsGeoIp(String version) => !supportsLazyGeoIp(version) || _needsGeoIp;

  /// Validation can inspect the wire document without retaining a snapshot.
  static bool requiresGeoIp(String source) =>
      _requiresDatabase(jsonDecode(source));

  static bool _requiresDatabase(Map config) {
    if (ConfigConverter.dnsNeedsGeoIp(config['dns'])) return true;
    final rules = config['rules'];
    // An empty top-level table enables automatic country bypass.
    if (rules is! List || rules.isEmpty || _usesGeo(rules, 0)) return true;
    final tables = config['sub_rules'] ?? config['sub-rules'];
    return tables is Map &&
        tables.values.any((table) => table is! List || _usesGeo(table, 0));
  }

  static bool _usesGeo(List rules, int depth) {
    // Let the native validator diagnose malformed or excessively nested input.
    if (depth >= 32) return true;
    for (final rule in rules) {
      if (rule is! Map) return true;
      final kind = rule[depth == 0 ? 'rule_type' : 'type'];
      if (kind is! String) return true;
      switch (kind.trim().toLowerCase()) {
        case 'geosite':
          // Raw GEOSITE initializes the shared database manager too.
          return true;
        case 'geoip':
          final code = rule['payload'];
          if (code is! String ||
              !const {'LAN', 'PRIVATE'}.contains(code.toUpperCase())) {
            return true;
          }
      }
      final children = rule['rules'];
      if (children is List && _usesGeo(children, depth + 1)) return true;
    }
    return false;
  }

  String? get rollbackSource =>
      _rollback == null ? null : utf8.decode(GZipCodec().decode(_rollback));

  /// Stream the exact UTF-8 document to the extension without materializing a
  /// second JSON string. A failed write leaves the previous file untouched.
  Future<void> writeRollback(File destination) async {
    final bytes = _rollback;
    if (bytes == null) throw StateError('No retained configuration');
    final staging = File('${destination.path}.tmp');
    try {
      final output = staging.openWrite();
      try {
        await output.addStream(
          Stream.value(bytes).transform(GZipCodec().decoder),
        );
        await output.flush();
      } finally {
        await output.close();
      }
      await staging.rename(destination.path);
    } catch (_) {
      if (await staging.exists()) await staging.delete();
      rethrow;
    }
  }

  static ProbeListener? _listener(Map config) {
    final inbounds = (config['inbounds'] as List? ?? const []).whereType<Map>();
    final auth = (config['general']?['authentication'] as List?)
        ?.whereType<Map>()
        .firstOrNull;
    for (final kind in ['mixed', 'http']) {
      for (final inbound in inbounds) {
        if ((inbound['inbound_type'] ?? inbound['type']) == kind &&
            inbound['port'] is int &&
            inbound['port'] > 0) {
          return (
            host: inbound['listen'] as String? ?? '127.0.0.1',
            port: inbound['port'] as int,
            user: auth?['username'] as String?,
            password: auth?['password'] as String?,
          );
        }
      }
    }
    return null;
  }

  bool matchesFingerprint(String digest) => _fingerprint == digest;

  bool sameAs(AppliedConfiguration? other) =>
      _fingerprint == other?._fingerprint;

  bool matches(String candidate) => matchesFingerprint(fingerprint(candidate));

  static String fingerprint(String source) => _snapshot(source, false).$1;

  /// Hash and optionally compress the wire text in one UTF-8 pass. The encoder
  /// reuses its buffer, including for documents containing multi-byte text.
  static (String, List<int>?) _snapshot(String source, bool keepRollback) {
    final digest = _DigestResult();
    final hash = sha256.startChunkedConversion(digest);
    List<int>? compressed;
    final sink = keepRollback
        ? _SnapshotBytes(
            hash,
            GZipCodec(level: 1).encoder.startChunkedConversion(
              ByteConversionSink.withCallback((bytes) => compressed = bytes),
            ),
          )
        : hash;
    utf8.encoder.startChunkedConversion(sink)
      ..add(source)
      ..close();
    return (digest.value.toString(), compressed);
  }
}

class _DigestResult implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest digest) => value = digest;

  @override
  void close() {}
}

class _SnapshotBytes extends ByteConversionSink {
  _SnapshotBytes(this.hash, this.gzip);

  final ByteConversionSink hash;
  final ByteConversionSink gzip;

  @override
  void add(List<int> bytes) => addSlice(bytes, 0, bytes.length, false);

  @override
  void addSlice(List<int> bytes, int start, int end, bool isLast) {
    hash.addSlice(bytes, start, end, false);
    gzip.addSlice(bytes, start, end, false);
  }

  @override
  void close() {
    hash.close();
    gzip.close();
  }
}
