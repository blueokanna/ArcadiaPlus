import 'dart:convert';
import 'dart:io' show GZipCodec;

import 'package:crypto/crypto.dart';

import '../services/ip_probe_client.dart';

/// Keeps configuration identity and the local probe endpoint.
final class AppliedConfiguration {
  const AppliedConfiguration.fromFingerprint(
    this._fingerprint, {
    this.probeListener,
  }) : retainedSource = null,
       _rollback = null;

  AppliedConfiguration(
    String source, {
    bool retainSource = false,
    bool keepRollback = false,
  }) : this._(source, utf8.encode(source), retainSource, keepRollback);

  AppliedConfiguration._(
    String source,
    List<int> bytes,
    bool retainSource,
    bool keepRollback,
  ) : _fingerprint = sha256.convert(bytes).toString(),
      retainedSource = retainSource ? source : null,
      _rollback = keepRollback ? GZipCodec(level: 1).encode(bytes) : null,
      probeListener = _listener(jsonDecode(source));

  final String _fingerprint;
  final String? retainedSource;
  final List<int>? _rollback;
  final ProbeListener? probeListener;

  String? get rollbackSource =>
      _rollback == null ? null : utf8.decode(GZipCodec().decode(_rollback));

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

  bool matches(String candidate) => _fingerprint == fingerprint(candidate);

  static String fingerprint(String source) =>
      sha256.convert(utf8.encode(source)).toString();
}
