import 'dart:async';
import 'dart:convert';

import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/service_diagnostics.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/serial_task_queue.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';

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

  ProfilesProvider({this.onPrepared}) {
    unawaited(_initialize());
  }

  final Future<void> Function(String, RuleProviderReport, List<String>, bool)?
  onPrepared;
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
            await _updateProfile(id, automatic: true, forceRules: startup)) {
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
            await _prepareStoredRules(
              id,
              force: startup && !due && id == active,
            );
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

  Future<void> _loadProfiles() async {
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
  }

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

      // Parse subscription info from headers
      DateTime? expiresAt;
      int? usedTraffic;
      int? totalTraffic;

      final userInfoHeader = response.headers['subscription-userinfo'];
      if (userInfoHeader != null) {
        final parts = userInfoHeader.split(';').map((s) => s.trim());
        int? uploadBytes;
        int? downloadBytes;
        for (final part in parts) {
          if (part.startsWith('upload=')) {
            uploadBytes = int.tryParse(part.substring(7));
          } else if (part.startsWith('download=')) {
            downloadBytes = int.tryParse(part.substring(9));
          } else if (part.startsWith('total=')) {
            totalTraffic = int.tryParse(part.substring(6));
          } else if (part.startsWith('expire=')) {
            final expireTimestamp = int.tryParse(part.substring(7));
            if (expireTimestamp != null) {
              expiresAt = DateTime.fromMillisecondsSinceEpoch(
                expireTimestamp * 1000,
              );
            }
          }
        }
        // Used traffic = upload + download
        if (uploadBytes != null || downloadBytes != null) {
          usedTraffic = (uploadBytes ?? 0) + (downloadBytes ?? 0);
        }
      }

      final profile = ProfileConfig(
        id: id,
        name: name,
        type: 'url',
        source: url,
        autoUpdate: true,
        lastUpdated: DateTime.now(),
        expiresAt: expiresAt,
        usedTraffic: usedTraffic,
        totalTraffic: totalTraffic,
      );

      // Save config file
      await StorageService.instance.saveProfileConfig(id, configContent);

      // Add to profiles list
      await StorageService.instance.addProfile(profile);
      _profiles.add(profile);

      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Failed to add profile: $e');
      _error = e.toString();
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> addProfileFromFile(
    String name,
    String filePath,
    String content,
  ) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final id = DateTime.now().millisecondsSinceEpoch.toString();

      final profile = ProfileConfig(
        id: id,
        name: name,
        type: 'file',
        source: filePath,
        lastUpdated: DateTime.now(),
      );

      // Save config file
      await StorageService.instance.saveProfileConfig(id, content);

      // Add to profiles list
      await StorageService.instance.addProfile(profile);
      _profiles.add(profile);

      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Failed to add profile from file: $e');
      _error = e.toString();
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
      final warnings = <String>[];
      final report = await RuleProviderService.instance.prepare(
        id,
        configContent,
        force: forceRules,
        budget: null,
        onWarning: warnings.add,
      );
      if (changed) {
        final storage = StorageService.instance;
        await compute(_validateSubscription, (
          configContent,
          await storage.getGeneralSettings(),
          await storage.getDnsSettings(),
          report.paths,
        ));
      }

      // Parse subscription info
      DateTime? expiresAt = profile.expiresAt;
      int? usedTraffic = profile.usedTraffic;
      int? totalTraffic = profile.totalTraffic;

      final userInfoHeader = response.headers['subscription-userinfo'];
      if (userInfoHeader != null) {
        final parts = userInfoHeader.split(';').map((s) => s.trim());
        int? uploadBytes;
        int? downloadBytes;
        for (final part in parts) {
          if (part.startsWith('upload=')) {
            uploadBytes = int.tryParse(part.substring(7));
          } else if (part.startsWith('download=')) {
            downloadBytes = int.tryParse(part.substring(9));
          } else if (part.startsWith('total=')) {
            totalTraffic = int.tryParse(part.substring(6));
          } else if (part.startsWith('expire=')) {
            final expireTimestamp = int.tryParse(part.substring(7));
            if (expireTimestamp != null) {
              expiresAt = DateTime.fromMillisecondsSinceEpoch(
                expireTimestamp * 1000,
              );
            }
          }
        }
        // Used traffic = upload + download
        if (uploadBytes != null || downloadBytes != null) {
          usedTraffic = (uploadBytes ?? 0) + (downloadBytes ?? 0);
        }
      }

      final committed = await _changes.run(() async {
        final index = _profiles.indexWhere((p) => p.id == id);
        if (_disposed || index == -1) return false;
        final current = _profiles[index];
        if (current.source != profile.source ||
            current.lastUpdated != profile.lastUpdated ||
            (automatic && !current.autoUpdate)) {
          return false;
        }
        final updated = current.copyWith(
          lastUpdated: DateTime.now(),
          expiresAt: expiresAt,
          usedTraffic: usedTraffic,
          totalTraffic: totalTraffic,
        );
        final storage = StorageService.instance;
        if (changed) await storage.saveProfileConfig(id, configContent);
        await storage.updateProfile(updated);
        _profiles[index] = updated;
        return true;
      });
      if (!committed) return false;
      if (!automatic) {
        final failures = report.states.where((state) => state.error != null);
        if (failures.isNotEmpty) {
          _error = failures
              .map((state) => '${state.name}: ${state.error}')
              .join('\n');
        }
      }
      await onPrepared?.call(id, report, warnings, changed);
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

  Future<void> _prepareStoredRules(String id, {required bool force}) async {
    final content = await StorageService.instance.getProfileConfig(id);
    if (content == null) return;
    final warnings = <String>[];
    final report = await RuleProviderService.instance.prepare(
      id,
      content,
      force: force,
      budget: null,
      onWarning: warnings.add,
    );
    await onPrepared?.call(id, report, warnings, false);
  }

  Future<void> deleteProfile(String id) => _changes.run(() async {
    try {
      await StorageService.instance.deleteProfile(id);
      await RuleProviderService.instance.forgetProfile(id);
      _profiles.removeWhere((p) => p.id == id);
      _retryAfter.remove(id);

      if (_activeProfileId == id) {
        _activeProfileId = null;
        await StorageService.instance.setActiveProfileId(null);
      }

      notifyListeners();
    } catch (e) {
      debugPrint('Failed to delete profile: $e');
      _error = e.toString();
      notifyListeners();
    }
  });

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

  Future<bool> saveProfileConfigContent(
    String id,
    String content,
  ) => _changes.run(() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final normalizedContent = content.trim();
      if (normalizedContent.isEmpty) {
        throw const FormatException('Configuration cannot be empty');
      }

      // Reject malformed or unsupported Clash configuration before replacing
      // the profile that is currently usable on disk.
      ConfigConverter.convertClashYamlToJson(normalizedContent);

      final index = _profiles.indexWhere((profile) => profile.id == id);
      if (index == -1) {
        throw StateError('Profile not found');
      }

      final updatedProfile = _profiles[index].copyWith(
        lastUpdated: DateTime.now(),
      );
      await StorageService.instance.saveProfileConfig(id, normalizedContent);
      await StorageService.instance.updateProfile(updatedProfile);
      _profiles[index] = updatedProfile;
      return true;
    } catch (error) {
      _error = error.toString();
      debugPrint('Failed to save profile configuration: $error');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  });

  /// Select a profile without starting the proxy
  /// This just marks the profile as active and loads its config
  /// The proxy will be started separately from the home screen
  Future<bool> selectProfile(String id) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final configContent = await StorageService.instance.getProfileConfig(id);
      if (configContent == null) {
        throw Exception('Profile config not found');
      }

      _activeProfileId = id;
      await StorageService.instance.setActiveProfileId(id);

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
  }
}

void _validateSubscription(
  (String, GeneralSettings, DnsSettings, Map<String, String>) input,
) => ConfigConverter.convertClashYamlToJson(
  input.$1,
  generalSettings: input.$2,
  dnsSettings: input.$3,
  ruleProviderPaths: input.$4,
  requireCompleteRules: true,
);
