import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/utils/serial_task_queue.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path_provider/path_provider.dart';
import 'package:yaml/yaml.dart';

import 'profile_format.dart';

import '../rust/api.dart' show validateBinaryRulesFile;
import 'classical_rule.dart';
import 'domain_ruleset_encoder.dart';
import 'maintenance_http.dart';
import 'qx_filter.dart';
import 'rule_catalog.dart';
import 'windows_system_proxy.dart';

/// A `rule-providers` entry exactly as the profile declares it.
@immutable
class RuleProviderSpec {
  const RuleProviderSpec({
    required this.name,
    required this.type,
    required this.behavior,
    required this.intervalSeconds,
    this.url,
    this.path,
    this.format = '',
    this.payload,
    this.geosite = false,
    this.qxTarget,
    this.qxForcePolicy,
  });

  final String name;

  /// `http` or `file`.
  final String type;

  /// `domain`, `ipcidr` or `classical`.
  final String behavior;

  final int intervalSeconds;
  final String? url;
  final String? path;
  final String format;
  final List? payload;
  final bool geosite;
  final String? qxTarget;
  final String? qxForcePolicy;

  static const supportedBehaviors = {'domain', 'ipcidr', 'classical'};

  /// Parses the `rule-providers` section of a Clash document.
  ///
  /// Entries the engine cannot build are reported through [onWarning] and
  /// skipped; this mirrors how the rest of the profile is converted, where an
  /// unusable node never takes the whole config down.
  static List<RuleProviderSpec> parse(
    Object? section, {
    void Function(String message)? onWarning,
  }) {
    if (section == null) return const [];
    if (section is! Map) {
      onWarning?.call(
        'rule-providers must be a mapping; the section was ignored.',
      );
      return const [];
    }

    final specs = <RuleProviderSpec>[];
    for (final entry in section.entries) {
      final name = entry.key.toString();
      final value = entry.value;
      if (value is! Map) {
        onWarning?.call(
          'Rule provider "$name" is not a mapping; it was dropped.',
        );
        continue;
      }

      final type = (value['type'] ?? 'http').toString().toLowerCase();
      final behavior = (value['behavior'] ?? 'classical')
          .toString()
          .toLowerCase();
      final url = value['url']?.toString();
      final path = value['path']?.toString();
      final format = (value['format']?.toString() ?? '').trim().toLowerCase();
      final qx = QxFilter.providerTarget(value) != null;

      final payload = value['payload'];
      if (type == 'inline' && (payload is! List || payload.isEmpty)) {
        onWarning?.call('Inline rule provider "$name" needs a payload list.');
        continue;
      }
      if (type != 'http' && type != 'file' && type != 'inline') {
        onWarning?.call(
          'Rule provider "$name" has unsupported type "$type"; it was dropped.',
        );
        continue;
      }
      if (!supportedBehaviors.contains(behavior)) {
        onWarning?.call(
          'Rule provider "$name" has unsupported behavior "$behavior"; it was dropped.',
        );
        continue;
      }
      final source = (Uri.tryParse(url ?? '')?.path ?? '').toLowerCase();
      final isSrs =
          format == 'srs' ||
          format == 'binary' ||
          (format.isEmpty &&
              (source.endsWith('.srs') ||
                  (path ?? '').toLowerCase().endsWith('.srs')));
      final isMrs =
          format == 'mrs' ||
          (format.isEmpty &&
              (source.endsWith('.mrs') ||
                  (path ?? '').toLowerCase().endsWith('.mrs')));
      if (isSrs && (type == 'inline' || isMrs)) {
        onWarning?.call(
          'SRS provider "$name" requires an unambiguous file or URL.',
        );
        continue;
      }
      if (isMrs && (behavior == 'classical' || type == 'inline')) {
        onWarning?.call(
          'MRS provider "$name" requires a domain or ipcidr file.',
        );
        continue;
      }
      if (!const {
        '',
        'yaml',
        'text',
        'mrs',
        'srs',
        'binary',
        QxFilter.format,
      }.contains(format)) {
        onWarning?.call(
          'Rule provider "$name" declares format "$format", which is not '
          'supported; it was dropped.',
        );
        continue;
      }
      if (type == 'http' && (url == null || url.isEmpty)) {
        onWarning?.call('Rule provider "$name" needs a url; it was dropped.');
        continue;
      }
      if (type == 'file' && (path == null || path.isEmpty)) {
        onWarning?.call('Rule provider "$name" needs a path; it was dropped.');
        continue;
      }

      specs.add(
        RuleProviderSpec(
          name: name,
          type: type,
          behavior: behavior,
          intervalSeconds: _parseInterval(value['interval'], name, onWarning),
          url: url,
          path: path,
          format: isMrs
              ? 'mrs'
              : isSrs
              ? 'srs'
              : format,
          payload: type == 'inline' ? payload as List : null,
          geosite: value['_geosite'] == true,
          qxTarget: qx ? value['qx-target'] as String? : null,
          qxForcePolicy: qx ? value['qx-force-policy'] as String? : null,
        ),
      );
    }
    return specs;
  }

  static int _parseInterval(
    Object? raw,
    String name,
    void Function(String message)? onWarning,
  ) {
    const fallback = 86400;
    final value = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    if (value == null) return fallback;
    if (value < 60) {
      onWarning?.call(
        'Rule provider "$name" declares an interval below 60s; raised to 60s.',
      );
      return 60;
    }
    return value;
  }
}

/// Result of materialising one provider on disk.
@immutable
class RuleProviderState {
  const RuleProviderState({
    required this.name,
    required this.behavior,
    required this.entries,
    required this.skipped,
    required this.updatedAt,
    this.path,
    this.error,
  });

  final String name;
  final String behavior;
  final int entries;
  final int skipped;
  final DateTime? updatedAt;

  /// Absolute path the engine should read, when the provider is usable.
  final String? path;
  final String? error;

  bool get ready => path != null;
}

/// The rule sets a profile can hand to the engine: provider name → file path.
@immutable
class RuleProviderReport {
  const RuleProviderReport({required this.paths, required this.states});

  const RuleProviderReport.empty() : paths = const {}, states = const [];

  final Map<String, String> paths;
  final List<RuleProviderState> states;

  List<RuleProviderState> get failed =>
      states.where((state) => !state.ready).toList(growable: false);

  int get entryCount => states.fold(
    0,
    (total, state) => total + (state.ready ? state.entries : 0),
  );

  DateTime? get newestUpdate {
    DateTime? latest;
    for (final state in states) {
      final stamp = state.updatedAt;
      if (stamp != null && (latest == null || stamp.isAfter(latest))) {
        latest = stamp;
      }
    }
    return latest;
  }
}

class _RuleLineSink implements Sink<String> {
  _RuleLineSink(this.visit);

  final bool Function(String) visit;
  bool stopped = false;

  @override
  void add(String line) {
    if (!stopped) stopped = !visit(line);
  }

  @override
  void close() {}
}

/// The engine can validate files by content key before publication. Keep old
/// metadata recoverable until the profile itself has been saved as well.
class _RuleCache {
  _RuleCache(this.directory, {this.defer = false});

  final Directory directory;
  final bool defer;
  final _metadata = <String, String>{};
  final _cleanup = <Future<void> Function()>[];
  final _created = <File>[];
  bool needsValidation = false;

  Future<void> install(File output, File target) async {
    // Verified files are reused without entering install. Any bytes written
    // here, including replacement of a corrupt orphan, belong to the candidate.
    await output.rename(target.path);
    if (defer) _created.add(target);
  }

  Future<void> writeMetadata(String path, String contents) async {
    if (defer) {
      _metadata[path] = contents;
    } else {
      await _publish({path: contents}, null);
    }
  }

  void afterCommit(Future<void> Function() cleanup) => _cleanup.add(cleanup);

  Future<void> commit(Future<void> Function()? persist) async {
    await _publish(_metadata, persist);
    for (final cleanup in _cleanup) {
      try {
        await cleanup();
      } on FileSystemException {
        // A later refresh can retry pruning after a successful commit.
      }
    }
  }

  Future<void> _publish(
    Map<String, String> records,
    Future<void> Function()? persist,
  ) async {
    if (records.isEmpty) {
      await persist?.call();
      return;
    }
    final staging = await directory.createTemp('metadata-');
    final previous = <String, File?>{};
    var keepBackups = false;
    try {
      for (final entry in records.entries) {
        final path = entry.key;
        final tmp = File('${staging.path}/meta.json');
        await tmp.writeAsString(entry.value, flush: true);
        File? backup;
        if (defer) {
          final type = await FileSystemEntity.type(path, followLinks: false);
          if (type == FileSystemEntityType.file) {
            backup = await File(path)
                .copy('${staging.path}/${previous.length}.bak');
          } else if (type != FileSystemEntityType.notFound) {
            throw const FileSystemException('Invalid rule metadata file');
          }
        }
        await tmp.rename(path);
        previous[path] = backup;
      }
      await persist?.call();
    } catch (_) {
      keepBackups = true;
      await Future.wait(
        previous.entries.map((entry) async {
          if (entry.value case final backup?) {
            await backup.rename(entry.key);
          } else {
            await File(entry.key).delete();
          }
        }),
      );
      keepBackups = false;
      rethrow;
    } finally {
      if (!keepBackups) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // Cleanup cannot change the outcome of an atomic replacement.
        }
      }
    }
  }

  Future<void> discard() async {
    for (final file in _created) {
      try {
        await file.delete();
      } on FileSystemException {
        // The next successful refresh also prunes unreferenced files.
      }
    }
  }
}

typedef BinaryRuleValidator = Future<int> Function({
  required List<int> bytes,
  required String behavior,
});

/// Downloads, normalises and caches the profile's `rule-providers`.
///
/// The engine can fetch HTTP providers itself, but it does so without a proxy,
/// without conditional requests, and any failure aborts engine start-up. This
/// service owns the network side instead: it keeps a local copy per provider,
/// refreshes it on the declared interval (Loyalsoldier-style sets ship
/// `interval: 86400`), normalises YAML `payload:` documents into the plain
/// line format shared with the engine for `domain` / `ipcidr` / `classical`, and
/// hands the engine a `file` provider — so a provider that cannot be reached
/// degrades to the last good copy instead of blocking the proxy.
class RuleProviderService {
  RuleProviderService({
    http.Client? client,
    Future<Directory> Function()? storageRoot,
    BinaryRuleValidator? mrsValidator,
    BinaryRuleValidator? srsValidator,
  }) : _validateMrs = mrsValidator,
       _validateSrs = srsValidator,
       _useWindowsProxy =
           client == null &&
           Platform.isWindows &&
           !Platform.environment.containsKey('HTTPS_PROXY'),
       _client = client ?? MaintenanceHttp.client(),
       _storageRoot = storageRoot ?? defaultStorageRoot;

  static final RuleProviderService instance = RuleProviderService();

  static const _maxPayloadBytes = 32 * 1024 * 1024;
  static const _android = MethodChannel('com.arcadiaplus/proxy');
  static final _digestPattern = RegExp(r'^[0-9a-f]{64}$');
  static const _maxEntries = 1 << 21;
  static const _maxBinaryValidations = 64;
  static const _requestTimeout = Duration(seconds: 20);
  static const _defaultInterval = Duration(days: 1);

  static Future<Directory> defaultStorageRoot() =>
      getApplicationSupportDirectory();

  final http.Client _client;
  final bool _useWindowsProxy;
  String? Function(Uri)? _ruleProxy;
  http.Client? _viaProxy;
  final Future<Directory> Function() _storageRoot;
  Directory? _root;
  final _updates = SerialTaskQueue();
  final _decodes = SerialTaskQueue();
  final BinaryRuleValidator? _validateMrs, _validateSrs;
  final _binaryCounts = <(String, String, String), int>{};
  // Odd revisions mark a commit. Readers that crossed one retry in the queue.
  int _cacheRevision = 0;

  void dispose() {
    _viaProxy?.close();
    _client.close();
  }

  Future<Directory> _rootDirectory() async {
    final existing = _root;
    if (existing != null) return existing;
    final support = await _storageRoot();
    final root = Directory(
      '${support.path}${Platform.pathSeparator}rule-providers',
    );
    await root.create(recursive: true);
    _root = root;
    return root;
  }

  Directory _profileDirectory(Directory root, String profileId) => Directory(
    '${root.path}${Platform.pathSeparator}${_safeSegment(profileId)}',
  );

  /// Materialises every provider of [yamlContent] and returns what the engine
  /// can use right now. Never throws for a provider that could not be
  /// refreshed: its previous copy stays in place, and a provider that never
  /// had one is reported as not ready.
  /// [validate] inspects candidate files. [persist] saves the profile after
  /// validation. Failure of either step preserves the previous cache.
  /// With [validateUpdatesOnly], a refresh of an unchanged profile can skip
  /// engine construction for cache hits, 304s and byte-identical downloads.
  /// A cache-first startup can recover a rejected local file update only if
  /// every prior source still matches and the full cached profile validates.
  Future<RuleProviderReport> prepare(
    String profileId,
    String yamlContent, {
    bool force = false,
    bool allowNetwork = true,
    bool allowLocalFiles = false,
    bool preferCache = false,
    Duration? budget = const Duration(seconds: 30),
    void Function(String message)? onWarning,
    Future<void> Function(RuleProviderReport report)? validate,
    bool validateUpdatesOnly = false,
    Future<void> Function()? persist,
  }) async {
    List<RuleProviderSpec>? specs;
    final revision = _cacheRevision;
    final defer = validate != null || persist != null;
    if (preferCache &&
        !force &&
        persist == null &&
        (validate == null || validateUpdatesOnly) &&
        revision.isEven) {
      specs = await _readSpecs(yamlContent, onWarning, allowLocalFiles);
      if (specs.isEmpty) return const RuleProviderReport.empty();
      final cache = _RuleCache(
        _profileDirectory(await _rootDirectory(), profileId),
      );
      final hit = await _cachedReport(specs, cache, includeFiles: false);
      if (hit != null && revision == _cacheRevision) return hit;
    }
    return _updates.run(() async {
      final sources =
          specs ?? await _readSpecs(yamlContent, onWarning, allowLocalFiles);
      if (sources.isEmpty) {
        const report = RuleProviderReport.empty();
        if (!validateUpdatesOnly) await validate?.call(report);
        await persist?.call();
        return report;
      }
      final directory = _profileDirectory(await _rootDirectory(), profileId);
      await directory.create(recursive: true);
      final cache = _RuleCache(directory, defer: defer);
      final RuleProviderReport report;
      try {
        report = await _prepare(
          cache,
          sources,
          force: force,
          allowNetwork: allowNetwork,
          preferCache: preferCache,
          budget: budget,
          onWarning: onWarning,
        );
        if (validate != null &&
            (!validateUpdatesOnly || cache.needsValidation)) {
          try {
            await validate(report);
          } catch (_) {
            if (!preferCache ||
                force ||
                persist != null ||
                !validateUpdatesOnly ||
                !sources.any((spec) => spec.type == 'file')) {
              rethrow;
            }
            final saved = await _cachedReport(
              sources,
              cache,
              includeFiles: true,
            );
            if (saved == null || mapEquals(saved.paths, report.paths)) rethrow;
            await validate(saved);
            await cache.discard();
            onWarning?.call(
              'Rule update rejected. Using the last verified rule sets.',
            );
            return saved;
          }
        }
        _cacheRevision++;
        try {
          await cache.commit(persist);
        } finally {
          _cacheRevision++;
        }
      } catch (_) {
        await cache.discard();
        rethrow;
      }
      return report;
    });
  }

  Future<RuleProviderReport?> _cachedReport(
    List<RuleProviderSpec> specs,
    _RuleCache cache, {
    required bool includeFiles,
  }) async {
    if (!includeFiles && specs.any((spec) => spec.type == 'file')) return null;
    final states = <RuleProviderState>[];
    for (final spec in specs) {
      final state = await _cachedState(spec, cache, migrate: false);
      if (state == null) return null;
      states.add(state);
    }
    return RuleProviderReport(
      paths: {for (final state in states) state.name: state.path!},
      states: states,
    );
  }

  static Future<List<RuleProviderSpec>> _readSpecs(
    String yamlContent,
    void Function(String)? onWarning,
    bool allowLocalFiles,
  ) async {
    final section = await compute(_ruleProviderSection, yamlContent);
    // Stored profiles from older builds also pass this boundary, before
    // cache fallback, filesystem checks or any provider download.
    if (!allowLocalFiles) RuleCatalog.requirePortableSources(section);
    return RuleProviderSpec.parse(section, onWarning: onWarning);
  }

  Future<RuleProviderReport> _prepare(
    _RuleCache cache,
    List<RuleProviderSpec> specs, {
    required bool force,
    required bool allowNetwork,
    required bool preferCache,
    required Duration? budget,
    void Function(String message)? onWarning,
  }) async {
    final deadline = budget == null ? null : DateTime.now().add(budget);
    if (_useWindowsProxy &&
        allowNetwork &&
        specs.any((spec) => spec.type == 'http')) {
      try {
        _ruleProxy = await WindowsSystemProxy().ruleProxy();
      } catch (_) {
        // The native channel is unavailable in a headless test or background isolate.
        _ruleProxy = null;
      }
    }
    final slots = List<RuleProviderState?>.filled(specs.length, null);
    Future<RuleProviderState> prepareOne(RuleProviderSpec spec) => _materialise(
      spec,
      cache,
      force: force,
      allowNetwork: allowNetwork,
      preferCache: preferCache,
      deadline: deadline,
      onWarning: onWarning,
    );

    // Bound network concurrency and preserve declaration order. A slow first
    // provider must not consume the entire refresh budget for every other set.
    var next = 0;
    Future<void> worker() async {
      while (next < specs.length) {
        final index = next++;
        slots[index] = await prepareOne(specs[index]);
      }
    }

    try {
      await Future.wait(
        List.generate(specs.length.clamp(0, 3), (_) => worker()),
      );
    } finally {
      _ruleProxy = null;
      _viaProxy?.close();
      _viaProxy = null;
    }

    final states = slots.cast<RuleProviderState>();
    final paths = <String, String>{
      for (final state in states)
        if (state.path != null) state.name: state.path!,
    };
    for (final state in states) {
      if (!state.ready) {
        onWarning?.call(
          'Rule provider "${state.name}" is unavailable (${state.error}); '
          'the profile cannot start until required routing data is available.',
        );
      } else if (state.skipped > 0) {
        onWarning?.call(
          'Rule provider "${state.name}" skipped ${state.skipped} unsupported '
          'entries out of ${state.entries + state.skipped}.',
        );
      }
    }
    return RuleProviderReport(paths: paths, states: states);
  }

  Future<RuleProviderState> _materialise(
    RuleProviderSpec spec,
    _RuleCache cache, {
    required bool force,
    required bool allowNetwork,
    required bool preferCache,
    required DateTime? deadline,
    void Function(String message)? onWarning,
  }) async {
    if (spec.type == 'inline') {
      try {
        final fingerprint = await compute(_inlineFingerprint, spec.payload);
        if (!force && fingerprint != null) {
          final cached = await _cachedState(
            spec,
            cache,
            migrate: false,
            inlineFingerprint: fingerprint,
          );
          if (cached != null) return cached;
        }
        final state = await _storeNormalised(
          spec,
          cache,
          updatedAt: DateTime.now(),
        );
        if (fingerprint != null && state.ready) {
          await _writeMeta(cache, spec, {
            'inlineFingerprint': fingerprint,
            'url': spec.url,
            'sourcePath': spec.path,
            'behavior': spec.behavior,
            'path': state.path,
            'entries': state.entries,
            'skipped': state.skipped,
            'updatedAt': state.updatedAt?.toIso8601String(),
          });
        }
        return state;
      } on FormatException catch (error) {
        return RuleProviderState(
          name: spec.name,
          behavior: spec.behavior,
          entries: 0,
          skipped: 0,
          updatedAt: null,
          error: error.message,
        );
      }
    }
    if (spec.type == 'file') {
      return _fromLocalFile(spec, cache, onWarning: onWarning);
    }
    final meta = await _sourceMeta(cache, spec);
    final cachedPath = meta?['path'] as String?;
    final updatedAt = DateTime.tryParse(meta?['updatedAt'] as String? ?? '');
    final seconds = spec.intervalSeconds;
    final interval =
        seconds > 0 &&
            (spec.format == QxFilter.format ||
                seconds < _defaultInterval.inSeconds)
        ? Duration(seconds: seconds)
        : _defaultInterval;
    final now = DateTime.now();
    final due =
        updatedAt == null ||
        updatedAt.isAfter(now) ||
        now.difference(updatedAt) >= interval;

    final hasCache = cachedPath != null && await File(cachedPath).exists();
    if (!force && (!due || preferCache || !allowNetwork) && hasCache) {
      final entries = meta?['entries'] as int? ?? 0;
      return RuleProviderState(
        name: spec.name,
        behavior: spec.behavior,
        entries: entries,
        skipped: meta?['skipped'] as int? ?? 0,
        updatedAt: updatedAt,
        path: cachedPath,
      );
    }
    final remaining = deadline?.difference(now) ?? _requestTimeout;
    if (!allowNetwork || remaining <= Duration.zero) {
      return _fallback(
        spec,
        cachedPath: cachedPath,
        cachedUpdatedAt: updatedAt,
        cachedEntries: meta?['entries'] as int? ?? 0,
        cachedSkipped: meta?['skipped'] as int? ?? 0,
        error: allowNetwork
            ? 'refresh budget exhausted'
            : 'network refresh disabled',
      );
    }
    return _fromNetwork(
      spec,
      cache,
      timeout: remaining < _requestTimeout ? remaining : _requestTimeout,
      etag: hasCache ? (meta?['etag'] as String?) : null,
      lastModified: hasCache ? (meta?['lastModified'] as String?) : null,
      cachedPath: cachedPath,
      cachedUpdatedAt: updatedAt,
      cachedEntries: meta?['entries'] as int? ?? 0,
      cachedSkipped: meta?['skipped'] as int? ?? 0,
    );
  }

  Future<RuleProviderState> _fromLocalFile(
    RuleProviderSpec spec,
    _RuleCache cache, {
    void Function(String message)? onWarning,
  }) async {
    final source = File(spec.path!);
    if (!await source.exists()) {
      final cached = await _cachedState(spec, cache);
      if (cached != null) return cached;
      return RuleProviderState(
        name: spec.name,
        behavior: spec.behavior,
        entries: 0,
        skipped: 0,
        updatedAt: null,
        error: 'Local rule file not found',
      );
    }

    try {
      // Reject oversized local files before copying them into staging.
      final size = await source.length();
      if (size > _maxPayloadBytes) {
        throw const FormatException('rule set exceeds the 32 MiB limit');
      }
      final state = await _storeNormalised(
        spec,
        cache,
        localFile: source,
        updatedAt: await source.lastModified(),
      );
      if (!state.ready) {
        throw FormatException(state.error ?? 'invalid rule set');
      }
      await _writeMeta(cache, spec, {
        'path': state.path,
        'url': spec.url,
        'sourcePath': spec.path,
        'behavior': spec.behavior,
        'updatedAt': state.updatedAt?.toIso8601String(),
        'entries': state.entries,
        'skipped': state.skipped,
      });
      return state;
    } catch (error) {
      onWarning?.call('Local rule provider could not be read.');
      final cached = await _cachedState(spec, cache);
      return cached ??
          RuleProviderState(
            name: spec.name,
            behavior: spec.behavior,
            entries: 0,
            skipped: 0,
            updatedAt: null,
            error: _ruleError(error),
          );
    }
  }

  Future<RuleProviderState> _fromNetwork(
    RuleProviderSpec spec,
    _RuleCache cache, {
    required Duration timeout,
    required String? etag,
    required String? lastModified,
    required String? cachedPath,
    required DateTime? cachedUpdatedAt,
    required int cachedEntries,
    required int cachedSkipped,
  }) async {
    final uri = Uri.tryParse(spec.url!);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return _fallback(
        spec,
        cachedPath: cachedPath,
        cachedUpdatedAt: cachedUpdatedAt,
        cachedEntries: cachedEntries,
        cachedSkipped: cachedSkipped,
        error: 'rule URL must use HTTPS without credentials',
      );
    }

    final headers = <String, String>{
      'User-Agent': 'ArcadiaPlus rule-provider',
      'Accept': 'text/plain, application/yaml, text/yaml, */*',
      if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
      if (lastModified != null && lastModified.isNotEmpty)
        'If-Modified-Since': lastModified,
    };

    final abort = Completer<void>();
    final timer = Timer(timeout, () => abort.complete());
    try {
      final streamed = await _sendSecure(
        uri,
        headers,
        abort.future,
        allowRedirects: spec.format != QxFilter.format,
      );

      if (streamed.statusCode == 304) {
        await streamed.stream.listen((_) {}).cancel();
        if (cachedPath == null || !await _verifiedCacheFile(spec, cachedPath)) {
          return await _fallback(
            spec,
            cachedPath: null,
            cachedUpdatedAt: cachedUpdatedAt,
            cachedEntries: cachedEntries,
            cachedSkipped: cachedSkipped,
            error: 'source reported 304 but no valid local copy exists',
          );
        }
        await _writeMeta(cache, spec, {
          'path': cachedPath,
          'url': spec.url,
          'behavior': spec.behavior,
          'sourcePath': spec.path,
          'etag': etag,
          'lastModified': lastModified,
          'updatedAt': DateTime.now().toIso8601String(),
          'entries': cachedEntries,
          'skipped': cachedSkipped,
        });
        return RuleProviderState(
          name: spec.name,
          behavior: spec.behavior,
          entries: cachedEntries,
          skipped: cachedSkipped,
          updatedAt: DateTime.now(),
          path: cachedPath,
        );
      }

      if (streamed.statusCode != 200) {
        await streamed.stream.listen((_) {}).cancel();
        return await _fallback(
          spec,
          cachedPath: cachedPath,
          cachedUpdatedAt: cachedUpdatedAt,
          cachedEntries: cachedEntries,
          cachedSkipped: cachedSkipped,
          error: 'HTTP ${streamed.statusCode}',
        );
      }

      final finalUrl = streamed.request?.url;
      if (finalUrl != null && finalUrl.scheme != 'https') {
        await streamed.stream.listen((_) {}).cancel();
        return await _fallback(
          spec,
          cachedPath: cachedPath,
          cachedUpdatedAt: cachedUpdatedAt,
          cachedEntries: cachedEntries,
          cachedSkipped: cachedSkipped,
          error: 'redirected to a non-TLS url',
        );
      }

      final state = await _storeNormalised(
        spec,
        cache,
        download: streamed.stream,
        updatedAt: DateTime.now(),
      );
      if (!state.ready) {
        return await _fallback(
          spec,
          cachedPath: cachedPath,
          cachedUpdatedAt: cachedUpdatedAt,
          cachedEntries: cachedEntries,
          cachedSkipped: cachedSkipped,
          error: state.error ?? 'invalid rule set',
        );
      }

      // An obsolete validation version or a changed policy invalidates the
      // previous approval even if the normalized file has the same digest.
      if (cachedPath == null) cache.needsValidation = true;
      await _writeMeta(cache, spec, {
        'path': state.path,
        'url': spec.url,
        'behavior': spec.behavior,
        'sourcePath': spec.path,
        'etag': streamed.headers['etag'],
        'lastModified': streamed.headers['last-modified'],
        'updatedAt': state.updatedAt?.toIso8601String(),
        'entries': state.entries,
        'skipped': state.skipped,
      });
      return state;
    } catch (error) {
      return _fallback(
        spec,
        cachedPath: cachedPath,
        cachedUpdatedAt: cachedUpdatedAt,
        cachedEntries: cachedEntries,
        cachedSkipped: cachedSkipped,
        error: _ruleError(error),
      );
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }

  // Exceptions from the HTTP client and the YAML reader can include a full
  // signed URL or a line of source data. Only expose parser-owned diagnostics.
  static String _ruleError(Object error) {
    if (error is FormatException && error.source == null) {
      final message = error.message;
      if (RegExp(r'^incomplete rule set: [0-9]+ unsupported entries$')
              .hasMatch(message) ||
          const {
            'no usable rules',
            'incomplete rule set: invalid control character in entry',
            'invalid rule payload',
            'Unexpected binary rule payload',
            'Unexpected binary or invalid UTF-8 rule payload',
            'every rule payload entry must be a non-empty string',
            'rule document must contain a payload array',
            'rule set exceeds the 32 MiB limit',
            'rule redirects must use HTTPS without credentials',
          }.contains(message)) {
        return message;
      }
    }
    return 'Unable to load rule set';
  }

  Future<http.StreamedResponse> _sendSecure(
    Uri uri,
    Map<String, String> headers,
    Future<void> abort, {
    required bool allowRedirects,
  }) async {
    var current = uri;
    for (var redirects = 0; redirects <= 5; redirects++) {
      final request = http.AbortableRequest('GET', current, abortTrigger: abort)
        ..followRedirects = false
        ..headers.addAll(headers);
      final proxy = _ruleProxy?.call(current);
      final client = proxy == null
          ? _client
          : (_viaProxy ??= IOClient(
              HttpClient()..findProxy = (_) => 'PROXY $proxy',
            ));
      final response = await client.send(request);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      await response.stream.listen((_) {}).cancel();
      if (!allowRedirects) {
        throw const FormatException('Unexpected filter redirect');
      }
      final location = response.headers['location'];
      if (location == null) {
        throw const FormatException('redirect has no location');
      }
      final next = current.resolve(location);
      if (next.scheme != 'https' ||
          next.host.isEmpty ||
          next.userInfo.isNotEmpty) {
        throw const FormatException(
          'rule redirects must use HTTPS without credentials',
        );
      }
      current = next;
    }
    throw const FormatException('too many rule-provider redirects');
  }

  Future<RuleProviderState> _fallback(
    RuleProviderSpec spec, {
    required String? cachedPath,
    required DateTime? cachedUpdatedAt,
    required int cachedEntries,
    required int cachedSkipped,
    required String error,
  }) async {
    if (cachedPath != null && await _verifiedCacheFile(spec, cachedPath)) {
      return RuleProviderState(
        name: spec.name,
        behavior: spec.behavior,
        entries: cachedEntries,
        skipped: cachedSkipped,
        updatedAt: cachedUpdatedAt,
        path: cachedPath,
        error: error,
      );
    }
    return RuleProviderState(
      name: spec.name,
      behavior: spec.behavior,
      entries: 0,
      skipped: 0,
      updatedAt: null,
      error: error,
    );
  }

  /// Writes the provider's rules under a content-addressed name, so a changed
  /// rule set produces a changed `path` and the engine reloads it immediately
  /// instead of waiting for its own interval.
  Future<RuleProviderState> _storeNormalised(
    RuleProviderSpec spec,
    _RuleCache cache, {
    File? localFile,
    Stream<List<int>>? download,
    required DateTime updatedAt,
    int? cachedEntries,
  }) async {
    assert(localFile == null || download == null);
    final staging = await cache.directory.createTemp('incoming-');
    try {
      final raw = File('${staging.path}/source');
      final signature = <int>[];
      if (localFile != null) {
        signature.addAll(await _copyLocal(localFile, raw));
      } else if (download != null) {
        var size = 0;
        final sink = raw.openWrite();
        try {
          await sink.addStream(
            download.map((chunk) {
              size += chunk.length;
              if (size > _maxPayloadBytes) {
                throw const FormatException(
                  'rule set exceeds the 32 MiB limit',
                );
              }
              if (signature.length < 4) {
                signature.addAll(chunk.take(4 - signature.length));
              }
              return chunk;
            }),
          );
        } finally {
          await sink.close();
        }
      }
      final mrs =
          spec.format == 'mrs' ||
          (spec.format.isEmpty &&
              listEquals(signature, const [0x28, 0xb5, 0x2f, 0xfd]));
      final srs =
          spec.format == 'srs' ||
          (spec.format.isEmpty &&
              signature.length >= 3 &&
              signature[0] == 83 &&
              signature[1] == 82 &&
              signature[2] == 83);
      final output = mrs || srs ? raw : File('${staging.path}/rules');
      // Downloads overlap on disk. Only one provider holds a YAML tree or
      // decompressed binary index at a time, even when downloads finish together.
      final (entries, digest) = await _decodes.run(() async {
        if (mrs || srs) {
          final digest = await _digestFile(raw);
          final entries = await _binaryEntries(
            raw,
            spec.behavior,
            digest,
            srs: srs,
          );
          return (entries, digest);
        }
        if (Platform.isAndroid &&
            spec.behavior == 'domain' &&
            spec.payload == null &&
            !spec.geosite &&
            spec.format != QxFilter.format &&
            await raw.length() >= 128 << 10) {
          try {
            final result = await _android.invokeMapMethod<String, Object?>(
              'prepareDomainRules',
              {'staging': staging.path},
            );
            if (result != null) {
              final count = result['entries'];
              final digest = result['digest'];
              if (count is! int ||
                  count <= 0 ||
                  count > _maxEntries ||
                  digest is! String ||
                  !_digestPattern.hasMatch(digest)) {
                throw const FormatException('Invalid native domain index');
              }
              return (count, digest);
            }
          } on MissingPluginException {
            // A headless host can still run the portable streaming parser.
          }
        }
        return compute(_normaliseFile, (
          raw.path,
          output.path,
          spec.behavior,
          spec.geosite && cachedEntries == null,
          spec.payload?.toList(growable: false),
          spec.format == QxFilter.format && cachedEntries == null,
          spec.qxTarget,
        ));
      });
      if (cachedEntries != null && entries != cachedEntries) {
        throw const FormatException('cached rule count differs from metadata');
      }
      return await _publish(spec, cache, output, entries, updatedAt, digest);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  // Only the decode queue accesses this cache. Never retain a provider's bytes
  // or trust the short filename key as proof of a previous native validation.
  Future<int> _binaryEntries(
    File raw,
    String behavior,
    String digest, {
    required bool srs,
  }) async {
    final format = srs ? 'SRS' : 'MRS';
    final validate = srs ? _validateSrs : _validateMrs;
    final key = (format, behavior, digest);
    final cached = _binaryCounts.remove(key);
    final count =
        cached ??
        (validate == null
            ? await validateBinaryRulesFile(
                path: raw.path,
                behavior: behavior,
                srs: srs,
              )
            : await validate(
                bytes: await raw.readAsBytes(),
                behavior: behavior,
              ));
    if (count <= 0 || count > _maxEntries) {
      throw FormatException('invalid $format rule count');
    }
    if (_binaryCounts.length >= _maxBinaryValidations) {
      _binaryCounts.remove(_binaryCounts.keys.first);
    }
    _binaryCounts[key] = count;
    return count;
  }

  // Worker isolates borrow one buffer for all synchronous reads. Check the
  // running byte count as well as the initial length in case the file grows.
  static void _readBlocks(String path, void Function(Uint8List, int) consume) {
    final source = File(path).openSync();
    try {
      const oversized = FormatException('rule set exceeds the 32 MiB limit');
      final size = source.lengthSync();
      if (size > _maxPayloadBytes) throw oversized;
      final buffer = Uint8List(size.clamp(4096, 64 << 10));
      var total = 0;
      while (true) {
        final length = source.readIntoSync(buffer);
        if (length == 0) return;
        total += length;
        if (total > _maxPayloadBytes) throw oversized;
        consume(buffer, length);
      }
    } finally {
      source.closeSync();
    }
  }

  static Future<List<int>> _copyLocal(File source, File target) async {
    if (Platform.isAndroid) {
      try {
        final header = await _android.invokeMethod<Uint8List>('stageRuleFile', {
          'source': source.path,
          'staging': target.parent.path,
        });
        if (header != null) {
          if (header.length > 4) {
            throw const FormatException('Invalid rule header');
          }
          return header;
        }
      } on MissingPluginException {
        // Same fallback as local files outside the Android app directory.
      } on PlatformException {
        // Never retry a failed copy over a partially staged file.
        throw const FileSystemException('Could not stage the rule source');
      }
    }
    return compute(_stageLocal, (source.path, target.path));
  }

  static Future<String> _digestFile(File file) async {
    if (Platform.isAndroid) {
      try {
        final digest = await _android.invokeMethod<String>('ruleFileDigest', {
          'path': file.path,
        });
        if (digest != null) {
          if (!_digestPattern.hasMatch(digest)) {
            throw const FormatException('Invalid rule file digest');
          }
          return digest;
        }
      } on MissingPluginException {
        // Older Android hosts use the same bounded reader as desktop.
      } on PlatformException {
        throw const FileSystemException('Could not verify the rule file');
      }
    }
    return compute(_contentDigest, file.path);
  }

  static List<int> _stageLocal((String, String) paths) {
    final (source, target) = paths;
    final signature = <int>[];
    final output = File(target).openSync(mode: FileMode.write);
    try {
      _readBlocks(source, (buffer, length) {
        for (var i = 0; i < length && signature.length < 4; i++) {
          signature.add(buffer[i]);
        }
        output.writeFromSync(buffer, 0, length);
      });
    } finally {
      output.closeSync();
    }
    return signature;
  }

  static String _contentDigest(String path) {
    late Digest digest;
    final sink = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback(
        (values) => digest = values.single,
      ),
    );
    _readBlocks(path, (buffer, length) {
      sink.addSlice(buffer, 0, length, false);
    });
    sink.close();
    return digest.toString();
  }

  static Future<bool> _matchesContent(File file, String expected) async {
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return false;
      }
      final digest = await _digestFile(file);
      return expected.length == 16
          ? digest.startsWith(expected)
          : digest == expected;
    } on FormatException {
      return false;
    } on FileSystemException {
      return false;
    }
  }

  static Future<bool> _verifiedCacheFile(
    RuleProviderSpec spec,
    String path,
  ) async {
    final file = File(path);
    final name = file.uri.pathSegments.last;
    final prefix = '${_safeSegment(spec.name)}.';
    if (!name.startsWith(prefix)) return false;
    final match = _cacheFileSuffix.firstMatch(name.substring(prefix.length));
    return match != null && await _matchesContent(file, match[1]!);
  }

  Future<RuleProviderState> _publish(
    RuleProviderSpec spec,
    _RuleCache cache,
    File output,
    int entries,
    DateTime updatedAt,
    String digest,
  ) async {
    final directory = cache.directory;
    final meta = await _readMeta(directory, spec.name);
    final previous = meta?['path'];
    final prefix =
        '${directory.path}${Platform.pathSeparator}${_safeSegment(spec.name)}.';
    final short = File('$prefix${digest.substring(0, 16)}.rules');
    final full = File('$prefix$digest.rules');
    var file = previous == full.path ? full : short;
    if (!await _matchesContent(file, digest)) {
      // Repairing a missing or corrupt file in place would make the old
      // metadata immediately readable, even if validation or saving failed.
      // Keep two deterministic names and switch only at metadata commit.
      if (cache.defer && previous == file.path) {
        file = identical(file, short) ? full : short;
        if (!await _matchesContent(file, digest)) {
          await cache.install(output, file);
        }
      } else {
        await cache.install(output, file);
      }
      cache.needsValidation = true;
    }
    // A previous revision may still be present for live rollback. Reusing
    // those bytes is a content change even when no file needed installing.
    if (previous != file.path ||
        meta?['entryValidationVersion'] != 1 ||
        meta?['sourcePath'] != spec.path ||
        meta?['behavior'] != spec.behavior ||
        (spec.behavior == 'classical' &&
            meta?['classicalValidationVersion'] != 1) ||
        (spec.behavior == 'domain' && meta?['domainPatternVersion'] != 2)) {
      cache.needsValidation = true;
    }
    cache.afterCommit(() => _prune(cache, spec, file, previous));
    return RuleProviderState(
      name: spec.name,
      behavior: spec.behavior,
      entries: entries,
      skipped: 0,
      updatedAt: updatedAt,
      path: file.path,
    );
  }

  Future<void> _prune(
    _RuleCache cache,
    RuleProviderSpec spec,
    File file,
    Object? previous,
  ) async {
    final keep = file.uri.pathSegments.last;
    final prefix = '${_safeSegment(spec.name)}.';
    await for (final entity in cache.directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.startsWith(prefix) &&
          _cacheFileSuffix.hasMatch(name.substring(prefix.length)) &&
          name != keep &&
          entity.path != previous &&
          !cache._created.any((file) => entity.path == file.path)) {
        try {
          await entity.delete();
        } on FileSystemException catch (error) {
          debugPrint('Stale rule set retained (${error.runtimeType})');
        }
      }
    }
  }

  static Future<(int, String)> _normaliseFile(
    (String, String, String, bool, List?, bool, String?) input,
  ) async {
    final (sourcePath, outputPath, behavior, geosite, inline, qx, qxTarget) =
        input;
    final output = File(outputPath).openSync(mode: FileMode.write);
    final buffer = Uint8List(65536);
    var used = 0;
    var count = 0;
    var skipped = 0;
    var size = 0;
    var packDomains = behavior == 'domain';
    try {
      void addEntry(Object? item) {
        var entry = item is String ? item.trim() : '';
        if (item is! String || entry.isEmpty) {
          throw const FormatException(
            'every rule payload entry must be a non-empty string',
          );
        }
        if (item.contains('\n') ||
            item.contains('\r') ||
            item.contains('\x00')) {
          throw const FormatException(
            'incomplete rule set: invalid control character in entry',
          );
        }
        if (geosite) {
          // A regex quantifier can contain commas. Split only at the type.
          final comma = entry.indexOf(',');
          if (comma < 0) throw const FormatException('Invalid GEOSITE entry');
          final value = entry.substring(comma + 1);
          entry = switch (entry.substring(0, comma)) {
            'DOMAIN' => 'full:$value',
            'DOMAIN-SUFFIX' => '+.$value',
            'DOMAIN-KEYWORD' => 'keyword:$value',
            'DOMAIN-REGEX' => 'regexp:$value',
            final type => throw FormatException(
              'Unsupported GEOSITE entry: $type',
            ),
          };
        }
        if (!_isSupported(entry, behavior)) {
          skipped++;
          return;
        }
        final line = behavior == 'domain' ? _domainPattern(entry) : entry;
        // Write the exact-match prefix directly into the shared output buffer.
        final plain =
            behavior == 'domain' &&
            !line.startsWith('+.') &&
            !line.contains(':');
        final asciiDomain =
            behavior == 'domain' &&
            (plain || line.startsWith('full:') || line.startsWith('+.'));
        if (!asciiDomain) packDomains = false;
        final bytes = asciiDomain ? null : utf8.encode(line);
        const prefix = 'full:';
        final length =
            bytes?.length ?? line.length + (plain ? prefix.length : 0);
        size += length + 1;
        if (size > _maxPayloadBytes) {
          throw const FormatException(
            'normalised rule set exceeds the 32 MiB limit',
          );
        }
        if (used + length + 1 > buffer.length) {
          output.writeFromSync(buffer, 0, used);
          used = 0;
        }
        if (bytes == null) {
          if (plain) {
            for (var i = 0; i < prefix.length; i++) {
              buffer[used++] = prefix.codeUnitAt(i);
            }
          }
          for (var i = 0; i < line.length; i++) {
            buffer[used++] = line.codeUnitAt(i);
          }
        } else if (length >= buffer.length) {
          output.writeFromSync(bytes);
        } else {
          buffer.setRange(used, used + length, bytes);
          used += length;
        }
        buffer[used++] = 10;
        count++;
        if (count > _maxEntries) {
          throw const FormatException(
            'rule set exceeds the Corduit entry limit',
          );
        }
      }

      if (qx) {
        final filter = QxFilter();
        _visitLines(File(sourcePath), (line) {
          final condition = filter.condition(line, qxTarget);
          if (condition != null) addEntry(condition);
          if (count > 100000) {
            throw const FormatException('Too many filter rules');
          }
          return true;
        });
      } else if (inline == null) {
        _visitFileEntries(File(sourcePath), addEntry, () {
          // Staged output may contain a prefix from the streaming parser.
          output.truncateSync(0);
          output.setPositionSync(0);
          used = count = skipped = size = 0;
          packDomains = behavior == 'domain';
        });
      } else {
        inline.forEach(addEntry);
      }
      if (skipped > 0) {
        throw FormatException(
          'incomplete rule set: $skipped unsupported entries',
        );
      }
      if (count == 0) throw const FormatException('no usable rules');
      output.writeFromSync(buffer, 0, used);
      output.flushSync();
    } finally {
      output.closeSync();
    }
    return _finishRules((outputPath, count, packDomains));
  }

  static Future<(int, String)> _finishRules((String, int, bool) data) async {
    final (outputPath, count, packDomains) = data;
    // Text compilation in Corduit keeps both the parsed strings and a queue
    // covering every trie node. Hand it the compiled trie for large tables.
    if (packDomains && count >= 32768) {
      final packed = File('$outputPath.srs');
      final text = File(outputPath);
      await encodeDomainRules(text, packed, count);
      if (await packed.length() > _maxPayloadBytes) {
        throw const FormatException(
          'encoded rule set exceeds the 32 MiB limit',
        );
      }
      await packed.rename(text.path);
    }
    return (count, _contentDigest(outputPath));
  }

  /// Plain lists and simple YAML are normalized in one pass. Complex YAML
  /// restarts from the source after discarding the staged prefix.
  static void _visitFileEntries(
    File source,
    void Function(Object?) addEntry,
    void Function() reset,
  ) {
    bool? simpleYaml;
    int? listIndent;
    var fallback = false;
    _visitLines(source, (line) {
      if (line.contains('\x00')) {
        throw const FormatException('Unexpected binary rule payload');
      }
      // Read canonical YAML rows before trimming their indentation. Large
      // providers need only one substring for each scalar.
      if (simpleYaml == true) {
        var indent = 0;
        while (indent < line.length && line.codeUnitAt(indent) == 32) {
          indent++;
        }
        final item = listIndent == null || indent == listIndent
            ? _simpleYamlItem(line, indent)
            : null;
        if (item != null) {
          listIndent = indent;
          addEntry(item);
          return true;
        }
      }
      final text = line.trim();
      if (text.isEmpty || text.startsWith('#')) return true;
      if (simpleYaml == null) {
        simpleYaml = line.startsWith('payload:') && text == 'payload:';
        if (simpleYaml == true) return true;
        if (text.startsWith('{') || text.startsWith('[') || text == '---') {
          fallback = true;
          return false;
        }
      }
      if (simpleYaml == true) {
        fallback = true;
        return false;
      }
      if (text.startsWith('payload:')) {
        fallback = true;
        return false;
      }
      if (!text.startsWith('//')) addEntry(text);
      return true;
    });
    if (!fallback) return;

    reset();
    final Object? document;
    try {
      document = loadYaml(source.readAsStringSync());
    } on YamlException {
      throw const FormatException('invalid rule payload');
    }
    if (document is Map && document['payload'] is List) {
      (document['payload'] as List).forEach(addEntry);
      return;
    }
    throw const FormatException('rule document must contain a payload array');
  }

  // The decode isolate can process each line directly in the decoder callback
  // without queuing stream events or retaining a batch of strings.
  static void _visitLines(File source, bool Function(String) visit) {
    final target = _RuleLineSink(visit);
    final lines = const LineSplitter().startChunkedConversion(target);
    final sink = utf8.decoder.startChunkedConversion(lines);
    final buffer = Uint8List(16 * 1024);
    final file = source.openSync();
    try {
      while (!target.stopped) {
        final length = file.readIntoSync(buffer);
        if (length == 0) {
          sink.close();
          break;
        }
        sink.addSlice(buffer, 0, length, false);
      }
    } on FormatException catch (error) {
      if (error.source is! List<int>) rethrow;
      throw const FormatException(
        'Unexpected binary or invalid UTF-8 rule payload',
      );
    } finally {
      file.closeSync();
    }
  }

  // Keep escapes, aliases and implicitly typed scalars with the YAML parser.
  // An ordinary dotted hostname ending in letters is unambiguously a string.
  static final _plainHostname = RegExp(
    r'^(?:\+\.)?[A-Za-z0-9_][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+)*\.[A-Za-z]{2,63}$',
  );
  static String? _simpleYamlItem(String line, int indent) {
    if (!line.startsWith('- ', indent)) return null;
    final start = indent + 2;
    if (start == line.length) return null;
    final quote = line[start];
    if (quote == '"' || quote == "'") {
      if (line.length < start + 2 ||
          line.indexOf(quote, start + 1) != line.length - 1 ||
          (quote == '"' && line.contains(r'\'))) {
        return null;
      }
      return line.substring(start + 1, line.length - 1);
    }
    final value = line.substring(start);
    // Plain CIDRs and classical conditions are YAML strings too. Avoid a
    // full YAML tree for large providers, but defer comments, tags, quoted
    // sections, mappings and other non-canonical scalars to the YAML parser.
    if (_plainHostname.hasMatch(value) || _plainCidr.hasMatch(value)) {
      return value;
    }
    return _plainCondition.hasMatch(value) &&
            !value.contains(': ') &&
            !value.endsWith(':')
        ? value
        : null;
  }

  static final _plainCidr = RegExp(r'^[a-fA-F0-9:.]+/\d{1,3}$');
  static final _plainCondition = RegExp(
    r'^[A-Za-z][A-Za-z0-9-]*,[a-zA-Z0-9_.,/+*(): -]+$',
  );

  /// Encode Clash's exact, one-label wildcard and subdomain-only patterns
  /// explicitly. Corduit otherwise treats every unprefixed name as a suffix.
  static String _domainPattern(String entry) {
    if (entry.startsWith('full:') && entry.endsWith('.')) {
      return entry.substring(0, entry.length - 1);
    }
    if (entry.contains(':')) return entry;
    final domain = entry.endsWith('.')
        ? entry.substring(0, entry.length - 1)
        : entry;
    if (!domain.startsWith('.') && !domain.contains('*')) return domain;
    final labels = domain.split('.');
    final prefix = switch (labels.first) {
      '' => r'(?:[^.]+\.)+',
      '+' => r'(?:[^.]+\.)*',
      _ => '',
    };
    final pattern = labels
        .skip(prefix.isEmpty ? 0 : 1)
        .map(
          (label) =>
              label == '*' ? r'[^.]+' : RegExp.escape(label.toLowerCase()),
        )
        .join(r'\.');
    return 'regexp:^$prefix$pattern\$';
  }

  static bool _isSupported(String entry, String behavior) {
    switch (behavior) {
      case 'ipcidr':
        return ClassicalRule.isCidr(entry);
      case 'classical':
        return ClassicalRule.accepts(entry);
      case 'domain':
      default:
        for (final prefix in const ['regexp:', 'regex:', 'keyword:']) {
          if (entry.startsWith(prefix)) {
            return entry.length > prefix.length;
          }
        }
        return _validDomain(entry);
    }
  }

  // Scan the original string so a large provider needs no per-label lists or substrings.
  static bool _validDomain(String entry) {
    const dot = 0x2e, hyphen = 0x2d, star = 0x2a, underscore = 0x5f;
    final exact = entry.startsWith('full:');
    var start = 0;
    if (exact) {
      start = 5;
    } else if (entry.startsWith('+.')) {
      start = 2;
    } else if (entry.startsWith('.')) {
      start = 1;
    }
    final end = entry.length - (entry.endsWith('.') ? 1 : 0);
    if (end <= start || end - start > 253) return false;
    for (var i = start; i <= end; i++) {
      final c = i == end ? dot : entry.codeUnitAt(i);
      if (c == dot) {
        if (i == start || i - start > 63 || entry.codeUnitAt(i - 1) == hyphen) {
          return false;
        }
        start = i + 1;
      } else if (c == star) {
        if (exact ||
            i != start ||
            (i + 1 < end && entry.codeUnitAt(i + 1) != dot)) {
          return false;
        }
      } else if (c == hyphen) {
        if (i == start) return false;
      } else if (c != underscore &&
          !(c >= 48 && c <= 57) &&
          !(c >= 65 && c <= 90) &&
          !(c >= 97 && c <= 122)) {
        return false;
      }
    }
    return true;
  }

  Future<RuleProviderState?> _cachedState(
    RuleProviderSpec spec,
    _RuleCache cache, {
    bool migrate = true,
    String? inlineFingerprint,
  }) async {
    if (spec.type == 'inline') {
      inlineFingerprint ??= await compute(_inlineFingerprint, spec.payload);
      if (inlineFingerprint == null) return null;
    }
    final meta = await _sourceMeta(
      cache,
      spec,
      migrate: migrate,
      inlineFingerprint: inlineFingerprint,
    );
    final path = meta?['path'] as String?;
    if (path == null || !await File(path).exists()) return null;
    return RuleProviderState(
      name: spec.name,
      behavior: spec.behavior,
      entries: meta?['entries'] as int? ?? 0,
      skipped: meta?['skipped'] as int? ?? 0,
      updatedAt: DateTime.tryParse(meta?['updatedAt'] as String? ?? ''),
      path: path,
    );
  }

  Future<Map<String, dynamic>?> _sourceMeta(
    _RuleCache cache,
    RuleProviderSpec spec, {
    bool migrate = true,
    String? inlineFingerprint,
  }) async {
    final directory = cache.directory;
    final meta = await _readMeta(directory, spec.name);
    if (meta == null) return null;
    final path = meta['path'];
    final entries = meta['entries'];
    final timestamp = meta['updatedAt'];
    final updatedAt = timestamp is String ? DateTime.tryParse(timestamp) : null;
    if (path is! String ||
        path.isEmpty ||
        File(path).absolute.parent.uri != directory.absolute.uri ||
        !path.endsWith('.rules') ||
        entries is! int ||
        entries <= 0 ||
        updatedAt == null ||
        meta['skipped'] is! int? ||
        meta['etag'] is! String? ||
        meta['lastModified'] is! String?) {
      return null;
    }
    if (meta['url'] != spec.url ||
        (spec.format == QxFilter.format &&
            meta['qxValidationVersion'] != QxFilter.validationVersion) ||
        meta['qxTarget'] != spec.qxTarget ||
        meta['qxForcePolicy'] != spec.qxForcePolicy ||
        meta['inlineFingerprint'] != inlineFingerprint ||
        meta['behavior'] != spec.behavior ||
        meta['sourcePath'] != spec.path ||
        (meta['geosite'] ?? false) != spec.geosite ||
        (meta['skipped'] ?? 0) != 0 ||
        (meta['format'] != null
            ? meta['format'] != spec.format
            : spec.format == 'mrs' ||
                  spec.format == 'srs' ||
                  spec.format == QxFilter.format) ||
        (spec.behavior == 'classical' &&
            meta['classicalValidationVersion'] != 1)) {
      return null;
    }
    if (meta['entryValidationVersion'] == 1 &&
        (spec.behavior != 'domain' || meta['domainPatternVersion'] == 2)) {
      // Only a verified local copy can satisfy an offline start or a 304.
      return await _verifiedCacheFile(spec, path) ? meta : null;
    }
    // Normalized QX conditions no longer contain the original actions. They
    // cannot be revalidated against a different or missing policy version.
    if (!migrate || spec.format == QxFilter.format) return null;
    // Revalidate old normalized files offline. Their recorded source entry
    // count detects a scalar which an older writer split across two rules.
    try {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final migrated = await _storeNormalised(
        spec,
        cache,
        localFile: File(path),
        updatedAt: updatedAt,
        cachedEntries: entries,
      );
      if (!migrated.ready) return null;
      cache.needsValidation = true;
      final updated = {
        ...meta,
        'path': migrated.path,
        'entries': migrated.entries,
      };
      await _writeMeta(cache, spec, updated);
      return updated;
    } on Exception {
      return null;
    }
  }

  static String? _inlineFingerprint(List? payload) {
    if (payload == null || payload.any((entry) => entry is! String)) {
      return null;
    }
    late Digest digest;
    final sink = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback(
        (values) => digest = values.single,
      ),
    );
    JsonUtf8Encoder().startChunkedConversion(sink)
      ..add(payload)
      ..close();
    return digest.toString();
  }

  static final _cacheFileSuffix = RegExp(
    r'^([0-9a-f]{16}|[0-9a-f]{64})\.rules$',
  );

  Future<Map<String, dynamic>?> _readMeta(
    Directory directory,
    String name,
  ) async {
    final file = File(
      '${directory.path}${Platform.pathSeparator}${_safeSegment(name)}.meta.json',
    );
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (error) {
      debugPrint('Rule provider metadata unavailable (${error.runtimeType})');
      return null;
    }
  }

  Future<void> _writeMeta(
    _RuleCache cache,
    RuleProviderSpec spec,
    Map<String, dynamic> values,
  ) {
    final directory = cache.directory;
    return cache.writeMetadata(
      '${directory.path}${Platform.pathSeparator}${_safeSegment(spec.name)}.meta.json',
      jsonEncode({
        ...values,
        'geosite': spec.geosite,
        'format': spec.format,
        if (spec.format == QxFilter.format)
          'qxValidationVersion': QxFilter.validationVersion,
        if (spec.qxTarget != null) 'qxTarget': spec.qxTarget,
        if (spec.qxForcePolicy != null) 'qxForcePolicy': spec.qxForcePolicy,
        'entryValidationVersion': 1,
        'domainPatternVersion': 2,
        'classicalValidationVersion': 1,
      }),
    );
  }

  static Object? _ruleProviderSection(String yamlContent) {
    final document = ProfileFormat.load(yamlContent);
    if (document is! Map) return null;
    return RuleCatalog.expand(document)['rule-providers'];
  }

  /// Removes every cached copy belonging to a deleted profile.
  Future<void> forgetProfile(String profileId) => _updates.run(() async {
    try {
      final root = await _rootDirectory();
      final directory = _profileDirectory(root, profileId);
      if (directory.existsSync()) {
        await directory.delete(recursive: true);
      }
    } catch (error) {
      debugPrint('Rule provider cache retained (${error.runtimeType})');
    }
  });
}

String _safeSegment(String value) {
  final safe = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]{0,79}$');
  if (safe.hasMatch(value)) return value;
  return 'key_${sha256.convert(utf8.encode(value))}';
}
