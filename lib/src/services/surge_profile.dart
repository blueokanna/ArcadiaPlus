part of 'profile_format.dart';

abstract final class _SurgeProfile {
  static final _heading = RegExp(r'^\[([^\]]+)\]\s*(?:[#;].*)?$');
  static Map<String, dynamic> parse(String text) {
    final proxies = <Map<String, dynamic>>[];
    final groups = <Map<String, dynamic>>[];
    final routing = <String>[];
    final general = <String, String>{};
    final sections = <String>{};
    var section = '';
    for (final raw in LineSplitter.split(text)) {
      final line = raw.trim();
      if (line.isEmpty ||
          line.startsWith('#') ||
          line.startsWith(';') ||
          line.startsWith('//')) {
        continue;
      }
      if (line.length > 65536 ||
          line.contains('%APPEND%') ||
          line.contains('%INSERT%')) {
        throw _unsupported;
      }
      final header = _heading.firstMatch(line);
      if (header != null) {
        section = header[1]!.trim().toLowerCase();
        if (!sections.add(section) ||
            !const {
              'general',
              'proxy',
              'proxy group',
              'rule',
              'host',
            }.contains(section)) {
          throw _unsupported;
        }
        if (section == 'rule' || section == 'host') routing.add('[$section]');
        continue;
      }
      if (section == 'rule' || section == 'host') {
        routing.add(line);
        continue;
      }
      final split = line.indexOf('=');
      if (split <= 0) throw _unsupported;
      final name = _label(line.substring(0, split).trim());
      final value = line.substring(split + 1).trim();
      if (section == 'general') {
        final key = name.toLowerCase();
        if (general.containsKey(key)) throw _unsupported;
        general[key] = _text(value);
        continue;
      }
      final parts = _split(value);
      if (parts.isEmpty) throw _unsupported;
      final type = parts.first.toLowerCase();
      if (section == 'proxy') {
        // Surge ignores a redefinition of DIRECT. Other built-in names are
        // reserved, even when the corresponding action is unavailable here.
        if (name == 'DIRECT') continue;
        if (const {
          'REJECT',
          'REJECT-DROP',
          'REJECT-NO-DROP',
          'REJECT-TINYGIF',
          'CELLULAR',
          'CELLULAR-ONLY',
          'HYBRID',
          'NO-HYBRID',
        }.contains(name)) {
          throw _unsupported;
        }
        proxies.add(_node(name, type, parts));
      } else if (section == 'proxy group') {
        if (!const {
          'select',
          'url-test',
          'fallback',
          'load-balance',
        }.contains(type)) {
          throw _unsupported;
        }
        final members = <String>[];
        final options = <String, dynamic>{};
        for (final part in parts.skip(1)) {
          if (!part.contains('=')) {
            members.add(_label(part));
            continue;
          }
          final (option, value) = _option(part);
          final key = option == 'icon-url' ? 'icon' : option;
          if (options.containsKey(key)) throw _unsupported;
          options[key] = switch (key) {
            'url' || 'icon' => value,
            'interval' => _number(value),
            'tolerance' when value == '0' => 0,
            'tolerance' => _number(value),
            'timeout' => throw const FormatException(
              'Surge group timeout filters candidates by their score. '
              'ArcadiaPlus does not support that filter.',
            ),
            'hidden' => _boolean(value),
            'persistent' when type == 'load-balance' => _boolean(value),
            _ => throw _unsupported,
          };
        }
        groups.add({
          'name': name,
          'type': type,
          'proxies': members,
          ...options,
        });
      } else {
        throw _unsupported;
      }
      if (proxies.length + groups.length > 10000) throw _unsupported;
    }
    _fields(general, {
      'dns-server',
      'encrypted-dns-server',
      'ipv6',
      'loglevel',
      'proxy-test-url',
      'test-timeout',
      'always-real-ip',
    });
    final testUrl = general['proxy-test-url'] ?? 'http://bing.com/';
    final testTimeout = _number(general['test-timeout'] ?? '5') * 1000;
    for (final group in groups) {
      // Surge resolves the probe on the policy via test-url or [General].
      // The legacy URL on a group line has no effect in current Surge.
      group['url'] = testUrl;
      group['timeout'] = testTimeout;
      if (group['type'] != 'select') {
        group.putIfAbsent('interval', () => 600);
      }
      if (group['type'] == 'load-balance') {
        group['strategy'] = group.remove('persistent') == true
            ? 'consistent-hashing'
            : 'round-robin';
      }
      if (group['type'] == 'url-test') {
        group.putIfAbsent('tolerance', () => 100);
      }
    }
    final result = <String, dynamic>{
      'proxies': proxies,
      'proxy-groups': groups,
      if (routing.isNotEmpty) ...ModuleRouting.read(routing, null),
      'log-level': ?general['loglevel'],
      if (general['ipv6'] case final value?) 'ipv6': _boolean(value),
    };
    final dns = <String, dynamic>{};
    if (general['dns-server'] case final raw?) {
      final servers = _split(raw);
      if (servers.isEmpty) throw _unsupported;
      dns['nameserver'] = [
        for (final s in servers) s == 'system' ? 'system://physical' : s,
      ];
    }
    if (general['encrypted-dns-server'] case final raw?) {
      if (dns.containsKey('nameserver')) {
        dns['default-nameserver'] = dns.remove('nameserver');
      }
      dns['nameserver'] = _split(raw);
    }
    if (general['always-real-ip'] case final raw?) {
      dns['fake-ip-filter'] = [
        for (final pattern in ModuleRouting.realIpPatterns(_split(raw)))
          'host-glob:$pattern',
      ];
    }
    if (result.remove('module-hosts') case final Map hosts) {
      ModuleRouting.applyHosts(dns, hosts.cast<String, String>());
    }
    if (dns.isNotEmpty) result['dns'] = {'enable': true, ...dns};
    return result;
  }

  static int _number(String text) => _positive(int.tryParse(text, radix: 10));
  static bool _boolean(String text) => switch (text.toLowerCase()) {
    'true' => true,
    'false' => false,
    _ => throw _unsupported,
  };
  static (String, String) _option(String part) {
    final eq = part.indexOf('=');
    if (eq <= 0) throw _unsupported;
    return (
      part.substring(0, eq).trim().toLowerCase(),
      _text(part.substring(eq + 1).trim()),
    );
  }

  // A quoted comma is part of the value. Split only at field boundaries,
  // and keep '=' and '#' inside passwords and URL query strings.
  static List<String> _split(String input) {
    final parts = <String>[];
    final token = StringBuffer();
    var quoted = false;
    for (var i = 0; i < input.length; i++) {
      final c = input[i];
      if (c == '"') {
        quoted = !quoted;
        continue;
      }
      if (quoted &&
          c == '\\' &&
          i + 1 < input.length &&
          const {'"', '\\'}.contains(input[i + 1])) {
        token.write(input[++i]);
        continue;
      }
      if (!quoted && c == ',') {
        parts.add(_text(token.toString().trim()));
        token.clear();
        continue;
      }
      if (!quoted &&
          i > 0 &&
          input[i - 1].trim().isEmpty &&
          (c == '#' || input.startsWith('//', i))) {
        break;
      }
      token.write(c);
    }
    if (quoted) throw _unsupported;
    parts.add(_text(token.toString().trim()));
    return parts;
  }

  static Map<String, String> _headers(String raw, {required bool xhttp}) {
    final headers = <String, String>{};
    final names = <String>{};
    for (final field in raw.split('|')) {
      final colon = field.indexOf(':');
      if (colon <= 0) throw _unsupported;
      final key = _text(field.substring(0, colon).trim());
      if (!RegExp(r"^[a-zA-Z0-9!#$%&'*+.^_`~-]+$").hasMatch(key) ||
          !names.add(key.toLowerCase()) ||
          xhttp && key.toLowerCase() == 'host') {
        throw _unsupported;
      }
      headers[key] = _text(field.substring(colon + 1).trim());
    }
    return headers;
  }

  static void _transport(
    String type,
    Map<String, String> args,
    Map<String, dynamic> node,
  ) {
    bool take(String key) => _boolean(args.remove(key) ?? 'false');
    final ws = take('ws');
    final grpc = type == 'vless' && take('grpc');
    final xhttp = type == 'vless' && take('xhttp');
    if ([ws, grpc, xhttp].where((on) => on).length > 1) throw _unsupported;
    if (grpc) {
      final mode = args.remove('grpc-mode') ?? 'gun';
      if (!const {'gun', 'multi'}.contains(mode)) throw _unsupported;
      node['network'] = 'grpc';
      node['grpc-opts'] = {
        'grpc-service-name': args.remove('grpc-service-name') ?? '',
        'authority': ?args.remove('grpc-authority'),
        'grpc-mode': mode,
      };
    } else if (ws || xhttp) {
      final prefix = ws ? 'ws' : 'xhttp';
      final network = ws && take('ws-http-upgrade') ? 'httpupgrade' : prefix;
      final path = args.remove('$prefix-path') ?? '/';
      if (!path.startsWith('/') || path.contains(RegExp(r'[\s#\\]'))) {
        throw _unsupported;
      }
      final mode = xhttp ? args.remove('xhttp-mode') : null;
      if (!const {
        null,
        'auto',
        'packet-up',
        'stream-up',
        'stream-one',
      }.contains(mode)) {
        throw _unsupported;
      }
      node['network'] = network;
      final options = <String, dynamic>{
        'path': path,
        if (xhttp) 'host': ?args.remove('xhttp-host'),
        'mode': ?mode,
        if (args.remove('$prefix-headers') case final raw?)
          'headers': _headers(raw, xhttp: xhttp),
      };
      if (xhttp) {
        final packet =
            mode == 'packet-up' ||
            (mode == null || mode == 'auto') && node['reality-opts'] == null;
        for (final (source, key, max) in const [
          ('padding-bytes', 'xPaddingBytes', 2048),
          ('max-each-post-bytes', 'scMaxEachPostBytes', 1000000),
          ('min-posts-interval', 'scMinPostsIntervalMs', 1000),
        ]) {
          if (args.remove('xhttp-$source') case final text?) {
            final value = _number(text);
            if (value > max || !packet && key != 'xPaddingBytes') {
              throw _unsupported;
            }
            options[key] = value;
          }
        }
        if (args.remove('xhttp-no-grpc-header') case final text?) {
          final enabled = _boolean(text);
          if (enabled && packet) throw _unsupported;
          options['noGRPCHeader'] = enabled;
        }
      }
      node['$network-opts'] = options;
    }
  }

  static Map<String, dynamic> _node(
    String name,
    String type,
    List<String> parts,
  ) {
    if (type == 'direct' || type == 'reject') {
      // An interface-bound alias cannot be represented by a plain action.
      if (parts.length != 1) throw _unsupported;
      return {'name': name, 'type': type};
    }
    if (parts.length < 3) throw _unsupported;
    final protocol = switch (type) {
      'https' => 'http',
      'tuic-v5' => 'tuic',
      'http' ||
      'socks5' ||
      'ss' ||
      'trojan' ||
      'vmess' ||
      'vless' ||
      'snell' ||
      'hysteria2' ||
      'tuic' ||
      'anytls' => type,
      _ => throw _unsupported,
    };
    final result = <String, dynamic>{
      'name': name,
      'type': protocol,
      'server': parts[1],
      'port': _number(parts[2]),
      if (type == 'http' || type == 'https') 'tls': type == 'https',
      if (type == 'ss' || type == 'socks5') 'udp': false,
      if (type == 'tuic-v5') 'version': 5,
    };
    final args = <String, String>{};
    var start = 3;
    if (parts.length > 3 && !parts[3].contains('=')) {
      if (!const {'http', 'https', 'socks5'}.contains(type) ||
          parts.length < 5) {
        throw _unsupported;
      }
      args['username'] = parts[3];
      args['password'] = parts[4];
      start = 5;
    }
    for (final part in parts.skip(start)) {
      final (key, value) = _option(part);
      if (args.containsKey(key)) throw _unsupported;
      args[key] = value;
    }
    if (type == 'snell' && !args.containsKey('version')) {
      // Surge defaults to v1. Corduit would default to v4.
      throw _unsupported;
    }
    if (type == 'vmess' || type == 'vless') {
      result['uuid'] = _text(args.remove('username'));
      final tls = args.remove('tls');
      final reality = type == 'vless' && args.containsKey('reality-public-key');
      result['tls'] = tls == null ? reality : _boolean(tls);
      if (reality) {
        if (result['tls'] != true || !args.containsKey('sni')) {
          throw _unsupported;
        }
        result['reality-opts'] = {
          'public-key': args.remove('reality-public-key'),
          'short-id': args.remove('reality-short-id') ?? '',
        };
      }
    }
    if (type == 'vmess') {
      // Surge's legacy handshake has no corresponding alter-ID count.
      if (!_boolean(args.remove('vmess-aead') ?? 'false')) throw _unsupported;
      result['alterId'] = 0;
      result['cipher'] = switch (args.remove('encrypt-method')) {
        null || 'aes-128-gcm' => 'aes-128-gcm',
        'chacha20-ietf-poly1305' => 'chacha20-poly1305',
        _ => throw _unsupported,
      };
    }
    if (type == 'ss') {
      result['cipher'] = _text(args.remove('encrypt-method'));
      if (args.remove('obfs') case final mode?) {
        if (mode != 'http' && args.containsKey('obfs-uri')) throw _unsupported;
        result['plugin'] = 'obfs';
        result['plugin-opts'] = {
          'mode': mode,
          'host': ?args.remove('obfs-host'),
          'uri': ?args.remove('obfs-uri'),
        };
      }
    }
    if (type == 'hysteria2') {
      if (args.remove('download-bandwidth') case final rate?) {
        result['down'] = _number(rate);
      }
      if (args.remove('salamander-password') case final password?) {
        result['obfs'] = 'salamander';
        result['obfs-password'] = password;
      }
    }
    if (const {'vless', 'vmess', 'trojan'}.contains(type)) {
      _transport(type, args, result);
    }
    final tls =
        result['tls'] == true ||
        const {'tuic', 'anytls', 'hysteria2', 'trojan'}.contains(protocol);
    if (tls) {
      final sni = args.remove('sni');
      if (sni?.toLowerCase() == 'off') {
        if (protocol != 'tuic') throw _unsupported;
        result['disable-sni'] = true;
      } else if (sni != null) {
        result['sni'] = sni;
      }
      if (args.remove('alpn') case final protocols?) {
        result['alpn'] = [
          for (final item in protocols.split(',')) _text(item.trim()),
        ];
      }
    }
    for (final MapEntry(:key, :value) in args.entries) {
      switch (key) {
        case 'username' when protocol == 'http' || protocol == 'socks5':
        case 'password' when !const {'vmess', 'vless', 'snell'}.contains(type):
        case 'flow' || 'encryption' when type == 'vless':
        case 'psk' ||
                'obfs' ||
                'obfs-host' ||
                'obfs-uri' ||
                'client-id' ||
                'mode'
            when type == 'snell':
        case 'token' when type == 'tuic':
        case 'uuid' when protocol == 'tuic':
          result[key] = value;
        case 'reuse' when type == 'snell':
          result[key] = _boolean(value);
        case 'version' when type == 'snell':
          result[key] = _number(value);
        case 'skip-cert-verify':
          result[key] = _boolean(value);
        case 'udp-relay':
          result['udp'] = _boolean(value);
        case 'underlying-proxy':
          result['dialer-proxy'] = _label(value);
        default:
          throw _unsupported;
      }
    }
    return result;
  }
}
