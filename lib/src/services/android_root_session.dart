import 'package:flutter/foundation.dart';

typedef RootStatus = Map<Object?, Object?>;

/// The platform owns the rules and listener. Dart owns the user's preference
/// and serializes capture changes with ordinary VPN operations.
final class AndroidRootSession {
  AndroidRootSession(this._invoke, this._changed);

  final Future<RootStatus?> Function(String method, {bool protectDns}) _invoke;
  final VoidCallback _changed;
  bool ready = false;
  bool ebpf = false;
  bool protectedDns = false;
  String? fingerprint;
  bool active = false;
  bool requested = false;
  bool cleanupPending = false;
  bool switching = false;
  String? reason;

  bool get hasResources => active || cleanupPending;
  bool get handlesVpnDisconnect => switching || hasResources;

  void _accept(RootStatus status) {
    ready = status['ready'] == true;
    ebpf = ready && status['ebpf'] == true;
    active = status['active'] == true && ready;
    protectedDns = active && status['protectDns'] == true;
    fingerprint = active ? status['fingerprint'] as String? : null;
    cleanupPending =
        status['cleanupPending'] == true ||
        (!ready && status['active'] == true);
    reason = status['reason']?.toString();
    if (active) requested = true;
    _changed();
  }

  Future<bool> _read(String method, {bool protectDns = false}) async {
    try {
      final result = await _invoke(method, protectDns: protectDns);
      if (result == null ||
          result['ready'] is! bool ||
          result['active'] is! bool ||
          result['cleanupPending'] is! bool) {
        throw StateError('Incomplete Android root status');
      }
      // An idle snapshot is not a fresh permission check.
      if (method == 'rootStatus' &&
          result['active'] == false &&
          result['cleanupPending'] == false) {
        if (hasResources) _accept({...result, 'ready': false});
      } else {
        _accept(result);
      }
      return true;
    } catch (error) {
      // A missing reply can follow a committed native transaction.
      cleanupPending = hasResources || method == 'startRootBackend';
      active = false;
      protectedDns = false;
      ebpf = false;
      fingerprint = null;
      ready = false;
      reason = error.toString();
      _changed();
      return false;
    }
  }

  Future<void> refresh() async {
    if (cleanupPending) return;
    ready = false;
    _changed();
    await _read('rootCapability');
  }

  Future<bool> adopt() async {
    await _read('rootStatus');
    return hasResources;
  }

  Future<bool> start({bool protectDns = false}) async {
    if (!requested || cleanupPending) return false;
    if (await _read('startRootBackend', protectDns: protectDns) &&
        active &&
        !cleanupPending &&
        protectDns == protectedDns) {
      return true;
    }
    if (active && protectedDns != protectDns) {
      reason = 'Root DNS protection was not confirmed';
    }
    if (hasResources) {
      final failure = reason;
      if (await stop()) reason = failure;
    }
    _changed();
    return false;
  }

  Future<bool> stop() async {
    if (!hasResources) return true;
    return await _read('stopRootBackend') && !hasResources;
  }

  Future<bool> setEnabled(
    bool enabled, {
    required bool vpnEnabled,
    bool protectDns = false,
    required Future<bool> Function() engineRunning,
    required Future<bool> Function() stopVpn,
    required Future<bool> Function() restoreVpn,
  }) async {
    final previouslyRequested = requested;
    switching = true;
    _changed();
    try {
      if (!enabled) {
        requested = false;
        final restore = hasResources && !vpnEnabled;
        if (!await stop()) return false;
        if (restore && await engineRunning()) return await restoreVpn();
        return true;
      }

      // Permission may have been revoked since the settings page opened.
      await refresh();
      if (!ready || cleanupPending) return false;
      if (!await engineRunning()) {
        requested = !vpnEnabled;
        return requested;
      }
      if (vpnEnabled && !await stopVpn()) return false;
      requested = true;
      if (await start(protectDns: protectDns)) return true;
      requested = previouslyRequested;
      if (vpnEnabled && !hasResources) await restoreVpn();
      return false;
    } catch (error) {
      requested = enabled && previouslyRequested;
      reason = error.toString();
      return false;
    } finally {
      switching = false;
      _changed();
    }
  }
}
