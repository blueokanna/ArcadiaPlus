import 'dart:async';
import 'dart:convert';

import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/service_diagnostics.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/serial_task_queue.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:arcadia_expressive/material.dart';

class ProfilesProvider extends ChangeNotifier {
  List<ProfileConfig> _profiles = [];
  String? _activeProfileId;
  bool _isLoading = false;
  String? _error;

  List<ProfileConfig> get profiles => _profiles;
  String? get activeProfileId => _activeProfileId;
  bool get isLoading => _isLoading;
  String? get error => _error;

  ProfileConfig? get activeProfile {
    if (_activeProfileId == null) return null;
    try {
      return _profiles.firstWhere((p) => p.id == _activeProfileId);
    } catch (e) {
      return null;
    }
  }

  ProfilesProvider({this.onPrepared, this.validateConfig}) {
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
  final _changes = SerialTaskQueue();
  final _downloads = <String, Future<bool>>{};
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
    await _maintain(startup: true);
  }

  void _onResume() {
    if (AppLifecycle.instance.isActive) unawaited(_maintain());
  }

  Future<void> _maintain({bool startup = false}) async {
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
            (startup ||
                updatedAt == null ||
                now.isBefore(updatedAt) ||
                now.difference(updatedAt) >=
                    Duration(
                      minutes: profile.autoUpdateInterval.clamp(1, 525600),
                    )) &&
            !now.isBefore(_retryAfter[id] ?? now);
        if (due &&
            await _updateProfile(id, automatic: true, forceRules: false)) {
          _retryAfter.remove(id);
          continue;
        }
        if (due) {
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

  Future<bool> addProfileFromUrl(String name, String url) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      // Fetch config from URL
      final response = await ProfileDownload.get(Uri.parse(url));
      if (response.statusCode != 200) {
        throw Exception('Failed to fetch config: ${response.statusCode}');
      }

      final configContent = utf8.decode(response.bodyBytes);
      await compute(ConfigConverter.validateSubscription, configContent);
      final id = DateTime.now().microsecondsSinceEpoch.toString();

      final usage = _subscriptionUsage(
        response.headers['subscription-userinfo'],
      );

      final profile = ProfileConfig(
        id: id,
        name: name,
        type: 'url',
        source: url,
        autoUpdate: true,
        lastUpdated: DateTime.now(),
        expiresAt: usage.expiresAt,
        usedTraffic: usage.used,
        totalTraffic: usage.total,
      );

      await _addProfile(profile, configContent);

      notifyListeners();
      return true;
    } catch (_) {
      // A parser exception can contain the subscription URL or node secrets.
      _error =
          'Subscription import failed. Check the source and configuration.';
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _addProfile(ProfileConfig profile, String content) =>
      _changes.run(() async {
        await StorageService.instance.addProfile(profile, content: content);
        _profiles.add(profile);
      });

  Future<bool> addProfileFromFile(
    String name,
    String filePath,
    String content,
  ) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      await compute(ConfigConverter.validateSubscription, content);
      final id = DateTime.now().microsecondsSinceEpoch.toString();

      final profile = ProfileConfig(
        id: id,
        name: name,
        type: 'file',
        source: filePath,
        lastUpdated: DateTime.now(),
      );

      await _addProfile(profile, content);

      notifyListeners();
      return true;
    } catch (_) {
      _error = 'Profile import failed. Check the configuration and storage.';
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updateProfile(String id) =>
      _updateProfile(id, automatic: false, forceRules: true);

  Future<bool> _updateProfile(
    String id, {
    required bool automatic,
    required bool forceRules,
  }) {
    return _downloads.putIfAbsent(
      id,
      () => _downloadProfile(id, automatic: automatic, forceRules: forceRules)
          .whenComplete(() {
            _downloads.remove(id);
          }),
    );
  }

  Future<bool> _downloadProfile(
    String id, {
    required bool automatic,
    required bool forceRules,
  }) async {
    final profile = _profiles.where((profile) => profile.id == id).firstOrNull;
    if (profile == null || profile.type != 'url') {
      if (!automatic) {
        _error = 'Only URL profiles can be updated';
        notifyListeners();
      }
      return false;
    }

    if (!automatic) {
      _isLoading = true;
      _error = null;
      notifyListeners();
    }

    try {
      final response = await ProfileDownload.get(Uri.parse(profile.source));
      if (response.statusCode != 200) {
        throw Exception('Failed to fetch config: ${response.statusCode}');
      }

      final configContent = utf8.decode(response.bodyBytes);
      if (_disposed) return false;
      final changed =
          configContent != await StorageService.instance.getProfileConfig(id);
      if (changed) {
        await compute(ConfigConverter.validateSubscription, configContent);
      }
      bool stillCurrent(ProfileConfig current) =>
          !_disposed &&
          current.source == profile.source &&
          current.lastUpdated == profile.lastUpdated &&
          current.ruleOverrides == profile.ruleOverrides &&
          (!automatic || current.autoUpdate);

      final usage = _subscriptionUsage(
        response.headers['subscription-userinfo'],
      );
      final report = await _prepareAndSave(
        id,
        await _effectiveConfig(configContent, profile.ruleOverrides),
        changed: changed,
        forceRules: forceRules,
        persist: () async {
          final index = _profiles.indexWhere((p) => p.id == id);
          if (index == -1 || !stillCurrent(_profiles[index])) {
            throw StateError('Profile changed during the subscription update');
          }
          final updated = _profiles[index].copyWith(
            lastUpdated: DateTime.now(),
            expiresAt: usage.expiresAt,
            usedTraffic: usage.used,
            totalTraffic: usage.total,
          );
          await StorageService.instance.updateProfile(
            updated,
            content: changed ? configContent : null,
          );
          _profiles[index] = updated;
        },
      );
      if (!automatic) {
        final failures = report.states.where((state) => state.error != null);
        if (failures.isNotEmpty) {
          _error = failures
              .map((state) => '${state.name}: ${state.error}')
              .join('\n');
        }
      }
      return true;
    } catch (e) {
      // YAML and engine errors may quote private subscription material.
      const message =
          'Subscription update failed. Check the source and configuration.';
      if (automatic) {
        ServiceDiagnostics.maintenance('$message Profile $id.');
      } else {
        _error = message;
      }
      return false;
    } finally {
      if (!automatic) _isLoading = false;
      notifyListeners();
    }
  }

  Future<RuleProviderReport> _prepareAndSave(
    String id,
    String content, {
    required bool changed,
    required Future<void> Function() persist,
    bool forceRules = false,
    bool preferCache = false,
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
      final storage = StorageService.instance;
      final candidate = await compute(_convertSubscription, (
        content,
        await storage.getGeneralSettings(),
        await storage.getDnsSettings(),
        report.paths,
      ));
      final validate = validateConfig;
      if (validate != null && !await validate(candidate)) {
        throw const FormatException('The engine rejected the configuration');
      }
    }

    // Acquire the profile queue only during commit. A download may already
    // hold the rule queue and be waiting for the profile queue itself.
    final warnings = <String>[];
    final report = await RuleProviderService.instance.prepare(
      id,
      content,
      force: forceRules,
      preferCache: preferCache,
      budget: preferCache ? const Duration(seconds: 30) : null,
      onWarning: warnings.add,
      validate: changed ? validateCandidate : null,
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
    final warnings = <String>[];
    final report = await RuleProviderService.instance.prepare(
      id,
      content,
      force: force,
      budget: null,
      onWarning: warnings.add,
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
      await RuleProviderService.instance.forgetProfile(id);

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
    notifyListeners();

    try {
      final index = _profiles.indexWhere((p) => p.id == id);
      if (index == -1) {
        throw Exception('Profile not found');
      }

      final profile = _profiles[index];
      final updatedProfile = profile.copyWith(
        name: name,
        source: source,
        autoUpdate: autoUpdate,
        autoUpdateInterval: autoUpdateInterval,
      );

      await StorageService.instance.updateProfile(updatedProfile);
      _profiles[index] = updatedProfile;

      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Failed to edit profile: $e');
      _error = e.toString();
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
      final source = await storage.getProfileConfig(id);
      if (source == null) throw const _StaleProfileEdit();
      final overrides = value.trim();
      final effective = await _effectiveConfig(source, overrides);
      final requiredProviders = await compute(
        ProfileRuleOverrides.providerNames,
        overrides,
      );
      await compute(ConfigConverter.validateSubscription, effective);
      await _prepareAndSave(
        id,
        effective,
        changed: true,
        preferCache: true,
        requiredProviders: requiredProviders,
        persist: () async {
          final index = _profiles.indexWhere((profile) => profile.id == id);
          if (_disposed ||
              index == -1 ||
              _profiles[index].ruleOverrides != original ||
              await storage.getProfileConfig(id) != source) {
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
      final overrides = _profiles
          .where((profile) => profile.id == id)
          .firstOrNull
          ?.ruleOverrides;
      if (overrides == null) throw const _StaleProfileEdit();
      final normalizedContent = content.trim();
      await compute(ConfigConverter.validateSubscription, normalizedContent);
      await _prepareAndSave(
        id,
        await _effectiveConfig(normalizedContent, overrides),
        changed: true,
        preferCache: true,
        persist: () async {
          final index = _profiles.indexWhere((profile) => profile.id == id);
          if (_disposed ||
              index == -1 ||
              _profiles[index].ruleOverrides != overrides ||
              await storage.getProfileConfig(id) != original) {
            throw const _StaleProfileEdit();
          }
          final updated = _profiles[index].copyWith(
            lastUpdated: DateTime.now(),
          );
          await storage.updateProfile(updated, content: normalizedContent);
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
      final configContent = await StorageService.instance.getProfileConfig(id);
      if (configContent == null || !_profiles.any((p) => p.id == id)) {
        throw Exception('Profile config not found');
      }

      await StorageService.instance.setActiveProfileId(id);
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

String _convertSubscription(
  (String, GeneralSettings, DnsSettings, Map<String, String>) input,
) => ConfigConverter.convertClashYamlToJson(
  input.$1,
  generalSettings: input.$2,
  dnsSettings: input.$3,
  ruleProviderPaths: input.$4,
  requireCompleteRules: true,
);
