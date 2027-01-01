import 'dart:convert';

import 'profile_yaml.dart';

/// Link formats that carry protocol configuration outside URI query fields.
abstract final class TransportImport {
  /// Both the whole authority and just user:password are found in panels.
  /// Split escaped delimiters before decoding to preserve ':' and '@' in a password.
  static String socks(String raw) {
    final hash = raw.indexOf('#');
    var host = hash < 0 ? raw : raw.substring(0, hash);
    final name = hash < 0 ? '' : raw.substring(hash);
    if (host.contains('?')) {
      throw const FormatException('Unsupported SOCKS options');
    }
    String decoded(String value) =>
        utf8.decode(base64.decode(base64.normalize(value)));
    if (!host.contains(':') && !host.contains('@')) {
      final plain = decoded(host);
      final at = plain.lastIndexOf('@');
      if (at < 0) {
        if (plain.contains(RegExp(r'[?#/\\\s]'))) {
          throw const FormatException('Invalid SOCKS endpoint');
        }
        host = plain;
      } else {
        final user = plain.substring(0, at);
        if (user.isEmpty ||
            plain.substring(at + 1).contains(RegExp(r'[?#/\\\s]'))) {
          throw const FormatException('Invalid SOCKS authority');
        }
        host = '${base64Url.encode(utf8.encode(user))}${plain.substring(at)}';
      }
    }
    final at = host.indexOf('@');
    if (at == 0 || at != host.lastIndexOf('@')) {
      throw const FormatException('Invalid SOCKS authority');
    }
    if (at > 0 && !host.substring(0, at).contains(':')) {
      final creds = decoded(Uri.decodeComponent(host.substring(0, at)));
      final colon = creds.indexOf(':');
      if (colon < 1) throw const FormatException('Invalid SOCKS credentials');
      host =
          '${Uri.encodeComponent(creds.substring(0, colon))}:${Uri.encodeComponent(creds.substring(colon + 1))}${host.substring(at)}';
    }
    return 'socks5://$host$name';
  }

  static const _invalid = FormatException('Invalid transport parameters');
  static final _controls = RegExp(r'[\x00-\x1f\x7f]');

  // Mihomo uses decimal units and distinguishes bits from bytes. Corduit
  // stores whole Mbps. Reject fractional or overflowing rates before rounding
  // could turn a bandwidth cap into an unlimited connection.
  static final _bandwidth = RegExp(r'^(\d{1,16})(?:[ \t]*([KMGT]?)([bB])ps)?$');

  static int megabits(Object? value) {
    if (value is int && value >= 0 && value <= 0xffffffff) return value;
    if (value is! String || value.length > 64) throw _invalid;
    final m = _bandwidth.firstMatch(value);
    if (m == null) throw _invalid;
    final amount = int.parse(m[1]!, radix: 10);
    final scale =
        switch (m[2]) {
          '' => 1,
          'K' => 1000,
          'G' => 1000000000,
          'T' => 1000000000000,
          _ => 1000000,
        } *
        (m[3] == 'B' ? 8 : 1);
    if (amount > 0xffffffff * 1000000 ~/ scale) throw _invalid;
    final bits = amount * scale;
    if (bits % 1000000 != 0) throw _invalid;
    return bits ~/ 1000000;
  }

  /// SIP003 names an in-process transport. Never interpret a plugin value as
  /// an executable or a command line. URI decoding happens at the link boundary.
  static Map<String, dynamic> sip003(String plugin, String arguments) {
    final obfs = const {'obfs', 'simple-obfs', 'obfs-local'}.contains(plugin);
    if (!obfs && plugin != 'v2ray-plugin' && plugin != 'shadow-tls' ||
        arguments.length > 8192 ||
        _controls.hasMatch(arguments)) {
      throw _invalid;
    }
    final fields = <String, dynamic>{};
    final token = StringBuffer();
    var escaped = false;
    void accept() {
      final part = token.toString();
      token.clear();
      if (part.isEmpty) return;
      final split = part.indexOf('=');
      var key = split < 0 ? part : part.substring(0, split);
      final value = split < 0 ? null : part.substring(split + 1);
      if (obfs) {
        key = switch (key) {
          'obfs' => 'mode',
          'obfs-host' => 'host',
          'obfs-uri' => 'uri',
          _ => key,
        };
      }
      if (fields.containsKey(key)) throw _invalid;
      if (plugin == 'v2ray-plugin' &&
          const {'tls', 'mux', 'skip-cert-verify'}.contains(key)) {
        fields[key] = switch (value?.toLowerCase()) {
          null || '1' || 'true' => true,
          '0' || 'false' => false,
          _ => throw _invalid,
        };
      } else if (plugin == 'shadow-tls' && key == 'version') {
        fields[key] = int.tryParse(value ?? '', radix: 10) ?? (throw _invalid);
      } else {
        final allowed = obfs
            ? const {'mode', 'host', 'uri', 'path', 'method'}
            : plugin == 'v2ray-plugin'
            ? const {'mode', 'host', 'path', 'sni'}
            : const {'host', 'password'};
        if (!allowed.contains(key) || value == null || value.isEmpty) {
          throw _invalid;
        }
        fields[key] = value;
      }
    }

    for (var i = 0; i < arguments.length; i++) {
      final c = arguments[i];
      if (escaped) {
        if (!r'\;=:'.contains(c)) throw _invalid;
        token.write(c);
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == ';') {
        accept();
      } else {
        token.write(c);
      }
    }
    if (escaped) throw _invalid;
    accept();
    if (fields.containsKey('path') && fields.containsKey('uri')) throw _invalid;
    return {'plugin': plugin, 'plugin-opts': fields};
  }

  static Map<String, dynamic> sudoku(String raw) {
    if (raw.length > 16384 || !RegExp(r'^[\w-]+$').hasMatch(raw)) {
      throw _invalid;
    }
    final text = utf8.decode(base64Url.decode(base64Url.normalize(raw)));
    // Check JSON grammar and reject duplicate fields before selecting any key.
    if (jsonDecode(text) is! Map) throw _invalid;
    final data = profileYamlValue(
      loadProfileYaml(text),
      maxItems: 256,
      maxText: 16384,
    ) as Map<String, dynamic>;
    const fields = {
      'h',
      'p',
      'n',
      'm',
      'hd',
      'hm',
      'hh',
      'hy',
      'ht',
      'hx',
      'k',
      'e',
      'a',
      't',
      'ts',
      'x',
    };
    if (data.keys.any((k) => !fields.contains(k)) ||
        data['p'] is! int ||
        data['e'] is! String ||
        (data.containsKey('m') &&
            (data['m'] is! int || data['m'] < 0 || data['m'] > 65535)) ||
        ['hd', 'ht', 'x'].any((k) => data.containsKey(k) && data[k] is! bool) ||
        [
          'n',
          'hh',
          'hm',
          'hy',
        ].any((k) => data.containsKey(k) && data[k] is! String)) {
      throw _invalid;
    }
    return {
      'type': 'sudoku',
      'server': data['h'],
      'port': data['p'],
      'name': data['n'],
      'key': data['k'],
      'aead': data['e'],
      'enable-pure-downlink': data['x'] != true,
      'padding-min': 5,
      'padding-max': 15,
      if (data['hd'] != true)
        'http-mask': {
          'mode': ?data['hm'],
          'tls': ?data['ht'],
          'host': ?data['hh'],
          'path-root': ?data['hy'],
        },
      'multiplex': ?data['hx'],
      'ascii': ?data['a'],
      'custom-table': ?data['t'],
      'custom-tables': ?data['ts'],
    };
  }

  static void checkSudoku(Map<String, dynamic> options) {
    const fields = {
      'key',
      'aead',
      'ascii',
      'custom-table',
      'custom-tables',
      'enable-pure-downlink',
      'packed-uplink',
      'padding-min',
      'padding-max',
      'udp',
      'http-mask',
      'multiplex',
      'transport',
    };
    for (final key in fields) {
      final alias = key.replaceAll('-', '_');
      if (alias != key && options.containsKey(alias)) {
        if (options.containsKey(key)) throw _invalid;
        options[key] = options.remove(alias);
      }
    }
    if (options['http-mask'] case final bool enabled) {
      options['http-mask'] = {'disable': !enabled};
    }
    if (options['http-mask'] case final Map mask) {
      const keys = {
        'mode',
        'disable',
        'path-root',
        'path_root',
        'multiplex',
        'tls',
        'host',
      };
      if (mask.keys.any((key) => !keys.contains(key)) ||
          (mask.containsKey('path-root') && mask.containsKey('path_root')) ||
          (mask.containsKey('multiplex') && options.containsKey('multiplex')) ||
          mask.entries.any(
            (entry) => const {'tls', 'disable'}.contains(entry.key)
                ? entry.value is! bool
                : entry.value is! String,
          )) {
        throw _invalid;
      }
      final root = (mask['path-root'] ?? mask['path_root'] ?? '') as String;
      final mode = mask['mode'] ?? 'legacy';
      final multiplex = mask['multiplex'] ?? options['multiplex'] ?? 'auto';
      final host = (mask['host'] ?? '') as String;
      if (!RegExp(r'^/*[A-Za-z0-9_-]{0,255}/*$').hasMatch(root.trim()) ||
          !const {'auto', 'on', 'off'}.contains(multiplex) ||
          (multiplex == 'on' &&
              !const {'poll', 'stream', 'auto'}.contains(mode)) ||
          RegExp(r'[\s\x00-\x1f\x7f/@?#\\]').hasMatch(host) ||
          (mode == 'legacy'
              ? mask['tls'] == true || host.isNotEmpty
              : mask['disable'] == true ||
                    !const {
                      'ws',
                      'stream-one',
                      'stream',
                      'poll',
                      'auto',
                    }.contains(mode))) {
        throw _invalid;
      }
    } else if (options['multiplex'] == 'on') {
      throw _invalid;
    }
    final key = options['key'];
    final min = options['padding-min'] ?? 0;
    final max = options['padding-max'] ?? min;
    final tables = options['custom-tables'];
    if (options.keys.any((k) => !fields.contains(k)) ||
        key is! String ||
        !RegExp(r'^(?:[a-fA-F0-9]{64}){1,2}$').hasMatch(key) ||
        !key.contains(RegExp('[1-9a-fA-F]')) ||
        !const {
          'aes-128-gcm',
          'chacha20-poly1305',
        }.contains(options['aead'] ?? 'chacha20-poly1305') ||
        !const {
          'prefer_entropy',
          'entropy',
          'prefer_ascii',
          'ascii',
          'up_ascii_down_entropy',
          'up_entropy_down_ascii',
        }.contains(options['ascii'] ?? 'entropy') ||
        !const {'auto', 'on', 'off'}.contains(options['multiplex'] ?? 'auto') ||
        [
          'udp',
          'enable-pure-downlink',
          'packed-uplink',
        ].any((k) => options.containsKey(k) && options[k] is! bool) ||
        min is! int ||
        max is! int ||
        min < 0 ||
        max < min ||
        max > 100 ||
        (options['transport'] ?? 'tcp') != 'tcp' ||
        (options.containsKey('http-mask') && options['http-mask'] is! Map) ||
        (tables != null &&
            (options.containsKey('custom-table') ||
                tables is! List ||
                tables.isEmpty ||
                tables.length > 32))) {
      throw _invalid;
    }
    for (final item in [
      if (options.containsKey('custom-table')) options['custom-table'],
      ...?tables as List?,
    ]) {
      if (item is! String || !RegExp(r'^[xpvXPV]{8}$').hasMatch(item)) {
        throw _invalid;
      }
    }
  }

  static Map<String, dynamic> naive(String raw, bool quic) {
    if (RegExp(r'[\s\\]').hasMatch(raw.split('#').first)) throw _invalid;
    final uri = Uri.parse('https://$raw');
    if (uri.host.isEmpty ||
        !const {'', '/'}.contains(uri.path) ||
        raw.split(RegExp('[/?#]')).first.split('@').length > 2) {
      throw _invalid;
    }
    final result = <String, dynamic>{
      'type': 'naive',
      'server': uri.host,
      'port': uri.port,
      'name': Uri.decodeComponent(uri.fragment),
      if (quic) 'quic': true,
    };
    if (uri.authority.contains('@')) {
      final i = uri.userInfo.indexOf(':');
      if (i <= 0) throw _invalid;
      result['username'] = Uri.decodeComponent(uri.userInfo.substring(0, i));
      result['password'] = Uri.decodeComponent(uri.userInfo.substring(i + 1));
    }
    final seen = <String>{};
    for (final part
        in uri.query.isEmpty ? const <String>[] : uri.query.split('&')) {
      final i = part.indexOf('=');
      if (i < 1) throw _invalid;
      final key = part.substring(0, i);
      if (!seen.add(key)) throw _invalid;
      final value = Uri.decodeComponent(part.substring(i + 1));
      switch (key) {
        case 'padding':
          if (value != '1' && value != 'true') throw _invalid;
        case 'sni' || 'certificate-public-key-sha256':
          result[key] = value;
        case 'extra-headers':
          final headers = <String, String>{};
          for (final row in value.split('\r\n')) {
            if (row.isEmpty && value.endsWith('\r\n')) continue;
            final colon = row.indexOf(':');
            if (colon <= 0) throw _invalid;
            final name = row.substring(0, colon).toLowerCase();
            if (headers.containsKey(name)) throw _invalid;
            headers[name] = row.substring(colon + 1).trim();
          }
          result[key] = headers;
        default:
          throw _invalid;
      }
    }
    return result;
  }

  static Map<String, dynamic> normalizeNaive(
    Map<String, dynamic> node,
    String scheme,
  ) {
    final result = Map<String, dynamic>.of(node);
    void move(String from, String to, Map source) {
      if (!source.containsKey(from)) return;
      if (result.containsKey(to)) throw _invalid;
      result[to] = source.remove(from);
    }

    move('server_port', 'port', result);
    move('extra_headers', 'extra-headers', result);
    move('udp_over_tcp', 'udp-over-tcp', result);
    move('udp_over_tcp_version', 'udp-over-tcp-version', result);
    move(
      'certificate_public_key_sha256',
      'certificate-public-key-sha256',
      result,
    );
    if (result['tls'] case final Map raw) {
      final tls = Map.of(raw);
      if (tls.remove('enabled') != true ||
          (tls.containsKey('insecure') && tls.remove('insecure') != false)) {
        throw _invalid;
      }
      move('server_name', 'sni', tls);
      move('alpn', 'alpn', tls);
      move(
        'certificate_public_key_sha256',
        'certificate-public-key-sha256',
        tls,
      );
      if (tls.isNotEmpty) throw _invalid;
      result['tls'] = true;
    }
    if (scheme == 'naive+quic') {
      if (result.containsKey('quic') && result['quic'] != true) throw _invalid;
      result['quic'] = true;
    }
    final alpn = result['alpn'];
    if (result.containsKey('alpn') &&
        (alpn is! List ||
            alpn.length != 1 ||
            !const {'h2', 'h3'}.contains(alpn.first))) {
      throw _invalid;
    }
    final quic = result['quic'] ?? (alpn?.first == 'h3');
    if (quic is! bool ||
        (alpn != null && (alpn.first == 'h3') != quic) ||
        (scheme == 'naive+https' && quic)) {
      throw _invalid;
    }
    checkUot(result);
    if (result.containsKey('extra-headers')) {
      final headers = result['extra-headers'];
      if (headers is! Map || headers.length > 32) throw _invalid;
      var budget = 8192;
      final seen = <String>{};
      for (final entry in headers.entries) {
        final key = entry.key.toString().toLowerCase();
        final value = entry.value;
        if (!RegExp(r"^[a-z0-9!#$%&'*+.^_`|~-]+$").hasMatch(key) ||
            !seen.add(key) ||
            const {
              'host',
              'connection',
              'proxy-connection',
              'upgrade',
              'keep-alive',
              'te',
              'transfer-encoding',
              'content-length',
              'trailer',
              'expect',
              'proxy-authorization',
              'proxy-authenticate',
              'padding',
              'padding-type-request',
              'padding-type-reply',
              'capsule-protocol',
            }.contains(key) ||
            value is! String ||
            value.trim() != value ||
            _controls.hasMatch(value)) {
          throw _invalid;
        }
        budget -= key.length + utf8.encode(value).length + 32;
        if (budget < 0) throw _invalid;
      }
    }
    if (result.containsKey('certificate-public-key-sha256')) {
      final pin = result['certificate-public-key-sha256'];
      final pins = pin is List ? pin : [pin];
      final seen = <String>{};
      if (pins.isEmpty || pins.length > 8) throw _invalid;
      for (final p in pins) {
        if (p is! String || !RegExp(r'^[A-Za-z0-9+/]{43}=?$').hasMatch(p)) {
          throw _invalid;
        }
        final bytes = base64Decode(p);
        if (bytes.length != 32 || !seen.add(base64Encode(bytes))) {
          throw _invalid;
        }
      }
    }
    return result;
  }

  static void checkUot(Map<String, dynamic> options) {
    final enabled = options['udp-over-tcp'];
    if ([
          'udp',
          'udp-over-tcp',
        ].any((k) => options.containsKey(k) && options[k] is! bool) ||
        (options['udp'] == true && enabled != true) ||
        (enabled == true && options['udp'] == false) ||
        (options.containsKey('udp-over-tcp-version') &&
            (enabled != true ||
                !const {1, 2}.contains(options['udp-over-tcp-version'])))) {
      throw _invalid;
    }
  }
}
