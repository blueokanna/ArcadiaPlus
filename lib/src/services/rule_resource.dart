import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../rust/api.dart' as core;
import 'maintenance_http.dart';
import 'profile_download.dart';
import 'rule_document.dart';
import 'windows_system_proxy.dart';

typedef RuleEntry = ({String name, String detail, Uri uri, QxOptions? qx});

final class QxOptions {
  const QxOptions(
    this.enabled,
    this.rewrite,
    this.interval,
    this.force,
    this.devices,
  );
  final bool enabled;
  final bool rewrite;
  final int interval;
  final String? force;
  final List<String> devices;

  bool permits(String? id) =>
      enabled && !rewrite && (devices.isEmpty || devices.contains(id));
}

class QxCoreUnavailable implements Exception {
  const QxCoreUnavailable();
}

/// Download exactly the selected resource. Never run page scripts, follow an
/// install link recursively, or prefetch a catalog's individual modules.
abstract final class RuleResource {
  static const surge = 'https://son.zhiaon.top/';
  static const rules = '${surge}rules';
  static const clash = 'https://0x0021.github.io/ClashModule/';
  static const _modules = '${surge}data/modules.json';
  static const _lists = '${surge}data/rulesets.json';

  static bool isQxCatalog(String input) {
    final first = LineSplitter.split(input.trimLeft())
        .map((s) => s.trim())
        .firstWhere(
          (s) =>
              s.isNotEmpty &&
              !s.startsWith('#') &&
              !s.startsWith(';') &&
              !s.startsWith('//'),
          orElse: () => '',
        );
    return RegExp(
          r'^quantumult-x:///?add-resource\?',
          caseSensitive: false,
        ).hasMatch(first) ||
        const {
          '[filter_remote]',
          '[rewrite_remote]',
        }.contains(first.toLowerCase()) ||
        (first.startsWith('{') &&
            RegExp(r'^\s*\{\s*"(?:filter_remote|rewrite_remote)"\s*:')
                .hasMatch(input));
  }

  static Future<List<RuleEntry>> qxCatalog(String source) async {
    RuleDocument.checkSize(source);
    if (!isQxCatalog(source)) {
      throw const FormatException('Expected a QX resource list');
    }
    final String json;
    try {
      json = await core.previewQxResources(source: source);
    } on String catch (error) {
      if (error.contains('require Corduit')) throw const QxCoreUnavailable();
      throw const FormatException('Invalid Quantumult X catalog');
    }
    return compute(_qxEntries, json);
  }

  static List<RuleEntry> _qxEntries(String json) {
    final rows = jsonDecode(json) as List;
    if (rows.isEmpty || rows.length > 1024) {
      throw const FormatException('Invalid catalog');
    }
    return rows
        .map((row) {
          final uri = address(row['url'] as String);
          if (catalog(uri) != null) {
            throw const FormatException('Nested catalog');
          }
          final qx = QxOptions(
            row['enabled'] as bool,
            row['kind'] == 'rewrite',
            row['update_interval'] as int,
            row['force_policy'] as String?,
            List<String>.unmodifiable(row['require_devices'] as List),
          );
          return (
            name: row['name'] as String,
            detail: row['kind'] as String,
            uri: uri,
            qx: qx,
          );
        })
        .toList(growable: false);
  }

  static Uri address(String text) {
    const bad = FormatException('Expected one HTTPS resource');
    text = text.trim();
    if (text.length > 24576 ||
        text.contains('#') ||
        RegExp(r'[\x00-\x20\x7f\\]').hasMatch(text)) {
      throw bad;
    }
    final split = text.indexOf('?');
    if (split > 0 && !text.toLowerCase().startsWith('https://')) {
      final key = switch (text.substring(0, split).toLowerCase()) {
        'surge:///install-module' ||
        'surge://install-module' ||
        'hako://install-module' => 'url=',
        'loon://import' || 'loon:///import' => 'plugin=',
        _ => throw bad,
      };
      final query = text.substring(split + 1);
      if (!query.startsWith(key) || query.contains('&')) throw bad;
      final value = query.substring(key.length);
      text = value.startsWith('https://') ? value : Uri.decodeComponent(value);
    }
    if (text.length > 8192 || RegExp(r'[\x00-\x20\x7f\\#]').hasMatch(text)) {
      throw bad;
    }
    final url = ProfileDownload.parseAddress(text);
    if (url.scheme != 'https') throw bad;
    return url;
  }

  static Uri? catalog(Uri uri) =>
      switch (uri.toString().replaceFirst(RegExp(r'/+$'), '')) {
        'https://son.zhiaon.top' || _modules => Uri.parse(_modules),
        rules || _lists => Uri.parse(_lists),
        'https://0x0021.github.io/ClashModule' => Uri.parse(clash),
        '${clash}qingr.json' => uri,
        _ => null,
      };

  static Future<String> fetch(
    Uri uri, {
    http.Client Function()? clientFactory,
  }) async {
    uri = address(uri.toString());
    final index = catalog(uri);
    final dest = index ?? uri;
    http.Client? client;
    if (clientFactory == null && Platform.isWindows) {
      try {
        final proxy = (await WindowsSystemProxy().ruleProxy())(dest);
        if (proxy != null) {
          client = IOClient(HttpClient()..findProxy = (_) => 'PROXY $proxy');
        }
      } on Exception {
        // A host without the Windows settings channel uses the normal client.
      }
    }
    final transport = client ?? (clientFactory ?? MaintenanceHttp.client)();
    try {
      final bytes = await (() async {
        final request = http.Request('GET', dest)..followRedirects = false;
        request.headers['User-Agent'] =
            'Mozilla/5.0 (compatible; ArcadiaPlus/1.1)';
        final response = await transport.send(request);
        if (response.statusCode != 200) {
          throw SubscriptionStatus(response.statusCode);
        }
        return ProfileDownload.readBody(
          response,
          index == null ? RuleDocument.maxBytes : 8 << 20,
        );
      })().timeout(ProfileDownload.timeout);
      return utf8.decode(bytes);
    } finally {
      transport.close();
    }
  }

  static Future<List<RuleEntry>> loadIndex(Uri uri) async {
    if (catalog(uri) == null) throw const FormatException('Unknown catalog');
    return compute(parseIndex, await fetch(uri));
  }

  // The catalog also lists literal BASE + '/path' entries outside SNAPSHOT.
  // Accept only that data shape. Computed expressions cannot supply a URL.
  static Iterable<Map<String, String>> _extraModules(String page) sync* {
    const marker = 'const EXTRA_MODS=[';
    final start = page.indexOf(marker);
    if (start < 0) return;
    final end = page.indexOf('].map(', start);
    if (end < 0 || end - start > 1 << 20) return;
    final baseLine = RegExp(
      r"^const ([A-Za-z_]\w{0,63}_BASE)='(https://[^'\\\s]{1,1024})';$",
    );
    final bases = <String, String>{};
    for (final line in LineSplitter.split(page.substring(0, start))) {
      final match = baseLine.firstMatch(line.trim());
      if (match != null && bases.length < 128) bases[match[1]!] = match[2]!;
    }
    final link = RegExp(r"\burl:(\w+_BASE)\+'(/[^'\\\s]+)'\s*\}");
    final description = RegExp(r"\bdesc:'([^'\\\r\n]*)'");
    final entries = page.substring(start + marker.length, end).split("{name:'");
    for (final item in entries.skip(1).take(4096)) {
      final split = item.indexOf("'");
      final url = link.firstMatch(item);
      final base = bases[url?[1]];
      if (split < 1 || url == null || base == null) continue;
      yield {
        'name': item.substring(0, split),
        'url': '$base${url[2]}',
        'desc': description.firstMatch(item)?[1] ?? '',
      };
    }
  }

  static List<RuleEntry> parseIndex(String source) {
    if (source.length > 8 << 20) {
      throw const FormatException('Oversized catalog');
    }
    var data = source.trimLeft();
    final page = data.startsWith('<');
    if (page) {
      const prefix = 'const SNAPSHOT = ';
      final snapshot = LineSplitter.split(data)
          .map((s) => s.trim())
          .firstWhere(
            (s) => s.startsWith(prefix) && s.endsWith(';'),
            orElse: () =>
                throw const FormatException('Missing catalog snapshot'),
          );
      data = snapshot.substring(prefix.length, snapshot.length - 1);
    }
    final decoded = jsonDecode(data);
    final rows = decoded is List
        ? decoded
        : decoded is Map
        ? decoded['lists'] ?? decoded['items']
        : null;
    final extra = decoded is Map && decoded['qx'] is Map
        ? decoded['qx']['modules']
        : null;
    if (rows is! List ||
        rows.length > 10000 ||
        (extra is List && extra.length > 10000)) {
      throw const FormatException('Invalid catalog');
    }
    final result = <RuleEntry>[];
    final seen = <Uri>{};
    final slugPattern = RegExp(r'^[A-Za-z0-9_-]{1,180}$');
    final records = [
      for (final row in rows) (row, false),
      if (extra is List)
        for (final row in extra) (row, true),
      if (page)
        for (final row in _extraModules(source)) (row, false),
    ];
    for (final (row, quantumult) in records) {
      if (row is! Map || row['name'] is! String) continue;
      final name = (row['name'] as String).trim();
      if (name.isEmpty || name.length > 512) continue;
      var url = row['rawUrl'] ?? row['url'];
      final slug = row['slug'];
      if (url == null && slug is String && slugPattern.hasMatch(slug)) {
        url = '/m/$slug.sgmodule';
      }
      if (url is! String) continue;
      if (url.startsWith('/m/') &&
          url.endsWith('.sgmodule') &&
          url.length > 12 &&
          slugPattern.hasMatch(url.substring(3, url.length - 9))) {
        url = '$surge${url.substring(1)}';
      }
      try {
        final uri = address(url);
        if (catalog(uri) != null || !seen.add(uri)) continue;
        final detail = row['description'] ?? row['desc'];
        result.add((
          name: name,
          // ClashModule encodes plain QX installation links as URL + tag.
          // Do not interpret a Surge module's own kind as a QX filter.
          qx: quantumult
              ? switch (row['kind']) {
                  'rule' => const QxOptions(true, false, 86400, null, []),
                  'rewrite' => const QxOptions(true, true, 86400, null, []),
                  _ => null,
                }
              : null,
          detail: detail is String
              ? (detail.length > 1024 ? detail.substring(0, 1024) : detail)
              : '',
          uri: uri,
        ));
      } on FormatException {
        continue;
      }
    }
    if (result.isEmpty) throw const FormatException('No compatible resources');
    return result;
  }
}
