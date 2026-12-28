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
  Future<int> measure(String proxy, String url);
}

class NativeProxyEngine implements ProxyEngine {
  const NativeProxyEngine() : _bound = false, _client = null;
  const NativeProxyEngine._bound(this._client) : _bound = true;

  final bool _bound;
  final OhosVpnClient? _client;
  OhosVpnClient? get _current =>
      PlatformUtils.isOHOS ? PlatformProxyService.instance.ohosClient : null;
  OhosVpnClient? get _target => _bound ? _client : _current;

  @override
  bool get isReady =>
      NativeCoreService.instance.isReady &&
      (!_bound || identical(_client, _current));
  @override
  bool supportsProfile(String? profileId) => true;
  @override
  Future<T> transaction<T>(Future<T> Function(ProxyEngine engine) action) =>
      action(
        _bound || !PlatformUtils.isOHOS
            ? this
            : NativeProxyEngine._bound(_current),
      );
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
    final client = _target;
    if (client != null) return await client.selector(group, proxy) == proxy;
    return rust_api.selectProxyInGroup(groupName: group, proxyName: proxy);
  }

  @override
  Future<String?> selected(String group) {
    final client = _target;
    if (client != null) return client.selector(group);
    return rust_api.getSelectedProxyInGroup(groupName: group);
  }

  @override
  Future<int> measure(String proxy, String url) async =>
      (await rust_api.testProxyLatencyDto(
        tag: proxy,
        testUrl: url,
        timeoutMs: BigInt.from(5000),
      )).toInt();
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

  @override
  bool get isReady => _configured && _native.isReady;
  @override
  bool supportsProfile(String? profileId) => isReady && _profileId == profileId;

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
        () => isReady ? _native.transaction(action) : action(this),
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
    return _native.select(group, proxy);
  }

  @override
  Future<String?> selected(String group) {
    _requireReady();
    return _native.selected(group);
  }

  @override
  Future<int> measure(String proxy, String url) {
    _requireReady();
    return _native.measure(proxy, url);
  }
}
