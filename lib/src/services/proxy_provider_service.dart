import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;

import '../utils/bounded_bytes.dart';
import 'config_converter.dart';
import 'maintenance_http.dart';
import 'mihomo_groups.dart';
import 'profile_download.dart';
import 'profile_format.dart';
import 'profile_yaml.dart';
import 'subscription_content.dart';

typedef _Source = ({
  String name,
  String type,
  String location,
  Map<String, String> headers,
  int limit,
  int interval,
  bool direct,
  bool hasPayload,
});

typedef ProviderSnapshot = ({String? snapshot, List<int> refreshAt});
typedef ProviderCache = ({String snapshot, List<int> refreshAt});

/// External node lists are inputs to a single, versioned working copy. Never
/// trust a remote provider's `path` as either a local read or a write target.
abstract final class ProxyProviderService {
  static const _invalid = FormatException('Invalid proxy provider source');

  static Map<String, String> _headers(Object? value) {
    if (value == null) return const {};
    if (value is! Map || value.length > 64) throw _invalid;
    var remaining = 16384;
    final headers = <String, String>{};
    for (final entry in value.entries) {
      final key = (entry.key as String).toLowerCase();
      final raw = entry.value;
      final items = raw is List ? raw : [raw];
      if (!RegExp(r"^[a-z0-9!#$%&'*+.^_`|~-]+$").hasMatch(key) ||
          headers.containsKey(key) ||
          const {
            'host',
            'connection',
            'content-length',
            'transfer-encoding',
            'upgrade',
            'expect',
            'te',
            'trailer',
            'proxy-authorization',
            'proxy-connection',
          }.contains(key) ||
          items.isEmpty ||
          items.length > 64 ||
          items.any(
            (s) => s is! String || s.contains(RegExp(r'[^\x20-\x7e]')),
          )) {
        throw _invalid;
      }
      final text = items.join(key == 'cookie' ? '; ' : ', ');
      remaining -= key.length + text.length;
      if (remaining < 0) throw _invalid;
      headers[key] = text;
    }
    return headers;
  }

  // QR validation is offline. Resolve provider URLs only after scan approval.
  static List<String> remoteOrigins(String text) {
    text = SubscriptionContent.unpack(text);
    if (!text.contains('proxy-providers')) return const [];
    final sources = _sources(text);
    if (sources.any((s) => s.type != 'http')) throw _invalid;
    return {
      for (final source in sources)
        ProfileDownload.parseAddress(source.location).origin,
    }.toList();
  }

  static List<_Source> _sources(String text) {
    if (ProfileFormat.isSurge(text)) return [];
    if (utf8Length(text) > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    final raw = ProfileFormat.readSource(text);
    if (raw is! Map) return [];
    final providers = raw.containsKey('<<')
        ? (profileYamlValue(raw) as Map)['proxy-providers']
        : profileYamlValue(raw['proxy-providers']);
    if (providers == null) return [];
    if (providers is! Map || providers.length > 64) throw _invalid;
    final sources = <_Source>[];
    for (final entry in providers.entries) {
      final p = entry.value;
      if (p is! Map) throw _invalid;
      final type = p['type'];
      if (type == 'inline') continue;
      if (type != 'http' && type != 'file' ||
          type == 'file' &&
              (p.containsKey('header') || p.containsKey('proxy')) ||
          !const {null, '', 'DIRECT'}.contains(p['proxy']) ||
          p.containsKey('age-secret-key') ||
          p.containsKey('payload') && p['payload'] is! List) {
        throw _invalid;
      }
      final address = p[type == 'http' ? 'url' : 'path'];
      int number(String key) {
        final raw = p[key] ?? 0;
        final n = raw is String ? int.tryParse(raw, radix: 10) : raw;
        if (n is! int || n < 0) throw _invalid;
        return n;
      }

      final limit = number('size-limit');
      final interval = number('interval');
      if (address is! String ||
          address.trim().isEmpty ||
          interval > 0x7fffffff) {
        throw _invalid;
      }
      if (type == 'http') ProfileDownload.parseAddress(address);
      sources.add((
        name: entry.key as String,
        type: type as String,
        location: address,
        headers: _headers(p['header']),
        limit: limit,
        interval: interval,
        direct: p['proxy'] == 'DIRECT',
        hasPayload: (p['payload'] as List?)?.isNotEmpty == true,
      ));
    }
    return sources;
  }

  static Future<ProviderSnapshot> resolve(
    String text, {
    String? localFile,
    Uri? origin,
    Future<void>? abortTrigger,
    ProviderCache? previous,
    bool initialImport = false,
  }) async {
    const empty = (snapshot: null, refreshAt: <int>[]);
    if (!text.contains('proxy-providers')) return empty;
    if (text.length > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    final sources = await compute(_sources, text);
    if (sources.isEmpty) return empty;
    if (previous != null && previous.refreshAt.length != sources.length) {
      throw _invalid;
    }
    final bodies = <String, String>{};
    final refreshAt = <int>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    final timer = Stopwatch()..start();
    var remaining = ProfileDownload.maxBytes;
    void received(int bytes) => remaining -= bytes;
    for (final (index, source) in sources.indexed) {
      final due = previous?.refreshAt[index];
      if (due != null && (due == 0 || due > now)) {
        refreshAt.add(due);
        continue;
      }
      if (remaining <= 0) throw const SubscriptionTooLarge();
      final limit = source.limit > 0 && source.limit < remaining
          ? source.limit
          : remaining;
      final budget = ProfileDownload.timeout - timer.elapsed;
      if (budget <= Duration.zero) throw _invalid;
      final String body;
      if (source.type == 'http') {
        final address = ProfileDownload.parseAddress(source.location);
        if (origin?.scheme == 'https' && address.scheme != 'https') {
          throw _invalid;
        }
        try {
          body = (await ProfileDownload.get(
            address,
            clientFactory: source.direct ? MaintenanceHttp.directClient : null,
            byteLimit: limit,
            providerHeaders: source.headers,
            onBytes: received,
            abortTrigger: abortTrigger,
            deadline: budget,
          )).body;
        } catch (error) {
          // A configured bootstrap payload only applies before a working
          // generation exists. Authentication, TLS, parse and size failures
          // never authorize a different route. Refreshes keep the last copy.
          final transient =
              error is SocketException ||
              error is TimeoutException ||
              error is SubscriptionStatus &&
                  (error.status >= 500 ||
                      error.status == 408 ||
                      error.status == 429);
          if (!initialImport ||
              previous != null ||
              !source.hasPayload ||
              !transient) {
            rethrow;
          }
          refreshAt.add(
            source.interval == 0 ? 0 : now + source.interval * 1000,
          );
          continue;
        }
      } else {
        if (origin != null ||
            localFile == null ||
            !File(localFile).isAbsolute) {
          throw _invalid;
        }
        final path = source.location.replaceAll('\\', '/');
        if (path.startsWith('/') ||
            path.contains(':') ||
            path.split('/').contains('..')) {
          throw _invalid;
        }
        final root = await File(localFile).parent.resolveSymbolicLinks();
        final prefix = root.endsWith(Platform.pathSeparator)
            ? root
            : '$root${Platform.pathSeparator}';
        final resolved = await File('$prefix$path').resolveSymbolicLinks();
        if (!resolved.startsWith(prefix) ||
            await FileSystemEntity.type(resolved) !=
                FileSystemEntityType.file) {
          throw _invalid;
        }
        body = await boundedBytes(
          File(resolved).openRead(),
          limit,
          overflow: const SubscriptionTooLarge(),
          onBytes: received,
        ).transform(utf8.decoder).join().timeout(budget);
      }
      bodies[source.name] = body;
      refreshAt.add(source.interval == 0 ? 0 : now + source.interval * 1000);
    }
    final scheduled = refreshAt.any((date) => date != 0);
    final snapshot = await compute(_combine, (
      text,
      bodies,
      scheduled,
      previous?.snapshot,
    ));
    return (
      snapshot: snapshot,
      refreshAt: scheduled ? List<int>.unmodifiable(refreshAt) : const <int>[],
    );
  }

  static Object? _providerNodes(String body) {
    final text = SubscriptionContent.unpack(body);
    final trimmed = text.trimLeft();
    if (trimmed.isEmpty) throw _invalid;
    final raw =
        SubscriptionContent.isLinkList(trimmed) ||
            ProfileFormat.isSurge(trimmed)
        ? ProfileFormat.load(SubscriptionContent.prepare(text))
        : ProfileFormat.readSource(text);
    if (raw is! Map) return profileYamlValue(raw, proxyNodes: true);

    // Resolve root merges before inspecting either key. A provider can inherit
    // its node list, but cannot introduce another provider through an alias.
    final merged = raw.containsKey('<<');
    final document = merged ? profileYamlValue(raw) as Map : raw;
    if (document.containsKey('proxy-providers')) throw _invalid;
    if (document.containsKey('outbounds') ||
        document.containsKey('endpoints')) {
      return (ProfileFormat.load(text) as Map)['proxies'];
    }
    return merged
        ? document['proxies']
        : profileYamlValue(document['proxies'], proxyNodes: true);
  }

  static String _combine((String, Map<String, String>, bool, String?) input) {
    final doc = profileYamlValue(loadProfileYaml(input.$1)) as Map;
    final cached = input.$4 == null
        ? null
        : jsonDecode(input.$4!)['proxy-providers'] as Map?;
    for (final entry in (doc['proxy-providers'] as Map).entries) {
      final provider = entry.value as Map;
      if (provider['type'] == 'inline') continue;
      final body = input.$2[entry.key];
      final Object? nodes;
      if (body == null) {
        nodes = cached == null
            ? provider['payload']
            : cached[entry.key]?['payload'];
      } else {
        nodes = _providerNodes(body);
      }
      if (nodes is! List || nodes.isEmpty) throw _invalid;
      for (final node in nodes) {
        if (node is! Map<String, dynamic>) throw _invalid;
        ConfigConverter.checkProviderIdentity(node);
      }
      // Keep only the payload and membership options. Credentials for provider
      // downloads live in the source document, never in the runtime cache.
      provider.removeWhere(
        (k, _) => const {
          'url',
          'path',
          'header',
          'proxy',
          'interval',
          'size-limit',
        }.contains(k),
      );
      provider['type'] = 'inline';
      provider['payload'] = nodes;
    }
    // For scheduled providers retain per-list boundaries so only due lists
    // need network access. ProfileFormat expands these before use.
    final result = jsonEncode(input.$3 ? doc : MihomoGroups.expand(doc));
    if (result.length > ProfileDownload.maxBytes ||
        utf8Length(result) > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    return result;
  }
}
