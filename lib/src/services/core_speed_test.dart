import 'dart:async';

import '../rust/api.dart' as api;
import '../rust/types.dart' show SpeedMeasurement;
import 'exit_ip_service.dart';
import 'network_speed_test.dart';
import 'ohos_vpn_client.dart';

/// A probe owns its own cancellation token, including during native startup.
abstract interface class CoreSpeedTest {
  Future<SpeedTestReading> measure(String? tag);
  void cancel();
}

/// A VPN session lives in another process. Keep the original client even
/// during teardown so a late cancellation cannot reach a new session.
final class VpnSpeedTest implements CoreSpeedTest {
  VpnSpeedTest(this.client);
  final OhosVpnClient client;
  String? _ticket;
  bool _started = false;
  bool _cancelled = false;

  @override
  void cancel() {
    _cancelled = true;
    final ticket = _ticket;
    _ticket = null;
    if (ticket != null) {
      // An extension that has already exited no longer has a probe to cancel.
      unawaited(client.cancelSpeed(ticket).catchError((Object _) {}));
    }
  }

  @override
  Future<SpeedTestReading> measure(String? tag) async {
    if (_started || _cancelled) throw StateError('Inactive VPN speed test');
    _started = true;
    final ticket = _ticket = await client.prepareSpeed(tag);
    try {
      if (_cancelled) throw StateError('Cancelled VPN speed test');
      final result = await client.measureSpeed(ticket, tag);
      _ticket = null;
      if (_cancelled) throw StateError('Cancelled VPN speed test');
      return CorduitSpeedTest.reading(result, tag);
    } finally {
      // Also release a reservation if dispatch failed or its reply timed out.
      if (_ticket != null) cancel();
    }
  }
}

final class CorduitSpeedTest implements CoreSpeedTest {
  final _probe = api.SpeedProbe();
  bool _started = false;
  bool _cancelled = false;
  bool _disposed = false;

  @override
  void cancel() {
    if (_disposed || _cancelled) return;
    _cancelled = true;
    _probe.cancel();
    if (!_started) _dispose();
  }

  void _dispose() {
    _disposed = true;
    _probe.dispose();
  }

  @override
  Future<SpeedTestReading> measure(String? tag) async {
    if (_started || _cancelled) throw StateError('Inactive speed test');
    _started = true;
    try {
      final result = await _probe.measure(tag: tag);
      if (_cancelled) throw StateError('Cancelled speed test');
      return reading(result, tag);
    } finally {
      _dispose();
    }
  }

  static SpeedTestReading reading(SpeedMeasurement result, String? tag) {
    if (result.tag != tag ||
        result.downloadBytes != BigInt.from(8 << 20) ||
        result.uploadBytes != BigInt.from(2 << 20) ||
        result.serverOperator.trim().isEmpty ||
        !result.downloadMbps.isFinite ||
        result.downloadMbps <= 0 ||
        !result.uploadMbps.isFinite ||
        result.uploadMbps <= 0 ||
        !result.latencyMs.isFinite ||
        result.latencyMs < 0 ||
        result.latencyMs > 45000) {
      throw const FormatException('Incomplete speed measurement');
    }
    return SpeedTestReading(
      SpeedTestPhase.complete,
      tag: result.tag,
      site: [
        result.serverOperator,
        ?result.serverCity,
        ?result.colo,
      ].join(' · '),
      latency: Duration(microseconds: (result.latencyMs * 1000).round()),
      downloadMbps: result.downloadMbps,
      uploadMbps: result.uploadMbps,
      identity: (
        sameServer: true,
        report: ExitIpReport.parse({
          'ip': result.ip,
          'organization': result.isp,
          'city': result.city,
        }, source: result.serverOperator),
      ),
    );
  }
}
