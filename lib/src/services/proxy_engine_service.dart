import 'package:flutter/foundation.dart';
import 'package:arcadiaplus/src/rust/api.dart' as rust_api;
import 'package:arcadiaplus/src/rust/types.dart' show ProxyGroupDto;
import 'package:arcadiaplus/src/services/native_core_service.dart';
import 'package:arcadiaplus/src/services/ohos_vpn_client.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/serial_task_queue.dart';

/// The node controller depends on this boundary, not on FFI initialization.
abstract interface class ProxyEngine implements Listenable {
  bool get isReady;
  bool supportsProfile(String? profileId);
  Future<T> transaction<T>(Future<T> Function(ProxyEngine engine) action);
  Future<List<ProxyGroupDto>> groups();
  Future<bool> select(String group, String proxy);
  Future<String?> selected(String group);
  Future<int> measure(String proxy, String url, {int timeoutMs = 5000});
}

final class LatencyProbeFailure implements Exception {
  const LatencyProbeFailure(this.code);
  final String code;

  @override
  String toString() => code;
}

class NativeProxyEngine implements ProxyEngine {
  const NativeProxyEngine() : _client = null;
  const NativeProxyEngine._bound(this._client);

  final OhosVpnClient? _client;

  @override
  bool get isReady =>
      NativeCoreService.instance.isReady &&
      (_client == null ||
          identical(_client, PlatformProxyService.instance.ohosClient));
  @override
  bool supportsProfile(String? profileId) => true;
  @override
  Future<T> transaction<T>(Future<T> Function(ProxyEngine engine) action) =>
      action(this);
  @override
  void addListener(VoidCallback listener) =>
      NativeCoreService.instance.addListener(listener);
  @override
  void removeListener(VoidCallback listener) =>
      NativeCoreService.instance.removeListener(listener);
  @override
  Future<List<ProxyGroupDto>> groups() => rust_api.getProxyGroups();
  @override
  Future<bool> select(String group, String proxy) async {
    final client = _client;
    if (client != null) return await client.selector(group, proxy) == proxy;
    return rust_api.selectProxyInGroup(groupName: group, proxyName: proxy);
  }

  @override
  Future<String?> selected(String group) {
    final client = _client;
    if (client != null) return client.selector(group);
    return rust_api.getSelectedProxyInGroup(groupName: group);
  }

  @override
  Future<int> measure(String proxy, String url, {int timeoutMs = 5000}) async {
    final client = _client;
    try {
      if (client != null) {
        return await client.measureLatency(proxy, url, timeoutMs);
      }
      return (await rust_api.testProxyLatencyDto(
        tag: proxy,
        testUrl: url,
        timeoutMs: BigInt.from(timeoutMs),
      )).toInt();
    } catch (error) {
      throw LatencyProbeFailure(switch (error) {
        String() => error,
        StateError(:final message) => message,
        _ => 'unavailable',
      });
    }
  }
}

/// Library availability and configured routing state have separate lifetimes.
/// Configuration replacement and selection transactions share one queue, so a
/// failed selection can never roll back into a newly installed configuration.
class ConfiguredProxyEngine extends ChangeNotifier implements ProxyEngine {
  ConfiguredProxyEngine(this._native);

  static final instance = ConfiguredProxyEngine(const NativeProxyEngine());
  final ProxyEngine _native;
  final _operations = SerialTaskQueue();
  bool _configured = false;
  String? _profileId;
  NativeProxyEngine? _vpn;
  String? _vpnProfileId;
  ProxyEngine get _target => _vpn ?? _native;

  @override
  bool get isReady =>
      _vpn?.isReady ??
      (hasLocalEngine &&
          (!PlatformUtils.isOHOS ||
              PlatformProxyService.instance.ohosClient == null));
  @override
  bool supportsProfile(String? profileId) =>
      isReady && (_vpn == null ? _profileId : _vpnProfileId) == profileId;

  bool get hasLocalEngine => _configured && _native.isReady;

  void bindVpn(OhosVpnClient? client, String? profileId) {
    if (identical(_vpn?._client, client) && _vpnProfileId == profileId) return;
    _vpn = client == null ? null : NativeProxyEngine._bound(client);
    _vpnProfileId = profileId;
    notifyListeners();
  }

  Future<void> configure(
    String? profileId,
    Future<void> Function(ProxyEngine native) install,
  ) => _operations.run(() async {
    _configured = false;
    notifyListeners();
    try {
      await install(_native);
      _profileId = profileId;
      _configured = true;
    } finally {
      notifyListeners();
    }
  });

  Future<void> stop(Future<void> Function() shutdown) =>
      _operations.run(() async {
        _configured = false;
        notifyListeners();
        await shutdown();
      });

  /// A stale mobile stop can be refused by the service owning the engine.
  /// Keep the current configuration available if that happens.
  Future<bool> stopIf(Future<bool> Function() shutdown) =>
      _operations.run(() async {
        if (!await shutdown()) return false;
        _configured = false;
        notifyListeners();
        return true;
      });

  @override
  Future<T> transaction<T>(Future<T> Function(ProxyEngine engine) action) =>
      _operations.run(
        () => isReady ? _target.transaction(action) : action(this),
      );

  void _requireReady() {
    if (!isReady) throw StateError('No configured proxy engine');
  }

  @override
  Future<List<ProxyGroupDto>> groups() {
    _requireReady();
    return _native.groups();
  }

  @override
  Future<bool> select(String group, String proxy) {
    _requireReady();
    return _target.select(group, proxy);
  }

  @override
  Future<String?> selected(String group) {
    _requireReady();
    return _target.selected(group);
  }

  @override
  Future<int> measure(String proxy, String url, {int timeoutMs = 5000}) {
    _requireReady();
    return _target.measure(proxy, url, timeoutMs: timeoutMs);
  }
}
