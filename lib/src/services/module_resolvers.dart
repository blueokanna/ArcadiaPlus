import 'dart:io' show InternetAddress, InternetAddressType;

import 'encrypted_dns_policy.dart';
import 'module_dns.dart';

/// Read DNS changes without consulting the OS resolver or opening a socket.
/// Keep scoped rows in the same ordered table as [Host] entries.
final class ModuleResolvers {
  static const isolated = '_arcadia_isolated_nameservers';
  static const physical = 'system://physical';
  static const _bad = FormatException('Invalid or conflicting module DNS');
  static const _flags = {
    'use-local-host-item-for-proxy',
    'encrypted-dns-follow-outbound-mode',
  };
  static final _unsafe = RegExp(r'[\s\\#@,\x00-\x1f\x7f]');
  static final _port = RegExp(r'^(?:\[([^\]]+)\]|([0-9.]+))(?::([0-9]+))?$');
  final _plain = <String>{};
  final _secure = <String>{};
  final _seen = <String>{};
  final _aliases = <String, String>{};
  final _settings = <String, dynamic>{};

  static final _label = RegExp(r'^[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?$');

  static String _aliasName(Object? raw) {
    if (raw is! String) throw _bad;
    final name = raw.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (name.length > 253 ||
        !name.contains(RegExp('[a-z]')) ||
        name == 'localhost' ||
        name.endsWith('.localhost') ||
        !name.split('.').every(_label.hasMatch)) {
      throw _bad;
    }
    return name;
  }

  /// Check the combined graph, including aliases inherited from the profile.
  static Map<String, String> aliases(Object? raw, [Object? additions]) {
    final result = <String, String>{};
    for (final group in [raw, ?additions]) {
      if (group is! Map || group.length + result.length > 256) throw _bad;
      for (final entry in group.entries) {
        final name = _aliasName(entry.key);
        if (result.containsKey(name)) throw _bad;
        result[name] = _aliasName(entry.value);
      }
    }
    for (final name in result.keys) {
      var current = name;
      var hops = 0;
      while (true) {
        final target = result[current];
        if (target == null) break;
        if (++hops > 8) throw _bad;
        current = target;
      }
    }
    return result;
  }

  static Map<String, String> checkAliases(Map dns) {
    if (!dns.containsKey('aliases')) return const {};
    final result = aliases(dns['aliases']);
    if (result.isEmpty) return result;
    if (dns['use-hosts'] == false || dns['use_hosts'] == false) throw _bad;
    Iterable<String> names(String key) {
      final map = dns[key];
      if (map == null) return const [];
      if (map is! Map || map.keys.any((key) => key is! String)) throw _bad;
      return map.keys.cast<String>();
    }

    for (final prefix in ['', 'proxy-server-']) {
      final table = ModuleDns(
        names('${prefix}hosts'),
        names('${prefix}nameserver-policy'),
      );
      for (final source in result.keys) {
        table.checkAlias(source);
      }
    }
    return result;
  }

  bool general(String line) {
    final i = line.indexOf('=');
    if (i < 1) return false;
    final key = line.substring(0, i).trim().toLowerCase();
    if (!_flags.contains(key)) return false;
    final flag = bool.tryParse(line.substring(i + 1).trim());
    if (flag == null || !_seen.add(key)) throw _bad;
    _settings[key] = flag;
    return true;
  }

  static InternetAddress _ip(String text) {
    final value = text.startsWith('[') && text.endsWith(']')
        ? text.substring(1, text.length - 1)
        : text;
    final address = InternetAddress.tryParse(value);
    if (address == null ||
        value.contains('%') ||
        (text != value && address.type != InternetAddressType.IPv6)) {
      throw _bad;
    }
    return address;
  }

  static String udp(String text) {
    final match = _port.firstMatch(text);
    final ip = _ip(
      match == null
          ? text
          : match[1] == null
          ? match[2]!
          : '[${match[1]}]',
    );
    final port = int.tryParse(match?[3] ?? '53');
    final bytes = _canonical(ip).rawAddress;
    if (port == null ||
        port < 1 ||
        port > 65535 ||
        _canonical(ip).isMulticast ||
        bytes.every((b) => b == 0) ||
        bytes.every((b) => b == 255)) {
      throw _bad;
    }
    final host = ip.type == InternetAddressType.IPv6
        ? '[${ip.address}]'
        : ip.address;
    return '$host:$port';
  }

  static InternetAddress _canonical(InternetAddress ip) {
    final bytes = ip.rawAddress;
    if (bytes.length == 16 &&
        bytes[10] == 255 &&
        bytes[11] == 255 &&
        bytes.take(10).every((b) => b == 0)) {
      return InternetAddress.fromRawAddress(bytes.sublist(12));
    }
    return ip;
  }

  static String _endpoint(String op, String value) {
    if (value.length > 2048 || _unsafe.hasMatch(value)) throw _bad;
    if (op == 'server') return udp(value);
    final scheme = switch (op) {
      'doh-server' => 'https',
      'doq-server' => 'quic',
      _ => throw _bad,
    };
    if (!value.toLowerCase().startsWith('$scheme://') ||
        !EncryptedDnsPolicy.accepts(value)) {
      throw _bad;
    }
    return value;
  }

  (String, String)? read(String line) {
    final i = line.indexOf('=');
    if (i < 0) {
      final key = line.toLowerCase();
      if (!const {'no-system', 'no-ipv6'}.contains(key) || !_seen.add(key)) {
        throw _bad;
      }
      if (key == 'no-ipv6') _settings['ipv6'] = false;
      return null;
    }
    final op = line.substring(0, i).trim().toLowerCase();
    final value = line.substring(i + 1).trim();
    if (value.startsWith('/')) {
      final end = value.indexOf('/', 1);
      if (end <= 1) throw _bad;
      if (op == 'alias') {
        final name = _aliasName(value.substring(1, end));
        if (_aliases.length >= 256 || _aliases.containsKey(name)) throw _bad;
        _aliases[name] = _aliasName(value.substring(end + 1));
        return null;
      }
      final name = value
          .substring(1, end)
          .toLowerCase()
          .replaceFirst(RegExp(r'\.$'), '');
      if (name.replaceFirst(RegExp(r'^\*\.'), '').contains(RegExp(r'[*?]'))) {
        throw _bad;
      }
      final endpoint = value.substring(end + 1);
      if (op == 'server' && endpoint == 'system') {
        return (name, 'server:system');
      }
      if (op == 'address') {
        final ip = _ip(endpoint);
        if (_canonical(ip) == InternetAddress.loopbackIPv4) {
          throw _bad;
        }
        return (name, ip.address);
      }
      return (name, 'server:${_endpoint(op, endpoint)}');
    }
    if (op == 'server') {
      if (_plain.length >= 16 || !_plain.add(_endpoint(op, value))) throw _bad;
    } else {
      if (!_seen.add(op)) throw _bad;
      for (final url in value.split(',')) {
        if (_secure.length >= 16 || !_secure.add(_endpoint(op, url.trim()))) {
          throw _bad;
        }
      }
    }
    return null;
  }

  Map<String, dynamic> finish() {
    if (_aliases.isNotEmpty) _settings['aliases'] = _aliases;
    if (_seen.contains('no-system')) _settings['no-system'] = true;
    if (_secure.isNotEmpty) {
      _settings['nameserver'] = _secure.toList();
    } else if (_plain.isNotEmpty || _seen.contains('no-system')) {
      if (_plain.isEmpty) throw _bad;
      _settings['nameserver'] = [
        ..._plain,
        if (!_seen.contains('no-system')) physical,
      ];
    }
    return _settings;
  }

  // Validate again on load. The editor also accepts hand-written JSON and YAML.
  static Map<String, dynamic> checked(Object? raw) {
    if (raw is! Map || raw.isEmpty) throw _bad;
    final checked = <String, dynamic>{};
    for (final MapEntry(:key, :value) in raw.entries) {
      if (key is! String) throw _bad;
      if (key == 'aliases') {
        final graph = aliases(value);
        if (graph.isEmpty) throw _bad;
        checked[key] = graph;
      } else if (key == 'nameserver') {
        if (value is! List || value.isEmpty || value.length > 16) throw _bad;
        final list = <String>{};
        bool? encrypted;
        for (final item in value) {
          if (item is! String) throw _bad;
          final secure = item != physical && item.contains('://');
          if ((encrypted ??= secure) != secure) throw _bad;
          if (item == physical) {
            if (!list.add(item)) throw _bad;
            continue;
          }
          final op = !secure
              ? 'server'
              : item.toLowerCase().startsWith('https://')
              ? 'doh-server'
              : 'doq-server';
          if (!list.add(_endpoint(op, item))) throw _bad;
        }
        checked[key] = list.toList();
      } else if ((key == 'no-system' && value == true) ||
          (_flags.contains(key) && value is bool) ||
          (key == 'ipv6' && value == false)) {
        checked[key] = value;
      } else {
        throw _bad;
      }
    }
    if (checked['no-system'] == true &&
        (checked['nameserver'] == null ||
            (checked['nameserver'] as List).contains(physical))) {
      throw _bad;
    }
    return checked;
  }

  static void checkSystem(Map? settings, Map? mappings) {
    if (settings?['no-system'] == true &&
        mappings != null &&
        mappings.values.any(
          (value) =>
              value is String &&
              RegExp(r'^server:\s*(system|syslib)$').hasMatch(value.trim()),
        )) {
      throw const FormatException(
        'no-system conflicts with a system DNS selector',
      );
    }
  }

  static bool follows(Map dns) =>
      dns['encrypted-dns-follow-outbound-mode'] == true ||
      dns['encrypted_dns_follow_outbound_mode'] == true;

  static void apply(Map<String, dynamic> dns, Map<String, dynamic> settings) {
    if (dns['enable'] == false) throw _bad;
    if (settings['no-system'] == true) {
      for (final key in ['nameserver-policy', 'nameserver_policy']) {
        final policy = dns[key];
        if (policy is Map &&
            policy.values.any(
              (value) => (value is List ? value : [value]).any(
                (item) => item is String && item.trim() == physical,
              ),
            )) {
          throw const FormatException(
            'no-system conflicts with a profile system DNS selector',
          );
        }
      }
    }
    for (final entry in settings.entries) {
      if (entry.key == 'nameserver' || entry.key == 'no-system') continue;
      if (entry.key == 'aliases') {
        dns['aliases'] = aliases(dns['aliases'] ?? const {}, entry.value);
        continue;
      }
      if (_flags.contains(entry.key)) {
        dns.remove(entry.key.replaceAll('-', '_'));
      }
      dns[entry.key] = entry.value;
    }
    if (dns['use-local-host-item-for-proxy'] == true &&
        dns['use-hosts'] == false) {
      throw _bad;
    }
    if (!settings.containsKey('nameserver')) return;
    final servers = settings['nameserver'] as List<String>;
    final encrypted =
        servers.first != physical && servers.first.contains('://');
    final previous = dns['nameserver'];
    final fallback = dns['fallback'];
    if ((fallback != null && !(fallback is List && fallback.isEmpty)) ||
        dns['respect-rules'] == true ||
        (previous is List ? previous : [?previous]).any(
          (s) =>
              s is! String ||
              s.contains('#') ||
              (!encrypted &&
                  s.contains('://') &&
                  !s.startsWith('udp://') &&
                  !s.startsWith('tcp://')),
        )) {
      throw _bad;
    }
    dns.remove('concurrent_encrypted_dns');
    dns['concurrent-encrypted-dns'] = encrypted && servers.length > 1;
    dns['nameserver'] = servers;
  }

  /// Use only exact pins. Keep the hostname for TLS and, when enabled, for
  /// outbound rule matching. Never normalize the URL path or its query string.
  static List<String> pin(
    List<String> servers,
    Map dns,
    Map hosts, {
    bool requireBootstrap = false,
  }) {
    final result = <String>[];
    final bootstrap = dns['default-nameserver'];
    final canBootstrap =
        bootstrap is List && bootstrap.isNotEmpty ||
        bootstrap is String && bootstrap.isNotEmpty;
    for (final server in servers) {
      if (server == physical) {
        result.add(server);
        continue;
      }
      final uri = server.contains('://') ? Uri.parse(server) : null;
      if (uri == null || InternetAddress.tryParse(uri.host) != null) {
        result.add(server);
        continue;
      }
      final host = uri.host.toLowerCase();
      final pins = dns['use-hosts'] == false ? null : hosts[host];
      if (pins == null) {
        if (requireBootstrap && !canBootstrap) throw _bad;
        result.add(server);
        continue;
      }
      if (follows(dns)) {
        result.add(server);
        continue;
      }
      final start = server.indexOf('/', server.indexOf('://') + 3);
      final path = start < 0 ? '' : server.substring(start);
      final port = uri.hasPort
          ? uri.port
          : switch (uri.scheme) {
              'https' || 'h3' => 443,
              'tcp' => 53,
              _ => 853,
            };
      final identity = uri.scheme == 'tcp' ? '' : '#$host';
      final values = pins is List
          ? pins
          : pins is String
          ? pins.split(',')
          : throw _bad;
      if (values.isEmpty || values.length > 128) throw _bad;
      final addresses = <String>{};
      for (final item in values) {
        if (item is! String) throw _bad;
        final ip = _ip(item.trim());
        if (!addresses.add(ip.address)) continue;
        final literal = ip.type == InternetAddressType.IPv6
            ? '[${ip.address}]'
            : ip.address;
        result.add('${uri.scheme}://$literal:$port$path$identity');
        if (result.length > 16) throw _bad;
      }
    }
    if (result.length > 16) throw _bad;
    return result;
  }
}
