import 'dart:async';
import 'dart:io' show HandshakeException;

import 'package:arcadiaplus/src/services/android_probe_dns.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/mihomo_groups.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/proxy_provider_service.dart';
import 'package:arcadiaplus/src/services/openvpn_import.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:arcadiaplus/src/services/subscription_transports.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/service_diagnostics.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/serial_task_queue.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:arcadia_expressive/material.dart';

enum ImportIssue {
  address,
  network,
  encryptedDns,
  tls,
  nodeTls,
  probeStatus,
  timeout,
  size,
  encoding,
  webPage,
  openVpn,
  vless,
  profile,
  routing,
  engine,
  changed,
  cancelled,
  storage,
}

typedef ReviewPartialImport = Future<bool> Function(PartialImport summary);
typedef RequestVpnLogin = Future<(String, String)?> Function(
  List<String> servers,
);

// Keep parser input, credentials and response bodies out of diagnostics, even
// when a manual refresh joins a download started by the maintenance timer.
final class _ImportFailure implements Exception {
  final ImportIssue issue;
  final int? status;
  final int? nodeNumber;
  final VlessIssue? vlessIssue;
  const _ImportFailure(
    this.issue, {
    this.status,
    this.nodeNumber,
    this.vlessIssue,
  });

  static _ImportFailure classify(
    Object error,
    ImportIssue stage,
  ) => switch (error) {
    _ImportFailure() => error,
    _UnsupportedRouting() => const _ImportFailure(ImportIssue.routing),
    _StaleProfileEdit() => const _ImportFailure(ImportIssue.changed),
    SubscriptionTooLarge() => const _ImportFailure(ImportIssue.size),
    SubscriptionEncoding() => const _ImportFailure(ImportIssue.encoding),
    SubscriptionWebPage() => const _ImportFailure(ImportIssue.webPage),
    UnverifiedSubscriptionTls() => const _ImportFailure(ImportIssue.nodeTls),
    UnsupportedProbeStatus() => const _ImportFailure(ImportIssue.probeStatus),
    OpenVpnOptionError() => _ImportFailure(
      ImportIssue.openVpn,
      nodeNumber: error.line,
    ),
    OpenVpnLoginRequired() => const _ImportFailure(ImportIssue.openVpn),
    InvalidVlessNode() => _ImportFailure(
      ImportIssue.vless,
      nodeNumber: error.number,
      vlessIssue: error.issue,
    ),
    SubscriptionStatus() => _ImportFailure(
      ImportIssue.network,
      status: error.status,
    ),
    MaintenanceDnsFailure() => const _ImportFailure(ImportIssue.encryptedDns),
    TimeoutException() => const _ImportFailure(ImportIssue.timeout),
    HandshakeException() => const _ImportFailure(ImportIssue.tls),
    FormatException() when stage == ImportIssue.network => const _ImportFailure(
      ImportIssue.address,
    ),
    _ => _ImportFailure(stage),
  };
}

class ProfilesProvider extends ChangeNotifier {
  List<ProfileConfig> _profiles = [];
  String? _activeProfileId;
  bool _isLoading = false;
  String? _error;

  List<ProfileConfig> get profiles => _profiles;
  String? get activeProfileId => _activeProfileId;
  bool get isLoading => _isLoading;
  String? get error => _error;
  _ImportFailure? _failure;
  int _unverifiedNodes = 0;
  int get unverifiedNodes => _unverifiedNodes;
  ImportIssue? get importIssue => _failure?.issue;
  int? get importStatus => _failure?.status;
  int? get importNodeNumber => _failure?.nodeNumber;
  VlessIssue? get importVlessIssue => _failure?.vlessIssue;

  ProfileConfig? get activeProfile {
    if (_activeProfileId == null) return null;
    try {
      return _profiles.firstWhere((p) => p.id == _activeProfileId);
    } catch (e) {
      return null;
    }
  }

  ProfilesProvider({
    this.onPrepared,
    this.validateConfig,
    RuleProviderService? ruleProviders,
  }) : _ruleProviders = ruleProviders ?? RuleProviderService.instance {
    unawaited(_initialize());
  }

  final Future<void> Function(
    String,
    RuleProviderReport,
    List<String>,
    bool,
    String,
  )?
  onPrepared;
  final Future<bool> Function(String)? validateConfig;
  final RuleProviderService _ruleProviders;
  final _changes = SerialTaskQueue();
  final _downloads =
      <
        String,
        ({bool providersOnly, Future<(RuleProviderReport, int)> result})
      >{};
  final _requests = <Completer<void>>{};
  final _retryAfter = <String, DateTime>{};
  Timer? _maintenanceTimer;
  DateTime? _lastRuleCheck;
  bool _maintaining = false;
  bool _disposed = false;

  Future<void> _initialize() async {
    await _loadProfiles();
    if (onPrepared == null || _disposed) return;
    AppLifecycle.instance.active.addListener(_onResume);
    _maintenanceTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (PlatformUtils.isDesktop || AppLifecycle.instance.isActive) {
        unawaited(_maintain());
      }
    });
    await _maintain();
  }

  void _onResume() {
    if (AppLifecycle.instance.isActive) unawaited(_maintain());
  }

  Future<void> _maintain() async {
    if (_maintaining || _disposed) return;
    _maintaining = true;
    final now = DateTime.now();
    final checkRules =
        _lastRuleCheck == null ||
        now.difference(_lastRuleCheck!) >= const Duration(minutes: 15) ||
        now.isBefore(_lastRuleCheck!);
    if (checkRules) _lastRuleCheck = now;
    try {
      final ids = _profiles.map((profile) => profile.id).toList();
      final active = _activeProfileId;
      if (active != null && ids.remove(active)) ids.insert(0, active);
      for (final id in ids) {
        if (_disposed) break;
        final profile = _profiles
            .where((profile) => profile.id == id)
            .firstOrNull;
        if (profile == null) continue;
        final updatedAt = profile.lastUpdated;
        final due =
            profile.type == 'url' &&
            profile.autoUpdate &&
            (updatedAt == null ||
                now.isBefore(updatedAt) ||
                now.difference(updatedAt) >=
                    Duration(
                      minutes: profile.autoUpdateInterval.clamp(1, 525600),
                    )) &&
            !now.isBefore(_retryAfter[id] ?? now);
        final providerDue =
            profile.autoUpdate &&
            profile.providerRevision != 0 &&
            !now.isBefore(_retryAfter[id] ?? now) &&
            profile.providerRefreshAt.any(
              (t) => t > 0 && t <= now.millisecondsSinceEpoch,
            );
        if ((due || providerDue) &&
            await _updateProfile(
              id,
              automatic: true,
              forceRules: false,
              providersOnly: !due,
            )) {
          _retryAfter.remove(id);
          continue;
        }
        if (due || providerDue) {
          _retryAfter[id] = DateTime.now().add(const Duration(minutes: 15));
        }
        if (checkRules &&
            !_disposed &&
            _profiles.any((profile) => profile.id == id)) {
          try {
            await _prepareStoredRules(id, force: false);
          } catch (_) {
            ServiceDiagnostics.maintenance(
              'Rule refresh failed for profile $id.',
            );
          }
        }
      }
    } finally {
      _maintaining = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _maintenanceTimer?.cancel();
    for (final request in _requests) {
      request.complete();
    }
    _requests.clear();
    AppLifecycle.instance.active.removeListener(_onResume);
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> _loadProfiles() => _changes.run(() async {
    _isLoading = true;
    notifyListeners();

    try {
      _profiles = await StorageService.instance.getProfiles();
      _activeProfileId = await StorageService.instance.getActiveProfileId();
    } catch (e) {
      debugPrint('Failed to load profiles: $e');
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  });

  Future<void> refresh() async {
    await _loadProfiles();
  }

  Future<void> loadProfiles() async {
    await _loadProfiles();
  }

  Future<bool> saveProfileOrder(List<String> ids) {
    final order = List<String>.of(ids, growable: false);
    return _changes.run(() async {
      if (_disposed) return false;
      try {
        final sorted = await StorageService.instance.reorderProfiles(order);
        if (sorted == null) return false;
        _profiles = sorted;
        notifyListeners();
        return true;
      } catch (_) {
        return false;
      }
    });
  }

  Future<ProviderSnapshot> _resolveProviders(
    String source, {
    String? localFile,
    Uri? origin,
    ProviderCache? previous,
    bool initialImport = false,
  }) async {
    if (!source.contains('proxy-providers')) {
      return (snapshot: null, refreshAt: const <int>[]);
    }
    final request = Completer<void>();
    _requests.add(request);
    try {
      return await ProxyProviderService.resolve(
        source,
        localFile: localFile,
        origin: origin,
        previous: previous,
        initialImport: initialImport,
        abortTrigger: request.future,
      );
    } finally {
      _requests.remove(request);
    }
  }

  Future<
    ({
      String content,
      String? snapshot,
      List<int> refreshAt,
      String previewIndex,
      int unverifiedNodes,
    })
  >
  _prepareImport(
    String source, {
    ProviderCache? previous,
    bool initialImport = false,
    String? localFile,
    Uri? origin,
    bool localListeners = false,
    ReviewPartialImport? review,
    RequestVpnLogin? login,
  }) async {
    if (_disposed) throw const _ImportFailure(ImportIssue.cancelled);
    final PreparedSubscription prepared;
    final PartialImport? partial;
    if (!source.contains(':')) {
      source = await compute(SubscriptionContent.unpack, source);
    }
    final (:snapshot, :refreshAt) = await _resolveProviders(
      source,
      previous: previous,
      initialImport: initialImport,
      localFile: localFile,
      origin: origin,
    );
    try {
      (prepared, partial) = await compute(
        SubscriptionContent.prepareCandidate,
        (
          snapshot ?? source,
          localListeners,
          review != null && snapshot == null,
        ),
      );
    } on OpenVpnLoginRequired catch (challenge) {
      // Refreshes cannot borrow credentials from an earlier revision.
      if (login == null || _disposed) rethrow;
      final credentials = await login(challenge.servers);
      if (credentials == null || _disposed) {
        throw const _ImportFailure(ImportIssue.cancelled);
      }
      final profile = await compute(SubscriptionContent.withOpenVpnLogin, (
        source,
        credentials,
      ));
      return _prepareImport(profile, localListeners: localListeners);
    }
    if (_disposed) throw const _ImportFailure(ImportIssue.cancelled);
    final check = prepared.routeCheck;
    final validate = validateConfig;
    final transport = prepared.transportCheck;
    if (transport != null) {
      var supported = false;
      try {
        supported = validate != null && await validate(transport);
      } catch (_) {
        // Some engine versions throw on an unrecognized transport option.
      }
      if (!supported) throw const _ImportFailure(ImportIssue.engine);
    }
    if (prepared.vpnCheck case final String vpn) {
      try {
        if (validate == null || !await validate(vpn)) {
          throw const _ImportFailure(ImportIssue.engine);
        }
      } catch (_) {
        // The offline constructor may reject or quote inline client material.
        throw const _ImportFailure(ImportIssue.engine);
      }
    }
    if (check != null && validate != null) {
      try {
        if (!await validate(check)) throw const _UnsupportedRouting();
      } catch (_) {
        // Native validation errors may quote the rule payload.
        throw const _UnsupportedRouting();
      }
    }
    if (partial != null &&
        (_disposed || review == null || !await review(partial) || _disposed)) {
      throw const _ImportFailure(ImportIssue.cancelled);
    }
    return (
      content: snapshot == null ? prepared.content : source,
      snapshot: snapshot,
      refreshAt: refreshAt,
      previewIndex: prepared.previewIndex,
      unverifiedNodes: prepared.unverifiedNodes,
    );
  }

  // Release the request before parsing YAML or waiting for a review prompt.
  Future<(String, String?)> _readSubscription(Uri address) async {
    if (_disposed) throw const _ImportFailure(ImportIssue.cancelled);
    final request = Completer<void>();
    _requests.add(request);
    try {
      final response = await ProfileDownload.get(
        address,
        abortTrigger: request.future,
      );
      if (_disposed) throw const _ImportFailure(ImportIssue.cancelled);
      return (response.body, response.headers['subscription-userinfo']);
    } finally {
      _requests.remove(request);
    }
  }

  Future<
    ({
      Uri address,
      String content,
      String? snapshot,
      String previewIndex,
      List<int> refreshAt,
      String? usage,
      int unverifiedNodes,
    })
  >
  _fetchSubscription(
    String source, {
    bool initialImport = false,
    ReviewPartialImport? review,
    RequestVpnLogin? login,
  }) async {
    var stage = ImportIssue.address;
    try {
      final address = ProfileDownload.subscriptionAddress(source);
      stage = ImportIssue.network;
      final (content, usage) = await _readSubscription(address);
      stage = ImportIssue.profile;
      final prepared = await _prepareImport(
        content,
        origin: address,
        initialImport: initialImport,
        review: review,
        login: login,
      );
      return (
        address: address,
        content: prepared.content,
        snapshot: prepared.snapshot,
        previewIndex: prepared.previewIndex,
        refreshAt: prepared.refreshAt,
        unverifiedNodes: prepared.unverifiedNodes,
        usage: usage,
      );
    } catch (error) {
      if (_disposed) throw const _ImportFailure(ImportIssue.cancelled);
      throw _ImportFailure.classify(error, stage);
    }
  }

  void _recordFailure(Object error, ImportIssue stage) {
    _unverifiedNodes = 0;
    final failure = _ImportFailure.classify(error, stage);
    _failure = failure;
    if (failure.issue == ImportIssue.cancelled) return;
    _error =
        'Profile operation failed (${failure.status ?? failure.issue.name})';
  }

  Future<bool> addProfileFromUrl(
    String name,
    String url, {
    ReviewPartialImport? review,
    RequestVpnLogin? login,
  }) async {
    url = url.trim();
    if (!ProfileDownload.isSubscription(url) &&
        SubscriptionContent.isNode(url)) {
      return addProfileFromFile(name, 'link', url, review: review);
    }
    _isLoading = true;
    _error = null;
    _failure = null;
    notifyListeners();
    try {
      final document = await _fetchSubscription(
        url,
        initialImport: true,
        review: review,
        login: login,
      );
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      final usage = _subscriptionUsage(document.usage);

      final profile = ProfileConfig(
        id: id,
        name: name,
        type: 'url',
        source: document.address.toString(),
        previewIndex: document.previewIndex,
        providerRevision: document.snapshot == null ? 0 : 1,
        providerRefreshAt: document.refreshAt,
        lastUpdated: DateTime.now(),
        expiresAt: usage.expiresAt,
        usedTraffic: usage.used,
        totalTraffic: usage.total,
      );

      await _addProfile(profile, document.content, document.snapshot);
      _unverifiedNodes = document.unverifiedNodes;
      return true;
    } catch (error) {
      _recordFailure(error, ImportIssue.storage);
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _addProfile(
    ProfileConfig profile,
    String content,
    String? snapshot,
  ) => _changes.run(() async {
    if (_disposed) throw const _ImportFailure(ImportIssue.cancelled);
    await StorageService.instance.addProfile(
      profile,
      content: content,
      snapshot: snapshot,
    );
    _profiles.add(profile);
  });

  Future<bool> addProfileFromFile(
    String name,
    String filePath,
    String content, {
    bool localListeners = false,
    ReviewPartialImport? review,
    RequestVpnLogin? login,
  }) async {
    _isLoading = true;
    _error = null;
    _failure = null;
    notifyListeners();

    var stage = ImportIssue.profile;
    try {
      final prepared = await _prepareImport(
        content,
        localListeners: localListeners,
        initialImport: true,
        localFile: localListeners ? filePath : null,
        review: review,
        login: login,
      );
      final id = DateTime.now().microsecondsSinceEpoch.toString();

      final profile = ProfileConfig(
        id: id,
        name: name,
        type: 'file',
        source: filePath,
        previewIndex: prepared.previewIndex,
        providerRevision: prepared.snapshot == null ? 0 : 1,
        providerRefreshAt: prepared.refreshAt,
        lastUpdated: DateTime.now(),
        localListeners: localListeners,
      );

      stage = ImportIssue.storage;
      await _addProfile(profile, prepared.content, prepared.snapshot);
      _unverifiedNodes = prepared.unverifiedNodes;
      return true;
    } catch (error) {
      _recordFailure(error, stage);
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updateProfile(String id, {RequestVpnLogin? login}) =>
      _updateProfile(id, automatic: false, forceRules: true, login: login);

  Future<bool> _updateProfile(
    String id, {
    bool providersOnly = false,
    required bool automatic,
    required bool forceRules,
    RequestVpnLogin? login,
  }) async {
    if (!automatic) {
      _isLoading = true;
      _error = null;
      _failure = null;
      notifyListeners();
    }
    try {
      // A scheduled list update cannot satisfy a manual refresh of the whole
      // profile. Let it finish before reading the revision for the next write.
      final pending = _downloads[id];
      if (!providersOnly && pending != null && pending.providersOnly) {
        try {
          await pending.result;
        } catch (_) {
          // A new parent document can fix a broken provider URL.
        }
      }
      if (_disposed) throw const _ImportFailure(ImportIssue.cancelled);
      final task = _downloads.putIfAbsent(
        id,
        () => (
          providersOnly: providersOnly,
          result:
              _downloadProfile(
                id,
                providersOnly: providersOnly,
                automatic: automatic,
                forceRules: forceRules,
                login: login,
              ).whenComplete(() {
                _downloads.remove(id);
              }),
        ),
      );
      final (report, unverified) = await task.result;
      if (!automatic) {
        _retryAfter.remove(id);
        _unverifiedNodes = unverified;
        if (report.states.any((state) => state.error != null)) {
          _error = 'Some rule sets could not be updated.';
        }
      }
      return true;
    } catch (error) {
      if (automatic) {
        final failure = _ImportFailure.classify(error, ImportIssue.profile);
        ServiceDiagnostics.maintenance(
          'Subscription update failed (${failure.status ?? failure.issue.name}). Profile $id.',
        );
      } else {
        _recordFailure(error, ImportIssue.profile);
      }
      return false;
    } finally {
      if (!automatic) _isLoading = false;
      notifyListeners();
    }
  }

  Future<(RuleProviderReport, int)> _downloadProfile(
    String id, {
    required bool providersOnly,
    required bool automatic,
    required bool forceRules,
    RequestVpnLogin? login,
  }) async {
    final profile = _profiles.where((profile) => profile.id == id).firstOrNull;
    if (profile == null ||
        (profile.type != 'url' && profile.providerRevision == 0)) {
      throw const _ImportFailure(ImportIssue.address);
    }
    // File and QR profiles refresh the lists referenced by the saved source.
    // Never treat an original file path or a clipboard label as a URL.
    final ({
      String content,
      String? snapshot,
      String previewIndex,
      List<int> refreshAt,
      String? usage,
      int unverifiedNodes,
    })
    document;
    if (profile.type == 'url' && !providersOnly) {
      final remote = await _fetchSubscription(profile.source, login: login);
      document = (
        content: remote.content,
        snapshot: remote.snapshot,
        previewIndex: remote.previewIndex,
        refreshAt: remote.refreshAt,
        usage: remote.usage,
        unverifiedNodes: remote.unverifiedNodes,
      );
    } else {
      final source = await StorageService.instance.getProfileConfig(id);
      if (source == null) throw const _ImportFailure(ImportIssue.storage);
      final cached = providersOnly
          ? await StorageService.instance.getResolvedProfileConfig(id)
          : null;
      final local = await _prepareImport(
        source,
        previous: cached == null
            ? null
            : (snapshot: cached, refreshAt: profile.providerRefreshAt),
        origin: profile.type == 'url'
            ? ProfileDownload.subscriptionAddress(profile.source)
            : null,
        localListeners: profile.localListeners,
        localFile: profile.localListeners ? profile.source : null,
      );
      document = (
        content: local.content,
        snapshot: local.snapshot,
        previewIndex: local.previewIndex,
        refreshAt: local.refreshAt,
        usage: null,
        unverifiedNodes: local.unverifiedNodes,
      );
    }
    final configContent = document.content;
    if (_disposed) throw const _StaleProfileEdit();
    final bool changed;
    final bool sourceChanged;
    try {
      sourceChanged =
          configContent != await StorageService.instance.getProfileConfig(id);
      changed =
          sourceChanged ||
          (document.snapshot != null &&
              document.snapshot !=
                  await StorageService.instance.getResolvedProfileConfig(id));
    } catch (_) {
      throw const _ImportFailure(ImportIssue.storage);
    }
    bool stillCurrent(ProfileConfig current) =>
        !_disposed &&
        current.source == profile.source &&
        current.providerRevision == profile.providerRevision &&
        current.lastUpdated == profile.lastUpdated &&
        current.ruleOverrides == profile.ruleOverrides &&
        (!automatic || current.autoUpdate);

    final usage = _subscriptionUsage(document.usage);
    final report = await _prepareAndSave(
      id,
      await _effectiveConfig(
        document.snapshot ?? configContent,
        profile.ruleOverrides,
      ),
      changed: changed,
      forceRules: forceRules,
      localListeners: profile.localListeners,
      persist: () async {
        final index = _profiles.indexWhere((p) => p.id == id);
        if (index == -1 || !stillCurrent(_profiles[index])) {
          throw const _StaleProfileEdit();
        }
        final updated = _profiles[index].copyWith(
          previewIndex: document.previewIndex,
          providerRevision: !changed
              ? profile.providerRevision
              : document.snapshot == null
              ? 0
              : profile.providerRevision + 1,
          providerRefreshAt: document.refreshAt,
          lastUpdated: providersOnly && profile.type == 'url'
              ? profile.lastUpdated
              : DateTime.now(),
          expiresAt: usage.expiresAt,
          usedTraffic: usage.used,
          totalTraffic: usage.total,
        );
        try {
          await StorageService.instance.updateProfile(
            updated,
            content: sourceChanged ? configContent : null,
            snapshot: changed ? document.snapshot : null,
          );
        } catch (_) {
          throw const _ImportFailure(ImportIssue.storage);
        }
        _profiles[index] = updated;
      },
    );
    return (report, document.unverifiedNodes);
  }

  Future<void> _validateCandidate(
    String content,
    RuleProviderReport report,
    bool localListeners,
  ) async {
    final storage = StorageService.instance;
    final candidate = await compute(ConfigConverter.convertRuleCandidate, (
      content,
      await storage.getGeneralSettings(),
      await storage.getDnsSettings(),
      report.paths,
      localListeners,
    ));
    final validate = validateConfig;
    if (validate == null) return;
    try {
      if (await validate(candidate)) return;
    } catch (_) {
      // Do not forward native diagnostics containing the candidate.
    }
    throw const _ImportFailure(ImportIssue.engine);
  }

  Future<RuleProviderReport> _prepareAndSave(
    String id,
    String content, {
    required bool changed,
    required Future<void> Function() persist,
    bool forceRules = false,
    bool preferCache = false,
    bool localListeners = false,
    Set<String> requiredProviders = const {},
  }) async {
    Future<void> validateCandidate(RuleProviderReport report) async {
      for (final provider in requiredProviders) {
        if (!report.paths.containsKey(provider)) {
          throw FormatException(
            'Rule provider "$provider" could not be prepared.',
          );
        }
      }
      await _validateCandidate(content, report, localListeners);
    }

    // Acquire the profile queue only during commit. A download may already
    // hold the rule queue and be waiting for the profile queue itself.
    final warnings = <String>[];
    final report = await _ruleProviders.prepare(
      id,
      content,
      allowLocalFiles: localListeners,
      force: forceRules,
      preferCache: preferCache,
      budget: preferCache ? const Duration(seconds: 30) : null,
      onWarning: warnings.add,
      validate: validateCandidate,
      validateUpdatesOnly: !changed,
      persist: () => _changes.run(persist),
    );
    try {
      await onPrepared?.call(id, report, warnings, changed, content);
    } catch (_) {
      // The profile is already on disk. A failed live reload is a separate
      // failure and must not trigger another subscription download.
      ServiceDiagnostics.maintenance('Live reload failed for profile $id.');
    }
    return report;
  }

  Future<void> _prepareStoredRules(String id, {required bool force}) async {
    final storage = StorageService.instance;
    final content = await storage.getEffectiveProfileConfig(id);
    if (content == null) return;
    final localListeners =
        _profiles
            .where((profile) => profile.id == id)
            .firstOrNull
            ?.localListeners ??
        false;
    final warnings = <String>[];
    final report = await _ruleProviders.prepare(
      id,
      content,
      allowLocalFiles: localListeners,
      force: force,
      budget: null,
      onWarning: warnings.add,
      validateUpdatesOnly: true,
      validate: (candidate) async {
        await _validateCandidate(content, candidate, localListeners);
        if (_disposed ||
            await storage.getEffectiveProfileConfig(id) != content) {
          throw const _StaleProfileEdit();
        }
      },
    );
    if (await storage.getEffectiveProfileConfig(id) == content) {
      await onPrepared?.call(id, report, warnings, false, content);
    }
  }

  Future<void> deleteProfile(String id) async {
    try {
      await _changes.run(() async {
        await StorageService.instance.deleteProfile(id);
        _profiles.removeWhere((p) => p.id == id);
        _retryAfter.remove(id);

        if (_activeProfileId == id) _activeProfileId = null;
      });
      // A pending rule refresh may itself be waiting to persist in _changes.
      await _ruleProviders.forgetProfile(id);

      notifyListeners();
    } catch (e) {
      debugPrint('Failed to delete profile: $e');
      _error = e.toString();
      notifyListeners();
    }
  }

  /// Edit profile settings (name, URL, auto-update settings)
  Future<bool> editProfile({
    required String id,
    String? name,
    String? source,
    bool? autoUpdate,
    int? autoUpdateInterval,
  }) => _changes.run(() async {
    _isLoading = true;
    _error = null;
    _failure = null;
    notifyListeners();

    try {
      final index = _profiles.indexWhere((p) => p.id == id);
      if (index == -1) {
        throw Exception('Profile not found');
      }

      final profile = _profiles[index];
      final address = profile.type == 'url' && source != null
          ? ProfileDownload.subscriptionAddress(source).toString()
          : source;
      final updatedProfile = profile.copyWith(
        name: name,
        source: address,
        autoUpdate: autoUpdate,
        autoUpdateInterval: autoUpdateInterval,
      );

      await StorageService.instance.updateProfile(updatedProfile);
      _profiles[index] = updatedProfile;

      notifyListeners();
      return true;
    } catch (e) {
      _recordFailure(
        e,
        e is FormatException ? ImportIssue.address : ImportIssue.storage,
      );
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  });

  /// Get config file size for a profile
  Future<int?> getProfileConfigSize(String id) async {
    try {
      return await StorageService.instance.getProfileConfigSize(id);
    } catch (e) {
      return null;
    }
  }

  Future<String?> getProfileConfigContent(String id) {
    return StorageService.instance.getProfileConfig(id);
  }

  static Future<String> _effectiveConfig(
    String source,
    String overrides,
  ) async => overrides.isEmpty
      ? source
      : compute(ProfileRuleOverrides.compose, (source, overrides));

  static Future<String> _validateSource(
    String source,
    bool localListeners, {
    bool editingRulesOnly = false,
  }) => compute((input) {
    var index = '';
    ConfigConverter.validateSubscription(
      input.$1,
      onPreview: input.$3 ? null : (value) => index = value,
      requireEveryNode: !input.$3,
      allowLocalListeners: input.$2,
    );
    return index;
  }, (source, localListeners, editingRulesOnly));

  Future<bool> saveRuleOverrides(
    String id,
    String value, {
    required String original,
  }) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final storage = StorageService.instance;
      final source = await storage.getResolvedProfileConfig(id);
      final profile = _profiles
          .where((profile) => profile.id == id)
          .firstOrNull;
      if (source == null || profile == null) throw const _StaleProfileEdit();
      final overrides = value.trim();
      final prepared = await compute(ProfileRuleOverrides.prepare, (
        source,
        overrides,
      ));
      final effective = prepared.text;
      final requiredProviders = prepared.providers;
      // A legacy profile can have filtered nodes. Editing its local rules
      // leaves the saved nodes untouched and still validates every target.
      await _validateSource(
        effective,
        profile.localListeners,
        editingRulesOnly: true,
      );
      await _prepareAndSave(
        id,
        effective,
        changed: true,
        preferCache: true,
        localListeners: profile.localListeners,
        requiredProviders: requiredProviders,
        persist: () async {
          final index = _profiles.indexWhere((profile) => profile.id == id);
          if (_disposed ||
              index == -1 ||
              _profiles[index].ruleOverrides != original ||
              await storage.getResolvedProfileConfig(id) != source) {
            throw const _StaleProfileEdit();
          }
          final next = _profiles[index].copyWith(ruleOverrides: overrides);
          await storage.updateProfile(next);
          _profiles[index] = next;
        },
      );
      return true;
    } on _StaleProfileEdit {
      _error = 'The profile or its local rules changed. Reopen the editor.';
      return false;
    } catch (_) {
      _error = 'Local rules could not be saved. Check rule syntax, targets and provider availability.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> saveProfileConfigContent(
    String id,
    String content, {
    String? originalContent,
  }) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final storage = StorageService.instance;
      final original = originalContent ?? await storage.getProfileConfig(id);
      if (original == null) throw StateError('Profile not found');
      final profile = _profiles
          .where((profile) => profile.id == id)
          .firstOrNull;
      if (profile == null) throw const _StaleProfileEdit();
      final overrides = profile.ruleOverrides;
      final (:snapshot, :refreshAt) = await _resolveProviders(
        content,
        localFile: profile.localListeners ? profile.source : null,
        origin: profile.type == 'url' ? Uri.tryParse(profile.source) : null,
      );
      final resolved = snapshot ?? content;
      final previewIndex = await _validateSource(
        resolved,
        profile.localListeners,
      );
      await _prepareAndSave(
        id,
        await _effectiveConfig(resolved, overrides),
        changed: true,
        preferCache: true,
        localListeners: profile.localListeners,
        persist: () async {
          final index = _profiles.indexWhere((profile) => profile.id == id);
          if (_disposed ||
              index == -1 ||
              _profiles[index].ruleOverrides != overrides ||
              _profiles[index].source != profile.source ||
              _profiles[index].providerRevision != profile.providerRevision ||
              await storage.getProfileConfig(id) != original) {
            throw const _StaleProfileEdit();
          }
          final updated = _profiles[index].copyWith(
            previewIndex: previewIndex,
            providerRefreshAt: refreshAt,
            providerRevision: snapshot == null
                ? 0
                : profile.providerRevision + 1,
            lastUpdated: DateTime.now(),
          );
          await storage.updateProfile(
            updated,
            content: content,
            snapshot: snapshot,
          );
          _profiles[index] = updated;
        },
      );
      return true;
    } on _StaleProfileEdit {
      _error = 'The profile has changed. Reopen it before saving.';
      return false;
    } catch (_) {
      _error =
          'Could not save the profile. Check the configuration and storage.';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Select a profile without starting the proxy
  /// This just marks the profile as active and loads its config
  /// The proxy will be started separately from the home screen
  Future<bool> selectProfile(String id) => _changes.run(() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      await StorageService.instance.activateProfile(id);
      _activeProfileId = id;

      debugPrint(
        'Profile $id selected. Ready to start proxy from home screen.',
      );

      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Failed to select profile: $e');
      _error = e.toString();
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  });
}

class _UnsupportedRouting implements Exception {
  const _UnsupportedRouting();
}

class _StaleProfileEdit implements Exception {
  const _StaleProfileEdit();
}

// Optional quota metadata must not invalidate a usable subscription or wrap
// a byte counter into a negative value. Null fields preserve previous values.
({DateTime? expiresAt, int? used, int? total}) _subscriptionUsage(
  String? header,
) {
  final fields = <String, int>{};
  for (final part in header?.split(';') ?? const <String>[]) {
    final separator = part.indexOf('=');
    if (separator < 1) continue;
    final value = int.tryParse(part.substring(separator + 1).trim(), radix: 10);
    if (value != null && value >= 0) {
      fields[part.substring(0, separator).trim().toLowerCase()] = value;
    }
  }
  final seconds = fields['expire'];
  final used = (fields['upload'] ?? 0) + (fields['download'] ?? 0);
  return (
    expiresAt: seconds != null && seconds <= 8640000000000
        ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000)
        : null,
    used:
        used >= 0 &&
            (fields.containsKey('upload') || fields.containsKey('download'))
        ? used
        : null,
    total: fields['total'],
  );
}
