import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../utils/app_lifecycle.dart';
import '../utils/app_memory_policy.dart';
import '../rust/api.dart' as api;
import 'core_speed_test.dart';
import 'dashboard_services.dart';
import 'ip_probe_client.dart';
import 'network_speed_test.dart';
import 'ohos_vpn_client.dart';
import 'platform_proxy_service.dart' show ProxyMode;
import 'proxy_selection_events.dart';
import 'speed_test_endpoint.dart';

export 'dashboard_services.dart';

typedef DashboardProbeRoute = ({
  bool proxy,
  ProbeListener? listener,
  ProxyMode mode,
});

/// Shares one network activity between the dashboard's on-demand controls.
/// The controller is owned by Home, so scrolling does not restart a test.
final class DashboardDiagnostics extends ChangeNotifier {
  DashboardDiagnostics({
    this.probeFactory,
    this.coreFactory = CorduitSpeedTest.new,
    this.proxyTags = api.speedProxyTags,
  }) {
    _routes = ProxySelectionEvents.changes.listen((_) => _invalidate());
    AppLifecycle.instance.active.addListener(_onFocus);
    AppMemoryPolicy.underPressure.addListener(_onPressure);
  }

  static const _serviceReserveBytes = 32 * 1000 * 1000;
  static const _speedReserveBytes = 40 * 1000 * 1000;
  final IpProbeClientFactory? probeFactory;
  final CoreSpeedTest Function() coreFactory;
  final Future<List<String>> Function() proxyTags;
  late final StreamSubscription<String> _routes;
  final _observations = <DashboardService, HttpProbeObservation>{};
  // A probe completion only affects its tile. Changes that lock or unlock
  // controls still notify both panels through the controller itself.
  final _serviceUpdates = <DashboardService, ValueNotifier<int>>{};
  final _speedProgress = ValueNotifier(0);
  Listenable get speedProgress => _speedProgress;
  Listenable serviceUpdates(DashboardService service) =>
      _serviceUpdates.putIfAbsent(service, () => ValueNotifier(0));
  final _pending = <DashboardService>{};
  final _serviceCancels = <CancelToken>{};
  DashboardProbeRoute? _route;
  bool _visible = false;
  int _busyControls = 0;
  bool _notificationPending = false;
  bool _disposed = false;
  bool _serviceMemoryLimited = false;
  Dio? _serviceClient;
  NetworkSpeedTest? _speedTest;
  CoreSpeedTest? _core;
  OhosVpnClient? _vpn;
  SpeedPath? _active;
  bool _coreAvailable = false;
  bool _proxyRunning = false;
  int _generation = 0;
  bool _choosing = false;
  bool _sheetOpen = false;
  final _results = <SpeedPath, SpeedTestReading>{};
  String? _speedServerChoice;

  DashboardProbeRoute? get route => _route;
  bool get _available =>
      !_disposed &&
      _visible &&
      _busyControls == 0 &&
      AppLifecycle.instance.isActive &&
      !AppMemoryPolicy.underPressure.value;
  bool get ready => _available && _route != null && !_choosing;
  bool get _canMeasure =>
      _available && _coreAvailable && !checking && !measuring;
  bool get canMeasureDirect => _canMeasure && !_choosing;
  bool get canMeasureProxy => canMeasureDirect && _proxyRunning;
  bool get checking => _serviceClient != null;
  bool get measuring => _active != null;
  SpeedPath? get activePath => _active;
  bool get serviceMemoryLimited => _serviceMemoryLimited;
  String? get speedServerChoice => _speedServerChoice;
  SpeedTestReading reading(SpeedPath path) =>
      _results[path] ?? const SpeedTestReading(SpeedTestPhase.idle);
  HttpProbeObservation? observation(DashboardService service) =>
      _observations[service];
  bool isChecking(DashboardService service) => _pending.contains(service);

  void configure(
    DashboardProbeRoute? route, {
    required bool visible,
    bool? coreAvailable,
    bool? proxyRunning,
    OhosVpnClient? vpn,
  }) {
    final core = coreAvailable ?? (route != null);
    final proxy = proxyRunning ?? (route?.proxy ?? false);
    final changed =
        route != _route ||
        core != _coreAvailable ||
        proxy != _proxyRunning ||
        !identical(vpn, _vpn);
    if (!changed && visible == _visible) return;
    _coreAvailable = core;
    _proxyRunning = proxy;
    _vpn = vpn;
    _route = route;
    _visible = visible;
    // The picker itself covers the dashboard until the route pops. Other
    // visibility losses (including during tag loading) invalidate the request.
    if (changed || (!visible && !_sheetOpen)) _stop(clear: changed);
    _publish();
  }

  void setControlsBusy(bool busy) {
    if (_disposed) return;
    if (busy) {
      _busyControls++;
      _stop(clear: true);
    } else if (_busyControls > 0) {
      _busyControls--;
    }
    _publish();
  }

  void _invalidate() {
    _stop(clear: true);
    _publish();
  }

  void _onFocus() {
    if (!AppLifecycle.instance.isActive) _stop();
    _publish();
  }

  void _onPressure() {
    if (AppMemoryPolicy.underPressure.value) {
      if (checking) _serviceMemoryLimited = true;
      _stop(phase: SpeedTestPhase.memoryLimit);
    }
    _publish();
  }

  void cancel() {
    _stop();
    _publish();
  }

  void selectSpeedServer(String id) {
    if (measuring || id == _speedServerChoice) return;
    _speedServerChoice = id;
    _results.remove(SpeedPath.current);
    _publish();
  }

  void _stop({
    bool clear = false,
    SpeedTestPhase phase = SpeedTestPhase.cancelled,
  }) {
    _generation++;
    _choosing = false;
    _sheetOpen = false;
    for (final request in _serviceCancels) {
      request.cancel();
    }
    _serviceCancels.clear();
    _serviceClient?.close(force: true);
    _serviceClient = null;
    _pending.clear();
    final active = _active;
    _active = null;
    _speedTest?.cancel();
    _speedTest = null;
    _core?.cancel();
    _core = null;
    if (clear) {
      _observations.clear();
      _serviceMemoryLimited = false;
      _results.clear();
    } else if (active != null) {
      _results[active] = SpeedTestReading(phase, tag: _results[active]?.tag);
    }
  }

  void _publish() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_notificationPending) return;
      _notificationPending = true;
      scheduleMicrotask(() {
        _notificationPending = false;
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }

  bool _sameRoute(DashboardProbeRoute route, int revision) =>
      !_disposed &&
      ready &&
      _route == route &&
      ProxySelectionEvents.revision == revision;

  Future<void> checkServices([DashboardService? only]) =>
      _checkServices(only == null ? DashboardService.values : [only]);

  Future<void> checkServiceGroup(DashboardServiceGroup group) =>
      _checkServices(group.services);

  Future<void> _checkServices(List<DashboardService> services) async {
    final route = _route;
    if (route == null || !ready || checking || measuring) return;
    if (!AppMemoryPolicy.checkHeadroom(reserveBytes: _serviceReserveBytes)) {
      _serviceMemoryLimited = true;
      _publish();
      return;
    }
    final revision = ProxySelectionEvents.revision;
    final port = route.listener?.port ?? 0;
    final client = _serviceClient =
        probeFactory?.call(route.proxy, port) ??
        createIpProbeClient(route.proxy, port, listener: route.listener);
    _serviceMemoryLimited = false;
    _pending.addAll(services);
    _publish();
    var next = 0;
    bool current() =>
        identical(_serviceClient, client) && _sameRoute(route, revision);
    Future<void> worker() async {
      while (current() && next < services.length) {
        if (!AppMemoryPolicy.hasHeadroom(reserveBytes: _serviceReserveBytes)) {
          _serviceMemoryLimited = true;
          _stop();
          _publish();
          return;
        }
        final service = services[next++];
        final cancel = CancelToken();
        _serviceCancels.add(cancel);
        final result = await probeHttpHeaders(
          client,
          Uri.parse(service.url),
          timeout: const Duration(seconds: 6),
          cancelToken: cancel,
        );
        _serviceCancels.remove(cancel);
        if (!current()) return;
        _pending.remove(service);
        _observations[service] = result;
        final updates = _serviceUpdates[service];
        if (updates != null) updates.value++;
      }
    }

    try {
      final workers = AppMemoryPolicy.constrained.value
          ? 1
          : services.length.clamp(1, 3);
      await Future.wait(List.generate(workers, (_) => worker()));
    } finally {
      if (identical(_serviceClient, client)) {
        client.close(force: true);
        _serviceClient = null;
        _pending.clear();
        _publish();
      }
    }
  }

  Future<void> measureProxy(
    Future<String?> Function(List<String>) choose,
  ) async {
    if (!canMeasureProxy) return;
    if (!AppMemoryPolicy.checkHeadroom(reserveBytes: _speedReserveBytes)) {
      _results[SpeedPath.proxy] = const SpeedTestReading(
        SpeedTestPhase.memoryLimit,
      );
      _publish();
      return;
    }
    final generation = ++_generation;
    final revision = ProxySelectionEvents.revision;
    _choosing = true;
    _publish();
    bool valid() =>
        generation == _generation &&
        _canMeasure &&
        _proxyRunning &&
        revision == ProxySelectionEvents.revision;
    final String? tag;
    try {
      final tags = await (_vpn?.speedProxyTags() ?? proxyTags()).timeout(
        const Duration(seconds: 15),
      );
      if (!valid()) return;
      if (tags.isEmpty) throw StateError('No TCP proxy');
      _sheetOpen = tags.length > 1;
      tag = _sheetOpen ? await choose(tags) : tags.single;
      if (!valid() || tag == null || !tags.contains(tag)) return;
    } catch (_) {
      if (!valid()) return;
      _results[SpeedPath.proxy] = const SpeedTestReading(
        SpeedTestPhase.unavailable,
      );
      return;
    } finally {
      if (generation == _generation) {
        _sheetOpen = false;
        _choosing = false;
        _publish();
      }
    }
    if (valid()) await _measureCore(SpeedPath.proxy, tag);
  }

  Future<void> measureDirect() => _measureCore(SpeedPath.direct, null);

  Future<void> _measureCore(SpeedPath path, String? tag) async {
    if (!canMeasureDirect || (path == SpeedPath.proxy && !canMeasureProxy)) {
      return;
    }
    if (!AppMemoryPolicy.checkHeadroom(reserveBytes: _speedReserveBytes)) {
      _results[path] = SpeedTestReading(SpeedTestPhase.memoryLimit, tag: tag);
      _publish();
      return;
    }
    final revision = ProxySelectionEvents.revision;
    final generation = ++_generation;
    bool current() =>
        !_disposed &&
        generation == _generation &&
        _active == path &&
        revision == ProxySelectionEvents.revision;
    _active = path;
    _results[path] = SpeedTestReading(SpeedTestPhase.measuring, tag: tag);
    try {
      final vpn = _vpn;
      final test = _core = vpn == null ? coreFactory() : VpnSpeedTest(vpn);
      _publish();
      if (!current()) return;
      final result = await test
          .measure(tag)
          .timeout(
            const Duration(seconds: 65),
            onTimeout: () {
              if (current()) test.cancel();
              throw TimeoutException('Speed measurement did not finish');
            },
          );
      if (current()) _results[path] = result;
    } catch (_) {
      if (current()) {
        _results[path] = SpeedTestReading(SpeedTestPhase.unavailable, tag: tag);
      }
    } finally {
      if (_generation == generation && _active == path) {
        _core = null;
        _active = null;
        _publish();
      }
    }
  }

  Future<void> measureSpeed(List<SpeedTestEndpoint> candidates) async {
    final route = _route;
    if (route == null || !ready || checking || measuring) return;
    final revision = ProxySelectionEvents.revision;
    if (!AppMemoryPolicy.checkHeadroom(reserveBytes: _speedReserveBytes)) {
      _results[SpeedPath.current] = const SpeedTestReading(
        SpeedTestPhase.memoryLimit,
      );
      _publish();
      return;
    }
    final test = _speedTest = NetworkSpeedTest(
      createClient: () => createProbeHttpClient(
        route.proxy,
        route.listener?.port ?? 0,
        listener: route.listener,
      ),
      hasHeadroom: () =>
          AppMemoryPolicy.hasHeadroom(reserveBytes: _speedReserveBytes),
    );
    _generation++;
    _active = SpeedPath.current;
    _results[SpeedPath.current] = const SpeedTestReading(
      SpeedTestPhase.connecting,
    );
    _publish();
    try {
      await test.run(candidates, (reading) {
        if (!identical(_speedTest, test) || !_sameRoute(route, revision)) {
          return;
        }
        _results[SpeedPath.current] = reading;
        _speedProgress.value++;
      });
    } finally {
      if (identical(_speedTest, test)) {
        test.cancel();
        _speedTest = null;
        _active = null;
        _publish();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_routes.cancel());
    AppLifecycle.instance.active.removeListener(_onFocus);
    AppMemoryPolicy.underPressure.removeListener(_onPressure);
    _stop(clear: true);
    _speedProgress.dispose();
    for (final updates in _serviceUpdates.values) {
      updates.dispose();
    }
    super.dispose();
  }
}
