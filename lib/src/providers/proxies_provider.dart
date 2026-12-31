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
import 'package:arcadiaplus/src/utils/applied_configuration.dart';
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
}

class ProxiesProvider extends ChangeNotifier {
  ProxiesProvider({
    ProxyEngine? engine,
    Future<SharedPreferences> Function()? preferences,
    this.prepareEngine,
  }) : _engine = engine ?? ConfiguredProxyEngine.instance,
       _preferences = preferences ?? SharedPreferences.getInstance {
    _engine.addListener(_onEngineChanged);
  }

  final ProxyEngine _engine;
  final Future<void> Function(String? profileId)? prepareEngine;
  final Future<SharedPreferences> Function() _preferences;
  late final _selection = ProxySelectionService(_engine);
  final _operations = SerialTaskQueue();
  final _persistence = SerialTaskQueue();
  ParsedClashConfig? _config;
  String? _profileDigest;
  String? _profileId;
  String? _selectedGroupName;
  final Map<String, String> _selectedProxies = {};
  final Map<String, LatencyResult> _latencyResults = {};
  final Map<String, ParsedProxy> _proxiesByName = {};
  final Map<String, ParsedProxyGroup> _groupsByName = {};
  final Map<String, int> _pendingSelections = {};
  final Map<String, (int, int)> _pendingProbes = {};
  final Map<String, Future<void>> _probes = {};
  (int, Future<void>)? _preparingEngine;
  final Queue<Completer<void>> _probeWaiters = Queue();
  int _activeProbes = 0;
  int _generation = 0;
  int _measurementGeneration = 0;
  int _testRevision = 0;
  bool _disposed = false;
  bool _isLoading = false;
  bool _isTesting = false;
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
  List<ParsedProxyGroup> get proxyGroups => _config?.proxyGroups ?? const [];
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
        _groupsByName[name]?.isRelay == true;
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

  Future<void> loadFromActiveProfile() => _operations.run(() async {
    if (_disposed) return;
    final generation = ++_generation;
    _measurementGeneration++;
    _isLoading = true;
    _error = null;
    _notify();
    try {
      final id = await StorageService.instance.getActiveProfileId();
      final yaml = id == null
          ? null
          : await StorageService.instance.getProfileConfig(id);
      if (!_current(generation)) return;
      if (_profileId != id) {
        _profileId = id;
        _profileDigest = null;
        _replaceConfig(null);
        _selectedProxies.clear();
        _selectedGroupName = null;
      }
      if (yaml == null) {
        _replaceConfig(null);
        _profileDigest = null;
        if (id != null) _error = 'The active profile file is missing.';
        return;
      }
      final digest = yaml.length < 65536
          ? AppliedConfiguration.fingerprint(yaml)
          : await compute(AppliedConfiguration.fingerprint, yaml);
      if (!_current(generation)) return;
      if (_config != null && _profileDigest == '$id:$digest') {
        await _syncSelections(generation);
        return;
      }
      final parsed = await compute(ConfigConverter.parseProxyConfig, yaml);
      if (!_current(generation)) return;
      _replaceConfig(parsed);
      _profileDigest = null;
      final prefs = await _preferences();
      if (!_current(generation)) return;
      final savedGroup = prefs.getString(ProfileSelections.groupKey(id));
      if (_groupsByName.containsKey(savedGroup)) {
        _selectedGroupName = savedGroup;
      }
      for (final group in proxyGroups) {
        if (!canSelectGroup(group.name)) continue;
        final saved = prefs.getString(ProfileSelections.key(id, group.name));
        if (saved != null && group.proxies.contains(saved)) {
          _selectedProxies[group.name] = saved;
        }
      }
      await _syncSelections(generation);
      if (_current(generation)) _profileDigest = '$id:$digest';
    } catch (error) {
      if (_current(generation)) _error = error.toString();
    } finally {
      if (_current(generation)) {
        _isLoading = false;
        _notify();
      }
    }
  });

  void _replaceConfig(ParsedClashConfig? config) {
    _config = config;
    _proxiesByName
      ..clear()
      ..addEntries(proxies.map((p) => MapEntry(p.name, p)));
    _groupsByName
      ..clear()
      ..addEntries(proxyGroups.map((g) => MapEntry(g.name, g)));
    _selectedProxies.removeWhere(
      (group, proxy) =>
          !canSelectGroup(group) ||
          !(_groupsByName[group]?.proxies.contains(proxy) ?? false),
    );
    for (final group in proxyGroups) {
      if (canSelectGroup(group.name) && group.proxies.isNotEmpty) {
        _selectedProxies.putIfAbsent(group.name, () => group.proxies.first);
      }
    }
    if (!_groupsByName.containsKey(_selectedGroupName)) {
      _selectedGroupName = proxyGroups.firstOrNull?.name;
    }
    _latencyResults.clear();
  }

  void loadFromYaml(String yamlContent) {
    if (_disposed) return;
    _generation++;
    _measurementGeneration++;
    _isLoading = false;
    _profileDigest = null;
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
        !_groupsByName.containsKey(groupName) ||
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
      final url = _testUrl(group.url);
      var next = 0;
      Future<void> worker(int index) async {
        while (_current(generation) &&
            measurementGeneration == _measurementGeneration &&
            next < names.length) {
          if (index != 0 && AppMemoryPolicy.underPressure.value) return;
          await _measure(names[next++], url);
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
        final url = _testUrl(group?.url);
        if (_error != null) {
          _error = null;
          _notify();
        }
        await _measure(target, url);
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

  static String _testUrl(String? groupUrl) {
    final configured = StorageService
        .instance
        .generalSettings
        .value
        ?.speedTestUrl
        .trim();
    final declared = groupUrl?.trim();
    if (configured != null &&
        configured.isNotEmpty &&
        configured != GeneralSettings.defaultSpeedTestUrl) {
      return GeneralSettings.checkedSpeedTestUrl(configured);
    }
    return GeneralSettings.checkedSpeedTestUrl(
      declared == null || declared.isEmpty
          ? GeneralSettings.defaultSpeedTestUrl
          : declared,
    );
  }

  Future<void> _measure(String name, String url) {
    final generation = _generation;
    final measurementGeneration = _measurementGeneration;
    final key = '$generation:$measurementGeneration:$name:$url';
    return _probes.putIfAbsent(key, () {
      final operation = _runProbe(name, url, generation, measurementGeneration);
      return operation.whenComplete(() {
        _probes.remove(key);
      });
    });
  }

  Future<void> _runProbe(
    String name,
    String url,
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
        final ms = await _engine.measure(name, url);
        result = LatencyResult(proxyName: name, latencyMs: ms, isSuccess: true);
      } catch (error) {
        result = LatencyResult(proxyName: name, error: error.toString());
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
    _isLoading = false;
    _error = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _engine.removeListener(_onEngineChanged);
    super.dispose();
  }
}
