import 'dart:convert';
import 'dart:io' show File, GZipCodec;

import 'package:crypto/crypto.dart';

import '../services/ip_probe_client.dart';

/// Keeps configuration identity and the local probe endpoint.
final class AppliedConfiguration {
  const AppliedConfiguration.fromFingerprint(
    this._fingerprint, {
    this.probeListener,
  }) : _rollback = null;

  AppliedConfiguration(String source, {bool keepRollback = false})
    : this._(source, utf8.encode(source), keepRollback);

  AppliedConfiguration._(String source, List<int> bytes, bool keepRollback)
    : _fingerprint = sha256.convert(bytes).toString(),
      _rollback = keepRollback ? GZipCodec(level: 1).encode(bytes) : null,
      probeListener = _listener(jsonDecode(source));

  final String _fingerprint;
  final List<int>? _rollback;
  final ProbeListener? probeListener;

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

  bool matches(String candidate) => matchesFingerprint(fingerprint(candidate));

  static String fingerprint(String source) =>
      sha256.convert(utf8.encode(source)).toString();
}
