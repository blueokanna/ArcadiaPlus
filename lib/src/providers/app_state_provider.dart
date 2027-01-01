import 'dart:async';
import 'dart:collection' show UnmodifiableListView;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart' show listEquals, mapEquals, compute;
import 'package:arcadia_expressive/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/rust/api.dart';
import 'package:arcadiaplus/src/rust/types.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/ip_probe_client.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/services/ohos_vpn_client.dart';
import 'package:arcadiaplus/src/services/native_core_service.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/system_dns_service.dart';
import 'package:arcadiaplus/src/services/profile_selections.dart';
import 'package:arcadiaplus/src/services/proxy_selection_events.dart';
import 'package:arcadiaplus/src/services/service_diagnostics.dart';
import 'package:arcadiaplus/src/services/proxy_engine_service.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/utils/applied_configuration.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/serial_task_queue.dart';

class AppStateProvider extends ChangeNotifier {
  static const _rootPreference = 'androidRootCapture';
  final _operations = SerialTaskQueue();
  late final Future<void> _initialization;
  bool _disposed = false;
  // App state
  ThemeMode _themeMode = ThemeMode.system;
  bool _isServiceRunning = false;
  bool _isInitialized = false;
  bool _offlineInspection = false;
  bool _latencyViewActive = false;
  int _ruleViews = 0;
  ProxyStatus? _proxyStatus;
  TrafficStats? _trafficStats;
  List<ActiveConnection> _activeConnections = [];
  int _connectionOffset = 0;
  int _connectionTotal = 0;
  int? _pendingConnectionOffset;
  bool _isLoading = false;
  String? _serviceError;
  String? _initializationError;
  String _version = '';
  String _buildInfo = '';
  ProxyMode _proxyMode = ProxyMode.rule;
  DomainFilterSettings _domainFilter = const DomainFilterSettings.disabled();

  static const _localFilterProfile = '''
proxy-groups: [{name: GLOBAL, type: select, proxies: [DIRECT]}]
rules: ["MATCH,DIRECT"]
''';

  // Auto proxy settings
  bool _autoSystemProxy = true;
  bool _autoVpnClose = true;
  AppLifecycleListener? _desktopExitListener;

  // Connection stats from tracker
  BigInt _totalConnections = BigInt.zero;
  BigInt _activeConnectionCount = BigInt.zero;
  BigInt _totalUploadBytes = BigInt.zero;
  BigInt _totalDownloadBytes = BigInt.zero;

  // Timer for periodic status/traffic/connection refresh
  Timer? _statusTimer;

  // Address of the running RecurseX recursive resolver, when enabled
  String? _recursiveDnsAddress;
  String? _recursiveDnsWarning;

  // Current speed values (from Rust tracker)
  BigInt _currentUploadSpeed = BigInt.zero;
  BigInt _currentDownloadSpeed = BigInt.zero;

  // Rule set state, kept so the UI can show freshness and warnings
  RuleProviderReport _ruleSetReport = const RuleProviderReport.empty();
  List<String> _configWarnings = const [];
  bool _isRefreshingRuleSets = false;

  // Profile and config that are currently loaded into the engine, kept for
  // rule set refreshes and for detecting whether a reload is needed.
  String? _activeProfileId;
  AppliedConfiguration? _appliedConfig;
  String? _ohosSession;
  bool _vpnStatusUnavailable = false;
  DnsSettings? _appliedDnsSettings;
  GeneralSettings? _appliedGeneralSettings;
  bool _reloadPending = false;

  // Tick counter that paces the slower per-second polls
  int _statusTicks = 0;

  // Getters
  ThemeMode get themeMode => _themeMode;
  bool get isServiceRunning => _isServiceRunning;
  String? get vpnSession => _ohosSession;
  bool get vpnStatusUnavailable => _vpnStatusUnavailable;
  bool get isInitialized => _isInitialized;
  ProxyStatus? get proxyStatus => _proxyStatus;
  ProbeListener? get probeListener => _appliedConfig?.probeListener;
  TrafficStats? get trafficStats => _trafficStats;
  BigInt get currentUploadSpeed => _currentUploadSpeed;
  BigInt get currentDownloadSpeed => _currentDownloadSpeed;
  List<ActiveConnection> get activeConnections => _activeConnections;
  int get connectionOffset => _connectionOffset;
  int get connectionTotal => _connectionTotal;
  BigInt get totalConnections => _totalConnections;
  BigInt get activeConnectionCount => _activeConnectionCount;
  BigInt get totalUploadBytes => _totalUploadBytes;
  BigInt get totalDownloadBytes => _totalDownloadBytes;
  bool get isLoading => _isLoading;
  bool _captureChecked = false;
  bool get captureChecked => _captureChecked;
  AndroidVpnStartupPhase? get androidVpnStartupPhase => _androidVpnStartupPhase;
  AndroidVpnStartupPhase? _androidVpnStartupPhase;
  String? get serviceError => _serviceError;
  String? get recursiveDnsWarning => _recursiveDnsWarning;
  bool get autoSystemProxy => _autoSystemProxy;
  bool get autoVpnClose => _autoVpnClose;
  ProxyMode get proxyMode => _proxyMode;
  DomainFilterSettings get domainFilter => _domainFilter;

  ProxyMode get _effectiveProxyMode => _engineMode(_proxyMode, _domainFilter);

  bool get _androidDnsProtected =>
      Platform.isAndroid && _appliedDnsSettings?.requireEncryptedDns == true;

  ProxyMode _engineMode(ProxyMode mode, DomainFilterSettings filter) =>
      filter.applies || _androidDnsProtected ? ProxyMode.rule : mode;

  // Version info
  String get version => _version;
  String get buildInfo => _buildInfo;

  /// Rule set snapshot of the loaded profile (freshness, entry counts, errors).
  RuleProviderReport get ruleSetReport => _ruleSetReport;

  /// Conversion warnings of the last generated config (dropped nodes, missing
  /// rule sets, unavailable outbound targets, …).
  List<String> get configWarnings => _configWarnings;

  bool get isRefreshingRuleSets => _isRefreshingRuleSets;

  AppStateProvider() {
    AppLifecycle.instance.active.addListener(_onLifecycleChanged);
    AppLifecycle.instance.visible.addListener(_onVisibilityChanged);
    _initialization = _loadSettings();
    if (PlatformUtils.isDesktop) {
      _desktopExitListener = AppLifecycleListener(
        onExitRequested: () async {
          final stopped = await _operations.run(() async {
            await _initialization;
            final platform = PlatformProxyService.instance;
            if (_isServiceRunning ||
                platform.tunModeEnabled ||
                platform.tunNeedsCleanup) {
              return _stopService();
            }
            return !Platform.isWindows || await _restoreWindowsProxy();
          });
          if (stopped) return AppExitResponse.exit;
          if (!_disposed) notifyListeners();
          return AppExitResponse.cancel;
        },
      );
    }
    _loadVersionInfo();
    _syncTimers();
    _initializePlatformProxyService();
    PlatformProxyService.instance.onVpnStatusChanged = _onVpnStatusChanged;
  }

  Future<void> applyProfileRefresh(
    String profileId,
    RuleProviderReport report,
    List<String> warnings,
    bool contentChanged,
    String source,
  ) => _operations.run(() async {
    if (_disposed || profileId != _activeProfileId) return;
    if (contentChanged && !_isServiceRunning) {
      _isInitialized = false;
      final engine = ConfiguredProxyEngine.instance;
      if (engine.supportsProfile(profileId)) await engine.stop(stopCorduit);
    }
    if (_isServiceRunning &&
        (contentChanged ||
            _reloadPending ||
            !mapEquals(report.paths, _ruleSetReport.paths))) {
      if (!await _refreshRuleSets(
        prepared: (source: source, report: report, warnings: warnings),
      )) {
        ServiceDiagnostics.maintenance(
          'Live reload failed for profile $profileId.',
        );
      }
    } else if (_isServiceRunning &&
        await StorageService.instance.getEffectiveProfileConfig(profileId) ==
            source) {
      _ruleSetReport = report;
      notifyListeners();
    }
  });

  void _initializePlatformProxyService() {
    debugPrint('=== AppStateProvider: Initializing PlatformProxyService ===');
    final service = PlatformProxyService.instance;
    debugPrint(
      'AppStateProvider: PlatformProxyService initialized, vpnFd=${service.vpnFd}',
    );
  }

  @override
  void dispose() {
    _disposed = true;
    final platform = PlatformProxyService.instance;
    if (platform.onVpnStatusChanged == _onVpnStatusChanged) {
      platform.onVpnStatusChanged = null;
    }
    AppLifecycle.instance.active.removeListener(_onLifecycleChanged);
    AppLifecycle.instance.visible.removeListener(_onVisibilityChanged);
    _statusTimer?.cancel();
    _desktopExitListener?.dispose();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Refresh scheduling
  // ---------------------------------------------------------------------------

  /// How often the live traffic sample is taken. Only runs while a screen is
  /// actually showing it — see [retainLiveStats].
  static const Duration _liveStatsInterval = Duration(seconds: 1);

  /// How often the status and lifetime counters are re-read. They feed a
  /// summary, not a gauge, and each read is a hop across the FFI boundary, so
  /// they are sampled on a slower beat than the traffic figure.
  static const int _slowPollEveryTicks = 5;

  /// Screens that display live traffic hold a claim; the fast refresh runs
  /// only while at least one is held. Without this the app would poll at 1 Hz
  /// on the settings screen, where nothing on screen depends on the answer.
  int _liveStatsClaims = 0;

  /// Called from a screen's `initState`; pair with [releaseLiveStats] in
  /// `dispose`.
  void retainLiveStats() {
    _liveStatsClaims++;
    _syncTimers();
  }

  void releaseLiveStats() {
    if (_liveStatsClaims == 0) return;
    _liveStatsClaims--;
    _syncTimers();
  }

  void _onLifecycleChanged() {
    if (AppLifecycle.instance.isActive &&
        (!_isServiceRunning ||
            (PlatformUtils.isOHOS && _liveStatsClaims == 0))) {
      unawaited(_operations.run(_adoptMobileVpn));
    }
  }

  void _onVisibilityChanged() => _syncTimers();

  Future<void> _adoptMobileVpn() async {
    if (PlatformUtils.isOHOS) {
      if (!_disposed && !_isLoading) await _refreshStatus();
      return;
    }
    if (!Platform.isAndroid ||
        _disposed ||
        _isLoading ||
        _isServiceRunning ||
        !NativeCoreService.instance.isReady) {
      return;
    }
    try {
      final platform = PlatformProxyService.instance;
      final capture = await platform.attachAndroidCapture();
      _captureChecked = !platform.rootCleanupPending;
      if (capture == null || _disposed) return;
      if (!_domainFilter.applies && !capture.protectDns) {
        _proxyMode = platform.currentProxyMode;
      }
      _activeProfileId = await StorageService.instance.getActiveProfileId();
      final fingerprint = capture.fingerprint;
      _appliedConfig = null;
      if (fingerprint != null) {
        final general = await getGeneralSnapshot();
        final port = general.mixedPort;
        _appliedConfig = AppliedConfiguration.fromFingerprint(
          fingerprint,
          probeListener: port != null && port > 0
              ? (
                  host: general.bindAddress,
                  port: port,
                  user: null,
                  password: null,
                )
              : null,
        );
      }
      final savedDns = await StorageService.instance.getDnsSettings();
      _appliedDnsSettings = savedDns.copyWith(
        requireEncryptedDns: capture.protectDns,
        useRecursiveResolver:
            !capture.protectDns && savedDns.useRecursiveResolver,
      );
      _recursiveDnsAddress = (await getRecursiveDnsStatus()).listen;
      late final ProxyStatus status;
      await ConfiguredProxyEngine.instance.configure(_activeProfileId, (
        _,
      ) async {
        status = await getCorduitStatus();
        final attached = capture.fd < 0
            ? platform.rootBackendActive && !platform.rootCleanupPending
            : platform.ownsAndroidVpn(capture);
        if (!status.running || _disposed || !attached) {
          throw StateError('Restored VPN stopped while attaching the UI');
        }
      });
      _proxyStatus = status;
      _isInitialized = true;
      _isServiceRunning = true;
      _syncTimers();
      notifyListeners();
    } catch (error) {
      _captureChecked = false;
      debugPrint('Cannot synchronize the Android VPN session: $error');
    }
  }

  void _onVpnStatusChanged(bool running) {
    if (PlatformUtils.isOHOS && !_disposed) {
      // A stop can arrive during a reload. Recheck ownership once it commits.
      unawaited(
        _operations.run(() async {
          if (_disposed) return;
          if (!running && PlatformProxyService.instance.ohosClient == null) {
            await _acceptOhosSnapshot(null);
          } else {
            await _adoptMobileVpn();
          }
        }),
      );
      return;
    }
    if (running && !_isServiceRunning && !_isLoading && !_disposed) {
      unawaited(_operations.run(_adoptMobileVpn));
    }
    if (!running && _isServiceRunning && !_isLoading && !_disposed) {
      unawaited(
        _operations.run(() async {
          final platform = PlatformProxyService.instance;
          if (_disposed ||
              !_isServiceRunning ||
              platform.tunModeEnabled ||
              platform.rootBackendActive ||
              platform.rootCleanupPending) {
            return;
          }
          await _stopService();
        }),
      );
    }
  }

  /// Bring the set of running timers in line with what is actually being watched
  void _syncTimers() {
    if (_disposed) return;

    final watching = AppLifecycle.instance.isVisible && _liveStatsClaims > 0;
    if (watching && _isServiceRunning) {
      if (_statusTimer == null) {
        _statusTicks = _slowPollEveryTicks - 1;
        final timer = _statusTimer = Timer.periodic(
          _liveStatsInterval,
          (timer) => _refreshStatus(visiblePoll: timer),
        );
        scheduleMicrotask(() => _refreshStatus(visiblePoll: timer));
      }
    } else {
      _statusTimer?.cancel();
      _statusTimer = null;
    }
  }

  /// Build the engine from the active profile.
  ///
  /// [startResolver] decides whether the local recursive resolver is brought
  /// up as part of this: it is only needed when the engine is about to run, so
  /// the startup path leaves it alone.
  Future<void> _initializeFromActiveProfile({
    bool startResolver = false,
    bool preferCachedRules = false,
  }) async {
    _initializationError = null;
    if (!NativeCoreService.instance.isReady) {
      debugPrint('Cannot initialize from profile: RustLib not initialized');
      _isInitialized = false;
      return;
    }

    try {
      _configWarnings = const [];
      final storage = StorageService.instance;
      final activeProfileId = await storage.getActiveProfileId();
      final revision = storage.profileRevision;
      if (activeProfileId == null && !_domainFilter.enabled) {
        debugPrint('No active profile found');
        _isInitialized = false;
        return;
      }

      AppMemoryPolicy.checkHeadroom();
      final configContent = activeProfileId == null
          ? _localFilterProfile
          : await StorageService.instance.getEffectiveProfileConfig(
              activeProfileId,
            );
      if (configContent == null) {
        debugPrint('Active profile config not found');
        _isInitialized = false;
        return;
      }

      final generalSettings = await StorageService.instance
          .getGeneralSettings();
      final dnsSettings = await StorageService.instance.getDnsSettings();

      if (startResolver && !PlatformUtils.isOHOS) {
        await _ensureRecursiveDns(dnsSettings);
      }

      final (jsonConfig, next, report) = await _generateConfig(
        activeProfileId,
        configContent,
        generalSettings.copyWith(mode: _proxyMode.name),
        dnsSettings: dnsSettings,
        preferCachedRules: startResolver || preferCachedRules,
      );

      AppMemoryPolicy.prepareRuleBuild(report.entryCount);
      await _prepareGeoIp(next);
      if (activeProfileId != await storage.getActiveProfileId() ||
          (activeProfileId != null &&
              !await storage.profileStillMatches(
                revision,
                activeProfileId,
                configContent,
              ))) {
        throw StateError('Active profile changed during startup');
      }
      final local = ConfiguredProxyEngine.instance;
      if (PlatformUtils.isOHOS && startResolver) {
        // Only the extension needs a full rule index to forward traffic.
        if (local.hasLocalEngine) await local.stop(stopCorduit);
      } else {
        await local.configure(activeProfileId, (engine) async {
          if (Platform.isAndroid) {
            await PlatformProxyService.instance.preparePhysicalDns();
          }
          await initializeCorduit(configJson: jsonConfig);
          if (activeProfileId != null) {
            await ProfileSelections.restore(activeProfileId, engine);
          }
        });
      }
      _offlineInspection = false;
      _activeProfileId = activeProfileId;
      _appliedConfig = next;
      _appliedDnsSettings = dnsSettings;
      _appliedGeneralSettings = generalSettings;
      _reloadPending = false;
      _ruleSetReport = report;
      _isInitialized = true;
      _syncTimers();
      debugPrint(
        'ArcadiaPlus initialized from active profile: $activeProfileId',
      );
      notifyListeners();
    } catch (e, stackTrace) {
      final message = ServiceDiagnostics.profileFailure(e);
      _initializationError = message;
      // A native constructor error can include node options or a rule payload.
      debugPrint('Active profile initialization failed (${e.runtimeType})');
      _configWarnings = List.unmodifiable([..._configWarnings, message]);
      debugPrint('Stack trace: $stackTrace');
      _isInitialized = false;
    }
  }

  /// Offline node tests and rule inspection opt into engine construction.
  /// Serialization also prevents a page visit from racing a service start.
  Future<void> prepareEngine() => _operations.run(_prepareEngine);

  Future<void> prepareLatencyEngine(String? profileId) =>
      _operations.run(() async {
        await _initialization;
        if (_disposed) return;
        final storage = StorageService.instance;
        if (profileId != await storage.getActiveProfileId()) {
          throw const FormatException(
            'The active profile changed. Refresh the node list.',
          );
        }
        if (!_isServiceRunning &&
            !ConfiguredProxyEngine.instance.supportsProfile(profileId)) {
          if (profileId == null || !await _prepareOfflineLatency(profileId)) {
            await _prepareEngine(preferCachedRules: true);
            _offlineInspection = _isInitialized;
          }
        }
        if (!ConfiguredProxyEngine.instance.supportsProfile(profileId) ||
            profileId != await storage.getActiveProfileId()) {
          throw FormatException(
            _initializationError ??
                'The selected profile could not be prepared for testing.',
          );
        }
      });

  Future<bool> _prepareOfflineLatency(String id) async {
    final storage = StorageService.instance;
    final stamp = await storage.resolvedFileStamp(id);
    if (stamp == null) return false;
    final profile = (await storage.getProfiles())
        .where((profile) => profile.id == id)
        .firstOrNull;
    final general = await storage.getGeneralSettings();
    final dns = await storage.getDnsSettings();
    final systemDns = general.appendSystemDns && !dns.requireEncryptedDns
        ? await SystemDnsService.instance.read()
        : const <String>[];
    AppMemoryPolicy.checkHeadroom();
    final config = await compute(_readLatencyCandidate, (
      stamp.preview,
      profile?.ruleOverrides ?? '',
      general,
      dns,
      systemDns,
      profile?.localListeners ?? false,
    ));
    if (config == null) return false;
    if (_disposed ||
        id != await storage.getActiveProfileId() ||
        stamp != await storage.resolvedFileStamp(id)) {
      throw const FormatException(
        'The active profile changed. Refresh the node list.',
      );
    }
    await ConfiguredProxyEngine.instance.configure(id, (engine) async {
      if (Platform.isAndroid) {
        await PlatformProxyService.instance.preparePhysicalDns();
      }
      await initializeCorduit(configJson: config);
      await ProfileSelections.restore(id, engine);
    });
    _activeProfileId = id;
    _offlineInspection = true;
    _isInitialized = false;
    return true;
  }

  static Future<String?> _readLatencyCandidate(
    (PreviewRequest, String, GeneralSettings, DnsSettings, List<String>, bool)
    input,
  ) async {
    final (request, overrides, general, dns, systemDns, local) = input;
    final data = await StorageService.readPreviewData(request);
    return ConfigConverter.convertLatencyCandidate(
      (data.source, general, dns, systemDns, local),
      overrides: overrides,
      rulesOmitted: data.rulesOmitted,
    );
  }

  void setLatencyViewActive(bool active) {
    _latencyViewActive = active;
    if (!active) unawaited(_operations.run(_releaseOfflineInspection));
  }

  void retainRuleView() => _ruleViews++;

  void releaseRuleView() {
    if (--_ruleViews == 0) {
      unawaited(_operations.run(_releaseOfflineInspection));
    }
  }

  Future<void> _releaseOfflineInspection() async {
    // A rule view and a latency test may share a fully configured engine.
    // Recheck both owners after any queued restart or profile change.
    if (_disposed ||
        !_offlineInspection ||
        _isServiceRunning ||
        _ruleViews != 0 ||
        _latencyViewActive) {
      return;
    }
    _offlineInspection = false;
    _isInitialized = false;
    _appliedConfig = null;
    _appliedDnsSettings = null;
    _appliedGeneralSettings = null;
    final engine = ConfiguredProxyEngine.instance;
    if (engine.hasLocalEngine) {
      try {
        await engine.stop(stopCorduit);
      } catch (_) {
        ServiceDiagnostics.maintenance('Could not release the offline engine.');
      }
    }
    notifyListeners();
  }

  Future<void> _prepareEngine({bool preferCachedRules = false}) async {
    await _initialization;
    if (_disposed || _isServiceRunning) return;
    final profile = await StorageService.instance.getActiveProfileId();
    if (!_isInitialized ||
        !ConfiguredProxyEngine.instance.supportsProfile(profile)) {
      await _initializeFromActiveProfile(preferCachedRules: preferCachedRules);
    }
  }

  /// A local engine cannot report the extension's rule hit counters.
  Future<OhosVpnClient?> prepareRuleSource() => _operations.run(() async {
    await _initialization;
    if (PlatformUtils.isOHOS && _isServiceRunning) {
      final client = PlatformProxyService.instance.ohosClient;
      if (client == null || client.session != _ohosSession) {
        throw StateError('VPN session changed while opening rules');
      }
      return client;
    }
    final engine = ConfiguredProxyEngine.instance;
    final wasReady =
        _isInitialized &&
        engine.supportsProfile(
          await StorageService.instance.getActiveProfileId(),
        );
    await _prepareEngine();
    if (!wasReady && _isInitialized && !_isServiceRunning) {
      _offlineInspection = true;
    }
    return null;
  });

  /// Materialises the profile's rule sets and converts the profile into the
  /// engine's JSON document, collecting every conversion warning.
  Future<(String, AppliedConfiguration, RuleProviderReport)> _generateConfig(
    String? profileId,
    String configContent,
    GeneralSettings generalSettings, {
    bool forceRuleSets = false,
    bool preferCachedRules = false,
    DnsSettings? dnsSettings,
    DomainFilterSettings? domainFilter,
    (RuleProviderReport, List<String>)? prepared,
  }) async {
    final warnings = <String>[?_recursiveDnsWarning, ...?prepared?.$2];
    if (PlatformUtils.isMobile && generalSettings.mode == 'direct') {
      generalSettings = generalSettings.copyWith(mode: 'rule');
    }
    final storage = StorageService.instance;
    final dns = dnsSettings ?? await storage.getDnsSettings();
    final localListeners =
        profileId != null &&
        (await storage.getProfiles()).any(
          (profile) => profile.id == profileId && profile.localListeners,
        );
    final systemDnsServers =
        generalSettings.appendSystemDns && !dns.requireEncryptedDns
        ? await SystemDnsService.instance.read()
        : const <String>[];
    Future<(String, AppliedConfiguration, List<String>)> convert(
      RuleProviderReport report,
    ) => compute(_convertProfile, (
      configContent,
      generalSettings,
      dns,
      _recursiveDnsAddress,
      systemDnsServers,
      report.paths,
      domainFilter ?? _domainFilter,
      _keepRollback,
      localListeners,
    ));

    (String, AppliedConfiguration, List<String>)? checked;
    final report =
        prepared?.$1 ??
        (profileId == null
            ? const RuleProviderReport.empty()
            : await RuleProviderService.instance.prepare(
                profileId,
                configContent,
                allowLocalFiles: localListeners,
                force: forceRuleSets,
                preferCache: preferCachedRules,
                onWarning: warnings.add,
                validateUpdatesOnly: true,
                validate: (candidate) async {
                  final converted = await convert(candidate);
                  AppMemoryPolicy.prepareRuleBuild(candidate.entryCount);
                  await _validateRuleUpdate(
                    profileId,
                    configContent,
                    converted.$1,
                  );
                  checked = converted;
                },
              ));
    final (jsonConfig, snapshot, messages) = checked ?? await convert(report);
    warnings.addAll(messages);
    final failures = report.states.where((state) => state.error != null).length;
    if (failures != 0) {
      debugPrint('Rule providers with errors: $failures');
    }
    _configWarnings = List.unmodifiable(warnings.toSet());
    return (jsonConfig, snapshot, report);
  }

  /// Re-checks every rule set against its declared interval and, when the
  /// resulting config differs from the one the engine holds, reloads it.
  ///
  /// Called by the scheduler and by the UI's "update rule sets" action.
  Future<bool> refreshRuleSets({bool force = false}) =>
      _operations.run(() => _refreshRuleSets(force: force));

  Future<void> _validateRuleUpdate(
    String id,
    String source,
    String config,
  ) async {
    if (!await testConfiguration(config)) {
      throw const FormatException(
        'The engine rejected the profile or its rule sets.',
      );
    }
    if (await StorageService.instance.getEffectiveProfileConfig(id) != source) {
      throw StateError('The profile changed while preparing rule sets.');
    }
  }

  Future<bool> refreshStoredRuleSets() async {
    await _initialization;
    final storage = StorageService.instance;
    var success = true;
    for (final profile in await storage.getProfiles()) {
      final source = await storage.getEffectiveProfileConfig(profile.id);
      if (source == null) continue;
      final warnings = <String>[];
      final RuleProviderReport report;
      try {
        report = await RuleProviderService.instance.prepare(
          profile.id,
          source,
          allowLocalFiles: profile.localListeners,
          force: true,
          budget: null,
          onWarning: warnings.add,
          validateUpdatesOnly: true,
          validate: (candidate) async {
            AppMemoryPolicy.prepareRuleBuild(candidate.entryCount);
            final config = await compute(ConfigConverter.convertRuleCandidate, (
              source,
              await storage.getGeneralSettings(),
              await storage.getDnsSettings(),
              candidate.paths,
              profile.localListeners,
            ));
            await _validateRuleUpdate(profile.id, source, config);
          },
        );
      } catch (_) {
        ServiceDiagnostics.maintenance(
          'Rule update failed for profile ${profile.id}.',
        );
        success = false;
        continue;
      }
      if (report.states.any((state) => state.error != null)) success = false;
      if (await storage.getEffectiveProfileConfig(profile.id) != source) {
        success = false;
        continue;
      }
      await applyProfileRefresh(profile.id, report, warnings, false, source);
      if (_reloadPending && profile.id == _activeProfileId) success = false;
    }
    return success;
  }

  Future<bool> _refreshRuleSets({
    bool force = false,
    ({String source, RuleProviderReport report, List<String> warnings})?
    prepared,
    ProxyMode? mode,
    DomainFilterSettings? domainFilter,
  }) async {
    await _initialization;
    if (_isRefreshingRuleSets) return false;

    final storage = StorageService.instance;
    final profileId = _isServiceRunning
        ? _activeProfileId
        : await storage.getActiveProfileId();
    if (profileId == null && !_isServiceRunning) return false;
    final nextMode = mode ?? _proxyMode;
    final nextFilter = domainFilter ?? _domainFilter;

    _isRefreshingRuleSets = true;
    notifyListeners();
    try {
      final revision = storage.profileRevision;
      final configContent = profileId == null
          ? _localFilterProfile
          : await storage.getEffectiveProfileConfig(profileId);
      if (configContent == null) return false;
      final matchingReport =
          prepared != null && prepared.source == configContent
          ? (prepared.report, prepared.warnings)
          : null;

      final generalSettings =
          (_isServiceRunning ? _appliedGeneralSettings : null) ??
          await storage.getGeneralSettings();
      final (jsonConfig, next, report) = await _generateConfig(
        profileId,
        configContent,
        generalSettings.copyWith(mode: nextMode.name),
        forceRuleSets: force,
        preferCachedRules: prepared != null || domainFilter != null,
        dnsSettings: _isServiceRunning ? _appliedDnsSettings : null,
        domainFilter: nextFilter,
        prepared: matchingReport,
      );
      if (profileId != null &&
          !await storage.profileStillMatches(
            revision,
            profileId,
            configContent,
          )) {
        throw StateError('Profile changed during rule refresh');
      }
      if (_isServiceRunning && !next.sameAs(_appliedConfig)) {
        AppMemoryPolicy.prepareRuleBuild(report.entryCount);
        await _applyReload(jsonConfig, next, _engineMode(nextMode, nextFilter));
      }
      _ruleSetReport = report;
      _reloadPending = false;
      return true;
    } catch (e) {
      _reloadPending = _isServiceRunning;
      debugPrint('Rule refresh failed (${e.runtimeType})');
      return false;
    } finally {
      _isRefreshingRuleSets = false;
      notifyListeners();
    }
  }

  bool get _keepRollback => PlatformUtils.isOHOS || Platform.isWindows;

  Future<AppliedConfiguration> _rememberApplied(String config) =>
      compute(_snapshotApplied, (config, _keepRollback));

  Future<void> _prepareGeoIp(AppliedConfiguration next) async {
    if (next.needsGeoIp(_version)) {
      await NativeCoreService.instance.prepareGeoIp();
    }
  }

  Future<void> _applyReload(
    String config,
    AppliedConfiguration next,
    ProxyMode engineMode,
  ) async {
    await _prepareGeoIp(next);
    if (!PlatformUtils.isOHOS) {
      Object? rejected;
      StackTrace? rejectedAt;
      try {
        await ConfiguredProxyEngine.instance.configure(_activeProfileId, (
          engine,
        ) async {
          Future<void> install(String source) async {
            await reloadCorduit(configJson: source);
            if (_activeProfileId case final id?) {
              await ProfileSelections.restore(id, engine);
            }
          }

          try {
            await install(config);
          } catch (error, stack) {
            final previous = _appliedConfig?.rollbackSource;
            if (previous == null || !_isServiceRunning) rethrow;
            await install(previous);
            rejected = error;
            rejectedAt = stack;
          }
        });
      } catch (_) {
        if (Platform.isWindows && _isServiceRunning) {
          _serviceError = 'Proxy reload failed and the previous configuration could not be restored.';
          ServiceDiagnostics.failure(_serviceError!);
          await _stopService();
        }
        rethrow;
      }
      if (rejected case final error?) {
        Error.throwWithStackTrace(error, rejectedAt!);
      }
      _appliedConfig = next;
      ProxySelectionEvents.applied('profile-reloaded');
      return;
    }
    final platform = PlatformProxyService.instance;
    final previous = _appliedConfig;
    final local = ConfiguredProxyEngine.instance;
    if (!_isServiceRunning) {
      await local.configure(
        _activeProfileId,
        (_) => initializeCorduit(configJson: config),
      );
      _appliedConfig = next;
      _isInitialized = true;
      return;
    }
    if (previous == null) {
      throw StateError('No verified VPN configuration for rollback');
    }
    final live = await platform.sampleOhosVpn();
    if (live == null ||
        live.session != _ohosSession ||
        live.profileId != _activeProfileId ||
        !previous.matchesFingerprint(live.fingerprint)) {
      throw StateError('VPN session changed before reload');
    }
    try {
      if (!await platform.stopOhosSession(live.session)) {
        throw StateError('Cannot stop VPN for reload');
      }
      local.bindVpn(null, null);
      _isServiceRunning = false;
      _ohosSession = null;
      _resetTraffic();
      try {
        _appliedConfig = next;
        await _startOhosSession(engineMode);
      } catch (error) {
        _appliedConfig = previous;
        try {
          final active = await platform.sampleOhosVpn();
          if (active != null) {
            await _acceptOhosSnapshot(active);
            throw StateError('An active VPN prevented rollback');
          }
          await _startOhosSession(ProxyMode.values.byName(live.mode));
        } catch (rollback) {
          if (!_isServiceRunning) _isInitialized = false;
          _serviceError =
              'VPN update failed ($error). Rollback failed ($rollback).';
          ServiceDiagnostics.failure(_serviceError!);
          throw StateError(_serviceError!);
        }
        rethrow;
      }
      ProxySelectionEvents.applied('profile-reloaded');
    } finally {
      _syncTimers();
    }
  }

  Future<void> _ensureRecursiveDns(DnsSettings dnsSettings) async {
    _recursiveDnsWarning = null;
    try {
      if (!dnsSettings.useRecursiveResolver ||
          dnsSettings.requireEncryptedDns) {
        await _stopRecursiveDns();
        return;
      }

      final support = await getApplicationSupportDirectory();
      final cachePath =
          '${support.path}${Platform.pathSeparator}recursion-cache.rxc';
      _recursiveDnsAddress = await startRecursiveDns(
        listen: '127.0.0.1:0',
        cachePath: cachePath,
      );
      debugPrint(
        'RecurseX recursive resolver listening on $_recursiveDnsAddress',
      );
    } catch (e) {
      _recursiveDnsAddress = null;
      _recursiveDnsWarning =
          'Local recursive DNS is unavailable; configured upstreams remain active: $e';
      ServiceDiagnostics.warning(_recursiveDnsWarning!);
      debugPrint(_recursiveDnsWarning);
    }
  }

  Future<void> _stopRecursiveDns() async {
    _recursiveDnsWarning = null;
    try {
      await stopRecursiveDns();
    } catch (e) {
      debugPrint('Failed to stop the recursive resolver: $e');
    } finally {
      _recursiveDnsAddress = null;
    }
  }

  /// Set initialized state (called from ProfilesProvider when profile is selected)
  void setInitialized(bool value) {
    _isInitialized = value;
    notifyListeners();
  }

  // Load version information
  Future<void> _loadVersionInfo() async {
    if (!NativeCoreService.instance.isReady) {
      debugPrint('Skipping version info load: RustLib not initialized');
      return;
    }
    try {
      _version = await getVersion();
      _buildInfo = await getBuildInfo();
      notifyListeners();
    } catch (e) {
      debugPrint('Failed to load version info: $e');
    }
  }

  // Load settings from SharedPreferences
  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final generalSettings = await StorageService.instance.getGeneralSettings();
    final themeModeString = prefs.getString('themeMode') ?? 'system';
    _themeMode = ThemeMode.values.firstWhere(
      (mode) => mode.name == themeModeString,
      orElse: () => ThemeMode.system,
    );
    _autoSystemProxy = prefs.getBool('autoSystemProxy') ?? true;
    _autoVpnClose = prefs.getBool('autoVpnClose') ?? true;
    _domainFilter = StorageService.instance.getDomainFilterSettings();
    _proxyMode = ProxyMode.values.firstWhere(
      (mode) => mode.name == generalSettings.mode,
      orElse: () => ProxyMode.rule,
    );
    final restoredMode = RoutingModes.restore(_proxyMode);
    if (restoredMode != _proxyMode) {
      _proxyMode = restoredMode;
      await StorageService.instance.updateGeneralSettings(
        (current) => current.copyWith(mode: restoredMode.name),
      );
    }
    if (Platform.isWindows) {
      await _restoreWindowsProxy();
    } else if (PlatformUtils.isDesktop) {
      final platform = PlatformProxyService.instance;
      try {
        if (Platform.isMacOS) {
          await platform.restoreMacOSSystemProxy();
        } else {
          await platform.restoreGnomeSystemProxy();
        }
      } catch (error) {
        _serviceError = 'System proxy restoration failed: $error';
        ServiceDiagnostics.failure(_serviceError!);
      }
    }
    await _adoptMobileVpn();
    if (Platform.isAndroid) {
      unawaited(PlatformProxyService.instance.refreshRootCapability());
    }
    if (NativeCoreService.instance.isReady && !_isServiceRunning) {
      await PlatformProxyService.instance.configureProxyMode(
        _effectiveProxyMode,
      );
    }
    notifyListeners();
  }

  Future<bool> _restoreWindowsProxy() async {
    try {
      final settings = await StorageService.instance.getGeneralSettings();
      await PlatformProxyService.instance.restoreWindowsSystemProxy(
        settings.mixedPort,
      );
      return true;
    } catch (e) {
      _serviceError = 'Windows system proxy restoration failed: $e';
      ServiceDiagnostics.failure(_serviceError!);
      return false;
    }
  }

  // Save settings to SharedPreferences
  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('themeMode', _themeMode.name);
    await prefs.setBool('autoSystemProxy', _autoSystemProxy);
    await prefs.setBool('autoVpnClose', _autoVpnClose);
  }

  // Auto proxy settings
  Future<void> setAutoSystemProxy(bool value) async {
    _autoSystemProxy = value;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> setAutoVpnClose(bool value) async {
    _autoVpnClose = value;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> setDomainFilter(DomainFilterSettings next) =>
      _operations.run(() async {
        await _initialization;
        final previous = _domainFilter;
        if (previous.enabled == next.enabled &&
            listEquals(previous.patterns, next.patterns)) {
          return;
        }
        if (next.applies &&
            Platform.isLinux &&
            !PlatformUtils.isOHOS &&
            await PlatformProxyService.instance.checkTunModeStatus()) {
          throw UnsupportedError(
            'Linux TUN and domain filtering cannot run together',
          );
        }
        await StorageService.instance.saveDomainFilterSettings(
          next,
          afterWrite: _isServiceRunning && (previous.applies || next.applies)
              ? () => _applyLiveDomainRouting(
                  _proxyMode,
                  previous,
                  _proxyMode,
                  next,
                )
              : null,
        );
        _domainFilter = next;
        if (!_isServiceRunning) _isInitialized = false;
        notifyListeners();
      });

  Future<void> _applyLiveDomainRouting(
    ProxyMode previousMode,
    DomainFilterSettings previousFilter,
    ProxyMode nextMode,
    DomainFilterSettings nextFilter,
  ) async {
    final previousEngineMode = _engineMode(previousMode, previousFilter);
    final nextEngineMode = _engineMode(nextMode, nextFilter);
    final platform = PlatformProxyService.instance;
    // HarmonyOS's extension applies the engine mode when it reloads the config.
    final changeMode =
        !PlatformUtils.isOHOS && previousEngineMode != nextEngineMode;
    var changedMode = false;
    var reloaded = false;
    Future<void> applyMode() async {
      if (!await platform.configureProxyMode(nextEngineMode)) {
        throw StateError('Native router rejected ${nextEngineMode.name} mode');
      }
      changedMode = true;
    }

    try {
      // Install the policy before entering Rule mode and switch away before
      // removing it. The routing fallback stays valid throughout the change.
      if (changeMode && !nextFilter.applies) await applyMode();
      reloaded = await _refreshRuleSets(
        mode: nextMode,
        domainFilter: nextFilter,
      );
      if (!reloaded) throw StateError('Could not reload the domain filter');
      if (changeMode && nextFilter.applies) await applyMode();
    } catch (_) {
      final modeRestored =
          !changedMode || await platform.configureProxyMode(previousEngineMode);
      final configRestored =
          !reloaded ||
          await _refreshRuleSets(
            mode: previousMode,
            domainFilter: previousFilter,
          );
      if (!modeRestored || !configRestored) {
        _serviceError = 'Could not restore the previous routing configuration.';
        ServiceDiagnostics.failure(_serviceError!);
        await _stopService();
      }
      rethrow;
    }
  }

  Future<bool> setProxyMode(ProxyMode mode) =>
      _operations.run(() => _setProxyMode(mode));

  Future<bool> _setProxyMode(ProxyMode mode) async {
    await _initialization;
    if (!RoutingModes.available().contains(mode)) return false;
    if (_proxyMode == mode) return true;

    final previousMode = _proxyMode;
    final live =
        NativeCoreService.instance.isReady &&
        (_isInitialized || _isServiceRunning);
    final reloadForFilter =
        (_domainFilter.applies || _androidDnsProtected) && _isServiceRunning;
    Future<void> applyMode(ProxyMode from, ProxyMode to) async {
      if (reloadForFilter) {
        await _applyLiveDomainRouting(from, _domainFilter, to, _domainFilter);
      } else if (!await PlatformProxyService.instance.configureProxyMode(
        _engineMode(to, _domainFilter),
      )) {
        throw StateError('Native router rejected ${to.name} mode');
      }
    }

    var changedRouter = false;
    try {
      if (live) {
        await applyMode(previousMode, mode);
        changedRouter = true;
      }
      await StorageService.instance.updateGeneralSettings(
        (current) => current.copyWith(mode: mode.name),
      );
      _proxyMode = mode;
      if (_domainFilter.applies && !_isServiceRunning) _isInitialized = false;
      ProxySelectionEvents.applied('mode:${mode.name}');
      notifyListeners();
      return true;
    } catch (error) {
      if (changedRouter) {
        try {
          await applyMode(mode, previousMode);
        } catch (_) {
          _serviceError = 'Could not restore the previous routing mode.';
          ServiceDiagnostics.failure(_serviceError!);
          await _stopService();
        }
      }
      _proxyMode = previousMode;
      notifyListeners();
      debugPrint('Failed to set proxy mode: $error');
      return false;
    }
  }

  // Theme management
  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await _saveSettings();
    notifyListeners();
  }

  // Service management
  Future<bool> enableDesktopSystemProxy(List<String> bypass) => _operations.run(
    () => _enableDesktopSystemProxy(
      _isServiceRunning ? probeListener : null,
      bypass,
    ),
  );

  Future<bool> _enableDesktopSystemProxy(
    ProbeListener? listener,
    List<String> bypass,
  ) => PlatformProxyService.instance.useDesktopProxyListener(listener, bypass);

  Future<bool> setRootBackendEnabled(bool enabled) => _operations.run(() async {
    await _initialization;
    final platform = PlatformProxyService.instance;
    final dns =
        _appliedDnsSettings ?? await StorageService.instance.getDnsSettings();
    _serviceError = null;
    final prefs = await SharedPreferences.getInstance();
    if (!enabled) await prefs.remove(_rootPreference);
    final changed = await platform.setRootBackendEnabled(enabled, dns: dns);
    if (changed && enabled) {
      await prefs.setString(
        _rootPreference,
        platform.rootBackendActive ? 'resume' : 'enabled',
      );
    }
    _captureChecked = !platform.rootCleanupPending;
    if (!changed &&
        _isServiceRunning &&
        !platform.androidCaptureActive &&
        !platform.rootCleanupPending) {
      final message = platform.lastTunError ?? platform.rootCapabilityReason;
      await _stopService();
      _serviceError = message;
    }
    if (platform.androidCaptureActive && !_isServiceRunning) {
      await _adoptMobileVpn();
    }
    notifyListeners();
    return changed;
  });

  Future<void> restoreAndroidRootCapture() => _operations.run(() async {
    await _initialization;
    if (_disposed) return;
    final prefs = await SharedPreferences.getInstance();
    final preference = prefs.getString(_rootPreference);
    final platform = PlatformProxyService.instance;
    _captureChecked = await platform.restoreRootPreference(
      enabled: preference != null,
    );
    if (_isServiceRunning && !platform.androidCaptureActive) {
      _isServiceRunning = false;
      _isInitialized = false;
      _resetTraffic();
      _syncTimers();
    }
    if (_captureChecked &&
        !_isServiceRunning &&
        !platform.tunModeEnabled &&
        preference == 'resume') {
      await _startService();
    }
    notifyListeners();
  });

  Future<bool> startService() => _operations.run(_startService);

  Future<bool> _startService() async {
    await _initialization;
    final platform = PlatformProxyService.instance;
    if (Platform.isAndroid && platform.rootCleanupPending) {
      _serviceError =
          platform.rootCapabilityReason ?? 'Root cleanup is incomplete';
      ServiceDiagnostics.failure(_serviceError!);
      notifyListeners();
      return false;
    }
    if (_isServiceRunning) return true;
    if (!NativeCoreService.instance.isReady) {
      _serviceError =
          NativeCoreService.instance.lastError ?? 'Native core is not ready';
      ServiceDiagnostics.failure(_serviceError!);
      notifyListeners();
      debugPrint('Cannot start service: RustLib not initialized');
      return false;
    }

    final startingSession = platform.androidVpnSession;
    _isLoading = true;
    _serviceError = null;
    if (Platform.isAndroid) {
      _androidVpnStartupPhase = AndroidVpnStartupPhase.preparing;
    }
    notifyListeners();

    try {
      if (PlatformUtils.isOHOS) {
        final existing = await PlatformProxyService.instance.sampleOhosVpn();
        if (existing != null) {
          await _acceptOhosSnapshot(existing);
          return _isServiceRunning;
        }
      }
      debugPrint('Re-initializing ArcadiaPlus...');
      await _initializeFromActiveProfile(startResolver: true);

      if (!_isInitialized) {
        throw StateError(
          _initializationError ?? 'No usable profile is selected',
        );
      }
      if (Platform.isAndroid) {
        _androidVpnStartupPhase = AndroidVpnStartupPhase.startingCore;
        notifyListeners();
      }

      debugPrint('Starting ArcadiaPlus proxy...');
      if (PlatformUtils.isOHOS) {
        await _startOhosSession(_effectiveProxyMode);
      } else {
        if (!await PlatformProxyService.instance.configureProxyMode(
          _effectiveProxyMode,
        )) {
          throw StateError('Cannot apply the selected routing mode');
        }
        // New connections can arrive as soon as startCorduit opens a listener.
        await startCorduit();
        final status = await getCorduitStatus();
        if (!status.running) {
          throw StateError('Proxy engine stopped during startup');
        }
        _proxyStatus = status;
      }

      if (PlatformUtils.isDesktop && _autoSystemProxy) {
        final network = await StorageService.instance.getNetworkSettings();
        if (!await _enableDesktopSystemProxy(
          probeListener,
          network.bypassDomains,
        )) {
          final reason =
              platform.lastSystemProxyError ?? 'Cannot enable the system proxy';
          if (Platform.isWindows) throw StateError(reason);
          _serviceError = reason;
          ServiceDiagnostics.failure(reason);
        }
      }

      if (Platform.isAndroid) {
        _androidVpnStartupPhase = AndroidVpnStartupPhase.connecting;
        notifyListeners();
        if (platform.rootBackendRequested) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_rootPreference, 'resume');
          if (!await platform.enableRootBackend(
            protectDns: _androidDnsProtected,
          )) {
            throw StateError(
              platform.rootCapabilityReason ?? 'Android root capture failed',
            );
          }
        } else if (!await platform.enableTunMode(
          mode: _effectiveProxyMode,
          allowLan: _appliedGeneralSettings!.allowLan,
          protectDns: _androidDnsProtected,
          interceptDns:
              _appliedDnsSettings?.effectiveTunDnsMode != TunDnsMode.disabled,
        )) {
          final error = platform.lastTunError;
          if (error != null) throw StateError(error);
          // The user dismissed Android's VPN consent dialog.
          await _stopService(androidSession: startingSession);
          return false;
        }
      }

      _isServiceRunning = true;
      _syncTimers();
      debugPrint('ArcadiaPlus proxy started successfully');
      return true;
    } catch (e, stackTrace) {
      final failure = e is StateError ? e.message : e.toString();
      ServiceDiagnostics.failure(failure);
      debugPrint('Service startup failed (${e.runtimeType})');
      debugPrint('Stack trace: $stackTrace');
      if (!PlatformUtils.isOHOS) {
        await _stopService(androidSession: startingSession);
      }
      _serviceError = failure;
      _isInitialized = false;
      return false;
    } finally {
      _androidVpnStartupPhase = null;
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> stopService() {
    final platform = PlatformProxyService.instance;
    final session = platform.androidVpnSession;
    return _operations.run(() async {
      if (Platform.isAndroid && platform.rootBackendRequested) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_rootPreference, 'enabled');
      }
      await _stopService(androidSession: session);
    });
  }

  Future<bool> _stopService({int? androidSession}) async {
    final platform = PlatformProxyService.instance;
    androidSession ??= platform.androidVpnSession;
    await _initialization;
    if (Platform.isAndroid && androidSession != platform.androidVpnSession) {
      return false;
    }
    _isLoading = true;
    notifyListeners();

    try {
      debugPrint('Stopping ArcadiaPlus service...');

      if (!PlatformUtils.isOHOS) {
        _isServiceRunning = false;
        _syncTimers();
      }

      if (Platform.isAndroid) {
        final session = androidSession;
        final stopped = await ConfiguredProxyEngine.instance.stopIf(
          () => platform.stopAndroidService(session),
        );
        if (!stopped) {
          throw StateError(platform.lastTunError ?? 'Android session changed');
        }
        _recursiveDnsAddress = null;
        _recursiveDnsWarning = null;
      } else if (PlatformUtils.isOHOS ||
          platform.tunModeEnabled ||
          platform.tunNeedsCleanup) {
        final session = _ohosSession;
        final stopped = PlatformUtils.isOHOS
            ? session == null
                  ? platform.ohosClient == null
                  : await platform.stopOhosSession(session)
            : await platform.disableTunMode();
        if (!stopped) {
          throw StateError(
            platform.lastTunError ?? 'Could not confirm tunnel shutdown',
          );
        }
        debugPrint('VPN disabled automatically');

        if (PlatformUtils.isOHOS) {
          await _acceptOhosSnapshot(null);
          _serviceError = null;
          return true;
        } else {
          await Future.delayed(const Duration(milliseconds: 500));
        }
      }
      if (Platform.isWindows) {
        final port =
            probeListener?.port ??
            (await StorageService.instance.getGeneralSettings()).mixedPort;
        await PlatformProxyService.instance.restoreWindowsSystemProxy(port);
      } else if (PlatformUtils.isLinux && !PlatformUtils.isOHOS) {
        await platform.restoreGnomeSystemProxy();
      } else if (Platform.isMacOS) {
        await platform.restoreMacOSSystemProxy();
        await platform.checkSystemProxyStatus();
      }

      if (!Platform.isAndroid) {
        await ConfiguredProxyEngine.instance.stop(stopCorduit);
        await _stopRecursiveDns();
      }
      _isServiceRunning = false;
      _appliedDnsSettings = null;
      _appliedGeneralSettings = null;
      _appliedConfig = null;
      _isInitialized = false;
      _proxyStatus = null;
      _ohosSession = null;
      _resetTraffic();
      _serviceError = null;
      debugPrint('ArcadiaPlus service stopped');
      return true;
    } catch (e) {
      debugPrint('Failed to stop service: $e');
      _serviceError = e.toString();
      if (PlatformUtils.isOHOS) {
        try {
          await _acceptOhosSnapshot(
            await PlatformProxyService.instance.sampleOhosVpn(),
          );
        } catch (_) {
          _markVpnUnavailable();
        }
        _serviceError = e.toString();
        return false;
      }
      final platform = PlatformProxyService.instance;
      try {
        _isServiceRunning =
            (await getCorduitStatus()).running &&
            (!Platform.isAndroid || platform.androidCaptureActive);
      } catch (_) {
        _isServiceRunning = Platform.isAndroid
            ? platform.androidCaptureActive
            : platform.tunModeEnabled;
      }
      _syncTimers();
      if (!_isServiceRunning) {
        _isInitialized = false;
        _resetTraffic();
      }
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> restartService() => _operations.run(() async {
    if (await _stopService()) await _startService();
  });

  void _resetTraffic() {
    _vpnStatusUnavailable = false;
    discardConnectionSnapshot();
    _trafficStats = null;
    _totalConnections = BigInt.zero;
    _activeConnectionCount = BigInt.zero;
    _totalUploadBytes = BigInt.zero;
    _totalDownloadBytes = BigInt.zero;
    _currentUploadSpeed = BigInt.zero;
    _currentDownloadSpeed = BigInt.zero;
  }

  Future<void> _startOhosSession(ProxyMode mode) async {
    final platform = PlatformProxyService.instance;
    if (platform.ohosClient != null) {
      throw StateError('VPN session changed before startup');
    }
    await _prepareOhosEngine();
    if (!await platform.enableTunMode(mode: mode)) {
      throw StateError(
        platform.lastTunError ?? 'HarmonyOS VPN could not be established',
      );
    }
    final client = platform.ohosClient;
    if (client == null) throw StateError('VPN stopped during startup');
    _ohosSession = client.session;
    _vpnStatusUnavailable = false;
    _isServiceRunning = true;
    _isInitialized = true;
    ConfiguredProxyEngine.instance.bindVpn(client, _activeProfileId);
  }

  Future<File> _ohosConfigFile() async {
    final support = await getApplicationSupportDirectory();
    return File('${support.path}/engine/config.json');
  }

  /// Materialise what the HarmonyOS extension process needs to run the engine.
  ///
  /// The extension shares the app's sandbox but not this process's memory:
  /// the generated config and the unpacked GeoIP database reach it as files
  /// and paths, carried in the tunnel-start request. The engine log lands
  /// beside them, which is also where the settings screen looks when a start
  /// fails.
  Future<void> _prepareOhosEngine() async {
    final applied = _appliedConfig;
    if (applied == null) {
      throw StateError('No configuration for the VPN extension');
    }
    try {
      // A restored session may be rolled back before the local engine starts.
      final needsGeoIp = applied.needsGeoIp(_version);
      if (needsGeoIp) await NativeCoreService.instance.prepareGeoIp();
      final file = await _ohosConfigFile();
      final directory = await file.parent.create(recursive: true);
      final selections = await ProfileSelections.saved(_activeProfileId);
      final staging = File('${file.path}.selections.tmp');
      try {
        await staging.writeAsString(jsonEncode(selections), flush: true);
        await staging.rename('${file.path}.selections');
      } finally {
        if (await staging.exists()) await staging.delete();
      }
      await applied.writeRollback(file);
      PlatformProxyService.instance.prepareOhosEngine(
        configPath: file.path,
        profileId: _activeProfileId,
        geoipPath: needsGeoIp
            ? NativeCoreService.instance.geoIpDatabasePath
            : null,
        logPath: '${directory.path}${Platform.pathSeparator}engine.log',
      );
    } catch (e) {
      debugPrint('Failed to prepare the HarmonyOS engine files: $e');
      rethrow;
    }
  }

  bool _isRefreshing = false;

  void _markVpnUnavailable() {
    if (_disposed || !_isServiceRunning || _vpnStatusUnavailable) return;
    _vpnStatusUnavailable = true;
    _trafficStats = null;
    _currentUploadSpeed = BigInt.zero;
    _currentDownloadSpeed = BigInt.zero;
    discardConnectionSnapshot();
    notifyListeners();
  }

  Future<void> _acceptOhosSnapshot(OhosVpnSnapshot? sample) async {
    final platform = PlatformProxyService.instance;
    if (_disposed || platform.ohosClient?.session != sample?.session) return;
    if (sample == null) {
      if (!_isServiceRunning && _ohosSession == null) return;
      _ohosSession = null;
      _isServiceRunning = false;
      _isInitialized = false;
      _appliedConfig = null;
      _appliedDnsSettings = null;
      _appliedGeneralSettings = null;
      _resetTraffic();
      _syncTimers();
      final local = ConfiguredProxyEngine.instance;
      local.bindVpn(null, null);
      if (local.hasLocalEngine) {
        try {
          await local.stop(stopCorduit);
        } catch (error) {
          ServiceDiagnostics.maintenance(
            'VPN inspection cleanup failed: $error',
          );
        }
      }
      notifyListeners();
      return;
    }
    var changed = !_isServiceRunning || _ohosSession != sample.session;
    if (changed) {
      final storage = StorageService.instance;
      final local = ConfiguredProxyEngine.instance;
      AppliedConfiguration? verified;
      DnsSettings? dns;
      GeneralSettings? general;
      try {
        if (local.hasLocalEngine) {
          await local.stop(stopCorduit);
        }
        final file = await _ohosConfigFile();
        final candidate = await _rememberApplied(await file.readAsString());
        if (!candidate.matchesFingerprint(sample.fingerprint)) {
          throw StateError('Staged configuration differs from the running VPN');
        }
        dns = await storage.getDnsSettings();
        general = await storage.getGeneralSettings();
        verified = candidate;
      } catch (error) {
        ServiceDiagnostics.maintenance('VPN rollback unavailable: $error');
      }
      if (_disposed || platform.ohosClient?.session != sample.session) return;
      _activeProfileId = sample.profileId;
      _ohosSession = sample.session;
      _appliedConfig = verified;
      _appliedDnsSettings = dns;
      _appliedGeneralSettings = general;
      _isInitialized = verified != null;
      _isServiceRunning = true;
      local.bindVpn(
        verified == null ? null : platform.ohosClient,
        sample.profileId,
      );
      discardConnectionSnapshot();
      _syncTimers();
    }
    if (_vpnStatusUnavailable) {
      _vpnStatusUnavailable = false;
      changed = true;
    }
    if (!_domainFilter.applies && _proxyMode.name != sample.mode) {
      _proxyMode = ProxyMode.values.byName(sample.mode);
      changed = true;
    }
    if (sample.traffic != _trafficStats ||
        sample.totalConnections != _totalConnections ||
        sample.activeConnections != _activeConnectionCount) {
      _trafficStats = sample.traffic;
      _currentUploadSpeed = sample.traffic.uploadSpeed;
      _currentDownloadSpeed = sample.traffic.downloadSpeed;
      _totalUploadBytes = sample.traffic.upload;
      _totalDownloadBytes = sample.traffic.download;
      _totalConnections = sample.totalConnections;
      _activeConnectionCount = sample.activeConnections;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Sample the engine's live figures.
  ///
  /// Two rules keep this affordable:
  ///
  /// * **Sample as little as the screen needs.** Visible traffic counters
  ///   update once a second. Status and the lifetime
  ///   counters feed a summary card, so they ride a slower beat — they used to
  ///   be read every second, which meant four FFI hops per second, forever, to
  ///   discover that nothing had changed. The connection list is not read here
  ///   at all: its screen asks for it through [refreshConnections].
  /// * **Only speak up when something changed.** An idle proxy produces the
  ///   same zero speeds every tick; notifying on those rebuilds the home
  ///   screen once a second for no visible difference.
  Future<void> _refreshStatus({Timer? visiblePoll}) async {
    bool canPublish() =>
        !_disposed &&
        (visiblePoll == null || identical(visiblePoll, _statusTimer));
    // A listener being up does not mean the VPN startup transaction committed.
    if (_isLoading || !canPublish()) return;
    if (PlatformUtils.isOHOS) {
      if (_isRefreshing || _isRefreshingRuleSets) return;
      _isRefreshing = true;
      try {
        final sample = await PlatformProxyService.instance.sampleOhosVpn();
        if (canPublish() && !_isLoading && !_isRefreshingRuleSets) {
          await _acceptOhosSnapshot(sample);
        }
      } catch (error) {
        if (canPublish() && !_isLoading && !_isRefreshingRuleSets) {
          _markVpnUnavailable();
        }
        debugPrint('Cannot sample the VPN extension: $error');
      } finally {
        _isRefreshing = false;
      }
      return;
    }
    if (!NativeCoreService.instance.isReady) {
      debugPrint('Skipping status refresh: RustLib not initialized');
      return;
    }

    if (_isRefreshing) {
      return;
    }
    _isRefreshing = true;

    try {
      var changed = false;
      _statusTicks++;
      final sampleSlow = _statusTicks % _slowPollEveryTicks == 0;
      final status = sampleSlow ? await getCorduitStatus() : null;
      if (!canPublish()) return;
      final traffic = await getTrafficStats();
      if (!canPublish()) return;

      if (status != null) {
        if (status != _proxyStatus) {
          _proxyStatus = status;
          changed = true;
        }
        if (_proxyStatus != null) {
          if (_proxyStatus!.running) {
            if (!_isServiceRunning &&
                !_isLoading &&
                (!Platform.isAndroid ||
                    PlatformProxyService.instance.androidCaptureActive)) {
              _isServiceRunning = true;
              changed = true;
              _syncTimers();
            }
          } else if (_isServiceRunning && !_isLoading) {
            debugPrint(
              'WARNING: Proxy reports not running, but _isServiceRunning is true',
            );
            _isServiceRunning = false;
            changed = true;
            _syncTimers();
          }
        }
      }

      if (traffic != _trafficStats) {
        _trafficStats = traffic;
        changed = true;
      }

      // Use speed values directly from Rust tracker.
      if (_trafficStats != null) {
        final upload = _trafficStats!.uploadSpeed;
        final download = _trafficStats!.downloadSpeed;
        if (upload != _currentUploadSpeed) {
          _currentUploadSpeed = upload;
          changed = true;
        }
        if (download != _currentDownloadSpeed) {
          _currentDownloadSpeed = download;
          changed = true;
        }
      }

      if (!_isServiceRunning &&
          (_currentUploadSpeed != BigInt.zero ||
              _currentDownloadSpeed != BigInt.zero)) {
        _currentUploadSpeed = BigInt.zero;
        _currentDownloadSpeed = BigInt.zero;
        changed = true;
      }

      if (changed) notifyListeners();
    } catch (e) {
      debugPrint('Failed to refresh status: $e');
    } finally {
      _isRefreshing = false;
    }
  }

  /// Manual refresh (pull to refresh, the app-bar button, returning to a
  /// screen). Forces the slower samples as well, so a deliberate refresh
  /// really does refresh everything instead of waiting for the next slow tick.
  Future<void> refreshStatus() async {
    _statusTicks = _slowPollEveryTicks - 1;
    await _refreshStatus();
  }

  // ---- Connection list -------------------------------------------------------

  bool _isRefreshingConnections = false;
  int _connectionSnapshotRevision = 0;

  /// The connections page owns the large Dart snapshot. Native sessions keep
  /// running; an obsolete in-flight FFI reply must not recreate the snapshot.
  void discardConnectionSnapshot() {
    _connectionSnapshotRevision++;
    _activeConnections = const [];
    _connectionOffset = _connectionTotal = 0;
    _pendingConnectionOffset = null;
  }

  void showConnectionPage(int offset) {
    if (_disposed || offset < 0 || offset >= _connectionTotal) return;
    _pendingConnectionOffset = offset;
    _connectionSnapshotRevision++;
    unawaited(refreshConnections());
  }

  void _publishConnections(ConnectionWindowDto page) {
    if (page.offset == _connectionOffset &&
        page.total == _connectionTotal &&
        listEquals(page.rows, _activeConnections)) {
      return;
    }
    _activeConnections = UnmodifiableListView(page.rows);
    _connectionOffset = page.offset;
    _connectionTotal = page.total;
    notifyListeners();
  }

  /// Re-read the connection list and the lifetime counters that head it.
  Future<void> refreshConnections() async {
    if (_disposed ||
        !_isServiceRunning ||
        _isLoading ||
        _isRefreshingRuleSets ||
        _isRefreshingConnections) {
      return;
    }
    if (!PlatformUtils.isOHOS && !NativeCoreService.instance.isReady) return;
    _isRefreshingConnections = true;
    final revision = _connectionSnapshotRevision;
    final offset = _pendingConnectionOffset ?? _connectionOffset;
    _pendingConnectionOffset = null;
    try {
      if (PlatformUtils.isOHOS) {
        if (_liveStatsClaims == 0) await _refreshStatus();
        if (_vpnStatusUnavailable) return;
        final platform = PlatformProxyService.instance;
        final client = platform.ohosClient;
        if (client == null) return;
        bool current() =>
            !_disposed &&
            !_isLoading &&
            !_isRefreshingRuleSets &&
            revision == _connectionSnapshotRevision &&
            identical(client, platform.ohosClient) &&
            _ohosSession == client.session;
        if (!current()) return;
        final window = await client.connectionWindow(
          offset: offset,
          isCurrent: current,
        );
        if (current()) _publishConnections(window);
        return;
      }
      var changed = false;
      final window = await getConnectionWindow(offset: offset);
      if (_disposed || revision != _connectionSnapshotRevision) return;
      _publishConnections(window);

      final stats = await getConnectionStats();
      if (_disposed || revision != _connectionSnapshotRevision) return;
      if (stats.$1 != _totalConnections) {
        _totalConnections = stats.$1;
        changed = true;
      }
      if (stats.$2 != _totalUploadBytes) {
        _totalUploadBytes = stats.$2;
        changed = true;
      }
      if (stats.$3 != _totalDownloadBytes) {
        _totalDownloadBytes = stats.$3;
        changed = true;
      }
      if (stats.$4 != _activeConnectionCount) {
        _activeConnectionCount = stats.$4;
        changed = true;
      }

      if (changed) notifyListeners();
    } catch (e) {
      debugPrint('Failed to refresh connections: $e');
    } finally {
      _isRefreshingConnections = false;
      if (!_disposed && _pendingConnectionOffset != null) {
        unawaited(refreshConnections());
      }
    }
  }

  // Configuration management
  Future<bool> testConfiguration(String configJson) async {
    if (!NativeCoreService.instance.isReady) {
      debugPrint('Cannot test config: RustLib not initialized');
      return false;
    }
    try {
      final native = NativeCoreService.instance;
      if (native.geoIpDatabasePath == null &&
          (!AppliedConfiguration.supportsLazyGeoIp(_version) ||
              await compute(AppliedConfiguration.requiresGeoIp, configJson))) {
        await native.prepareGeoIp();
      }
      return await testConfig(configJson: configJson);
    } catch (_) {
      debugPrint('The native engine rejected the configuration.');
      return false;
    }
  }

  Future<void> loadConfiguration(String configJson) =>
      _operations.run(() => _updateConfiguration(configJson, reload: false));

  Future<void> reloadConfiguration(String configJson) =>
      _operations.run(() => _updateConfiguration(configJson, reload: true));

  Future<void> _updateConfiguration(
    String configJson, {
    required bool reload,
  }) async {
    await _initialization;
    if (!NativeCoreService.instance.isReady) {
      throw StateError('The native core is not ready');
    }
    _isLoading = true;
    notifyListeners();
    try {
      final config = ConfigConverter.withDomainFilter(
        configJson,
        _domainFilter,
        mode: _proxyMode.name,
      );
      final next = await _rememberApplied(config);
      if (reload || _isServiceRunning) {
        await _applyReload(config, next, _effectiveProxyMode);
      } else {
        await _prepareGeoIp(next);
        await ConfiguredProxyEngine.instance.configure(_activeProfileId, (
          _,
        ) async {
          await initializeCorduit(configJson: config);
        });
        _isInitialized = true;
        _appliedConfig = next;
      }
      await _refreshStatus();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // Connection management
  Future<void> closeConnectionById(String connectionId) async {
    if (PlatformUtils.isOHOS) {
      await closeActiveConnectionById(connectionId);
      return;
    }
    if (!NativeCoreService.instance.isReady) return;
    try {
      await closeConnection(connectionId: connectionId);
      await _refreshStatus();
    } catch (e) {
      debugPrint('Failed to close connection: $e');
    }
  }

  /// Close an active connection by ID (using connection tracker)
  Future<bool> closeActiveConnectionById(String connectionId) async {
    if (!PlatformUtils.isOHOS && !NativeCoreService.instance.isReady) {
      return false;
    }
    try {
      if (PlatformUtils.isOHOS) {
        final client = PlatformProxyService.instance.ohosClient;
        if (client == null || client.session != _ohosSession) return false;
        final closed = await client.close(connectionId);
        if (closed && _ohosSession == client.session) {
          _connectionSnapshotRevision++;
          final before = _activeConnections.length;
          _activeConnections = List.unmodifiable(
            _activeConnections.where((row) => row.id != connectionId),
          );
          _connectionTotal -= before - _activeConnections.length;
          notifyListeners();
          await refreshConnections();
        }
        await _refreshStatus();
        return closed;
      }
      final result = await closeActiveConnection(connectionId: connectionId);
      await _refreshStatus();
      if (result) await refreshConnections();
      return result;
    } catch (e) {
      debugPrint('Failed to close active connection: $e');
      return false;
    }
  }

  Future<void> closeAllActiveConnections() async {
    if (!PlatformUtils.isOHOS && !NativeCoreService.instance.isReady) return;
    try {
      if (PlatformUtils.isOHOS) {
        final client = PlatformProxyService.instance.ohosClient;
        if (client == null || client.session != _ohosSession) return;
        await client.closeAll();
        if (_ohosSession == client.session) {
          discardConnectionSnapshot();
          notifyListeners();
          await _refreshStatus();
        }
        return;
      }
      await closeAllConnections();
      discardConnectionSnapshot();
      notifyListeners();
      await _refreshStatus();
    } catch (e) {
      debugPrint('Failed to close all connections: $e');
      if (PlatformUtils.isOHOS) return;
      // A visible page is only a subset of the sessions. The alternate core
      // endpoint also closes the whole tracker, including off-screen entries.
      try {
        await closeAllConnectionsDto();
        discardConnectionSnapshot();
        notifyListeners();
      } catch (_) {
        await refreshConnections();
      }
      await _refreshStatus();
    }
  }

  /// Pushes a level into the subscriber of the already running process.
  ///
  /// The persisted value belongs to `GeneralSettings`; this is only the live
  /// half, so that changing the level takes effect without a restart. When
  /// the bridge is not up yet there is nothing to apply it to — the level
  /// travels through the configuration on the next start — which is not a
  /// failure. `false` means the engine refused it, and the caller has to say so.
  Future<bool> applyLogLevel(String level) async {
    if (!NativeCoreService.instance.isReady) {
      return true;
    }
    try {
      await setLogLevel(level: level);
      return true;
    } catch (e) {
      debugPrint('Failed to apply log level $level: $e');
      return false;
    }
  }

  // Get formatted traffic data
  String getFormattedTraffic(BigInt bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unitIndex = 0;

    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }

    // Always show 2 decimal places for better precision
    return '${value.toStringAsFixed(2)} ${units[unitIndex]}';
  }

  String getFormattedSpeed(BigInt bytesPerSecond) {
    return '${getFormattedTraffic(bytesPerSecond)}/s';
  }

  // Get connection status color
  Color getConnectionStatusColor() {
    if (_isServiceRunning) {
      return const Color(0xFF146C2E); // Success green
    } else {
      return const Color(0xFFBA1A1A); // Error red
    }
  }

  // Get connection status text
  String getConnectionStatusText() {
    if (_isLoading) {
      return 'Connecting...';
    } else if (_isServiceRunning) {
      return 'Connected';
    } else {
      return 'Disconnected';
    }
  }
}

enum AndroidVpnStartupPhase { preparing, startingCore, connecting }

AppliedConfiguration _snapshotApplied((String, bool) input) =>
    AppliedConfiguration(input.$1, keepRollback: input.$2);

// Parsing large subscriptions must not compete with gestures and frame layout.
(String, AppliedConfiguration, List<String>) _convertProfile(
  (
    String,
    GeneralSettings,
    DnsSettings,
    String?,
    List<String>,
    Map<String, String>,
    DomainFilterSettings,
    bool,
    bool,
  )
  input,
) {
  final warnings = <String>[];
  final config = ConfigConverter.convertClashYaml(
    input.$1,
    generalSettings: input.$2,
    dnsSettings: input.$3,
    recursiveDnsAddress: input.$4,
    systemDnsServers: input.$5,
    ruleProviderPaths: input.$6,
    domainFilter: input.$7,
    requireCompleteRules: true,
    allowLocalListeners: input.$9,
    onWarning: warnings.add,
  );
  final (json, snapshot) = AppliedConfiguration.encode(
    config,
    keepRollback: input.$8,
  );
  return (json, snapshot, warnings);
}
