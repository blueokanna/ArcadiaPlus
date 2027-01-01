import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/proxy_engine_service.dart';
import 'package:arcadiaplus/src/services/proxy_selection_service.dart';
import 'package:arcadiaplus/src/utils/serial_task_queue.dart';
import 'package:arcadiaplus/src/services/proxy_selection_events.dart';
import 'package:arcadiaplus/src/services/profile_selections.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';

class LatencyResult {
  final String proxyName;
  final int? latencyMs;
  final bool isSuccess;
  final String? error;
  const LatencyResult({
    required this.proxyName,
    this.latencyMs,
    this.isSuccess = false,
    this.error,
  });

  // Transport errors can quote proxy credentials, host names and URL tokens.
  // Never retain the native exception or an arbitrary substring of it.
  static String failure(Object error) {
    if (error is LatencyProbeFailure) {
      final code = error.code;
      if (RegExp(r'^http:[45]\d{2}$').hasMatch(code)) {
        return 'HTTP ${code.substring(5)}';
      }
      return const {
            'timeout',
            'certificate',
            'dns',
            'authentication',
            'tls',
            'refused',
            'unreachable',
          }.contains(code)
          ? code
          : 'connection';
    }
    final text = error.toString().toLowerCase();
    final status = RegExp(r'probe returned http ([1-5]\d\d)\b')
        .firstMatch(text);
    if (status != null) return 'HTTP ${status[1]}';
    if (error is TimeoutException ||
        text.contains('timed out') ||
        text.contains('timeout') ||
        text.contains('deadline')) {
      return 'timeout';
    }
    if (text.contains('certificate') ||
        text.contains('trusted root') ||
        text.contains('x509')) {
      return 'certificate';
    }
    if (text.contains('dns') ||
        text.contains('resolv') ||
        text.contains('host lookup')) {
      return 'dns';
    }
    if (text.contains('authentication') ||
        text.contains('unauthorized') ||
        text.contains('407 proxy')) {
      return 'authentication';
    }
    if (text.contains('tls') || text.contains('ssl')) return 'tls';
    if (text.contains('refused')) return 'refused';
    if (text.contains('unreachable') || text.contains('no route')) {
      return 'unreachable';
    }
    return 'connection';
  }
}

Future<ParsedClashConfig> _readNodes(PreviewRequest request) async =>
    ConfigConverter.parseProxyConfig(await StorageService.readPreview(request));

class ProxiesProvider extends ChangeNotifier {
  ProxiesProvider({
    ProxyEngine? engine,
    Future<SharedPreferences> Function()? preferences,
    this.prepareEngine,
    this.onViewActivity,
  }) : _engine = engine ?? ConfiguredProxyEngine.instance,
       _preferences = preferences ?? SharedPreferences.getInstance {
    _engine.addListener(_onEngineChanged);
  }

  final ProxyEngine _engine;
  final Future<void> Function(String? profileId)? prepareEngine;
  final void Function(bool active)? onViewActivity;
  final Future<SharedPreferences> Function() _preferences;
  late final _selection = ProxySelectionService(_engine);
  final _operations = SerialTaskQueue();
  final _persistence = SerialTaskQueue();
  ParsedClashConfig? _config;
  ProfileFileStamp? _profileFile;
  String? _profileId;
  String? _selectedGroupName;
  final Map<String, String> _selectedProxies = {};
  final Map<String, LatencyResult> _latencyResults = {};
  final Map<String, ParsedProxy> _proxiesByName = {};
  final Map<String, ParsedProxyGroup> _groupsByName = {};
  final Map<String, int> _pendingSelections = {};
  final Map<String, (int, int)> _pendingProbes = {};
  final Map<(int, int, String, (String, int)), Future<void>> _probes = {};
  (int, Future<void>)? _preparingEngine;
  final Queue<Completer<void>> _probeWaiters = Queue();
  int _activeProbes = 0;
  int _generation = 0;
  int _measurementGeneration = 0;
  int _testRevision = 0;
  bool _disposed = false;
  bool _isLoading = false;
  bool _isTesting = false;
  int _viewCount = 0;
  bool _viewActive = false;
  String? _error;
  String searchQuery = '';

  static const maxConcurrentProbes = 4;
  ParsedClashConfig? get config => _config;
  String? get selectedGroupName => _selectedGroupName;
  Map<String, String> get selectedProxies =>
      UnmodifiableMapView(_selectedProxies);
  Map<String, LatencyResult> get latencyResults =>
      UnmodifiableMapView(_latencyResults);
  bool get isLoading => _isLoading;
  bool get isTesting => _isTesting;
  bool get canTestLatency =>
      _engine.isReady && _engine.supportsProfile(_profileId);
  bool get canRequestLatency =>
      !_isLoading &&
      _config != null &&
      (canTestLatency || prepareEngine != null);
  String? get error => _error;
  List<ParsedProxyGroup> _visibleGroups = const [];
  List<ParsedProxyGroup> get proxyGroups => _visibleGroups;
  List<ParsedProxy> get proxies => _config?.proxies ?? const [];
  ParsedProxyGroup? get selectedGroup => _groupsByName[_selectedGroupName];
  bool _ipTunnelProbe = false;
  bool _tsubasaProbe = false;
  String? _coreVersion;

  void setCoreVersion(String version) {
    if (_coreVersion == version) return;
    _coreVersion = version;
    final supported = ConfigConverter.supportsCorduit048(version);
    final tsubasa = ConfigConverter.supportsTsubasa(version);
    if (_ipTunnelProbe == supported && _tsubasaProbe == tsubasa) return;
    _ipTunnelProbe = supported;
    _tsubasaProbe = tsubasa;
    _measurementGeneration++;
    _latencyResults.removeWhere((name, _) => !supportsProbe(name));
    _notify();
  }

  bool supportsProbe(String name) {
    final proxy = _proxiesByName[name];
    if (proxy?.engineType == 'tsubasa') return _tsubasaProbe;
    return proxy?.supportsHttpProbe == true ||
        (_ipTunnelProbe &&
            ConfigConverter.ipTunnelProtocols.contains(proxy?.engineType)) ||
        _groupsByName.containsKey(name);
  }

  bool get hasProbeTargets {
    final group = selectedGroup;
    return group != null && (group.isRelay || group.proxies.any(supportsProbe));
  }

  bool isSelecting(String group) => (_pendingSelections[group] ?? 0) > 0;
  bool canSelectGroup(String name) {
    final group = _groupsByName[name];
    return group != null &&
        !const {
          'url-test',
          'fallback',
          'load-balance',
          'smart',
          'relay',
        }.contains(group.type.toLowerCase());
  }

  Object nodeForName(String name) =>
      _groupsByName[name] ?? _proxiesByName[name] ?? name;

  bool _current(int generation) => !_disposed && generation == _generation;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onEngineChanged() {
    if (_disposed) return;
    _measurementGeneration++;
    _latencyResults.clear();
    if (canTestLatency) unawaited(syncSelectionsToRust());
    _notify();
  }

  void retainView() {
    _viewCount++;
    if (!_viewActive) {
      _viewActive = true;
      onViewActivity?.call(true);
    }
  }

  void _releaseIfIdle() {
    if (!_viewActive || _viewCount != 0 || _probes.isNotEmpty) return;
    _viewActive = false;
    onViewActivity?.call(false);
  }

  void releaseView() {
    assert(_viewCount > 0);
    if (--_viewCount != 0) return;
    unawaited(
      _operations.run(() async {
        if (_disposed || _viewCount != 0) return;
        await _persistence.run(() async {});
        if (_disposed || _viewCount != 0) return;
        clear();
        _releaseIfIdle();
      }),
    );
  }

  Future<void> loadFromActiveProfile() => _operations.run(() async {
    if (_disposed) return;
    final generation = ++_generation;
    _measurementGeneration++;
    _isLoading = true;
    _error = null;
    _notify();
    try {
      final storage = StorageService.instance;
      final id = await storage.getActiveProfileId();
      final source = id == null ? null : await storage.resolvedFileStamp(id);
      if (!_current(generation)) return;
      if (_profileId != id) {
        _profileId = id;
        _profileFile = null;
        _replaceConfig(null);
        _selectedProxies.clear();
        _selectedGroupName = null;
      }
      if (source == null || id == null) {
        _replaceConfig(null);
        _profileFile = null;
        if (id != null) _error = 'The active profile file is missing.';
        return;
      }
      if (_config != null && _profileFile == source) {
        await _syncSelections(generation);
        return;
      }
      // Open and parse on one worker. No raw profile, full rule list or
      // separate fingerprint pass crosses the UI isolate.
      final parsed = await compute(_readNodes, source.preview);
      if (await storage.getActiveProfileId() != id ||
          await storage.resolvedFileStamp(id) != source) {
        if (_current(generation)) {
          _replaceConfig(null);
          _profileFile = null;
          unawaited(loadFromActiveProfile());
        }
        return;
      }
      if (!_current(generation)) return;
      _replaceConfig(parsed);
      _profileFile = null;
      final prefs = await _preferences();
      if (!_current(generation)) return;
      final savedGroup = prefs.getString(ProfileSelections.groupKey(id));
      if (_groupsByName[savedGroup]?.hidden == false) {
        _selectedGroupName = savedGroup;
      }
      for (final group in _groupsByName.values) {
        if (!canSelectGroup(group.name)) continue;
        final saved = prefs.getString(ProfileSelections.key(id, group.name));
        if (saved != null && group.proxies.contains(saved)) {
          _selectedProxies[group.name] = saved;
        }
      }
      await _syncSelections(generation);
      if (_current(generation)) _profileFile = source;
    } catch (_) {
      if (_current(generation)) {
        _profileFile = null;
        _replaceConfig(null);
        _error = 'Could not load the selected profile.';
      }
    } finally {
      if (_current(generation)) {
        _isLoading = false;
        _notify();
      }
    }
  });

  void _replaceConfig(ParsedClashConfig? config) {
    _config = config;
    final allGroups = config?.proxyGroups ?? const <ParsedProxyGroup>[];
    _visibleGroups = allGroups.any((g) => g.hidden)
        ? allGroups.where((g) => !g.hidden).toList(growable: false)
        : allGroups;
    _proxiesByName
      ..clear()
      ..addEntries(proxies.map((p) => MapEntry(p.name, p)));
    _groupsByName
      ..clear()
      ..addEntries(allGroups.map((g) => MapEntry(g.name, g)));
    _selectedProxies.removeWhere(
      (group, proxy) =>
          !canSelectGroup(group) ||
          !(_groupsByName[group]?.proxies.contains(proxy) ?? false),
    );
    for (final group in allGroups) {
      if (canSelectGroup(group.name) && group.proxies.isNotEmpty) {
        _selectedProxies.putIfAbsent(group.name, () => group.proxies.first);
      }
    }
    if (_groupsByName[_selectedGroupName]?.hidden != false) {
      _selectedGroupName = proxyGroups.firstOrNull?.name;
    }
    _latencyResults.clear();
  }

  void loadFromYaml(String yamlContent) {
    if (_disposed) return;
    _generation++;
    _measurementGeneration++;
    _isLoading = false;
    _profileFile = null;
    try {
      _replaceConfig(ConfigConverter.parseProxyConfig(yamlContent));
      _error = null;
      unawaited(syncSelectionsToRust());
    } catch (error) {
      _error = error.toString();
    }
    _notify();
  }

  void selectGroup(String groupName) {
    if (_disposed ||
        _groupsByName[groupName]?.hidden != false ||
        groupName == _selectedGroupName) {
      return;
    }
    _testRevision++;
    _measurementGeneration++;
    _latencyResults.clear();
    _selectedGroupName = groupName;
    unawaited(_saveSelections());
    _notify();
  }

  Future<void> selectProxyInGroup(String groupName, String proxyName) async {
    if (_disposed ||
        !canSelectGroup(groupName) ||
        !(_groupsByName[groupName]?.proxies.contains(proxyName) ?? false)) {
      return;
    }
    final generation = _generation;
    _pendingSelections.update(
      groupName,
      (count) => count + 1,
      ifAbsent: () => 1,
    );
    _notify();
    try {
      await _operations.run(() async {
        if (!_current(generation)) return;
        _error = null;
        if (await _applySelection(groupName, proxyName, generation)) {
          await _saveSelections();
        }
      });
    } finally {
      final count = (_pendingSelections[groupName] ?? 1) - 1;
      if (count <= 0) {
        _pendingSelections.remove(groupName);
      } else {
        _pendingSelections[groupName] = count;
      }
      _notify();
    }
  }

  Future<void> syncSelectionsToRust() {
    final generation = _generation;
    return _operations.run(() => _syncSelections(generation));
  }

  Future<void> _syncSelections(int generation) async {
    if (!_current(generation) || !canTestLatency) return;
    _error = null;
    var applied = false;
    for (final entry in _selectedProxies.entries.toList(growable: false)) {
      if (!_current(generation)) return;
      final updated = await _applySelection(entry.key, entry.value, generation);
      applied = applied || updated;
    }
    if (!_current(generation)) return;
    if (applied) {
      await _saveSelections();
    }
    _notify();
  }

  Future<bool> _applySelection(
    String group,
    String member,
    int generation,
  ) async {
    if (!_current(generation)) return false;
    if (canTestLatency) {
      final result = await _selection.select(
        group,
        member,
        isCurrent: () => _current(generation) && canTestLatency,
      );
      if (result == null || !_current(generation)) return false;
      if (result.changed) ProxySelectionEvents.applied(group);
      final effective = result.member;
      if (effective != null &&
          (_groupsByName[group]?.proxies.contains(effective) ?? false)) {
        _selectedProxies[group] = effective;
      } else {
        // Never retain a checkmark or saved preference for unconfirmed state.
        _selectedProxies.remove(group);
      }
      if (result.error != null) _error = result.error.toString();
    } else {
      _selectedProxies[group] = member;
    }
    return true;
  }

  Future<void> _saveSelections() async {
    final generation = _generation;
    final profileId = _profileId;
    final group = _selectedGroupName;
    final groups = _groupsByName.keys.toList(growable: false);
    final selections = Map<String, String>.of(_selectedProxies);
    try {
      await _persistence.run(() async {
        if (!_current(generation)) return;
        final prefs = await _preferences();
        if (!_current(generation)) return;
        if (group != null &&
            prefs.getString(ProfileSelections.groupKey(profileId)) != group &&
            !await prefs.setString(
              ProfileSelections.groupKey(profileId),
              group,
            )) {
          throw StateError('Could not save proxy group');
        }
        for (final name in groups) {
          if (!_current(generation)) return;
          final key = ProfileSelections.key(profileId, name);
          final member = selections[name];
          if (prefs.getString(key) == member) continue;
          final saved = member == null
              ? await prefs.remove(key)
              : await prefs.setString(key, member);
          if (!saved) throw StateError('Could not save proxy selection');
        }
      });
    } catch (error) {
      if (_current(generation)) {
        _error ??= 'Could not save proxy preferences: $error';
        _notify();
      }
    }
  }

  String? getSelectedProxyForGroup(String groupName) =>
      _selectedProxies[groupName];
  LatencyResult? getLatency(String proxyName) => _latencyResults[proxyName];
  LatencyResult? _best;
  LatencyResult? get lowestLatency {
    final best = _best;
    if (best == null ||
        _isTesting ||
        _isLoading ||
        !canTestLatency ||
        !identical(_latencyResults[best.proxyName], best)) {
      return null;
    }
    return best;
  }

  bool isProbing(String name) =>
      _pendingProbes[name] == (_generation, _testRevision);

  Future<void> testAllLatencies() async {
    if (_disposed ||
        _isTesting ||
        !canRequestLatency ||
        selectedGroup == null) {
      return;
    }
    final group = selectedGroup!;
    final names = group.isRelay
        ? [group.name]
        : group.proxies.where(supportsProbe).toSet().toList();
    if (names.isEmpty) return;
    final generation = _generation;
    final testRevision = _testRevision;
    _error = null;
    _best = null;
    _isTesting = true;
    _notify();
    try {
      if (!await _ensureTestEngine(generation, testRevision)) return;
      final measurementGeneration = _measurementGeneration;
      if (testRevision != _testRevision ||
          selectedGroup != group ||
          !canTestLatency) {
        return;
      }
      final endpoint = _testEndpoint(group);
      for (final name in names) {
        _latencyResults.remove(name);
      }
      _notify();
      var next = 0;
      Future<void> worker(int index) async {
        while (_current(generation) &&
            measurementGeneration == _measurementGeneration &&
            next < names.length) {
          if (index != 0 && AppMemoryPolicy.underPressure.value) return;
          await _measure(names[next++], endpoint);
        }
      }

      await Future.wait(
        List.generate(names.length.clamp(0, maxConcurrentProbes), worker),
      );
      if (!_current(generation) ||
          measurementGeneration != _measurementGeneration ||
          !canSelectGroup(group.name) ||
          names.length < 2) {
        return;
      }
      // Compare a completed batch against the same URL, keeping declaration
      // order on ties. Selection is always an explicit action by the user.
      for (final name in names) {
        final candidate = _latencyResults[name];
        if (candidate == null || !candidate.isSuccess) continue;
        if (_best == null || candidate.latencyMs! < _best!.latencyMs!) {
          _best = candidate;
        }
      }
    } on FormatException catch (error) {
      if (_current(generation) && testRevision == _testRevision) {
        _error = error.message;
      }
    } finally {
      _isTesting = false;
      _notify();
    }
  }

  Future<void> testLatency(String proxyName) async {
    if (_disposed || !canRequestLatency) return;
    final group = selectedGroup;
    final target =
        group != null &&
            group.isRelay &&
            (group.proxies.contains(proxyName) || group.name == proxyName)
        ? group.name
        : proxyName;
    final generation = _generation;
    final testRevision = _testRevision;
    if (!supportsProbe(target) || isProbing(target)) return;
    _best = null;
    final request = (generation, testRevision);
    _pendingProbes[target] = request;
    _notify();
    try {
      if (!await _ensureTestEngine(generation, testRevision)) return;
      if (_current(generation) &&
          testRevision == _testRevision &&
          selectedGroup == group &&
          canTestLatency) {
        final endpoint = _testEndpoint(group);
        if (_error != null) {
          _error = null;
          _notify();
        }
        await _measure(target, endpoint);
      }
    } on FormatException catch (error) {
      if (_current(generation) && testRevision == _testRevision) {
        _error = error.message;
      }
    } finally {
      if (_pendingProbes[target] == request) _pendingProbes.remove(target);
      _notify();
    }
  }

  Future<bool> _ensureTestEngine(int generation, int testRevision) async {
    if (canTestLatency) return true;
    final prepare = prepareEngine;
    if (prepare == null) return false;
    try {
      if (_preparingEngine?.$1 != generation) {
        final id = _profileId;
        _preparingEngine = (
          generation,
          Future<void>.sync(() => prepare(id)).whenComplete(() {
            if (_preparingEngine?.$1 == generation) _preparingEngine = null;
          }),
        );
      }
      await _preparingEngine!.$2;
      if (!_current(generation) || testRevision != _testRevision) return false;
      if (canTestLatency) return true;
      throw const FormatException(
        'The selected profile is not ready for latency tests.',
      );
    } catch (error) {
      if (_current(generation) && testRevision == _testRevision) {
        _error = error is FormatException
            ? error.message
            : 'Could not prepare the selected profile for latency tests.';
        _notify();
      }
      return false;
    }
  }

  static (String, int) _testEndpoint(ParsedProxyGroup? group) {
    final configured = StorageService
        .instance
        .generalSettings
        .value
        ?.speedTestUrl
        .trim();
    final declared = group?.url?.trim();
    final timeout = group?.timeoutMs ?? 5000;
    if (configured != null &&
        configured.isNotEmpty &&
        configured != GeneralSettings.defaultSpeedTestUrl) {
      return (GeneralSettings.checkedSpeedTestUrl(configured), timeout);
    }
    return (
      GeneralSettings.checkedSpeedTestUrl(
        declared == null || declared.isEmpty
            ? GeneralSettings.defaultSpeedTestUrl
            : declared,
      ),
      timeout,
    );
  }

  Future<void> _measure(String name, (String, int) endpoint) {
    final generation = _generation;
    final measurementGeneration = _measurementGeneration;
    final key = (generation, measurementGeneration, name, endpoint);
    return _probes.putIfAbsent(key, () {
      final operation = _runProbe(
        name,
        endpoint,
        generation,
        measurementGeneration,
      );
      return operation.whenComplete(() {
        _probes.remove(key);
        if (_config == null || _disposed) _releaseIfIdle();
      });
    });
  }

  Future<void> _runProbe(
    String name,
    (String, int) endpoint,
    int generation,
    int measurementGeneration,
  ) async {
    if (_activeProbes >= maxConcurrentProbes) {
      final waiter = Completer<void>();
      _probeWaiters.add(waiter);
      await waiter.future;
    } else {
      _activeProbes++;
    }
    try {
      if (!_current(generation) ||
          measurementGeneration != _measurementGeneration) {
        return;
      }
      LatencyResult result;
      try {
        if (!canTestLatency) throw StateError('Proxy core is not ready');
        final (url, timeout) = endpoint;
        final ms = await _engine.measure(name, url, timeoutMs: timeout);
        result = LatencyResult(proxyName: name, latencyMs: ms, isSuccess: true);
      } catch (error) {
        result = LatencyResult(
          proxyName: name,
          error: LatencyResult.failure(error),
        );
      }
      if (_current(generation) &&
          measurementGeneration == _measurementGeneration) {
        _latencyResults[name] = result;
        _notify();
      }
    } finally {
      if (_probeWaiters.isEmpty) {
        _activeProbes--;
      } else {
        _probeWaiters.removeFirst().complete();
      }
    }
  }

  void clearLatencies() {
    _testRevision++;
    _measurementGeneration++;
    _latencyResults.clear();
    _notify();
  }

  void clear() {
    if (_disposed) return;
    _generation++;
    _measurementGeneration++;
    _replaceConfig(null);
    _profileFile = null;
    _best = null;
    _isLoading = false;
    _error = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _engine.removeListener(_onEngineChanged);
    _viewCount = 0;
    _releaseIfIdle();
    super.dispose();
  }
}
